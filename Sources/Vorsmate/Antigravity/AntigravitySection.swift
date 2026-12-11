// [INPUT]: Volair 本机登录、邮箱清单、逐账号额度与上次成功的读数。
// [OUTPUT]: 工具页按账号展示剩余额度，默认浏览器授权后保存 Volair 登录，支持逐行刷新与移除。
// [POS]: Volair 面板模块；完全独立于 Magpie/Switch，账号与登录由官方客户端及系统浏览器管理，不改写第三方私有认证。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct AntigravityWebAccountRowState: Identifiable, Equatable {
    var id: String { account.id }
    var account: AntigravityAccount
    var groups: [AntigravityQuotaGroupReading]
    var readAt: Date?
    var freshness: AntigravityQuotaFreshness
    var refreshing: Bool
    var readingSource: AntigravityQuotaHistory.Origin?
    var quotaUnavailable = false
    var error: String?

    var email: String { account.email }

    init(
        account: AntigravityAccount,
        groups: [AntigravityQuotaGroupReading] = [],
        readAt: Date? = nil,
        freshness: AntigravityQuotaFreshness = .recorded,
        refreshing: Bool = false,
        error: String? = nil
    ) {
        self.account = account
        self.groups = groups
        self.readAt = readAt
        self.freshness = freshness
        self.refreshing = refreshing
        self.error = error
    }
}

@MainActor
final class AntigravityModel: ObservableObject, VorsmatePlugin {
    enum LoginResult {
        case google(VolairGoogleSession)
        case signedIn(AntigravityWebAccountBinding)
        case manualEntry
    }
    typealias RefreshWebAccount = @Sendable (AntigravityAccount) async throws -> AntigravityAccountQuotaReading
    typealias PersistPreferences = (AntigravityPreferences) throws -> Void

    let id = PluginID.antigravity
    let preview: Bool

    @Published private(set) var webAccounts: [AntigravityWebAccountRowState]
    @Published private(set) var webError: String?
    @Published private(set) var loginNotice: String?

    @Published private(set) var waitingForLogin = false
    @Published private(set) var pendingEmail: String?
    private var loginTask: Task<Void, Never>?
    private let signIn: @MainActor () async throws -> LoginResult

    private let refreshWebAccountAction: RefreshWebAccount
    private let persistPreferences: PersistPreferences
    private let history: AntigravityQuotaHistory?

    enum LoginStatus: String {
        case saved = "已保存 Volair 登录"
        case verified = "已登录 Volair"
        case expired = "请重新添加账号以登录 Volair"
        case offline = "已保存 Volair 登录，暂未核验"
        case locked = "无法读取 Volair 钥匙串"
    }

    private let sessionStore: VolairGoogleSessionStore?
    @Published private(set) var loginStatus: [String: LoginStatus] = [:]
    private var restoreTask: Task<Void, Never>?
    private var active = false
    private var webAccountTasks: [String: Task<Void, Never>] = [:]
    private var webRequestIDs: [String: UUID] = [:]
    init(
        preview: Bool,
        preferences: AntigravityPreferences = AntigravityPreferences(),
        history: AntigravityQuotaHistory? = nil,
        sessionStore: VolairGoogleSessionStore? = nil,
        persistPreferences: @escaping PersistPreferences = { _ in },
        signIn: @escaping @MainActor () async throws -> LoginResult = {
            if VolairGoogleLogin.isConfigured {
                return .google(try await VolairGoogleLogin().signIn())
            }
            let url = AntigravityOfficialOrigin.signInURL
            let handler = NSWorkspace.shared.urlForApplication(toOpen: url)
            if let bundleID = handler.flatMap({ Bundle(url: $0)?.bundleIdentifier }),
                let browser = AntigravityBrowser(rawValue: bundleID)
            {
                return .signedIn(try await AntigravityWebQuotaClient().signIn(in: browser))
            }
            guard NSWorkspace.shared.open(url) else { throw URLError(.cannotLoadFromNetwork) }
            return .manualEntry
        },
        refreshWebAccount: @escaping RefreshWebAccount = AntigravityAccountQuotaClient().refresh(for:)
    ) {
        self.preview = preview
        self.history = preview ? nil : history
        self.sessionStore = preview ? nil : sessionStore
        self.signIn = signIn
        self.persistPreferences = persistPreferences
        self.refreshWebAccountAction = refreshWebAccount
        self.webAccounts =
            preview ? Self.previewWebAccounts : preferences.accounts.map { history?.restore($0) ?? .init(account: $0) }
    }

