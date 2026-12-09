// [INPUT]: 本机 Antigravity CLI 当前登录额度、Magpie 只读 agy-cli 逐账号额度、模块生命周期及内存预览。
// [OUTPUT]: 工具页的当前额度刷新、按账号只读额度列表与单行刷新、以及官方应用入口。
// [POS]: Volair 面板模块，账号与登录由 Antigravity 与 Magpie 各自管理，不执行切号。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct MagpieAccountRowState: Identifiable, Equatable {
    var id: String { normalizedUser }
    let user: String
    let normalizedUser: String
    let alias: String?
    let name: String?
    let plan: String?
    var windows: [MagpieAntigravityQuotaWindow]
    var readAt: Date?
    var asOf: Date?
    var freshness: MagpieQuotaFreshness
    var cachedReason: String?
    var refreshing: Bool
    var error: String?

    var effectiveTimestamp: Date? {
        readAt ?? asOf
    }

    var hasUsableReading: Bool {
        windows.contains { !$0.isPlaceholder }
    }

    init(from account: MagpieAntigravityAccountQuota, refreshing: Bool = false) {
        self.user = account.user
        self.normalizedUser = account.normalizedUser
        self.alias = account.alias
        self.name = account.name
        self.plan = account.plan
        self.windows = account.windows
        self.readAt = account.readAt
        self.asOf = account.asOf
        self.freshness = account.freshness == .live ? .recorded : account.freshness
        self.cachedReason = account.cachedReason
        self.refreshing = refreshing
        self.error = account.error
    }
}

@MainActor
final class AntigravityModel: ObservableObject, VorsmatePlugin {
    typealias ReadCurrentQuota = @Sendable () async throws -> AntigravityQuotaSnapshot
    typealias ListMagpieAccounts = @Sendable () async throws -> [MagpieAntigravityAccountQuota]
    typealias RefreshMagpieAccount =
        @Sendable (String, Set<String>, Date?) async throws ->
        MagpieAntigravityAccountQuota

    let id = PluginID.antigravity
    let preview: Bool
    @Published private(set) var snapshot: AntigravityQuotaSnapshot?
    @Published private(set) var readAt: Date?
    @Published private(set) var error: String?
    @Published private(set) var refreshing = false

    @Published private(set) var magpieAccounts: [MagpieAccountRowState] = []
    @Published private(set) var magpieAccountsLoaded = false
    @Published private(set) var loadingMagpieAccounts = false
    @Published private(set) var magpieError: String?

    private let read: ReadCurrentQuota
    private let listMagpieAccountsAction: ListMagpieAccounts
    private let refreshMagpieAccountAction: RefreshMagpieAccount
    private var active = false
    private var task: Task<Void, Never>?
    private var magpieListTask: Task<Void, Never>?
    private var magpieAccountTasks: [String: Task<Void, Never>] = [:]
    private var magpieListGeneration: UInt64 = 0
    private var magpieAccountGenerations: [String: UInt64] = [:]

    init(
        preview: Bool,
        preloadPreviewSnapshot: Bool,
        read: @escaping ReadCurrentQuota = {
            try await AntigravityQuotaClient().read()
        },
        listMagpieAccounts: @escaping ListMagpieAccounts = {
            try await MagpieAntigravityQuotaClient().listAccounts()
        },
        refreshMagpieAccount: @escaping RefreshMagpieAccount = { user, allowedUsers, previousReadAt in
            try await MagpieAntigravityQuotaClient().refreshAccount(
                user: user, allowedUsers: allowedUsers, previousReadAt: previousReadAt)
        }
    ) {
        self.preview = preview
        self.read = read
        self.listMagpieAccountsAction = listMagpieAccounts
        self.refreshMagpieAccountAction = refreshMagpieAccount
        if preview && preloadPreviewSnapshot {
            snapshot = Self.sample
        }
    }

    func activate() { active = true }

