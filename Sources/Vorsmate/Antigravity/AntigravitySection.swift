// [INPUT]: Antigravity CLI 登录、邮箱清单、各账号已保存的官方登录、逐账号额度与上次成功的读数。
// [OUTPUT]: 主动展开时更新当前 CLI 账号，收起取消本次自动查询。行内显示读数时效，邮箱右键刷新或移除，悬停查看来源。登录或切号时通知信息页撤回旧结果。
// [POS]: Volair 面板模块；完全独立于 Magpie/Switch，只复用各账号已完成的一次官方登录。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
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

    var readout: QuotaReadout {
        QuotaReadout(
            readAt: groups.isEmpty ? nil : readAt, pending: refreshing,
            failed: error != nil || quotaUnavailable, recorded: freshness == .recorded)
    }

    init(
        account: AntigravityAccount,
        groups: [AntigravityQuotaGroupReading] = [],
        readAt: Date? = nil,
        freshness: AntigravityQuotaFreshness = .recorded,
        refreshing: Bool = false,
        readingSource: AntigravityQuotaHistory.Origin? = nil,
        error: String? = nil
    ) {
        self.account = account
        self.groups = groups
        self.readAt = readAt
        self.freshness = freshness
        self.refreshing = refreshing
        self.readingSource = readingSource
        self.error = error
    }
}

@MainActor
final class AntigravityModel: ObservableObject, VorsmatePlugin {
    typealias RefreshWebAccount =
        @Sendable (AntigravityAccount, AntigravityQuotaRefreshMode) async throws -> AntigravityAccountQuotaReading
    typealias PersistPreferences = (AntigravityPreferences) throws -> Void
    typealias SwitchAccount = @Sendable (String) async throws -> AntigravityAccountSwitchOutcome
    typealias CaptureLogin = @Sendable (String) async throws -> Void
    typealias CaptureCurrentLogin = @Sendable (Set<String>) async -> String?
    typealias ForgetLogin = @Sendable (String) async -> Void

    let id = PluginID.antigravity
    let preview: Bool

    @Published private(set) var webAccounts: [AntigravityWebAccountRowState]
    @Published private(set) var webError: String?
    @Published private(set) var loginNotice: String?

    private let loginChanged: (Bool) -> Void
    @Published private(set) var waitingForLogin = false {
        didSet { if oldValue != waitingForLogin { loginChanged(waitingForLogin || switchingEmail != nil) } }
    }
    private var loginTask: Task<Void, Never>?
    private let signIn: @MainActor () async throws -> AntigravityAccount

    private let refreshWebAccountAction: RefreshWebAccount
    private let persistPreferences: PersistPreferences
    private let history: AntigravityQuotaHistory?

    private let sessionStore: VolairGoogleSessionStore?
    private let readCLIAccount: (@Sendable () async throws -> AntigravityAccount)?
    private let readDesktopAccount: (@Sendable () async throws -> String)?
    private let switchAccountAction: SwitchAccount
    private let captureLogin: CaptureLogin
    private let captureCurrentLogin: CaptureCurrentLogin
    private let forgetLogin: ForgetLogin
    @Published private(set) var currentCLIEmail: String? {
        didSet {
            if oldValue != currentCLIEmail && !waitingForLogin && switchingEmail == nil {
                loginChanged(false)
            }
        }
    }
    @Published private(set) var currentDesktopEmail: String?
    var currentAccountEmail: String? {
        currentCLIEmail == currentDesktopEmail ? currentCLIEmail : nil
    }

    @Published private(set) var switchingEmail: String? {
        didSet { if oldValue != switchingEmail { loginChanged(waitingForLogin || switchingEmail != nil) } }
    }
    @Published private(set) var switchWarning: String?
    @Published private(set) var switchCooldownSeconds: Int?
    var canSwitchAccounts: Bool {
        active && switchingEmail == nil && !waitingForLogin && switchCooldownSeconds == nil
    }