    func activate() {
        guard !active else { return }
        active = true
        restoreGoogleSessions()
    }

    private func restoreGoogleSessions() {
        restoreTask?.cancel()
        guard active, let sessionStore else { return }
        let emails = webAccounts.map(\.id)
        restoreTask = Task {
            for email in emails {
                guard !Task.isCancelled else { return }
                do {
                    guard let saved = try sessionStore.read(email) else { continue }
                    loginStatus[email] = .saved
                    do {
                        let current = try await VolairGoogleLogin().restore(saved)
                        guard !Task.isCancelled, try sessionStore.read(email) == saved else { continue }
                        if current != saved { try sessionStore.save(current) }
                        loginStatus[email] = .verified
                    } catch {
                        guard !Task.isCancelled, try sessionStore.read(email) == saved else { continue }
                        switch error as? VolairLoginError {
                        case .expired, .identity: loginStatus[email] = .expired
                        default: loginStatus[email] = .offline
                        }
                    }
                } catch {
                    if !Task.isCancelled { loginStatus[email] = .locked }
                }
            }
        }
    }

    func deactivate() {
        active = false
        restoreTask?.cancel()
        loginStatus.removeAll()
        cancelLogin()
        cancelWebTasks()
        clearTransientWebState()
    }

    func reloadPreferences(_ preferences: AntigravityPreferences) {
        guard !preview else { return }
        cancelWebTasks()
        let previous = Dictionary(uniqueKeysWithValues: webAccounts.map { ($0.id, $0) })
        for id in Set(previous.keys).subtracting(preferences.accounts.map(\.id)) { history?.remove(id) }
        webAccounts = preferences.accounts.map { account in
            guard var row = previous[account.id] else { return history?.restore(account) ?? .init(account: account) }
            row.account = account
            row.refreshing = false
            return row
        }
        loginStatus = loginStatus.filter { previousKey, _ in webAccounts.contains { $0.id == previousKey } }
        restoreGoogleSessions()
        webError = nil
        loginNotice = nil
    }

