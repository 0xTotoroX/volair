// [INPUT]: 选定的额度来源、可见性、当前登录身份、异步额度回包。
// [OUTPUT]: 按请求与已核实账号隔离读数，标明估算余量，当前读数就地显示重置倒计时，两组模型按周期并排比较。未知身份不沿用历史，切号立即撤走前一账号的显示。
// [POS]: 信息页独立查询。历史只存在内存，账号行的持久记录由工具插件单独管理。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore
import VorsmateSystem

@MainActor
final class AgentQuotaFeed: ObservableObject {
    struct Reading {
        let limits: [AgentQuotaLimit]
        let date: Date
        let owner: String?
        var failed = false

        var lastSuccess: Date? { limits.isEmpty ? nil : date }
    }

    @Published private(set) var readings: [AgentQuotaSource: Reading] = [:]
    @Published private(set) var pending: [AgentQuotaSource: UUID] = [:]
    @Published private(set) var presentationRevision = 0
    @Published private(set) var loginRevision = 0
    private(set) var loginChanging = false
    // 每个来源只保留一份可核对的读数。重新展开时，在确认归属前不把它交给视图。
    private var history: [AgentQuotaSource: Reading] = [:]

    func hide() {
        pending.removeAll()
        readings.removeAll()
        // 原生弹层关闭再打开时，SwiftUI 可能合并可见性变化，沿用上次的视图。
        // 清空画面的同时更新任务标识，确保下一次显示确实重新查询。
        presentationRevision += 1
    }

    func clear(_ source: AgentQuotaSource? = nil) {
        if let source {
            pending[source] = nil
            readings[source] = nil
            history[source] = nil
        } else {
            hide()
            history.removeAll()
        }
    }

    func antigravityLoginChanged(changing: Bool) {
        clear(.antigravity)
        loginChanging = changing
        loginRevision += 1
    }

    func load(_ source: AgentQuotaSource, preview: Bool, previewEmail: String?) async {
        if preview {
            await refresh(
                source, identify: { source == .antigravity ? previewEmail : nil }, read: { _ in source.preview })
        } else if source == .antigravity {
            await refreshAntigravity()
        } else {
            // 未提供可核对身份时，仅使用本次请求的结果，不沿用上次账号的读数。
            await refresh(source) { _ in try await source.read() }
        }
    }

    func refreshAntigravity(
        identify: () async throws -> String? = { try await AntigravityCLILogin().currentAccount().email },
        query: @escaping @Sendable () async throws -> (owner: String, limits: [AgentQuotaLimit]) = AgentQuotaSource
            .verifiedAntigravity
    ) async {
        guard !Task.isCancelled, !loginChanging else { return }
        // 首次核对与只读采样同时开始。校验通过前，读数不能越过此处进入视图。
        let sampling = Task { try await query() }
        defer { sampling.cancel() }
        await withTaskCancellationHandler {
            await refresh(.antigravity, identify: identify) { expected in
                let result = try await sampling.value
                guard expected == result.owner else { throw AgentQuotaError.identityChanged }
                return result.limits
            }
        } onCancel: {
            sampling.cancel()
        }
    }

    func refresh(
        _ source: AgentQuotaSource,
        identify: () async throws -> String? = { nil },
        read: (String?) async throws -> [AgentQuotaLimit]
    ) async {
        guard !Task.isCancelled, source != .antigravity || !loginChanging else { return }
        let id = UUID()
        pending[source] = id
        readings[source] = nil
        defer { if pending[source] == id { pending[source] = nil } }

        func discardUnverified() {
            guard pending[source] == id, !Task.isCancelled else { return }
            history[source] = nil
            readings[source] = Reading(limits: [], date: .now, owner: nil, failed: true)
        }

        do {
            let owner = try await identify()
            guard pending[source] == id, !Task.isCancelled else { return }
            guard source != .antigravity || owner != nil else { return discardUnverified() }
            if owner == nil || history[source]?.owner != owner { history[source] = nil }
            readings[source] = history[source]

            let limits: [AgentQuotaLimit]
            do {
                limits = try await read(owner)
            } catch AgentQuotaError.identityChanged {
                return discardUnverified()
            } catch {
                limits = []
            }
            guard pending[source] == id, !Task.isCancelled else { return }
            // 查询期间可在应用外改登录。失败结果也须复核，不能直接退回旧账号。
            if let owner, try await identify() != owner { return discardUnverified() }
            guard pending[source] == id, !Task.isCancelled else { return }
            if limits.isEmpty, var previous = history[source] {
                previous.failed = true
                readings[source] = previous
            } else {
                let result = Reading(limits: limits, date: .now, owner: owner, failed: limits.isEmpty)
                history[source] = owner != nil && !limits.isEmpty ? result : nil
                readings[source] = result
            }
        } catch {
            discardUnverified()
        }
    }
}

