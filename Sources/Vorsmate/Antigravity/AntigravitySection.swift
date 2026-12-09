// [INPUT]: 本机 Antigravity CLI 当前登录额度、原生浏览器官方网页逐账号额度适配器、持久化绑定配置与内存预览。
// [OUTPUT]: 工具页按账号展示剩余额度，提供逐行刷新、本机读数与绑定管理。
// [POS]: Volair 面板模块；完全独立于 Magpie/Switch，账号与登录由官方客户端及系统浏览器管理，不改写第三方私有认证。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct AntigravityWebAccountRowState: Identifiable, Equatable {
    var id: String { binding.normalizedEmail }
    var binding: AntigravityWebAccountBinding
    var groups: [AntigravityWebQuotaGroup]
    var readAt: Date?
    var freshness: AntigravityWebQuotaFreshness
    var refreshing: Bool
    var error: String?

    var email: String { binding.email }
    var normalizedEmail: String { binding.normalizedEmail }
    var browser: AntigravityBrowser { binding.browser }
    var slotIndex: Int? { binding.slotIndex }

    var hasUsableReading: Bool {
        groups.contains { !$0.windows.isEmpty }
    }

    init(
        binding: AntigravityWebAccountBinding,
        groups: [AntigravityWebQuotaGroup] = [],
        readAt: Date? = nil,
        freshness: AntigravityWebQuotaFreshness = .recorded,
        refreshing: Bool = false,
        error: String? = nil
    ) {
        self.binding = binding
        self.groups = groups
        self.readAt = readAt
        self.freshness = freshness
        self.refreshing = refreshing
        self.error = error
    }
}

@MainActor
final class AntigravityModel: ObservableObject, VorsmatePlugin {
    typealias ReadCurrentQuota = @Sendable () async throws -> AntigravityQuotaSnapshot
    typealias DetectInstalledBrowsers = @Sendable () -> [AntigravityBrowser]
    typealias OpenOfficialPortal = @Sendable (AntigravityBrowser) async throws -> Void
    typealias BindCurrentWebPage = @Sendable (AntigravityBrowser) async throws -> AntigravityWebAccountBinding
    typealias RefreshWebAccount =
        @Sendable (AntigravityWebAccountBinding) async throws -> AntigravityWebAccountReading
    typealias PersistPreferences = (AntigravityPreferences) throws -> Void

    let id = PluginID.antigravity
    let preview: Bool

    @Published private(set) var snapshot: AntigravityQuotaSnapshot?
    @Published private(set) var readAt: Date?
    @Published private(set) var error: String?
    @Published private(set) var refreshing = false

    @Published private(set) var availableBrowsers: [AntigravityBrowser]
    @Published private(set) var selectedBrowser: AntigravityBrowser
    @Published private(set) var webAccounts: [AntigravityWebAccountRowState]
    @Published private(set) var bindingWebAccount = false
    @Published private(set) var openingPortal = false
    @Published private(set) var webError: String?

    private let read: ReadCurrentQuota
    private let detectInstalledBrowsers: DetectInstalledBrowsers
    private let openOfficialPortalAction: OpenOfficialPortal
    private let bindCurrentWebPageAction: BindCurrentWebPage
    private let refreshWebAccountAction: RefreshWebAccount
    private let persistPreferences: PersistPreferences

    private var active = false
    private var task: Task<Void, Never>?
    private var bindTask: Task<Void, Never>?
    private var portalTask: Task<Void, Never>?
    private var webAccountTasks: [String: Task<Void, Never>] = [:]
    private var webAccountGenerations: [String: UInt64] = [:]
    private var bindGeneration: UInt64 = 0

