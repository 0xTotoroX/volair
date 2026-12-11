// [INPUT]: 已核验的额度及重置提示，CLI 按账号返回可用窗口。
// [OUTPUT]: 紧凑模型分组、剩余比例环，以及可悬停和朗读的重置详情。
// [POS]: Antigravity 面板的只读显示层。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateSystem

struct AntigravityQuotaGrid: View {
    let groups: [AntigravityQuotaGroupReading]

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
        if groups.flatMap(\.windows).count < AntigravityWebQuotaParser.requiredGroupNames.count
            * AntigravityWebQuotaParser.requiredWindowNames.count
        {
            Text("仅显示已返回的额度，其他窗口暂无读数")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func meter(_ window: AntigravityQuotaWindowReading, group: String) -> some View {
        let period = window.period == "5h" ? "5 小时" : (window.period == "7d" ? "每周" : window.period)
        let description = "\(group)，\(period)剩余\(window.value)"
        return VStack(spacing: 3) {
            ZStack {
                Circle().stroke(.secondary.opacity(0.16), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: window.remainingFraction)
                    .stroke(tint(for: window.remainingFraction), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(window.value)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(
                        window.isExhausted ? Color.red : .primary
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
        .accessibilityHint(window.resetHint ?? "")
        .help([description, window.resetHint].compactMap { $0 }.joined(separator: "\n"))
    }

    private func tint(for fraction: Double) -> Color {
        if fraction <= 0.12 { return .red }
        if fraction <= 0.35 { return .orange }
        return .green
    }
}

extension AntigravityQuotaWindowReading {
    fileprivate var period: String {
        switch name.lowercased() {
        case "five hour limit remaining", "5 小时", "5 hours": "5h"
        case "weekly limit remaining", "每周", "7 days": "7d"
        default: name.isEmpty ? "额度窗口" : name
        }
    }

    fileprivate var periodOrder: Int {
        switch period {
        case "5h": 0
        case "7d": 1
        default: 2
        }
    }

    fileprivate var value: String { remainingFraction.formatted(.percent.precision(.fractionLength(0...1))) }
}

extension AntigravityQuotaGroupReading {
    fileprivate var title: String {
        switch name.lowercased() {
        case "gemini models": "Gemini"
        case "claude and gpt models", "claude 和 gpt": "Claude / GPT"
        default: name.isEmpty ? "模型组" : name
        }
    }
}
