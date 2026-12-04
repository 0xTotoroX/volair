// [INPUT]: 功能名称、管理状态、当前设备／实测数值、展开状态及分组卡片／内联卡片／提示配置。
// [OUTPUT]: 共用标题和读数、单入口导航及独立的行内主操作，浅底分组卡片、内联展开卡片与内联提示。
// [POS]: 主面板各功能模块共用的界面原语层；统一字号、间距、圆角与状态反馈，不承担业务逻辑。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI

private struct PanelRowHorizontalPaddingKey: EnvironmentKey {
    static let defaultValue: CGFloat = 20
}

extension EnvironmentValues {
    var panelRowHorizontalPadding: CGFloat {
        get { self[PanelRowHorizontalPaddingKey.self] }
        set { self[PanelRowHorizontalPaddingKey.self] = newValue }
    }
}

struct PanelSummaryRow: View {
    let title: String
    let symbol: String
    var symbolColor: Color = .primary
    let status: String
    var statusSymbol: String? = nil
    var statusColor: Color = .secondary
    let value: String
    var valueColor: Color = .primary
    let navigation: Navigation?
    var pending = false
    var horizontalPadding: CGFloat? = nil
    @Environment(\.panelRowHorizontalPadding) private var envHorizontalPadding
    @State private var hovering = false

    enum Navigation {
        case disclosure(expanded: Bool)
        case detail

        var symbol: String {
            switch self {
            case .disclosure(let expanded): expanded ? "chevron.up" : "chevron.down"
            case .detail: "chevron.right"
            }
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            PanelRowContent(
                title: title, symbol: symbol, symbolColor: symbolColor, status: status,
                statusSymbol: statusSymbol, statusColor: statusColor, value: value, valueColor: valueColor)
            if pending {
                ProgressView().controlSize(.mini).frame(width: 10)
            } else if let navigation {
                Image(systemName: navigation.symbol)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(hovering ? .primary : .secondary)
                    .frame(width: 10)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, horizontalPadding ?? envHorizontalPadding)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

struct PanelActionSummaryRow<Trailing: View>: View {
    let title: String
    let symbol: String
    var symbolColor: Color = .primary
    let status: String
    var statusSymbol: String? = nil
    var statusColor: Color = .secondary
    let value: String?
    var pending = false
    var horizontalPadding: CGFloat? = nil
    var summaryIdentifier: String? = nil
    var accessibilityLabel: String? = nil
    var accessibilityValue: String? = nil
    var showsDetailIndicator = false
    var statusBelowControls = false
    var open: (() -> Void)? = nil
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.panelRowHorizontalPadding) private var envHorizontalPadding
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                summaryButton
                if pending {
                    ProgressView().controlSize(.mini)
                }
                trailing()
                    .modifier(PanelActionStyle())
            }
            if statusBelowControls {
                Text(status).font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(statusColor)
                    .padding(.leading, 36)
                    .accessibilityHidden(accessibilityValue != nil)
            }
        }
        .padding(.horizontal, horizontalPadding ?? envHorizontalPadding)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var summaryButton: some View {
        if let open {
            let button = Button(action: open) { summaryContent }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityLabel ?? title)

            if let summaryIdentifier, let accessibilityValue {
                button.accessibilityIdentifier(summaryIdentifier).accessibilityValue(accessibilityValue)
            } else if let summaryIdentifier {
                button.accessibilityIdentifier(summaryIdentifier)
            } else if let accessibilityValue {
                button.accessibilityValue(accessibilityValue)
            } else {
                button
            }
        } else {
            summaryContent.accessibilityElement(children: .combine)
        }
    }

    private var summaryContent: some View {
        HStack(spacing: 8) {
            PanelRowContent(
                title: title, symbol: symbol, symbolColor: symbolColor, status: statusBelowControls ? "" : status,
                statusSymbol: statusSymbol, statusColor: statusColor, value: value)
            if showsDetailIndicator {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }
}

struct PanelRowContent: View {
    let title: String
    let symbol: String
    var symbolColor: Color = .primary
    let status: String
    var statusSymbol: String? = nil
    var statusColor: Color = .secondary
    var value: String? = nil
    var valueColor: Color = .primary

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .foregroundStyle(symbolColor)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                if !status.isEmpty {
                    HStack(spacing: 4) {
                        if let statusSymbol { Image(systemName: statusSymbol).font(.system(size: 10)) }
                        Text(status)
                    }
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(statusColor)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if let value, !value.isEmpty {
                Text(value)
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(value)
            }
        }
    }
}

private struct PanelActionStyle: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            content.buttonStyle(.glass).controlSize(.small)
        } else {
            content.buttonStyle(.bordered).controlSize(.small)
        }
    }
}

struct PanelSectionCard<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .environment(\.panelRowHorizontalPadding, 14)
            .background(
                reduceTransparency
                    ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor))
                    : AnyShapeStyle(Color(nsColor: .controlBackgroundColor).opacity(0.55)),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
    }
}

struct PanelInlineCard<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .background(
                Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
    }
}

struct PanelInlineNotice: View {
    let text: String
    var symbol: String? = nil
    var isError = false

    var body: some View {
        Group {
            if let symbol {
                Label(text, systemImage: symbol)
            } else {
                Text(text)
            }
        }
        .font(.callout)
        .foregroundStyle(isError ? Color.red : Color.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
