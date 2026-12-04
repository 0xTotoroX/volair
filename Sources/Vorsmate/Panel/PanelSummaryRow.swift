// [INPUT]: 功能名称、管理状态、当前设备／实测数值、展开状态及分组卡片／内联卡片／提示配置。
// [OUTPUT]: 固定的图标与标题行、统一摘要与从标题下方显现的详情，行内命令的系统玻璃底面，以及分组卡片、沿图标列原位淡入的展开卡片与提示。
// [POS]: 主面板各功能模块共用的界面原语层；统一字号、间距、圆角、弹簧动效与状态反馈，不承担业务逻辑。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

private struct PanelRowHorizontalPaddingKey: EnvironmentKey {
    static let defaultValue: CGFloat = 20
}

extension EnvironmentValues {
    @Entry var panelModuleExpanded = false

    var panelRowHorizontalPadding: CGFloat {
        get { self[PanelRowHorizontalPaddingKey.self] }
        set { self[PanelRowHorizontalPaddingKey.self] = newValue }
    }
}

struct PanelSummaryRow: View {
    let title: String
    let symbol: String
    let status: String
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding

    var body: some View {
        PanelRowContent(title: title, symbol: symbol, status: status, value: nil, readoutLineLimit: 1)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
    }

}

struct PanelActionSummaryRow<Trailing: View>: View {
    let title: String
    let symbol: String
    let status: String
    var statusSymbol: String? = nil
    var statusColor: Color = .secondary
    let value: String?
    var pending = false
    var readoutLineLimit = 2
    var iconImage: NSImage? = nil
    var horizontalPadding: CGFloat? = nil
    var summaryIdentifier: String? = nil
    var accessibilityLabel: String? = nil
    var accessibilityValue: String? = nil
    var open: (() -> Void)? = nil
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.panelRowHorizontalPadding) private var envHorizontalPadding
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            summaryButton
            trailing()
                .buttonStyle(PanelCommandButtonStyle())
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
            summaryContent
                .environment(\.panelModuleExpanded, false)
                .accessibilityElement(children: .combine)
        }
    }

    private var summaryContent: some View {
        PanelRowContent(
            title: title, symbol: symbol, status: status,
            statusSymbol: statusSymbol, statusColor: statusColor, value: value, pending: pending,
            readoutLineLimit: readoutLineLimit, iconImage: iconImage
        )
        .contentShape(Rectangle())
    }
}

struct PanelRowContent: View {
    static let iconWidth: CGFloat = 24
    static let columnSpacing: CGFloat = 12
    static let titleInset = iconWidth + columnSpacing

    let title: String
    let symbol: String
    let status: String
    var statusSymbol: String? = nil
    var statusColor: Color = .secondary
    var value: String? = nil
    var pending = false
    var readoutLineLimit = 2
    var iconImage: NSImage? = nil
    @Environment(\.panelTitleDrag) private var reorder
    @Environment(\.panelModuleExpanded) private var expanded
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var readout: String {
        [status, value ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: Self.columnSpacing) {
            PanelModuleIcon(symbol: symbol, image: iconImage, size: 18)
                .foregroundStyle(.primary)
                .frame(width: Self.iconWidth, height: PanelControlMetrics.height)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                        .fixedSize(horizontal: true, vertical: false)
                    if expanded && pending { ProgressView().controlSize(.mini) }
                }
                .frame(minHeight: PanelControlMetrics.height)
                if pending || !readout.isEmpty {
                    HStack(spacing: 4) {
                        if pending && !expanded { ProgressView().controlSize(.mini) }
                        if let statusSymbol { Image(systemName: statusSymbol).font(.system(size: 10)) }
                        if !readout.isEmpty {
                            Text(readout)
                                .lineLimit(readoutLineLimit)
                                .help(readout)
                        }
                    }
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(statusColor)
                    .padding(.top, 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(expanded ? 0 : 1)
                    .animation(reduceMotion ? nil : PanelMotion.disclosureText, value: expanded)
                    .frame(height: expanded ? 0 : nil, alignment: .topLeading)
                    .allowsHitTesting(!expanded)
                    .accessibilityHidden(expanded)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(reorder?.gesture)
            .accessibilityActions {
                if let up = reorder?.up { Button("上移", action: up) }
                if let down = reorder?.down { Button("下移", action: down) }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)

        }
    }
}

struct PanelModuleIcon: View {
    let symbol: String
    let image: NSImage?
    let size: CGFloat

    static let github: NSImage? = {
        guard let url = Bundle.main.url(forResource: "mark-github", withExtension: "svg"),
            let image = NSImage(contentsOf: url)
        else { return nil }
        image.isTemplate = true
        return image
    }()

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit().frame(width: size, height: size)
            } else if let outline = PanelOutlineIcon(symbol: symbol) {
                outline.stroke(style: StrokeStyle(lineWidth: size / 12, lineCap: .round, lineJoin: .round))
                    .frame(width: size, height: size)
            } else {
                Image(systemName: symbol).font(.system(size: size))
            }
        }
        .accessibilityHidden(true)
    }
}

private enum PanelOutlineIcon: Shape {
    case windowDrag, coverArchive, missionControlClose