    func deactivate() {
        active = false
        task?.cancel()
        cancelMagpieTasks()
        clearReadout()
        clearMagpieState()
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

    func loadMagpieAccounts() {
        guard active, !loadingMagpieAccounts else { return }
        cancelMagpieTasks()
        magpieListGeneration &+= 1
        let generation = magpieListGeneration
        magpieError = nil

        if preview {
            magpieAccounts = Self.previewMagpieAccounts.map { MagpieAccountRowState(from: $0) }
            magpieAccountsLoaded = true
            return
        }

        loadingMagpieAccounts = true
        magpieListTask = Task { [weak self, listMagpieAccountsAction] in
            defer {
                if let self, self.magpieListGeneration == generation {
                    self.magpieListTask = nil
                    self.loadingMagpieAccounts = false
                }
            }
            do {
                let accounts = try await listMagpieAccountsAction()
                guard !Task.isCancelled, let self, active, magpieListGeneration == generation else { return }
                magpieAccounts = accounts.map { MagpieAccountRowState(from: $0) }
                magpieAccountsLoaded = true
                magpieError = nil
            } catch {
                guard !Task.isCancelled, let self, active, magpieListGeneration == generation else { return }
                magpieError =
                    (error as? MagpieAntigravityQuotaError)?.errorDescription
                    ?? MagpieAntigravityQuotaError.unavailable.errorDescription
            }
        }
    }

    func refreshMagpieAccount(user: String) {
        guard active else { return }
        guard let validatedUser = MagpieAntigravityQuotaClient.validateAccountUser(user) else {
            magpieError = MagpieAntigravityQuotaError.invalidAccount.errorDescription
            return
        }
        let key = MagpieAntigravityQuotaClient.normalizeAccountUser(validatedUser)
        guard let index = magpieAccounts.firstIndex(where: { $0.normalizedUser == key }) else {
            magpieError = MagpieAntigravityQuotaError.invalidAccount.errorDescription
            return
        }

        magpieError = nil
        let exactUser = magpieAccounts[index].user
        let allowedUsers = Set(magpieAccounts.map(\.user))
        let previousReadAt = magpieAccounts[index].effectiveTimestamp
        let expectedListGeneration = magpieListGeneration

        magpieAccountTasks[key]?.cancel()
        magpieAccountGenerations[key, default: 0] &+= 1
        let requestID = magpieAccountGenerations[key, default: 0]

        if preview {
            var updated = magpieAccounts[index]
            updated.readAt = .now
            updated.asOf = nil
            updated.freshness = .recorded
            updated.cachedReason = nil
            updated.error = nil
            updated.refreshing = false
            magpieAccounts[index] = updated
            return
        }

        magpieAccounts[index].refreshing = true
        let refreshAction = refreshMagpieAccountAction
        magpieAccountTasks[key] = Task { [weak self] in
            defer {
                if let self,
                    self.magpieListGeneration == expectedListGeneration,
                    self.magpieAccountGenerations[key] == requestID
                {
                    self.magpieAccountTasks[key] = nil
                    if let currentIndex = self.magpieAccounts.firstIndex(where: { $0.normalizedUser == key }) {
                        self.magpieAccounts[currentIndex].refreshing = false
                    }
                }
            }
            do {
                let result = try await refreshAction(exactUser, allowedUsers, previousReadAt)
                guard !Task.isCancelled,
                    let self,
                    active,
                    magpieListGeneration == expectedListGeneration,
                    magpieAccountGenerations[key] == requestID,
                    let currentIndex = magpieAccounts.firstIndex(where: { $0.normalizedUser == key })
                else { return }
                applyRefreshResult(result, expectedKey: key, at: currentIndex)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                    let self,
                    active,
                    magpieListGeneration == expectedListGeneration,
                    magpieAccountGenerations[key] == requestID,
                    let currentIndex = magpieAccounts.firstIndex(where: { $0.normalizedUser == key })
                else { return }
                let message =
                    (error as? MagpieAntigravityQuotaError)?.errorDescription
                    ?? MagpieAntigravityQuotaError.unavailable.errorDescription
                    ?? "账号额度刷新失败"
                applyRefreshFailure(message, at: currentIndex)
            }
        }
    }

    func openAntigravity() {
        guard active, !preview else { return }
        let workspace = NSWorkspace.shared
        guard let appURL = workspace.urlForApplication(withBundleIdentifier: "com.google.antigravity") else {
            error = "未安装 Antigravity 桌面版"
            return
        }
        if workspace.open(appURL) {
            task?.cancel()
            clearReadout()
        } else {
            error = "无法打开 Antigravity"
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

    private func applyRefreshResult(
        _ result: MagpieAntigravityAccountQuota,
        expectedKey: String,
        at index: Int
    ) {
        guard
            result.provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                == MagpieAntigravityQuotaClient.providerID,
            result.normalizedUser == expectedKey
        else {
            applyRefreshFailure(
                MagpieAntigravityQuotaError.identityMismatch.errorDescription ?? "返回结果与所选账号不符",
                at: index)
            return
        }

        if let error = result.error, !error.isEmpty {
            applyRefreshFailure(error, at: index)
            return
        }

        var row = magpieAccounts[index]
        if let existingTimestamp = row.effectiveTimestamp,
            let incomingTimestamp = result.effectiveTimestamp,
            incomingTimestamp < existingTimestamp
        {
            if row.freshness == .live { row.freshness = .cached }
            row.cachedReason = "已保留较新读数"
            row.error = nil
            magpieAccounts[index] = row
            return
        }

        if result.freshness == .live, let newReadAt = result.readAt,
            result.windows.contains(where: { !$0.isPlaceholder })
        {
            if let existingTimestamp = row.effectiveTimestamp, newReadAt <= existingTimestamp {
                row.freshness = .cached
                row.cachedReason = "读数时间未更新"
                row.error = nil
                magpieAccounts[index] = row
                return
            }
            row.windows = result.windows
            row.readAt = newReadAt
            row.asOf = nil
            row.freshness = .live
            row.cachedReason = nil
            row.error = nil
            magpieAccounts[index] = row
            return
        }

        // 缓存或缺乏可信新鲜度时不得标为实时；已有读数则保留原读数和时间。
        if row.hasUsableReading {
            row.freshness = .cached
            row.cachedReason = result.cachedReason ?? "缓存读数"
            row.error = nil
            magpieAccounts[index] = row
            return
        }

        row.windows = result.windows
        row.readAt = result.readAt
        row.asOf = result.asOf
        row.freshness = .cached
        row.cachedReason = result.cachedReason ?? "缓存读数"
        row.error = nil
        magpieAccounts[index] = row
    }

    private func applyRefreshFailure(_ message: String, at index: Int) {
        var row = magpieAccounts[index]
        if row.freshness == .live {
            row.freshness = .recorded
        }
        row.error = message
        magpieAccounts[index] = row
    }

    private func clearReadout() {
        snapshot = nil
        readAt = nil
        error = nil
    }

    private func cancelMagpieTasks() {
        magpieListTask?.cancel()
        magpieListTask = nil
        for task in magpieAccountTasks.values {
            task.cancel()
        }
        magpieAccountTasks.removeAll()
        magpieAccountGenerations.removeAll()
    }

    private func clearMagpieState() {
        magpieListGeneration &+= 1
        magpieAccounts = []
        magpieAccountsLoaded = false
        loadingMagpieAccounts = false
        magpieError = nil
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

    private static let previewMagpieAccounts: [MagpieAntigravityAccountQuota] = [
        .init(
            user: "alpha@example.com",
            plan: "Pro",
            windows: [
                .init(name: "Gemini 5 小时", remainingFraction: 0.72, resetTime: .now.addingTimeInterval(2 * 3_600)),
                .init(name: "Claude 5 小时", remainingFraction: 0.45, resetTime: .now.addingTimeInterval(3 * 3_600)),
            ],
            readAt: .now.addingTimeInterval(-600),
            freshness: .recorded),
        .init(
            user: "beta@example.com",
            plan: "Starter",
            windows: [
                .init(name: "Gemini 5 小时", remainingFraction: nil, resetTime: nil, isPlaceholder: true)
            ],
            readAt: nil,
            freshness: .recorded),
    ]
}

private struct AntigravitySection: View {
    @ObservedObject var model: AntigravityModel
    @Binding var expanded: Bool
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding

    private var visibleGroups: [AntigravityQuotaGroup] {
        model.snapshot?.groups.filter { group in group.buckets.contains { !$0.isDisabled } } ?? []
    }

    private var summary: String {
        if let error = model.error { return error }
        if model.refreshing { return "正在读取额度" }
        if model.snapshot == nil { return "当前登录额度尚未读取" }
        if visibleGroups.isEmpty { return "暂无额度读数" }
        if model.preview { return "预览数据" }
        guard let readAt = model.readAt else { return "上次读取" }
        return "上次读取 \(readAt.formatted(date: .omitted, time: .shortened))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: model.id.title, symbol: model.id.symbol, status: summary,
                statusColor: model.error == nil ? .secondary : .red, value: nil, pending: model.refreshing,
                summaryIdentifier: "antigravity.summary",
                accessibilityValue: "\(summary)，\(expanded ? "已展开" : "已收起")",
                open: { expanded.toggle() }
            ) {
                Button("刷新", action: model.refresh)
                    .disabled(model.refreshing)
                    .accessibilityIdentifier("antigravity.refresh")
            }

            if expanded {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(visibleGroups.enumerated()), id: \.offset) { _, group in
                            quotaGroup(group)
                        }
                        if !visibleGroups.isEmpty {
                            Divider()
                        }
                        magpieAccountsSection
                        Divider()
                        Button("打开 Antigravity", action: model.openAntigravity)
                            .buttonStyle(PanelCommandButtonStyle())
                            .disabled(model.preview)
                    }
                    .panelDisclosureFirstRow(.antigravity)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }
        }
    }

