// [INPUT]: 账号行、按模型与时间窗口返回的额度，以及行内操作。
// [OUTPUT]: 按余量连续变色的双环和分周期读数。仅本次有效结果显示分窗口重置倒计时，历史与失败状态供辅助功能读取。
// [POS]: Antigravity 面板的额度排列和显示。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateSystem

enum AntigravityQuotaPool: String, CaseIterable, Sendable {
    case gemini = "Gemini Models"
    case claudeAndGPT = "Claude and GPT models"

    var title: String {
        switch self {
        case .gemini: "Gemini"
        case .claudeAndGPT: "Claude / GPT"
        }
    }

    func readings(in groups: [AntigravityQuotaGroupReading]) -> (
        inner: AntigravityQuotaWindowReading?, outer: AntigravityQuotaWindowReading?
    ) {
        let windows = groups.first { $0.name == rawValue }?.windows ?? []
        return (
            inner: windows.first { $0.name == "Five Hour Limit Remaining" },
            outer: windows.first { $0.name == "Weekly Limit Remaining" }
        )
    }
}

struct AntigravityQuotaGrid<AccountControls: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let accounts: [AntigravityWebAccountRowState]
    @ViewBuilder let accountControls: (AntigravityWebAccountRowState) -> AccountControls
    private let outerDiameter: CGFloat = 64
    private let innerDiameter: CGFloat = 52

    var body: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 4) {
            ForEach(accounts) { account in
                accountControls(account)
                    .padding(.top, account.id == accounts.first?.id ? 0 : 10)
                    .gridCellUnsizedAxes(.horizontal)
                GridRow {
                    ForEach(AntigravityQuotaPool.allCases, id: \.self) { pool in
                        quotaDial(pool, for: account)
                    }
                }
                if let error = account.error, !account.quotaUnavailable, !account.refreshing {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .gridCellUnsizedAxes(.horizontal)
                }
            }
        }
        .padding(.bottom, 2)
    }

    private func quotaDial(_ pool: AntigravityQuotaPool, for account: AntigravityWebAccountRowState) -> some View {
        let readings = pool.readings(in: account.groups)
        let format = FloatingPointFormatStyle<Double>.Percent.percent.precision(.fractionLength(0...1))
        let innerPercentage = readings.inner?.remainingFraction.formatted(format)
        let outerPercentage = readings.outer?.remainingFraction.formatted(format)
        let innerState = innerPercentage.map { "剩余 \($0)" } ?? "无读数"
        let outerState = outerPercentage.map { "剩余 \($0)" } ?? "无读数"
        let label = "\(pool.title)，\(account.readout.spokenTitle)，内圈 5 小时\(innerState)，外圈每周\(outerState)"
        let resets =
            account.readout.hasCurrentReading
            ? [
                readings.inner?.resetHint.map { "5h \($0)" },
                readings.outer?.resetHint.map { "7d \($0)" },
            ].compactMap { $0 } : []

        return HStack(spacing: 8) {
            ZStack {
                if let outer = readings.outer {
                    quotaRing(outer, diameter: outerDiameter)
                }
                if let inner = readings.inner {
                    quotaRing(inner, diameter: innerDiameter)
                }
                Text(pool.title.replacingOccurrences(of: " / ", with: "\n"))
                    .font(.system(size: 11, weight: .semibold))
                    .multilineTextAlignment(.center)
            }
            .frame(width: outerDiameter, height: outerDiameter)

            VStack(spacing: 4) {
                dialValue("5h", percentage: innerPercentage, window: readings.inner, account: account)
                dialValue("7d", percentage: outerPercentage, window: readings.outer, account: account)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityHint(resets.joined(separator: "。"))
        .help(([label] + resets).joined(separator: "\n"))
        .frame(maxWidth: .infinity)
    }

    private func dialValue(
        _ period: String, percentage: String?, window: AntigravityQuotaWindowReading?,
        account: AntigravityWebAccountRowState
    ) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            HStack(spacing: 5) {
                Text(period)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(width: 18, alignment: .leading)
                Text(percentage ?? "—")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(PanelPalette.quotaText(fraction: window?.remainingFraction))
                    .lineLimit(1)
                    .frame(width: 43, alignment: .trailing)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : PanelMotion.disclosureText, value: percentage)
            }
            if account.readout.hasCurrentReading, let date = QuotaReset.deadline(window, readAt: account.readAt) {
                QuotaResetLabel(date: date, approximate: window?.resetAt == nil)
                    .frame(width: 66, alignment: .trailing)
            }
        }
    }

    private func quotaRing(_ reading: AntigravityQuotaWindowReading, diameter: CGFloat) -> some View {
        ZStack {
            Circle().stroke(.secondary.opacity(0.16), lineWidth: 3)
            QuotaFill(form: .ring, fraction: reading.remainingFraction)
                .animation(reduceMotion ? nil : PanelMotion.quotaChange, value: reading.remainingFraction)
        }
        .frame(width: diameter, height: diameter)
    }
}