struct AgentQuotaSection: View {
    @ObservedObject var feed: AgentQuotaFeed
    let preview: Bool
    let previewEmail: String?
    let visible: Bool
    @Binding var expanded: Bool
    let hidden: Set<String>
    let setVisible: (AgentQuotaSource, Bool) -> Void
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revision = 0

    private var sources: [AgentQuotaSource] {
        AgentQuotaSource.selected(excluding: hidden, preview: preview)
    }

    private var summary: String {
        if sources.isEmpty { return "请选择要显示的 Agent" }
        if !feed.pending.isEmpty { return "正在读取额度…" }
        let failed = sources.filter { feed.readings[$0]?.failed == true }.count
        return failed == 0 ? "\(sources.count) 个 Agent" : "\(failed) 个暂不可用"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: PluginID.agentQuota.title, symbol: PluginID.agentQuota.symbol,
                status: summary, value: nil, readoutLineLimit: 1,
                summaryIdentifier: "agentQuota.summary",
                accessibilityValue: "\(summary)，\(expanded ? "已展开" : "已收起")",
                open: { expanded.toggle() }
            ) {
                PanelChoiceMenu(title: "选择显示的 Agent", current: "显示") {
                    ForEach(AgentQuotaSource.allCases, id: \.self) { source in
                        Toggle(
                            source.rawValue,
                            isOn: Binding(
                                get: { !hidden.contains(source.preferenceKey) },
                                set: { setVisible(source, $0) })
                        )
                        .accessibilityIdentifier("agentQuota.source." + source.preferenceKey)
                    }
                    if expanded && !sources.isEmpty {
                        Divider()
                        Button("刷新额度") { revision += 1 }
                            .disabled(!feed.pending.isEmpty)
                            .accessibilityIdentifier("agentQuota.refresh")
                    }
                }
                .accessibilityIdentifier("agentQuota.sources")
            }
            if expanded {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 12) {
                        if sources.isEmpty {
                            Text("没有选中可用的 Agent").font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(sources, id: \.self) { source in
                            AgentQuotaGroup(
                                source: source, reading: feed.readings[source],
                                pending: feed.pending[source] != nil
                            )
                            .transition(reduceMotion ? .identity : .opacity)
                            .task(
                                id: visible && expanded
                                    ? [
                                        feed.presentationRevision, revision,
                                        source == .antigravity ? feed.loginRevision : 0,
                                    ] : nil
                            ) {
                                guard visible, expanded, !hidden.contains(source.preferenceKey) else { return }
                                await feed.load(source, preview: preview, previewEmail: previewEmail)
                            }
                        }
                    }
                    .panelDisclosureFirstRow(.agentQuota)
                    .onDisappear { feed.hide() }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }
        }
    }
}

private struct AgentQuotaGroup: View {
    let source: AgentQuotaSource
    let reading: AgentQuotaFeed.Reading?
    let pending: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // 首次只预留常见行数。收到结果后完全按实际窗口展示。
    private var placeholderCount: Int {
        switch source {
        case .codex, .grok: 1
        case .copilot: 2
        case .antigravity: 3
        }
    }

    private var status: QuotaReadout {
        QuotaReadout(readAt: reading?.lastSuccess, pending: pending || reading == nil, failed: reading?.failed == true)
    }

    var body: some View {
        let limits = reading?.limits ?? []
        let initial = limits.isEmpty && (pending || reading == nil)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(source.rawValue).fontWeight(.semibold).fixedSize()
                if let owner = reading?.owner {
                    Text(owner).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .help(owner)
                }
                Spacer(minLength: 0)
                if status.hasCurrentReading {
                    Text("剩余").foregroundStyle(.secondary)
                } else {
                    QuotaReadoutLabel(state: status, reduceMotion: reduceMotion)
                }
            }
            .font(.callout)
            .frame(height: 17)
            .help(reading?.lastSuccess.map { "上次读取 " + $0.formatted() } ?? "")

