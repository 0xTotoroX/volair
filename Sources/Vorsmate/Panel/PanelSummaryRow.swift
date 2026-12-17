// [INPUT]: 功能名称、管理状态、当前设备／实测数值、展开状态及分组卡片／内联卡片／提示配置。
// [OUTPUT]: 仅在插件悬停时局部响应的单色图标与 GitHub 单次挥手、可选图形读数与固定标题行、支持遥控器选中展开的摘要与从标题下方显现的详情，行内命令的系统玻璃底面，以及分组卡片、沿图标列原位淡入的展开卡片、可取消的加载占位和分区过渡。
// [POS]: 主面板各功能模块共用的界面原语层；统一字号、间距、圆角、弹簧动效与状态反馈，不承担业务逻辑。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

private struct PanelRowHorizontalPaddingKey: EnvironmentKey {
    static let defaultValue: CGFloat = 20
}

extension EnvironmentValues {
    @Entry var panelModuleExpanded = false
    @Entry var panelFlexibleTitle = false

    var panelRowHorizontalPadding: CGFloat {
        get { self[PanelRowHorizontalPaddingKey.self] }
        set { self[PanelRowHorizontalPaddingKey.self] = newValue }
    }
}

struct PanelSummaryRow: View {
    let title: String
    let symbol: String
    let status: String
    var loadingWidth: CGFloat? = nil
    var accessoryWidth: CGFloat = 0
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding

    var body: some View {
        PanelRowContent(
            title: title, symbol: symbol, status: status, value: nil, readoutLineLimit: 1, loadingWidth: loadingWidth
        )
        .padding(.trailing, accessoryWidth)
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
    var loadingWidth: CGFloat? = nil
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
                .panelTarget(summaryIdentifier ?? title, action: open)
                .buttonStyle(PanelTitleButtonStyle())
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
            readoutLineLimit: readoutLineLimit, loadingWidth: loadingWidth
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
    var loadingWidth: CGFloat? = nil
    @Environment(\.panelFlexibleTitle) private var flexibleTitle
    @Environment(\.panelTitleDrag) private var reorder
    @Environment(\.panelModuleExpanded) private var expanded
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var readout: String {
        [status, value ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private var waitingIndicator: some View {
        if reduceMotion {
            Image(systemName: "hourglass").font(.caption).foregroundStyle(.secondary)
        } else {
            ProgressView().controlSize(.mini)
        }
    }

    private var hasReadout: Bool { pending || !readout.isEmpty }

    var body: some View {
        HStack(alignment: .top, spacing: Self.columnSpacing) {
            PanelModuleIcon(symbol: symbol, size: 18)
                .frame(width: Self.iconWidth, height: PanelControlMetrics.height)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: !flexibleTitle, vertical: false)
                    if expanded && pending { waitingIndicator }
                }
                .frame(minHeight: PanelControlMetrics.height)
                if hasReadout && !expanded {
                    HStack(spacing: 4) {
                        if pending { waitingIndicator }
                        if let statusSymbol { Image(systemName: statusSymbol).font(.system(size: 10)) }
                        if let loadingWidth {
                            PanelLoadingLine(width: loadingWidth, label: readout)
                        } else if !readout.isEmpty {
                            Text(readout)
                                .lineLimit(readoutLineLimit)
                                .help(readout)
                        }
                    }
                    .animation(reduceMotion ? nil : PanelMotion.feedback, value: loadingWidth)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(statusColor)
                    .padding(.top, 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.identity)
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
        .contentShape(Rectangle())
    }
}

struct PanelModuleIcon: View {
    let symbol: String
    let size: CGFloat
    @Environment(\.panelIconHoverStart) private var hoverStart

    @Environment(\.panelFanSpeed) private var fanSpeed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if symbol == PluginID.fan.symbol {
                PanelRotor(
                    speed: PanelRotor.hoverSpeed(
                        measured: fanSpeed, hovering: hoverStart != nil, reduceMotion: reduceMotion
                    ), size: size
                )
                .frame(width: size, height: size)
            } else if symbol == PluginID.githubContributions.symbol {
                if let hoverStart, !reduceMotion {
                    IconRun(start: hoverStart, duration: GitHubWave.duration) { progress in
                        artwork(progress: progress)
                    }
                } else {
                    artwork(progress: 0)
                }
            } else {
                PanelIconMotion { progress in
                    artwork(progress: progress)
                }
            }
        }
        .foregroundStyle(.primary)
        .opacity(hoverStart == nil || symbol == PluginID.githubContributions.symbol ? 0.84 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder func artwork(progress: Double) -> some View {
        if symbol == PluginID.githubContributions.symbol {
            GitHubWave(progress: progress).fill(.foreground).frame(width: size, height: size)
        } else if let kind = PanelGlyphKind(symbol: symbol) {
            let side = ceil(size * kind.scale)
            PanelGlyph(kind: kind, progress: progress).frame(width: side, height: side)
        } else {
            let pulse = PanelGlyph.pulse(progress, delay: 0.06)
            Image(systemName: symbol).font(.system(size: size))
                .rotationEffect(.degrees(-12 * pulse))
                .offset(y: -1.6 * pulse)
        }
    }
}

struct PanelChoiceMenu<Choices: View>: View {
    let title: String
    let current: String
    var tint: Color? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : PanelMotion.feedback, value: current)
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
    static let quotaChange = Animation.smooth(duration: 0.36)
    static let disclosureText = Animation.easeInOut(duration: 0.17)
    static let disclosure = Animation.timingCurve(0.25, 0.7, 0.25, 1, duration: 0.22)
    static let feedback = Animation.easeOut(duration: 0.14)
    static let selection = Animation.spring(duration: 0.24, bounce: 0.20)
    static let reorder = Animation.spring(duration: 0.29, bounce: 0.12)
}

struct PanelTitleButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        // 按压反馈不能把释放动画传给同次点击更新的标题、摘要或详情。
        configuration.label
            .animation(reduceMotion || configuration.isPressed ? nil : PanelMotion.feedback) { label in
                label.opacity(configuration.isPressed ? 0.80 : 1)
            }
    }
}