    func beginLogin() {
        guard active, !waitingForLogin else { return }
        cancelLogin()
        webError = nil
        loginNotice = nil
        if preview {
            pendingEmail = ""
            return
        }
        waitingForLogin = true
        loginTask = Task { [weak self, signIn] in
            do {
                try Task.checkCancellation()
                let result = try await signIn()
                try Task.checkCancellation()
                guard let self else { return }
                cancelLogin()
                switch result {
                case .google(let session):
                    guard let sessionStore, let account = AntigravityAccount(email: session.email) else {
                        webError = "无法保存 Volair 登录"
                        return
                    }
                    do {
                        let previous = try sessionStore.read(account.email)
                        try sessionStore.save(session)
                        do {
                            if !webAccounts.contains(where: { $0.id == account.id }) { try saveAccount(account) }
                        } catch {
                            if let previous {
                                try sessionStore.save(previous)
                            } else {
                                try sessionStore.remove(account.email)
                            }
                            throw error
                        }
                        loginStatus[account.email] = .verified
                        loginNotice = "已登录 " + account.email
                        refreshWebAccount(email: account.email, clearLoginNotice: false)
                    } catch { webError = "保存账号失败：" + error.localizedDescription }
                case .signedIn(let source):
                    do {
                        let added = try saveAccount(AntigravityAccount(source: source))
                        loginNotice = added ? "已添加 \(source.email)" : "\(source.email) 已在列表"
                        refreshWebAccount(email: source.email, clearLoginNotice: false)
                    } catch {
                        loginNotice = nil
                        webError = "保存账号失败：\(error.localizedDescription)"
                    }
                case .manualEntry:
                    pendingEmail = ""
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                cancelLogin()
                loginNotice = nil
                if !(error is CancellationError) {
                    webError =
                        (error as? VolairLoginError)?.errorDescription ?? (error as? AntigravityWebQuotaError)?
                        .errorDescription ?? "无法完成浏览器登录，请重试"
                }
            }
        }
    }

    func editPendingEmail(_ value: String) {
        if pendingEmail != nil { pendingEmail = value }
    }

    func cancelLogin() {
        loginTask?.cancel()
        loginTask = nil
        waitingForLogin = false
        pendingEmail = nil
    }

    /// 重复登录更新同一行的官网位置，同时保留该账号上次成功的额度；返回是否为新添加账号。
    @discardableResult
    private func saveAccount(_ account: AntigravityAccount) throws -> Bool {
        var rows = webAccounts
        let added: Bool
        if let index = rows.firstIndex(where: { $0.id == account.id }) {
            added = false
            guard rows[index].account != account else { return false }
            rows[index].account = account
        } else {
            added = true
            rows.append(AntigravityWebAccountRowState(account: account))
        }
        if !preview { try persistPreferences(preferences(for: rows)) }
        webAccounts = rows
        return added
    }

    func addAccount(email: String) -> String? {
        guard let account = AntigravityAccount(email: email) else { return "请输入完整邮箱地址" }
        guard !webAccounts.contains(where: { $0.id == account.id }) else { return "这个账号已经添加" }
        do {
            try saveAccount(account)
            webError = nil
            loginNotice = "已添加 \(account.email)"
            cancelLogin()
            return nil
        } catch {
            loginNotice = nil
            return "保存账号失败：\(error.localizedDescription)"
        }
    }

    func removeWebAccount(email: String) {
        let key = AntigravityOfficialOrigin.normalizeEmail(email)
        guard let index = webAccounts.firstIndex(where: { $0.id == key }) else { return }
        var nextAccounts = webAccounts
        nextAccounts.remove(at: index)
        if !preview {
            do {
                let saved = try sessionStore?.read(key)
                try sessionStore?.remove(key)
                do { try persistPreferences(preferences(for: nextAccounts)) } catch {
                    if let saved { try sessionStore?.save(saved) }
                    throw error
                }
            } catch {
                webError = "移除账号失败：\(error.localizedDescription)"
                return
            }
        }
        loginStatus[key] = nil
        history?.remove(key)
        webAccountTasks[key]?.cancel()
        webAccountTasks[key] = nil
        webRequestIDs[key] = nil
        webAccounts = nextAccounts
        webError = nil
        if let notice = loginNotice, notice.contains(key) {
            loginNotice = nil
        }
    }

    func refreshWebAccount(email: String, clearLoginNotice: Bool = true) {
        guard active else { return }
        let key = AntigravityOfficialOrigin.normalizeEmail(email)
        guard let index = webAccounts.firstIndex(where: { $0.id == key }) else { return }

        webError = nil
        if clearLoginNotice { loginNotice = nil }
        let targetAccount = webAccounts[index].account
        webAccountTasks[key]?.cancel()
        let requestID = UUID()
        webRequestIDs[key] = requestID

        if preview {
            var updated = webAccounts[index]
            updated.groups = Self.previewRefreshedGroups
            updated.readAt = .now
            updated.freshness = .live
            updated.error = nil
            updated.refreshing = false
            webAccounts[index] = updated
            return
        }

        webAccounts[index].refreshing = true
        let refreshAction = refreshWebAccountAction
        webAccountTasks[key] = Task { [weak self] in
            defer {
                if let self, self.webRequestIDs[key] == requestID {
                    self.webAccountTasks[key] = nil
                    self.webRequestIDs[key] = nil
                    if let currentIndex = self.webAccounts.firstIndex(where: { $0.id == key }) {
                        self.webAccounts[currentIndex].refreshing = false
                    }
                }
            }
            do {
                let reading = try await refreshAction(targetAccount)
                guard !Task.isCancelled,
                    let self,
                    active,
                    self.webRequestIDs[key] == requestID,
                    let currentIndex = self.webAccounts.firstIndex(where: { $0.id == key }),
                    self.webAccounts[currentIndex].account == targetAccount
                else { return }
                applyWebRefreshResult(reading, expectedAccount: targetAccount, at: currentIndex)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                    let self,
                    active,
                    self.webRequestIDs[key] == requestID,
                    let currentIndex = self.webAccounts.firstIndex(where: { $0.id == key }),
                    self.webAccounts[currentIndex].account == targetAccount
                else { return }
                let message =
                    (error as? AntigravityWebQuotaError)?.errorDescription
                    ?? AntigravityWebQuotaError.unavailable.errorDescription
                    ?? "账号额度刷新失败"
                applyWebRefreshFailure(
                    message, at: currentIndex, quotaUnavailable: (error as? AntigravityWebQuotaError) == .noWebQuota)
            }
        }
    }

    var registration: PanelPluginRegistration {
        PanelPluginRegistration(
            plugin: self, changes: objectWillChange,
            indicator: {
                self.webError == nil && !self.webAccounts.contains { $0.error != nil && !$0.quotaUnavailable }
                    ? .none : .error
            },
            row: { context in
                AntigravitySection(
                    model: self, expanded: context.expanded, panelVisible: context.panelVisible,
                    protectInteraction: context.protectInteraction
                )
                .disabled(!context.configurationAvailable)
            })
    }

    private func applyWebRefreshResult(
        _ reading: AntigravityAccountQuotaReading,
        expectedAccount: AntigravityAccount,
        at index: Int
    ) {
        guard reading.normalizedEmail == expectedAccount.email,
            webAccounts[index].account == expectedAccount
        else {
            applyWebRefreshFailure(
                AntigravityWebQuotaError.accountMismatch.errorDescription ?? "官网当前登录的邮箱与此账号不符",
                at: index)
            return
        }
        let verifiedAccount: AntigravityAccount
        switch reading.source {
        case .cli:
            verifiedAccount = expectedAccount
        case .web(let browser, let route):
            guard
                let binding = AntigravityWebAccountBinding(
                    email: reading.email, browser: browser, routeURLString: route)
            else {
                applyWebRefreshFailure("未能核对官网额度来源", at: index)
                return
            }
            verifiedAccount = AntigravityAccount(source: binding)
        }
        let validGroups = reading.groups.filter { !$0.windows.isEmpty }
        guard reading.freshness == .live, !validGroups.isEmpty else {
            applyWebRefreshFailure(
                AntigravityWebQuotaError.missingQuotaReadings.errorDescription ?? "官网未返回有效额度数字",
                at: index)
            return
        }

        var row = webAccounts[index]
        if let existingReadAt = row.readAt, reading.readAt < existingReadAt {
            applyWebRefreshFailure("已保留较新读数", at: index)
            return
        }

        row.groups = validGroups
        row.readingSource = reading.source == .cli ? .cli : .web
        row.readAt = reading.readAt
        row.freshness = .live
        row.quotaUnavailable = false
        row.error = nil

        if verifiedAccount != expectedAccount {
            var nextAccounts = webAccounts
            row.account = verifiedAccount
            nextAccounts[index] = row
            do {
                try persistPreferences(preferences(for: nextAccounts))
            } catch {
                row.account = expectedAccount
                webError = "额度已刷新，保存官网位置失败：\(error.localizedDescription)"
            }
        }
        history?.save(reading)
        webAccounts[index] = row
    }

    private func applyWebRefreshFailure(_ message: String, at index: Int, quotaUnavailable: Bool = false) {
        var row = webAccounts[index]
        if row.freshness == .live {
            row.freshness = .recorded
        }
        row.quotaUnavailable = quotaUnavailable
        row.error = message
        webAccounts[index] = row
    }

    private func preferences(for rows: [AntigravityWebAccountRowState]) -> AntigravityPreferences {
        AntigravityPreferences(accounts: rows.map(\.account))
    }

    private func cancelWebTasks() {
        for task in webAccountTasks.values {
            task.cancel()
        }
        webAccountTasks.removeAll()
        webRequestIDs.removeAll()
    }

    private func clearTransientWebState() {
        webError = nil
        loginNotice = nil
        webAccounts = webAccounts.map { history?.restore($0.account) ?? .init(account: $0.account) }
    }

    private static let previewRefreshedGroups: [AntigravityQuotaGroupReading] = [
        .init(
            name: "Gemini Models",
            windows: [
                .init(name: "Weekly Limit Remaining", remainingFraction: 0.84, resetHint: "Resets in 4 days"),
                .init(name: "Five Hour Limit Remaining", remainingFraction: 1.0, resetHint: "Resets in 5 hours"),
            ]),
        .init(
            name: "Claude and GPT models",
            windows: [
                .init(name: "Weekly Limit Remaining", remainingFraction: 0.52, resetHint: "Resets in 3 days"),
                .init(name: "Five Hour Limit Remaining", remainingFraction: 0.0, resetHint: "Resets in 1 hour"),
            ]),
    ]

    private static let previewWebAccounts: [AntigravityWebAccountRowState] = {
        var rows: [AntigravityWebAccountRowState] = []
        if let first = AntigravityWebAccountBinding(
            email: "alpha@example.com",
            browser: .chrome,
            routeURLString: "https://antigravity.google.com/u/0/")
        {
            rows.append(
                AntigravityWebAccountRowState(
                    account: AntigravityAccount(source: first),
                    groups: previewRefreshedGroups,
                    readAt: .now.addingTimeInterval(-300),
                    freshness: .recorded))
        }
        if let second = AntigravityWebAccountBinding(
            email: "beta@example.com",
            browser: .egoLite,
            routeURLString: "https://antigravity.google.com/u/1/")
        {
            rows.append(AntigravityWebAccountRowState(account: AntigravityAccount(source: second)))
        }
        return rows
    }()
}

private struct AntigravitySection: View {
    @ObservedObject var model: AntigravityModel
    @Binding var expanded: Bool
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding
    let panelVisible: Bool
    let protectInteraction: (Bool) -> Void
    private var adding: Bool { model.pendingEmail != nil }
    @State private var addError: String?
    @FocusState private var emailFocused: Bool