            if let pair = QuotaComparison(limits: limits) {
                HStack(spacing: 12) {
                    Color.clear.frame(width: 18)
                    Text(pair.left).frame(maxWidth: .infinity, alignment: .leading)
                    Text(pair.right).frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(height: 16)
                .accessibilityHidden(true)
                ForEach(pair.windows, id: \.self) { period in
                    HStack(alignment: .top, spacing: 12) {
                        Text(period).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                            .frame(width: 18, alignment: .leading)
                            .accessibilityHidden(true)
                        comparisonCell(pair.left, period: period, comparison: pair)
                        comparisonCell(pair.right, period: period, comparison: pair)
                    }
                }
            } else {
                ForEach(0..<(initial ? placeholderCount : limits.count), id: \.self) { index in
                    let limit = initial ? nil : limits[index]
                    AgentQuotaBar(limit: limit, status: status)
                    if initial && source == .antigravity && index > 0 { Color.clear.frame(height: 9) }
                    if status.hasCurrentReading, let date = limit?.resetAt, limit?.group != nil {
                        QuotaResetLabel(date: date)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func comparisonCell(_ name: String, period: String, comparison: QuotaComparison) -> some View {
        if let limit = comparison.reading(group: name, window: period) {
            VStack(alignment: .leading, spacing: 1) {
                AgentQuotaBar(limit: limit, status: status, compact: true)
                if let date = limit.resetAt {
                    if status.hasCurrentReading { QuotaResetLabel(date: date) } else { Color.clear.frame(height: 13) }
                }
            }
        } else {
            Text("—").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("\(name)，\(period)，无读数")
        }
    }
}

// 两组同类额度按周期横向比较。未知组合仍走通用列表，不从展示文字拆解身份。
struct QuotaComparison {
    let left: String
    let right: String
    let windows: [String]
    private let limits: [AgentQuotaLimit]

    init?(limits: [AgentQuotaLimit]) {
        guard let first = limits.first?.group,
            let second = limits.first(where: { $0.group != first })?.group,
            limits.allSatisfy({ ($0.group == first || $0.group == second) && ["5h", "7d"].contains($0.window) })
        else { return nil }
        left = first
        right = second
        self.limits = limits
        windows = ["5h", "7d"].filter { name in limits.contains { $0.window == name } }
    }

    func reading(group: String, window: String) -> AgentQuotaLimit? {
        limits.first { $0.group == group && $0.window == window }
    }
}

private struct AgentQuotaBar: View {
    let limit: AgentQuotaLimit?
    let status: QuotaReadout
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var resetHelp: String {
        guard status.hasCurrentReading else { return status.title() }
        let reset = limit?.reset.map { "重置时间 " + $0 } ?? "未提供重置时间"
        return limit?.isEstimated == true ? "Grok 未返回本周用量百分比，余量为估算值。\n" + reset : reset
    }

    private var percent: String {
        guard let limit else { return "" }
        let number = (limit.remaining / 100).formatted(.percent.precision(.fractionLength(0...1)))
        return limit.isEstimated ? "约\(number)" : number
    }

    var body: some View {
        HStack(spacing: 8) {
            if !compact {
                HStack(spacing: 5) {
                    Text(limit?.label ?? "")
                        .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.82)
                    if let date = limit?.resetAt, status.hasCurrentReading, limit?.group == nil {
                        Spacer(minLength: 0)
                        QuotaResetLabel(date: date)
                    }
                }
                .frame(width: 110, alignment: .leading)
            }
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.14))
                if let limit {
                    QuotaFill(form: .bar, fraction: limit.remaining / 100)
                        .animation(reduceMotion ? nil : PanelMotion.quotaChange, value: limit.remaining)
                }
            }
            .frame(height: 6)
            Text(percent).monospacedDigit().fontWeight(.medium)
                .foregroundStyle(PanelPalette.quotaText(fraction: limit.map { $0.remaining / 100 }))
                .contentTransition(.opacity)
                .frame(width: compact ? 44 : 54, alignment: .trailing)
        }
        .font(.callout)
        .frame(height: 16)
        .overlay {
            if limit == nil {
                AgentQuotaPlaceholder()
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : PanelMotion.disclosureText, value: limit)
        .contentShape(Rectangle())
        .help(resetHelp)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(limit?.label ?? "")，剩余 \(percent)")
        .accessibilityValue(
            status.spokenTitle + (limit?.resetAt.map { status.hasCurrentReading ? "，重置于 " + $0.formatted() : "" } ?? "")
        )
        .accessibilityHidden(limit == nil)
    }
}

private struct AgentQuotaPlaceholder: View {
    var body: some View {
        PanelLoadingShape {
            HStack(spacing: 8) {
                Capsule().frame(width: 46, height: 7).frame(width: 110, alignment: .leading)
                Capsule().frame(height: 6)
                Capsule().frame(width: 32, height: 7).frame(width: 54, alignment: .trailing)
            }
        }
    }
}