    init(
        preview: Bool,
        preloadPreviewSnapshot: Bool,
        preferences: AntigravityPreferences = AntigravityPreferences(),
        persistPreferences: @escaping PersistPreferences = { _ in },
        read: @escaping ReadCurrentQuota = {
            try await AntigravityQuotaClient().read()
        },
        detectInstalledBrowsers: @escaping DetectInstalledBrowsers = {
            AntigravityWebQuotaClient().installedBrowsers()
        },
        openOfficialPortal: @escaping OpenOfficialPortal = { browser in
            try await AntigravityWebQuotaClient().openOfficialPortal(in: browser)
        },
        bindCurrentWebPage: @escaping BindCurrentWebPage = { browser in
            try await AntigravityWebQuotaClient().bindCurrentPage(in: browser)
        },
        refreshWebAccount: @escaping RefreshWebAccount = { binding in
            try await AntigravityWebQuotaClient().refreshAccount(binding)
        }
    ) {
        self.preview = preview
        self.persistPreferences = persistPreferences
        self.read = read
        self.detectInstalledBrowsers = detectInstalledBrowsers
        self.openOfficialPortalAction = openOfficialPortal
        self.bindCurrentWebPageAction = bindCurrentWebPage
        self.refreshWebAccountAction = refreshWebAccount

        let browsers: [AntigravityBrowser] = preview ? [.chrome, .egoLite] : detectInstalledBrowsers()
        self.availableBrowsers = browsers
        if browsers.contains(preferences.preferredBrowser) {
            self.selectedBrowser = preferences.preferredBrowser
        } else {
            self.selectedBrowser = browsers.first ?? preferences.preferredBrowser
        }

        if preview {
            self.webAccounts = Self.previewWebAccounts
            if preloadPreviewSnapshot {
                self.snapshot = Self.sample
            }
        } else {
            self.webAccounts = preferences.accounts.map { AntigravityWebAccountRowState(binding: $0) }
        }
    }

    func activate() {
        active = true
        if !preview {
            refreshAvailableBrowsers()
        }
    }

    func deactivate() {
        active = false
        task?.cancel()
        task = nil
        cancelWebTasks()
        clearReadout()
        clearTransientWebState()
    }

    func panelDidChangeVisibility(_ visible: Bool) {
        guard active, visible, !preview else { return }
        refreshAvailableBrowsers()
    }

    func reloadPreferences(_ preferences: AntigravityPreferences) {
        guard !preview else { return }
        cancelWebTasks()
        refreshAvailableBrowsers()
        if availableBrowsers.isEmpty || availableBrowsers.contains(preferences.preferredBrowser) {
            selectedBrowser = preferences.preferredBrowser
        } else if let first = availableBrowsers.first {
            selectedBrowser = first
        }
        let existingByEmail = Dictionary(
            uniqueKeysWithValues: webAccounts.map { ($0.normalizedEmail, $0) })
        webAccounts = preferences.accounts.map { binding in
            if var existing = existingByEmail[binding.normalizedEmail] {
                existing.binding = binding
                existing.refreshing = false
                return existing
            }
            return AntigravityWebAccountRowState(binding: binding)
        }
        webError = nil
    }

    func selectBrowser(_ browser: AntigravityBrowser) {
        guard selectedBrowser != browser else { return }
        let previous = selectedBrowser
        selectedBrowser = browser
        webError = nil
        if !preview {
            do {
                try persistPreferences(currentPreferences())
            } catch {
                selectedBrowser = previous
                webError = "保存浏览器选择失败：\(error.localizedDescription)"
            }
        }
    }

    func refresh() {
        guard active, task == nil else { return }
        clearReadout()
        if preview {
            snapshot = Self.sample
            return
        }

        refreshing = true
        task = Task { [weak self, read] in
            defer { self?.finishRefresh() }
            do {
                let result = try await read()
                guard !Task.isCancelled, let self, active else { return }
                snapshot = result
                readAt = .now
            } catch {
                guard !Task.isCancelled, let self, active else { return }
                self.error =
                    (error as? AntigravityQuotaError)?.errorDescription
                    ?? AntigravityQuotaError.unavailable.errorDescription
            }
        }
    }