    private var identityTask: Task<Void, Never>?
    private var switchTask: Task<Void, Never>?
    private var switchCooldownTask: Task<Void, Never>?
    private let sleepUntilCooldownTick: @Sendable (ContinuousClock.Instant) async throws -> Void
    private var active = false
    private var panelVisible = false
    @Published private(set) var checkingQuotaAccount = false
    private var panelRefreshEmail: String?
    private var webAccountTasks: [String: Task<Void, Never>] = [:]
    private var webRequestIDs: [String: UUID] = [:]
    init(
        preview: Bool,
        previewFailure: Bool = false,
        loginChanged: @escaping (Bool) -> Void = { _ in },
        preferences: AntigravityPreferences = AntigravityPreferences(),
        history: AntigravityQuotaHistory? = nil,
        sessionStore: VolairGoogleSessionStore? = nil,
        readCLIAccount: (@Sendable () async throws -> AntigravityAccount)? = nil,
        readDesktopAccount: (@Sendable () async throws -> String)? = nil,
        persistPreferences: @escaping PersistPreferences = { _ in },
        signIn: @escaping @MainActor () async throws -> AntigravityAccount = {
            try await AntigravityCLILogin().signIn()
        },
        refreshWebAccount: @escaping RefreshWebAccount = AntigravityAccountQuotaClient().refresh(for:mode:),
        switchAccount: @escaping SwitchAccount = { _ in throw AntigravityAccountSwitchError.unavailable },
        captureLogin: @escaping CaptureLogin = { _ in },
        captureCurrentLogin: @escaping CaptureCurrentLogin = { _ in nil },
        forgetLogin: @escaping ForgetLogin = { _ in },
        sleepUntilCooldownTick: @escaping @Sendable (ContinuousClock.Instant) async throws -> Void = {
            try await ContinuousClock().sleep(until: $0)
        }
    ) {
        self.loginChanged = loginChanged
        self.preview = preview
        self.history = preview ? nil : history
        self.sessionStore = preview ? nil : sessionStore
        self.readCLIAccount = preview ? nil : readCLIAccount
        self.readDesktopAccount = preview ? nil : readDesktopAccount
        self.signIn = signIn
        self.persistPreferences = persistPreferences
        self.refreshWebAccountAction = refreshWebAccount
        self.switchAccountAction = switchAccount
        self.captureLogin = captureLogin
        self.captureCurrentLogin = captureCurrentLogin
        self.forgetLogin = forgetLogin
        self.sleepUntilCooldownTick = sleepUntilCooldownTick
        if preview {
            webAccounts = Self.previewWebAccounts(failure: previewFailure)
        } else {
            webAccounts = preferences.accounts.map { history?.restore($0) ?? .init(account: $0) }
        }
    }

    func activate() {
        guard !active else { return }
        active = true
        if preview {
            currentCLIEmail = webAccounts.first?.email
            currentDesktopEmail = currentCLIEmail
        }
        updateIdentity()
    }

    func panelDidChangeVisibility(_ visible: Bool) {
        guard active, panelVisible != visible else { return }
        panelVisible = visible
        if !visible {
            identityTask?.cancel()
            cancelPanelRefresh()
        }
    }

    func accountListOpened() {
        guard active, panelVisible, !waitingForLogin, switchingEmail == nil else { return }
        updateIdentity(refreshOnOpen: true)
    }

    func accountListClosed() {
        identityTask?.cancel()
        cancelPanelRefresh()
    }

    private func cancelPanelRefresh() {
        checkingQuotaAccount = false
        guard let email = panelRefreshEmail else { return }
        panelRefreshEmail = nil
        webAccountTasks.removeValue(forKey: email)?.cancel()
        webRequestIDs[email] = nil
        if let index = webAccounts.firstIndex(where: { $0.id == email }) {
            webAccounts[index].refreshing = false
        }
    }

