// [INPUT]: 已核验的网页账号额度，或本机 CLI 返回的各模型组、额度窗口、剩余量和重置信息。
// [OUTPUT]: 紧凑模型分组、剩余比例环、非百分比额度，以及可悬停和朗读的重置详情。
// [POS]: Antigravity 面板的只读显示层。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateSystem

struct AntigravityQuotaGrid: View {
    private struct Window {
        let name: String
        let fraction: Double?
        let count: Int?
        let reset: String?

        var period: String {
            switch name.lowercased() {
            case "five hour limit remaining", "5 小时", "5 hours": "5h"
            case "weekly limit remaining", "每周", "7 days": "7d"
            default: name.isEmpty ? "额度窗口" : name
            }
        }

        var value: String {
            if let fraction { return fraction.formatted(.percent.precision(.fractionLength(0...1))) }
            if let count { return "\(count.formatted()) 次" }
            return "—"
        }

        var periodOrder: Int {
            switch period {
            case "5h": 0
            case "7d": 1
            default: 2
            }
        }
    }

    private struct QuotaGroup {
        let name: String
        let windows: [Window]

        var title: String {
            switch name.lowercased() {
            case "gemini models": "Gemini"
            case "claude and gpt models", "claude 和 gpt": "Claude / GPT"
            default: name.isEmpty ? "模型组" : name
            }
        }
    }

    private let groups: [QuotaGroup]

    init(webGroups: [AntigravityWebQuotaGroup]) {
        groups = webGroups.map { group in
            QuotaGroup(
                name: group.name,
                windows: group.windows.map {
                    Window(name: $0.name, fraction: $0.remainingFraction, count: nil, reset: $0.resetHint)
                })
        }
    }

    init(localGroups: [AntigravityQuotaGroup]) {
        groups = localGroups.compactMap { group in
            let windows = group.buckets.filter { !$0.isDisabled }.map { bucket in
                Window(
                    name: bucket.name, fraction: bucket.remainingFraction, count: bucket.remainingCount,
                    reset: bucket.resetTime.map { "重置时间 \($0.formatted(date: .abbreviated, time: .shortened))" })
            }
            return windows.isEmpty ? nil : QuotaGroup(name: group.name, windows: windows)
        }
    }

    var body: some View {
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible())]
        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                VStack(spacing: 6) {
                    Text(group.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(
                            Array(group.windows.sorted { $0.periodOrder < $1.periodOrder }.enumerated()), id: \.offset
                        ) {
                            _, window in
                            meter(window, group: group.title)
                        }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .padding(.vertical, 2)
    }

    private func meter(_ window: Window, group: String) -> some View {
        let period = window.period == "5h" ? "5 小时" : (window.period == "7d" ? "每周" : window.period)
        let description = "\(group)，\(period)剩余\(window.value == "—" ? "未知" : window.value)"
        return VStack(spacing: 3) {
            ZStack {
                if let fraction = window.fraction {
                    Circle().stroke(.secondary.opacity(0.16), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: min(1, max(0, fraction)))
                        .stroke(tint(for: fraction), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(window.value)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(
                        window.fraction == 0 || (window.fraction == nil && window.count == 0) ? Color.red : .primary
                    )
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 2)
            }
            .frame(width: 43, height: 43)
            Text(window.period)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
        .accessibilityHint(window.reset ?? "")
        .help([description, window.reset].compactMap { $0 }.joined(separator: "\n"))
    }

    private func tint(for fraction: Double) -> Color {
        if fraction <= 0.12 { return .red }
        if fraction <= 0.35 { return .orange }
        return .green
    }
}