    func openOfficialWebPortal() {
        guard active, !openingPortal else { return }
        webError = nil
        if preview { return }
        let browser = selectedBrowser
        openingPortal = true
        portalTask?.cancel()
        portalTask = Task { [weak self, openOfficialPortalAction] in
            defer {
                if let self {
                    self.portalTask = nil
                    self.openingPortal = false
                }
            }
            do {
                try await openOfficialPortalAction(browser)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self, active else { return }
                self.webError =
                    (error as? AntigravityWebQuotaError)?.errorDescription
                    ?? AntigravityWebQuotaError.unavailable.errorDescription
            }
        }
    }

    func bindCurrentWebAccount() {
        guard active, !bindingWebAccount else { return }
        webError = nil
        if preview {
            let nextSlot = webAccounts.count
            if let sample = AntigravityWebAccountBinding(
                email: "gamma\(nextSlot)@example.com",
                browser: selectedBrowser,
                routeURLString: "https://antigravity.google.com/u/\(nextSlot)/")
            {
                webAccounts.append(AntigravityWebAccountRowState(binding: sample))
            }
            return
        }

        let browser = selectedBrowser
        bindGeneration &+= 1
        let generation = bindGeneration
        bindingWebAccount = true
        bindTask?.cancel()
        bindTask = Task { [weak self, bindCurrentWebPageAction] in
            defer {
                if let self, self.bindGeneration == generation {
                    self.bindTask = nil
                    self.bindingWebAccount = false
                }
            }
            do {
                let binding = try await bindCurrentWebPageAction(browser)
                guard !Task.isCancelled, let self, active, self.bindGeneration == generation else { return }
                upsertBinding(binding)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self, active, self.bindGeneration == generation else { return }
                self.webError =
                    (error as? AntigravityWebQuotaError)?.errorDescription
                    ?? AntigravityWebQuotaError.unavailable.errorDescription
            }
        }
    }

    func removeWebAccount(email: String) {
        let key = AntigravityOfficialOrigin.normalizeEmail(email)
        guard let index = webAccounts.firstIndex(where: { $0.normalizedEmail == key }) else { return }
        var nextAccounts = webAccounts
        nextAccounts.remove(at: index)
        if !preview {
            do {
                try persistPreferences(preferences(for: nextAccounts))
            } catch {
                webError = "移除账号失败：\(error.localizedDescription)"
                return
            }
        }
        webAccountTasks[key]?.cancel()
        webAccountTasks[key] = nil
        webAccountGenerations[key, default: 0] &+= 1
        webAccounts = nextAccounts
        webError = nil
    }