// 只对换页后的新内容做短淡入，旧页面及它的读取任务立即移除。
private struct PanelPageChange<Key: Equatable & Sendable>: ViewModifier {
    let page: Key
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let immediate = reduceMotion
        content.keyframeAnimator(initialValue: 1.0, trigger: page) { view, opacity in
            view.opacity(immediate ? 1 : opacity)
        } keyframes: { _ in
            MoveKeyframe(immediate ? 1 : 0.55)
            CubicKeyframe(1, duration: 0.16)
        }
    }
}

extension View {
    func panelPageChange<Key: Equatable & Sendable>(_ page: Key) -> some View {
        modifier(PanelPageChange(page: page))
    }
}

/// 只包装无交互的形状。扫光与占位同时移除，真实内容和按钮不参与重绘。
struct PanelLoadingShape<Shapes: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = false
    @ViewBuilder let shapes: () -> Shapes

    var body: some View {
        shapes()
            .foregroundStyle(.secondary.opacity(0.16))
            .overlay {
                if !reduceMotion {
                    GeometryReader { proxy in
                        let width = proxy.size.width
                        LinearGradient(
                            colors: [.clear, .primary.opacity(0.14), .clear],
                            startPoint: .leading, endPoint: .trailing
                        )
                        .frame(width: width * 0.55)
                        .offset(x: sweep ? width : -width * 0.55)
                        .onAppear {
                            sweep = false
                            withAnimation(.easeInOut(duration: 1.45).repeatForever(autoreverses: false)) {
                                sweep = true
                            }
                        }
                    }
                    .mask { shapes() }
                }
            }
            .allowsHitTesting(false)
    }
}

struct PanelLoadingLine: View {
    var width: CGFloat
    var label: String

    var body: some View {
        PanelLoadingShape { Capsule().frame(width: width, height: 7) }
            .frame(height: 15)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        .opacity(highlighted ? 0.78 : 1)
        .animation(reduceMotion || highlighted ? nil : PanelMotion.feedback, value: highlighted)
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
    @State private var appeared = false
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
            .transition(.identity)
            .animation(reduceMotion ? nil : PanelMotion.feedback) { card in
                card.opacity(reduceMotion || appeared ? 1 : 0.68)
            }
            .onAppear { appeared = true }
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