    private var magpieAccountsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text("Magpie 账号额度")
                    .font(.callout.weight(.medium))
                Spacer(minLength: 0)
                Button(model.magpieAccountsLoaded ? "重新加载" : "加载账号", action: model.loadMagpieAccounts)
                    .buttonStyle(PanelCommandButtonStyle())
                    .disabled(model.loadingMagpieAccounts)
                    .accessibilityIdentifier("antigravity.magpie.load")
            }

            if model.loadingMagpieAccounts {
                Text("正在读取已登记的 agy-cli 账号…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let magpieError = model.magpieError {
                Text(magpieError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if model.magpieAccountsLoaded, model.magpieAccounts.isEmpty, !model.loadingMagpieAccounts,
                model.magpieError == nil
            {
                Text("未找到已登记的 agy-cli 账号")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(model.magpieAccounts) { account in
                magpieAccountRow(account)
            }
        }
    }

    private func magpieAccountRow(_ account: MagpieAccountRowState) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(accountTitle(account))
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(accountStatus(account))
                        .font(.caption)
                        .foregroundStyle(account.error == nil ? Color.secondary : Color.red)
                }
                Spacer(minLength: 0)
                Button("刷新") {
                    model.refreshMagpieAccount(user: account.user)
                }
                .buttonStyle(PanelCommandButtonStyle())
                .disabled(account.refreshing || model.loadingMagpieAccounts)
                .accessibilityIdentifier("antigravity.magpie.refresh.\(account.normalizedUser)")
            }

            if account.windows.isEmpty {
                Text("暂无额度读数")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(account.windows.enumerated()), id: \.offset) { _, window in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(window.name.isEmpty ? (window.pool ?? "额度窗口") : window.name)
                            if !window.isPlaceholder, let reset = window.resetTime {
                                Text("重置 \(reset.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                            }
                        }
                        .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text(magpieRemaining(window))
                            .monospacedDigit()
                            .foregroundStyle(window.isExhausted ? Color.red : Color.primary)
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.top, 2)
    }

    private func accountTitle(_ account: MagpieAccountRowState) -> String {
        if let plan = account.plan, !plan.isEmpty {
            return "\(account.user) · \(plan)"
        }
        return account.user
    }

    private func accountStatus(_ account: MagpieAccountRowState) -> String {
        if account.refreshing { return "正在刷新…" }
        if let rowError = account.error {
            if let timestamp = account.effectiveTimestamp {
                return "\(rowError) · 保留上次读数 \(timestamp.formatted(date: .omitted, time: .shortened))"
            }
            return rowError
        }
        switch account.freshness {
        case .live:
            if let readAt = account.readAt {
                return "实时 · \(readAt.formatted(date: .omitted, time: .shortened))"
            }
            return "上次读取"
        case .cached:
            let prefix = account.cachedReason ?? "缓存读数"
            if let timestamp = account.effectiveTimestamp {
                return "\(prefix) · \(timestamp.formatted(date: .omitted, time: .shortened))"
            }
            return prefix
        case .recorded:
            if let timestamp = account.effectiveTimestamp {
                return "上次读取 \(timestamp.formatted(date: .omitted, time: .shortened))"
            }
            return "尚未刷新"
        }
    }

    private func magpieRemaining(_ window: MagpieAntigravityQuotaWindow) -> String {
        if window.isPlaceholder { return "待读取" }
        if window.isUnlimited { return "无限制" }
        if window.isExhausted { return "已用尽" }
        if let fraction = window.remainingFraction {
            return fraction.formatted(.percent.precision(.fractionLength(0...1)))
        }
        if let display = window.displayText, !display.isEmpty { return display }
        return "未知"
    }

    private func quotaGroup(_ group: AntigravityQuotaGroup) -> some View {
        let buckets = group.buckets.filter { !$0.isDisabled }
        return VStack(alignment: .leading, spacing: 5) {
            Text(group.name.isEmpty ? "模型组" : group.name).font(.callout.weight(.medium))
            ForEach(Array(buckets.enumerated()), id: \.offset) { _, bucket in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bucket.name.isEmpty ? "额度窗口" : bucket.name)
                        if let reset = bucket.resetTime {
                            Text("重置 \(reset.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                        }
                    }
                    .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(remaining(bucket))
                        .monospacedDigit()
                        .foregroundStyle(bucket.isExhausted ? Color.red : Color.primary)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func remaining(_ bucket: AntigravityQuotaBucket) -> String {
        if bucket.isExhausted { return "已用尽" }
        if let fraction = bucket.remainingFraction {
            return fraction.formatted(.percent.precision(.fractionLength(0...1)))
        }
        if let count = bucket.remainingCount { return "剩余 \(count.formatted()) 次" }
        return "未知"
    }
}