    private var summary: String {
        if let error = model.webError { return error }
        if model.waitingForLogin { return "等待浏览器登录…" }
        if adding { return "此浏览器需手动填写登录邮箱" }
        if let notice = model.loginNotice { return notice }
        if model.webAccounts.contains(where: { $0.refreshing }) { return "正在刷新额度…" }
        if let failed = model.webAccounts.first(where: { $0.error != nil && !$0.quotaUnavailable }) {
            return "\(failed.email) 额度暂不可用"
        }
        if model.webAccounts.count == 1 { return expanded ? "" : model.webAccounts[0].email }
        return model.webAccounts.isEmpty ? "" : "\(model.webAccounts.count) 个账号"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: model.id.title, symbol: model.id.symbol, status: summary,
                statusColor: model.webError == nil ? .secondary : .red,
                value: nil, summaryIdentifier: "antigravity.summary",
                accessibilityValue: "\(summary) \(expanded ? "已展开" : "已收起")",
                open: { expanded.toggle() }
            ) {
                Button(model.waitingForLogin ? "取消" : "添加账号") {
                    expanded = true
                    addError = nil
                    if model.waitingForLogin { model.cancelLogin() } else { model.beginLogin() }
                }
                .buttonStyle(PanelCommandButtonStyle())
                .accessibilityIdentifier("antigravity.add")
            }
            if expanded {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 10) {
                        if let error = model.webError {
                            Text(error).font(.callout).foregroundStyle(.red)
                        } else if let notice = model.loginNotice {
                            PanelInlineNotice(text: notice, symbol: "checkmark.circle")
                                .accessibilityIdentifier("antigravity.loginNotice")
                        }
                        if adding { editor }
                        if model.webAccounts.isEmpty && !adding && !model.waitingForLogin {
                            Text("还没有账号").font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(model.webAccounts) { account in
                            if account.id != model.webAccounts.first?.id || adding { Divider() }
                            accountRow(account)
                                .onAppear {
                                    if !model.preview, !adding, !model.waitingForLogin,
                                        account.account.quotaSource != nil || account.readAt != nil,
                                        account.freshness == .recorded, account.error == nil, !account.refreshing
                                    {
                                        model.refreshWebAccount(email: account.email, clearLoginNotice: false)
                                    }
                                }
                        }
                    }
                    .panelDisclosureFirstRow(.antigravity)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }
        }
        .onChange(of: panelVisible, initial: true) { _, visible in
            if visible && adding { expanded = true }
        }
        .onChange(of: emailFocused) { _, focused in protectInteraction(focused) }
        .onDisappear {
            if emailFocused { protectInteraction(false) }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField("登录账号的邮箱", text: Binding(get: { model.pendingEmail ?? "" }, set: model.editPendingEmail))
                    .textFieldStyle(.roundedBorder)
                    .focused($emailFocused)
                    .onSubmit(saveAccount)
                    .onExitCommand(perform: closeEditor)
                    .onChange(of: model.pendingEmail) { _, _ in addError = nil }
                    .accessibilityIdentifier("antigravity.email")
                Button("确认", action: saveAccount)
                    .buttonStyle(PanelCommandButtonStyle())
                    .disabled((model.pendingEmail ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("antigravity.save")
                Button(action: closeEditor) { Image(systemName: "xmark") }
                    .buttonStyle(.plain).help("取消").accessibilityLabel("取消")
                    .accessibilityIdentifier("antigravity.cancelLogin")
            }
            if let addError { Text(addError).font(.callout).foregroundStyle(.red) }
        }
    }