    private func updateIdentity(refreshOnOpen: Bool = false) {
        identityTask?.cancel()
        guard let readCLIAccount else { return }
        checkingQuotaAccount = refreshOnOpen && !webAccounts.isEmpty
        identityTask = Task {
            let account = try? await readCLIAccount()
            guard !Task.isCancelled else { return }
            checkingQuotaAccount = false
            if refreshOnOpen, panelVisible, let email = account?.email, webAccountTasks[email] == nil {
                refreshWebAccount(email: email, clearLoginNotice: false, mode: .nativeOnly, onOpen: true)
            }
            let desktopEmail: String?
            do {
                desktopEmail = (try await readDesktopAccount?()).map(AntigravityOfficialOrigin.normalizeEmail)
            } catch AntigravityDesktopIdentityError.settingsNotOpen {
                desktopEmail = currentAccountEmail
            } catch {
                desktopEmail = nil
            }
            guard !Task.isCancelled else { return }
            currentCLIEmail = account?.email
            currentDesktopEmail = desktopEmail
            if currentAccountEmail != nil { switchWarning = nil }
            _ = await captureCurrentLogin(Set(webAccounts.map(\.id)))
        }
    }

    func deactivate() {
        active = false
        checkingQuotaAccount = false
        panelVisible = false
        identityTask?.cancel()
        switchTask?.cancel()
        switchCooldownTask?.cancel()
        switchCooldownTask = nil
        switchCooldownSeconds = nil
        currentCLIEmail = nil
        currentDesktopEmail = nil
        switchingEmail = nil
        switchWarning = nil
        cancelLogin()
        cancelWebTasks()
        clearTransientWebState()
        switchTask = nil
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
        webError = nil
        loginNotice = nil
    }

    func beginLogin() {
        guard active, !waitingForLogin, switchingEmail == nil else { return }
        webError = nil
        loginNotice = nil
        guard !preview else {
            loginNotice = "测试模式使用示例账号"
            return
        }
        identityTask?.cancel()
        cancelPanelRefresh()
        waitingForLogin = true
        loginTask = Task { [weak self, signIn] in
            do {
                try Task.checkCancellation()
                let account = try await signIn()
                try Task.checkCancellation()
                guard let self else { return }
                do {
                    currentCLIEmail = account.email
                    try remember(account)
                    do {
                        try await captureLogin(account.email)
                        loginNotice = "已登录 " + account.email
                    } catch {
                        loginNotice = "已登录 \(account.email)，但切换凭据未保存：" + error.localizedDescription
                    }
                    refreshWebAccount(email: account.email, clearLoginNotice: false, mode: .nativeOnly)
                } catch { webError = "保存账号失败：" + error.localizedDescription }
            } catch {
                guard !Task.isCancelled else { return }
                if !(error is CancellationError) {
                    self?.webError =
                        (error as? AntigravityCLILoginError)?.errorDescription ?? "无法完成 Antigravity CLI 登录，请重试"
                }
            }
            self?.waitingForLogin = false
            self?.loginTask = nil
        }
    }

    func cancelLogin() {
        loginTask?.cancel()
        loginTask = nil
        waitingForLogin = false
    }

    private func remember(_ account: AntigravityAccount) throws {
        guard !webAccounts.contains(where: { $0.id == account.id }) else { return }
        let rows = webAccounts + [.init(account: account)]
        try persistPreferences(preferences(for: rows))
        webAccounts = rows
    }

