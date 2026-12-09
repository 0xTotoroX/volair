// [INPUT]: 本机 Antigravity CLI 的额度、模块生命周期及内存预览。
// [OUTPUT]: 工具页的额度刷新、读数和官方应用入口。
// [POS]: Volair 面板模块，账号与登录由 Antigravity 管理。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import VorsmateCore
import VorsmateSystem

@MainActor
final class AntigravityModel: ObservableObject, VorsmatePlugin {
    let id = PluginID.antigravity
    let preview: Bool
    @Published private(set) var snapshot: AntigravityQuotaSnapshot?
    @Published private(set) var readAt: Date?
    @Published private(set) var error: String?
    @Published private(set) var refreshing = false

    private let read: @Sendable () async throws -> AntigravityQuotaSnapshot
    private var active = false
    private var task: Task<Void, Never>?

    init(
        preview: Bool,
        preloadPreviewSnapshot: Bool,
        read: @escaping @Sendable () async throws -> AntigravityQuotaSnapshot = {
            try await AntigravityQuotaClient().read()
        }
    ) {
        self.preview = preview
        self.read = read
        if preview && preloadPreviewSnapshot {
            snapshot = Self.sample
        }
    }

    func activate() { active = true }

    func deactivate() {
        active = false
        task?.cancel()
        clearReadout()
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

    private func clearReadout() {
        snapshot = nil
        readAt = nil
        error = nil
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