    private func saveAccount() {
        guard let email = model.pendingEmail else { return }
        addError = model.addAccount(email: email)
        if addError == nil { emailFocused = false }
    }

    private func closeEditor() {
        emailFocused = false
        model.cancelLogin()
        addError = nil
    }

    private func accountRow(_ account: AntigravityWebAccountRowState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(account.email)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(account.email)
                if let status = model.loginStatus[account.email] {
                    Image(
                        systemName: status == .verified
                            ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.clock"
                    )
                    .foregroundStyle(.secondary)
                    .help(status.rawValue)
                    .accessibilityHidden(false)
                    .accessibilityLabel(account.email + "，" + status.rawValue)
                    .accessibilityIdentifier("antigravity.login." + account.email)
                }
                Spacer(minLength: 0)
                if let stamp = account.readAt {
                    Text(account.freshness == .live ? time(stamp) : "上次 \(time(stamp))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .help(
                            "\(account.readingSource == .cli ? "Antigravity CLI" : "Antigravity 官网") · \(stamp.formatted())"
                        )
                        .accessibilityIdentifier(
                            account.readingSource == .cli ? "antigravity.quota.cli" : "antigravity.quota.web")
                }
                refreshButton(account.refreshing, label: "刷新 \(account.email) 的额度") {
                    model.refreshWebAccount(email: account.email)
                }
                .accessibilityIdentifier("antigravity.web.refresh.\(account.id)")
                Button {
                    model.removeWebAccount(email: account.email)
                } label: {
                    Image(systemName: "minus.circle").frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("从 Volair 移除账号")
                .accessibilityLabel("移除 \(account.email)")
                .accessibilityIdentifier("antigravity.remove.\(account.id)")
            }
            if let error = account.error {
                Text(error).font(.callout).foregroundStyle(account.quotaUnavailable ? Color.secondary : Color.red)
            }
            if !account.groups.isEmpty {
                AntigravityQuotaGrid(groups: account.groups)
            } else if account.error == nil {
                Text(account.refreshing ? "正在刷新…" : "点刷新查看额度")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func time(_ date: Date) -> String {
        date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .numeric, time: .shortened)
    }

    private func refreshButton(_ busy: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .medium))
                }
            }
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .help(busy ? "正在刷新…" : label)
        .accessibilityLabel(busy ? "\(label)，正在刷新" : label)
    }
}