    func removeWebAccount(email: String) {
        guard switchingEmail == nil else { return }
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
            let forget = forgetLogin
            Task { await forget(key) }
        }
        history?.remove(key)
        if panelRefreshEmail == key { panelRefreshEmail = nil }
        webAccountTasks[key]?.cancel()
        webAccountTasks[key] = nil
        webRequestIDs[key] = nil
        webAccounts = nextAccounts
        webError = nil
        if let notice = loginNotice, notice.contains(key) {
            loginNotice = nil
        }
        if currentCLIEmail == key { currentCLIEmail = nil }
        if currentDesktopEmail == key { currentDesktopEmail = nil }
    }

    func switchAccount(email: String) {
        guard canSwitchAccounts else { return }
        let key = AntigravityOfficialOrigin.normalizeEmail(email)
        guard webAccounts.contains(where: { $0.id == key }) else { return }
        loginNotice = nil
        webError = nil
        switchWarning = nil

        if currentAccountEmail == key {
            refreshWebAccount(email: key, clearLoginNotice: false, mode: .nativeOnly)
            return
        }

        identityTask?.cancel()
        cancelPanelRefresh()
        switchingEmail = key
        if preview {
            switchTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled else { return }
                self.currentCLIEmail = key
                self.currentDesktopEmail = key
                self.refreshWebAccount(email: key, clearLoginNotice: false, mode: .nativeOnly)
                self.switchingEmail = nil
                self.switchTask = nil
            }
            return
        }

        let action = switchAccountAction
        switchTask = Task { [weak self] in
            do {
                let outcome = try await action(key)
                guard let self, !Task.isCancelled else { return }
                self.currentCLIEmail = outcome.cliEmail
                switch outcome.desktop {
                case .verified(let email):
                    self.currentDesktopEmail = email
                case .notRunning:
                    self.currentDesktopEmail = nil
                    self.switchWarning = "打开 Antigravity 后可核对当前账号"
                case .unverified(let reason):
                    self.currentDesktopEmail = nil
                    self.switchWarning = reason
                }
                self.refreshWebAccount(email: key, clearLoginNotice: false, mode: .nativeOnly)
            } catch AntigravityAccountSwitchError.desktopReloadCoolingDown(let seconds) {
                guard let self, !Task.isCancelled else { return }
                self.startSwitchCooldown(seconds: seconds)
                self.updateIdentity()
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.webError =
                    (error as? LocalizedError)?.errorDescription ?? "切换 Antigravity 账号失败，请重试"
                self.updateIdentity()
            }
            self?.switchingEmail = nil
            self?.switchTask = nil
        }
    }

    private func startSwitchCooldown(seconds: Int) {
        guard seconds > 0 else { return }
        switchCooldownTask?.cancel()
        switchCooldownSeconds = seconds
        let start = ContinuousClock.now
        switchCooldownTask = Task { [weak self, sleepUntilCooldownTick] in
            for elapsed in 1...seconds {
                do { try await sleepUntilCooldownTick(start.advanced(by: .seconds(elapsed))) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.switchCooldownSeconds = elapsed == seconds ? nil : seconds - elapsed
            }
            self?.switchCooldownTask = nil
        }
    }

    func refreshWebAccount(
        email: String, clearLoginNotice: Bool = true, mode: AntigravityQuotaRefreshMode = .nativeOrWeb,
        onOpen: Bool = false
    ) {
        guard active else { return }
        let key = AntigravityOfficialOrigin.normalizeEmail(email)
        guard let index = webAccounts.firstIndex(where: { $0.id == key }) else { return }

        if onOpen {
            panelRefreshEmail = key
        } else {
            if panelRefreshEmail == key { panelRefreshEmail = nil }
            webError = nil
        }
        if clearLoginNotice { loginNotice = nil }
        let targetAccount = webAccounts[index].account
        webAccountTasks[key]?.cancel()
        let requestID = UUID()
        webRequestIDs[key] = requestID

        if preview {
            var updated = webAccounts[index]
            updated.groups = Self.previewRefreshedGroups
            updated.readAt = .now
            updated.readingSource = currentCLIEmail == key ? .cli : .web
            updated.freshness = .live
            updated.quotaUnavailable = false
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
                    if onOpen { self.panelRefreshEmail = nil }
                    self.webAccountTasks[key] = nil
                    self.webRequestIDs[key] = nil
                    if let currentIndex = self.webAccounts.firstIndex(where: { $0.id == key }) {
                        self.webAccounts[currentIndex].refreshing = false
                    }
                }
            }
            do {
                let reading = try await refreshAction(targetAccount, mode)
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
                    (error as? AntigravityQuotaError)?.errorDescription ?? (error as? AntigravityWebQuotaError)?
                    .errorDescription
                    ?? AntigravityWebQuotaError.unavailable.errorDescription
                    ?? "账号额度刷新失败"
                applyWebRefreshFailure(
                    message, at: currentIndex,
                    quotaUnavailable: mode == .nativeOnly || (error as? AntigravityWebQuotaError) == .noWebQuota)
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
                AntigravitySection(model: self, expanded: context.expanded)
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
        panelRefreshEmail = nil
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

    private static func previewWebAccounts(failure: Bool) -> [AntigravityWebAccountRowState] {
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
                    readAt: .now,
                    freshness: .live,
                    readingSource: .web))
        }
        if let second = AntigravityWebAccountBinding(
            email: "beta@example.com",
            browser: .egoLite,
            routeURLString: "https://antigravity.google.com/u/1/")
        {
            var row = AntigravityWebAccountRowState(
                account: AntigravityAccount(source: second),
                groups: [
                    .init(
                        name: "Gemini Models",
                        windows: [.init(name: "Weekly Limit Remaining", remainingFraction: failure ? 0.84 : 0)])
                ],
                readAt: .now.addingTimeInterval(failure ? -10800 : -300),
                readingSource: .cli)
            if failure {
                row.error = "未能读取额度"
                row.quotaUnavailable = true
            }
            rows.append(row)
        }
        return rows
    }
}

