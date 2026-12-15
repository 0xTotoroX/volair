// [INPUT]: 当前面板上可操作控件的行、标识、默认位置与遥控器按键。
// [OUTPUT]: 单一可见焦点、按行移动和对已选控件的确认。控件移除或失效后不接受旧确认。
// [POS]: 仅在 Volair 面板内导航，不投递系统键盘事件。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Combine
import SwiftUI
import VorsmateCore

struct PanelTarget: Equatable, Sendable {
    let id: String
    let row: String
    let primary: Bool

    init(_ id: String, row: String? = nil, primary: Bool = true) {
        self.id = id
        self.row = row ?? id
        self.primary = primary
    }

    struct Anchor: Hashable { let id: String }

    static func move(_ key: RemoteButton, from focus: String?, in targets: [Self]) -> String? {
        guard let first = targets.first else { return nil }
        let start = targets.first(where: { $0.row == first.row && $0.primary }) ?? first
        let current = targets.first { $0.id == focus } ?? start
        guard let index = targets.firstIndex(of: current) else { return nil }
        let step = key == .up || key == .left ? -1 : 1
        switch key {
        case .left, .right:
            let next = index + step
            if targets.indices.contains(next), targets[next].row == current.row { return targets[next].id }
        case .up, .down:
            var next = index + step
            while targets.indices.contains(next) && targets[next].row == current.row { next += step }
            if targets.indices.contains(next) {
                let row = targets[next].row
                return (targets.first { $0.row == row && $0.primary } ?? targets[next]).id
            }
        default: break
        }
        return current.id
    }
}

struct PanelTargets: PreferenceKey {
    static let defaultValue: [PanelTarget] = []
    static func reduce(value: inout [PanelTarget], nextValue: () -> [PanelTarget]) {
        value.append(contentsOf: nextValue())
    }
}

@MainActor
final class PanelNavigation: ObservableObject {
    @Published var focus: String?
    @Published var menu: String?
    var targets: [PanelTarget] = [] {
        didSet {
            if let focus, !targets.contains(where: { $0.id == focus }) { self.focus = nil }
        }
    }
    fileprivate let confirm = PassthroughSubject<String, Never>()

    func press(_ key: RemoteButton) {
        guard key.isPanelControl else { return }
        if key == .ok, let focus, targets.count(where: { $0.id == focus }) == 1 {
            confirm.send(focus)
        } else {
            focus = PanelTarget.move(key, from: focus, in: targets)
        }
    }
}

extension EnvironmentValues {
    @Entry var panelNavigation: PanelNavigation? = nil
    @Entry var panelFocus: String? = nil
    @Entry var panelMenu: String? = nil
}

private struct PanelRemoteControl: ViewModifier {
    let target: PanelTarget
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.panelFocus) private var focus
    @Environment(\.panelNavigation) private var navigation

    @ViewBuilder func body(content: Content) -> some View {
        if let navigation {
            content
                .overlay {
                    if enabled && focus == target.id {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.accentColor, lineWidth: 2)
                            .padding(-2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .preference(key: PanelTargets.self, value: enabled ? [target] : [])
                .onReceive(navigation.confirm) { id in
                    if enabled && id == target.id && id == focus { action() }
                }
                .id(PanelTarget.Anchor(id: target.id))
        } else {
            content
        }
    }
}

extension View {
    func panelTarget(_ id: String, row: String? = nil, primary: Bool = true, action: @escaping () -> Void) -> some View
    {
        modifier(PanelRemoteControl(target: PanelTarget(id, row: row, primary: primary), action: action))
    }
}

// 鼠标仍用原生菜单。遥控器在原处展开选项，避免向前台应用发送通用按键。
private struct RemoteChoices<Choices: View>: ViewModifier {
    let id: String
    @ViewBuilder let choices: () -> Choices
    @Environment(\.panelNavigation) private var navigation
    @Environment(\.panelMenu) private var menu

    func body(content: Content) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            content.panelTarget(id) { navigation?.menu = menu == id ? nil : id }
            if menu == id { choices() }
        }
        // 选项向下展开时，左侧标题仍与第一行按钮对齐。
        .alignmentGuide(VerticalAlignment.center) { size in
            min(size.height, PanelControlMetrics.height) / 2
        }
    }
}

extension View {
    func panelChoices(_ id: String, @ViewBuilder choices: @escaping () -> some View) -> some View {
        modifier(RemoteChoices(id: id, choices: choices))
    }
}

struct RemoteOption: View {
    let title: String
    let action: () -> Void
    @Environment(\.panelNavigation) private var navigation
    @Environment(\.panelMenu) private var menu
    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }
    var body: some View {
        Button(title, action: select)
            .buttonStyle(PanelCommandButtonStyle())
            .panelTarget((menu ?? "") + "." + title, action: select)
    }
    private func select() {
        navigation?.focus = menu
        navigation?.menu = nil
        action()
    }
}