    func refreshWebAccount(email: String) {
        guard active else { return }
        let key = AntigravityOfficialOrigin.normalizeEmail(email)
        guard let index = webAccounts.firstIndex(where: { $0.normalizedEmail == key }) else { return }

        webError = nil
        let targetBinding = webAccounts[index].binding
        webAccountTasks[key]?.cancel()
        webAccountGenerations[key, default: 0] &+= 1
        let requestID = webAccountGenerations[key, default: 0]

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
                if let self, self.webAccountGenerations[key] == requestID {
                    self.webAccountTasks[key] = nil
                    if let currentIndex = self.webAccounts.firstIndex(where: { $0.normalizedEmail == key }) {
                        self.webAccounts[currentIndex].refreshing = false
                    }
                }
            }
            do {
                let reading = try await refreshAction(targetBinding)
                guard !Task.isCancelled,
                    let self,
                    active,
                    self.webAccountGenerations[key] == requestID,
                    let currentIndex = self.webAccounts.firstIndex(where: { $0.normalizedEmail == key }),
                    self.webAccounts[currentIndex].binding == targetBinding
                else { return }
                applyWebRefreshResult(reading, expectedBinding: targetBinding, at: currentIndex)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                    let self,
                    active,
                    self.webAccountGenerations[key] == requestID,
                    let currentIndex = self.webAccounts.firstIndex(where: { $0.normalizedEmail == key }),
                    self.webAccounts[currentIndex].binding == targetBinding
                else { return }
                let message =
                    (error as? AntigravityWebQuotaError)?.errorDescription
                    ?? AntigravityWebQuotaError.unavailable.errorDescription
                    ?? "账号额度刷新失败"
                applyWebRefreshFailure(message, at: currentIndex)
            }
        }
    }

    func openAntigravity() {
        guard active, !preview else { return }
        let workspace = NSWorkspace.shared
        guard let appURL = workspace.urlForApplication(withBundleIdentifier: "com.google.antigravity") else {
            webError = "未安装 Antigravity 桌面版"
            return
        }
        if workspace.open(appURL) {
            webError = nil
            task?.cancel()
            clearReadout()
        } else {
            webError = "无法打开 Antigravity"
        }
    }

    var registration: PanelPluginRegistration {
        PanelPluginRegistration(
            plugin: self, changes: objectWillChange, indicator: { self.error == nil ? .none : .error },
            row: { context in
                AntigravitySection(model: self, expanded: context.expanded)
                    .disabled(!context.configurationAvailable)
            })
    }

    private func upsertBinding(_ binding: AntigravityWebAccountBinding) {
        let key = binding.normalizedEmail
        var nextAccounts = webAccounts
        var bindingChanged = false
        if let index = nextAccounts.firstIndex(where: { $0.normalizedEmail == key }) {
            bindingChanged = nextAccounts[index].binding != binding
            nextAccounts[index].binding = binding
            nextAccounts[index].error = nil
            if bindingChanged {
                nextAccounts[index].refreshing = false
            }
        } else {
            nextAccounts.append(AntigravityWebAccountRowState(binding: binding))
        }
        do {
            try persistPreferences(preferences(for: nextAccounts))
        } catch {
            webError = "保存账号绑定失败：\(error.localizedDescription)"
            return
        }
        if bindingChanged {
            webAccountTasks[key]?.cancel()
            webAccountTasks[key] = nil
            webAccountGenerations[key, default: 0] &+= 1
        }
        webAccounts = nextAccounts
        webError = nil
    }

    private func applyWebRefreshResult(
        _ reading: AntigravityWebAccountReading,
        expectedBinding: AntigravityWebAccountBinding,
        at index: Int
    ) {
        guard reading.normalizedEmail == expectedBinding.normalizedEmail,
            reading.browser == expectedBinding.browser,
            webAccounts[index].binding == expectedBinding
        else {
            applyWebRefreshFailure(
                AntigravityWebQuotaError.accountMismatch.errorDescription ?? "页面实际登录账号与已绑定邮箱不符",
                at: index)
            return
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
        row.readAt = reading.readAt
        row.freshness = .live
        row.error = nil

        if let updatedBinding = AntigravityWebAccountBinding(
            email: row.email,
            browser: reading.browser,
            routeURLString: reading.routeURLString),
            updatedBinding != row.binding
        {
            var nextAccounts = webAccounts
            row.binding = updatedBinding
            nextAccounts[index] = row
            if (try? persistPreferences(preferences(for: nextAccounts))) != nil {
                webAccounts = nextAccounts
                return
            }
            // 路由更新持久化失败时仍保留本次有效读数与原绑定。
            row.binding = expectedBinding
        }
        webAccounts[index] = row
    }

    private func applyWebRefreshFailure(_ message: String, at index: Int) {
        var row = webAccounts[index]
        if row.freshness == .live {
            row.freshness = .recorded
        }
        row.error = message
        webAccounts[index] = row
    }

    private func currentPreferences() -> AntigravityPreferences {
        preferences(for: webAccounts)
    }

    private func preferences(for rows: [AntigravityWebAccountRowState]) -> AntigravityPreferences {
        AntigravityPreferences(preferredBrowser: selectedBrowser, accounts: rows.map(\.binding))
    }

    private func refreshAvailableBrowsers() {
        let installed = detectInstalledBrowsers()
        availableBrowsers = installed
        if !installed.isEmpty, !installed.contains(selectedBrowser) {
            selectedBrowser = installed[0]
        }
    }

    private func clearReadout() {
        snapshot = nil
        readAt = nil
        error = nil
    }

    private func cancelWebTasks() {
        bindGeneration &+= 1
        bindTask?.cancel()
        bindTask = nil
        bindingWebAccount = false
        portalTask?.cancel()
        portalTask = nil
        openingPortal = false
        for task in webAccountTasks.values {
            task.cancel()
        }
        webAccountTasks.removeAll()
        webAccountGenerations.removeAll()
    }

    private func clearTransientWebState() {
        webError = nil
        for index in webAccounts.indices {
            webAccounts[index].groups = []
            webAccounts[index].readAt = nil
            webAccounts[index].freshness = .recorded
            webAccounts[index].refreshing = false
            webAccounts[index].error = nil
        }
    }

    private func finishRefresh() {
        task = nil
        refreshing = false
    }

    private static let sample = AntigravityQuotaSnapshot(groups: [
        .init(
            name: "Gemini",
            buckets: [
                .init(name: "5 小时", remainingFraction: 0.64, resetTime: .now.addingTimeInterval(2 * 3_600)),
                .init(name: "每周", remainingFraction: 0.82, resetTime: .now.addingTimeInterval(4 * 86_400)),
            ]),
        .init(
            name: "Claude 和 GPT",
            buckets: [
                .init(name: "5 小时", remainingFraction: 0, resetTime: .now.addingTimeInterval(3 * 3_600)),
                .init(name: "每周", remainingFraction: nil, remainingCount: 18, resetTime: nil),
            ]),
    ])

    private static let previewRefreshedGroups: [AntigravityWebQuotaGroup] = [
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
                    binding: first,
                    groups: previewRefreshedGroups,
                    readAt: .now.addingTimeInterval(-300),
                    freshness: .recorded))
        }
        if let second = AntigravityWebAccountBinding(
            email: "beta@example.com",
            browser: .egoLite,
            routeURLString: "https://antigravity.google.com/u/1/")
        {
            rows.append(AntigravityWebAccountRowState(binding: second))
        }
        return rows
    }()
}