private struct AntigravitySection: View {
    @ObservedObject var model: AntigravityModel
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding
    private var switchCooldownMessage: String? {
        model.switchCooldownSeconds.map { "\($0) 秒后可切换" }
    }

    private var summary: String {
        if let error = model.webError { return error }
        if model.waitingForLogin { return "等待 Antigravity 登录…" }
        if model.switchingEmail != nil { return "正在切换…" }
        if let switchCooldownMessage { return switchCooldownMessage }
        if let notice = model.loginNotice { return notice }
        if model.switchWarning != nil { return "切换待确认" }
        if model.checkingQuotaAccount { return "正在核对当前账号…" }
        if model.webAccounts.contains(where: { $0.refreshing }) { return "正在刷新额度…" }
        let failed = model.webAccounts.filter { $0.readout.isFailure }.count
        if failed > 0 { return "\(failed) 个账号额度更新失败" }
        if model.webAccounts.count == 1 { return expanded ? "" : model.webAccounts[0].email }
        return model.webAccounts.isEmpty ? "" : "\(model.webAccounts.count) 个账号"
    }

    var body: some View {
        let accountActionTitle = model.waitingForLogin ? "取消登录" : "添加账号"
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: model.id.title, symbol: model.id.symbol, status: summary,
                statusColor: model.webError == nil ? .secondary : .red,
                value: nil, pending: model.checkingQuotaAccount, summaryIdentifier: "antigravity.summary",
                accessibilityValue: "\(summary) \(expanded ? "已展开" : "已收起")",
                open: {
                    expanded.toggle()
                    if expanded { model.accountListOpened() }
                }
            ) {
                Button(model.waitingForLogin ? "取消" : "添加") {
                    expanded = true
                    if model.waitingForLogin { model.cancelLogin() } else { model.beginLogin() }
                }
                .buttonStyle(PanelCommandButtonStyle())
                .disabled(model.switchingEmail != nil)
                .help(accountActionTitle)
                .accessibilityLabel(accountActionTitle)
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
                        } else if let warning = model.switchWarning {
                            PanelInlineNotice(text: "切换待确认", symbol: "exclamationmark.triangle")
                                .help(warning)
                                .accessibilityHint(warning)
                                .accessibilityIdentifier("antigravity.switchWarning")
                        }
                        if let switchCooldownMessage {
                            Text(switchCooldownMessage)
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .help("Antigravity 桌面端的连续重启保护")
                                .accessibilityIdentifier("antigravity.switchCooldown")
                        }
                        if model.webAccounts.isEmpty {
                            if !model.waitingForLogin {
                                Text("还没有账号").font(.callout).foregroundStyle(.secondary)
                            }
                        } else {
                            AntigravityQuotaGrid(accounts: model.webAccounts) { account in
                                accountControls(account)
                            }
                        }
                    }
                    .panelDisclosureFirstRow(.antigravity)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }
        }
        .onChange(of: expanded) { _, open in
            if !open { model.accountListClosed() }
        }
        .onDisappear { model.accountListClosed() }
    }

    private func accountControls(_ account: AntigravityWebAccountRowState) -> some View {
        let isCurrent = model.currentAccountEmail == account.email
        let email = Text(account.email)
            .font(.callout.weight(.semibold))
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(minHeight: PanelControlMetrics.height)
            .contentShape(Rectangle())
        let help = [quotaDetails(for: account), "右键可刷新额度或移除账号"]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        return HStack(spacing: 5) {
            Group {
                if isCurrent {
                    email
                } else {
                    Button {
                        model.switchAccount(email: account.email)
                    } label: {
                        email
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.canSwitchAccounts)
                }
            }
            .contextMenu {
                Button("刷新额度") {
                    model.refreshWebAccount(email: account.email)
                }
                .disabled(account.refreshing)
                .accessibilityIdentifier("antigravity.web.refresh.\(account.id)")

                Divider()

                Button("从 Volair 移除账号", role: .destructive) {
                    model.removeWebAccount(email: account.email)
                }
                .disabled(model.switchingEmail != nil)
                .accessibilityIdentifier("antigravity.remove.\(account.id)")
            }
            .help("\(account.email)\n\(help)")
            .accessibilityLabel(isCurrent ? account.email : "切换到 \(account.email)")
            .accessibilityHint(help)
            .accessibilityIdentifier("antigravity.switch.\(account.id)")

            Spacer(minLength: 4)
            QuotaReadoutLabel(state: account.readout, reduceMotion: reduceMotion)
                .accessibilityIdentifier("antigravity.quotaStatus.\(account.id)")
            switchControl(account, isCurrent: isCurrent)
        }
    }

    private func switchControl(_ account: AntigravityWebAccountRowState, isCurrent: Bool) -> some View {
        Group {
            if isCurrent {
                Image(systemName: "checkmark")
                    .font(PanelControlMetrics.font.weight(.semibold))
                    .foregroundStyle(.tint)
                    .help("当前账号")
                    .accessibilityLabel("\(account.email)，当前账号")
                    .accessibilityIdentifier("antigravity.current.\(account.id)")
            } else if model.switchingEmail == account.email {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("正在切换到 \(account.email)")
            } else {
                Button {
                    model.switchAccount(email: account.email)
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                }
                .buttonStyle(PanelBorderlessButtonStyle(iconOnly: true))
                .disabled(!model.canSwitchAccounts)
                .help("切换到 \(account.email)")
                .accessibilityLabel("切换到 \(account.email)")
                .accessibilityIdentifier("antigravity.switchButton.\(account.id)")
            }
        }
        .frame(width: PanelControlMetrics.height, height: PanelControlMetrics.height)
    }

    private func quotaDetails(for account: AntigravityWebAccountRowState) -> String {
        let source: String? =
            switch account.readingSource {
            case .cli: "来源 Antigravity CLI"
            case .web: "来源 Antigravity 官网"
            case nil: nil
            }
        let readAt = account.readAt.map { "上次读取 \($0.formatted())" }
        return [readAt, source, account.quotaUnavailable ? account.error : nil]
            .compactMap { $0 }
            .joined(separator: "\n")
    }
}