    init?(symbol: String) {
        switch symbol {
        case PluginID.windowDrag.symbol: self = .windowDrag
        case PluginID.coverArchive.symbol: self = .coverArchive
        case PluginID.missionControlClose.symbol: self = .missionControlClose
        default: return nil
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        func line(_ points: (CGFloat, CGFloat)...) {
            path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        }

        switch self {
        case .windowDrag:
            line((9, 2), (9, 16))
            line((2, 9), (16, 9))
            line((6.5, 4.5), (9, 2), (11.5, 4.5))
            line((6.5, 13.5), (9, 16), (11.5, 13.5))
            line((4.5, 6.5), (2, 9), (4.5, 11.5))
            line((13.5, 6.5), (16, 9), (13.5, 11.5))
        case .coverArchive:
            line((2, 5), (8, 5))
            line((2, 8), (8, 8))
            line((2, 11), (6, 11))
            path.addEllipse(in: CGRect(x: 7, y: 12, width: 5, height: 4))
            line((12, 14), (12, 3))
            path.addQuadCurve(to: CGPoint(x: 16.5, y: 7), control: CGPoint(x: 16.5, y: 3))
        case .missionControlClose:
            line((3, 8), (3, 4))
            path.addQuadCurve(to: CGPoint(x: 4.5, y: 2.5), control: CGPoint(x: 3, y: 2.5))
            path.addLine(to: CGPoint(x: 15, y: 2.5))
            path.addQuadCurve(to: CGPoint(x: 16.5, y: 4), control: CGPoint(x: 16.5, y: 2.5))
            path.addLine(to: CGPoint(x: 16.5, y: 12))
            path.addQuadCurve(to: CGPoint(x: 15, y: 13.5), control: CGPoint(x: 16.5, y: 13.5))
            path.addLine(to: CGPoint(x: 10, y: 13.5))
            path.addEllipse(in: CGRect(x: 1.5, y: 10, width: 6.5, height: 6.5))
            line((3.75, 12.25), (5.75, 14.25))
            line((5.75, 12.25), (3.75, 14.25))
        }
        return path.applying(
            CGAffineTransform(scaleX: rect.width / 18, y: rect.height / 18)
                .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

struct PanelChoiceMenu<Choices: View>: View {
    let title: String
    let current: String
    var tint: Color? = nil
    @ViewBuilder let choices: () -> Choices
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let labelColor: Color = enabled ? (tint ?? .primary) : .secondary
        Menu(content: choices) {
            Text("\(current)  \(Image(systemName: "chevron.down"))")
                .font(PanelControlMetrics.font)
                .foregroundStyle(.clear)
        }
        .tint(.clear)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .controlSize(.regular)
        .fixedSize()
        .overlay {
            // 原生下拉负责菜单追踪和焦点。可见标签与普通按钮使用同一套文字绘制。
            HStack(spacing: 6) {
                Text(current).font(PanelControlMetrics.font)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(labelColor)
            .fixedSize()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .modifier(PanelControlSurface(horizontalPadding: 4))
        .accessibilityLabel(title)
        .accessibilityValue(current)
    }
}

enum PanelMotion {
    static let moduleDisclosure = Animation.smooth(duration: 0.32)
    static let disclosureText = Animation.easeInOut(duration: 0.20)
    static let disclosure = Animation.spring(duration: 0.25, bounce: 0.04)
    static let selection = Animation.spring(duration: 0.24, bounce: 0.20)
    static let reorder = Animation.spring(duration: 0.29, bounce: 0.12)
}

struct PanelDisclosureFirstRow: Hashable {
    let section: PluginID
}

extension View {
    @ViewBuilder
    func panelDisclosureFirstRow(_ section: PluginID, when isFirst: Bool = true) -> some View {
        if isFirst {
            id(PanelDisclosureFirstRow(section: section))
        } else {
            self
        }
    }
}

enum PanelControlMetrics {
    static let fontSize: CGFloat = 13
    static let height: CGFloat = 24
    static let font = Font.system(size: fontSize, weight: .medium)
}

struct PanelControlSurface: ViewModifier {
    var horizontalPadding: CGFloat = 9
    var highlighted = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let label =
            content
            .font(PanelControlMetrics.font)
            .padding(.horizontal, horizontalPadding)
            .frame(height: PanelControlMetrics.height)
            .background {
                if highlighted && enabled { shape.fill(Color.primary.opacity(0.06)) }
            }
            .contentShape(shape)

        Group {
            if #available(macOS 26.0, *), !reduceTransparency {
                label.glassEffect(.regular.interactive(enabled), in: shape)
            } else {
                label.background(
                    reduceTransparency
                        ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor))
                        : AnyShapeStyle(.regularMaterial),
                    in: shape)
            }
        }
        .overlay {
            if reduceTransparency || contrast == .increased {
                shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.45 : 0.12), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct PanelCommandButtonStyle: ButtonStyle {
    var tint: Color? = nil
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let color: Color = tint ?? (configuration.role == .destructive ? .red : .primary)
        return configuration.label
            .lineLimit(1)
            .foregroundStyle(enabled ? color : .secondary)
            .modifier(PanelControlSurface(highlighted: configuration.isPressed))
    }
}

struct PanelBorderlessButtonStyle: ButtonStyle {
    var iconOnly = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(PanelControlMetrics.font)
            .foregroundStyle(enabled ? .secondary : .tertiary)
            .frame(width: iconOnly ? PanelControlMetrics.height : nil, height: PanelControlMetrics.height)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

struct PanelSectionCard<Content: View>: View {
    var cornerRadius: CGFloat = 14
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content()
            .environment(\.panelRowHorizontalPadding, 14)
            .background(
                reduceTransparency
                    ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor))
                    : AnyShapeStyle(Color(nsColor: .controlBackgroundColor).opacity(0.55)),
                in: shape
            )
            .overlay(
                shape.strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
    }
}

struct PanelInlineCard<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var leadingContentInset: CGFloat = 0
    var verticalPadding: CGFloat = 12
    @ViewBuilder let content: () -> Content

    var body: some View {
        let inset: CGFloat = 12
        content()
            .padding(.leading, inset - leadingContentInset)
            .padding(.trailing, inset)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
            .transition(reduceMotion ? .identity : .opacity)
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