private struct AntigravitySection: View {
    @ObservedObject var model: AntigravityModel
    @Binding var expanded: Bool
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding
    @State private var showingLocalQuota = false

    private var showingAccounts: Bool { !showingLocalQuota && !model.webAccounts.isEmpty }

    private var visibleError: String? {
        if let error = model.webError { return error }
        if !showingAccounts { return model.error }
        return model.webAccounts.first(where: { $0.error != nil }).map { "\($0.email) 刷新失败" }
    }

    private var summary: String {
        if let visibleError { return visibleError }
        if model.bindingWebAccount { return "正在绑定账号…" }
        if model.openingPortal { return "正在打开官网…" }
        if showingAccounts {
            if model.webAccounts.contains(where: \.refreshing) { return "正在刷新账号额度…" }
            return model.webAccounts.count == 1 ? model.webAccounts[0].email : "\(model.webAccounts.count) 个账号"
        }
        if model.refreshing { return "正在读取本机额度…" }
        if let readAt = model.readAt { return "本机额度 · \(time(readAt))" }
        return model.snapshot == nil ? "" : "本机额度"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: model.id.title, symbol: model.id.symbol, status: summary,
                statusColor: visibleError == nil ? .secondary : .red,
                value: nil, summaryIdentifier: "antigravity.summary",
                accessibilityValue: "\(summary) \(expanded ? "已展开" : "已收起")",
                open: { expanded.toggle() }
            ) {
                managementMenu
            }
            if expanded {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 10) {
                        if let error = model.webError {
                            Text(error).font(.callout).foregroundStyle(.red)
                        }
                        if showingAccounts {
                            ForEach(model.webAccounts) { account in
                                if account.id != model.webAccounts.first?.id { Divider() }
                                accountRow(account)
                            }
                        } else {
                            localQuota
                        }
                    }
                    .panelDisclosureFirstRow(.antigravity)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }
        }
    }

    private var managementMenu: some View {
        PanelChoiceMenu(title: "账号管理", current: "管理") {
            if !showingAccounts && !model.webAccounts.isEmpty {
                Button("查看绑定账号") {
                    showingLocalQuota = false
                    expanded = true
                }
            }
            Button("查看本机额度") {
                showingLocalQuota = true
                expanded = true
                model.refresh()
            }
            .disabled(model.refreshing)
            Divider()
            Menu("绑定浏览器") {
                Picker("绑定浏览器", selection: Binding(get: { model.selectedBrowser }, set: model.selectBrowser)) {
                    ForEach(model.availableBrowsers, id: \.self) { browser in
                        Text(browser.displayName).tag(browser)
                    }
                }
                .pickerStyle(.inline)
            }
            .disabled(model.availableBrowsers.isEmpty)
            Button("打开官网", action: model.openOfficialWebPortal)
                .disabled(model.openingPortal || model.availableBrowsers.isEmpty)
                .accessibilityIdentifier("antigravity.web.openPortal")
            Button("绑定当前页") {
                showingLocalQuota = false
                expanded = true
                model.bindCurrentWebAccount()
            }
            .disabled(model.bindingWebAccount || model.availableBrowsers.isEmpty)
            .accessibilityIdentifier("antigravity.web.bindCurrent")
            if !model.webAccounts.isEmpty {
                Menu("移除绑定") {
                    ForEach(model.webAccounts) { account in
                        Button(account.email, role: .destructive) { model.removeWebAccount(email: account.email) }
                            .disabled(account.refreshing)
                            .accessibilityIdentifier("antigravity.web.remove.\(account.id)")
                    }
                }
            }
            Divider()
            Button("打开 Antigravity", action: model.openAntigravity)
                .disabled(model.preview)
        }
        .accessibilityIdentifier("antigravity.manage")
    }

    private func accountRow(_ account: AntigravityWebAccountRowState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(account.email)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(account.email)
                Spacer(minLength: 0)
                if let stamp = account.readAt {
                    Text(account.freshness == .live ? time(stamp) : "上次 \(time(stamp))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .help("上次读取 \(stamp.formatted())")
                }
                refreshButton(account.refreshing, label: "刷新 \(account.email) 的额度") {
                    model.refreshWebAccount(email: account.email)
                }
                .disabled(model.bindingWebAccount)
                .accessibilityIdentifier("antigravity.web.refresh.\(account.id)")
            }
            if let error = account.error {
                Text(error).font(.callout).foregroundStyle(.red)
            }
            if !account.groups.isEmpty {
                AntigravityQuotaGrid(webGroups: account.groups)
            } else if account.error == nil {
                Text(account.refreshing ? "正在刷新…" : "尚未刷新")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var localQuota: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("本机当前登录").font(.callout.weight(.semibold))
                Spacer(minLength: 0)
                if let readAt = model.readAt {
                    Text(time(readAt)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                refreshButton(model.refreshing, label: "刷新本机额度", action: model.refresh)
                    .accessibilityIdentifier("antigravity.refresh")
            }
            if let error = model.error {
                Text(error).font(.callout).foregroundStyle(.red)
            } else if let snapshot = model.snapshot,
                snapshot.groups.contains(where: { $0.buckets.contains { !$0.isDisabled } })
            {
                AntigravityQuotaGrid(localGroups: snapshot.groups)
            } else {
                Text(model.refreshing ? "正在刷新…" : (model.snapshot == nil ? "尚未刷新" : "暂无额度读数"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            if model.webAccounts.isEmpty {
                Divider()
                Button("绑定当前页") {
                    showingLocalQuota = false
                    model.bindCurrentWebAccount()
                }
                .buttonStyle(PanelCommandButtonStyle())
                .disabled(model.bindingWebAccount || model.availableBrowsers.isEmpty)
                .help("绑定 \(model.selectedBrowser.displayName) 当前打开的 Antigravity 官网账号")
            }
        }
    }

    private func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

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
