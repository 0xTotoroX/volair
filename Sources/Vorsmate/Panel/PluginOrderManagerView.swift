// [INPUT]: AppModel 的可用模块、启停与排序状态。
// [OUTPUT]: 分组模块管理、共用图标的整行悬停反馈、菜单栏固定和无人值守状态显示设置，通过应用组合入口保存用户选择。
// [POS]: 面板导航的管理页面，沿用总览的分类和顺序。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

struct PluginOrderManagerView: View {
    @ObservedObject var model: AppModel
    let back: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let available = model.orderedAvailablePlugins
        let enabledPlugins = Set(model.enabledPlugins)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Button(action: back) {
                    Label("Volair", systemImage: "chevron.left")
                }
                .buttonStyle(PanelBorderlessButtonStyle())
                .accessibilityIdentifier("plugins.back")
                .panelTarget("plugins.back", action: back)

                HStack(spacing: 8) {
                    Text("功能模块")
                        .font(.title2.weight(.semibold))
                    Spacer(minLength: 8)
                    if model.hasCustomPluginOrder {
                        Button("恢复默认") {
                            resetOrder()
                        }
                        .buttonStyle(PanelCommandButtonStyle())
                        .accessibilityIdentifier("plugins.resetOrder")
                        .panelTarget("plugins.resetOrder") { resetOrder() }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 14)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(PluginCategory.allCases) { category in
                    let items = category.orderedPlugins(in: available)
                    let movableCount = items.filter(category.canReorder).count
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(category.title, systemImage: category.symbol)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("plugins.group.\(category.rawValue)")
                                .padding(.horizontal, 4)

                            PanelSectionCard {
                                VStack(spacing: 0) {
                                    ForEach(Array(items.enumerated()), id: \.element) { index, id in
                                        let enabled = enabledPlugins.contains(id)
                                        let canMoveUp = category.canReorder(id) && index > 0
                                        let canMoveDown = index < movableCount - 1
                                        HStack(spacing: 8) {
                                            PanelModuleIcon(
                                                symbol: id.symbol,
                                                size: 14
                                            )
                                            .opacity(enabled ? 1 : 0.42)
                                            .frame(width: 20)
                                            Text(id.title)
                                                .font(.callout)
                                                .foregroundStyle(enabled ? .primary : .secondary)
                                            Spacer(minLength: 8)
                                            if category.canReorder(id) {
                                                HStack(spacing: 6) {
                                                    moveButton(
                                                        id, category: category, direction: .up, enabled: canMoveUp)
                                                    moveButton(
                                                        id, category: category, direction: .down, enabled: canMoveDown)
                                                }
                                            }
                                            pinButton(id, enabled: enabled)
                                            Toggle(
                                                "启用\(id.title)",
                                                isOn: Binding(
                                                    get: { model.enabledPlugins.contains(id) },
                                                    set: { model.setPlugin(id, enabled: $0) })
                                            )
                                            .labelsHidden()
                                            .toggleStyle(.switch)
                                            .controlSize(.small)
                                            .accessibilityIdentifier("plugins.toggle.\(id.rawValue)")
                                            .panelTarget("plugins.toggle.\(id.rawValue)", row: id.rawValue) {
                                                model.setPlugin(id, enabled: !model.enabledPlugins.contains(id))
                                            }
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 9)
                                        .panelIconHoverRegion()
                                        if id == .unattendedAuth {
                                            unattendedDisplay
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    private func pinButton(_ id: PluginID, enabled: Bool) -> some View {
        let pinned = model.menuBar.pins.contains(id)
        let title = pinned ? "取消固定\(id.title)" : "将\(id.title)固定到菜单栏"
        let toggle = { model.setPin(id, pinned: !pinned) }
        return Button(action: toggle) {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(pinned ? Color.accentColor : Color.secondary)
                .opacity(enabled ? 1 : 0.42)
                .rotationEffect(.degrees(pinned ? 0 : 30))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(PanelBorderlessButtonStyle(iconOnly: true))
        .help(enabled || pinned ? title : "启用\(id.title)后可固定")
        .accessibilityLabel(title)
        .accessibilityValue(pinned ? "已固定" : "未固定")
        .accessibilityIdentifier("plugins.pin.\(id.rawValue)")
        .panelTarget("plugins.pin.\(id.rawValue)", row: id.rawValue, primary: false, action: toggle)
        .disabled(!enabled && !pinned)
    }

    private var unattendedDisplay: some View {
        let current = model.menuBar.unattended
        return HStack {
            Text("菜单栏状态").font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            PanelChoiceMenu(title: "无人值守菜单栏状态", current: current.title) {
                Picker(
                    "菜单栏状态",
                    selection: Binding(get: { model.menuBar.unattended }, set: { model.setUnattendedDisplay($0) })
                ) {
                    ForEach(UnattendedDisplay.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .accessibilityIdentifier("plugins.unattendedDisplay")
            .panelChoices("plugins.unattendedDisplay") {
                ForEach(UnattendedDisplay.allCases) { mode in
                    RemoteOption((current == mode ? "✓ " : "") + mode.title) { model.setUnattendedDisplay(mode) }
                }
            }
            .help("选择「仅异常时显示」后，权限异常、密码失效或进入到期前 5 分钟时会提示。")
        }
        .padding(.leading, 42).padding(.trailing, 14).padding(.bottom, 10)
    }

    private func resetOrder() {
        withAnimation(reduceMotion ? nil : PanelMotion.reorder) { model.resetPluginOrder() }
    }

    private enum Direction {
        case up
        case down

        var offset: Int { self == .up ? -1 : 1 }
        var symbol: String { self == .up ? "arrow.up" : "arrow.down" }
        var label: String { self == .up ? "上移" : "下移" }
        var identifier: String { self == .up ? "moveUp" : "moveDown" }
    }

    private func moveButton(
        _ id: PluginID, category: PluginCategory, direction: Direction, enabled: Bool
    ) -> some View {
        let move = {
            withAnimation(reduceMotion ? nil : PanelMotion.reorder) {
                model.movePlugin(id, in: category, by: direction.offset)
            }
        }
        return Button(action: move) {
            Image(systemName: direction.symbol)
        }
        .buttonStyle(PanelBorderlessButtonStyle(iconOnly: true))
        .panelTarget("plugins.\(direction.identifier).\(id.rawValue)", row: id.rawValue, primary: false, action: move)
        .disabled(!enabled)
        .accessibilityLabel("\(direction.label)\(id.title)")
        .accessibilityIdentifier("plugins.\(direction.identifier).\(id.rawValue)")
    }
}
