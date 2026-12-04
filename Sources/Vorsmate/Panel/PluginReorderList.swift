// [INPUT]: 当前分类中的模块与可移动顺序，以及一次性保存操作。
// [OUTPUT]: 标题拖动入口、放置目标反馈和辅助功能上移／下移。
// [POS]: 总览行内排序交互。配置继续由 AppModel 保存。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

struct PluginReorderList<Content: View>: View {
    let plugins: [PluginID]
    let movable: [PluginID]
    let move: (PluginID, Int) -> Void
    @ViewBuilder let row: (PluginID) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var coordinates
    @State private var frames: [PluginID: CGRect] = [:]
    @State private var drag: Drag?
    @GestureState private var tracking = false

    private struct Drag {
        let source: PluginID
        let order: [PluginID]
        var target: PluginID?
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(plugins) { id in
                row(id)
                    .background {
                        if drag?.target == id, drag?.source != id {
                            RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.13))
                        }
                    }
                    .environment(\.panelTitleDrag, titleDrag(for: id))
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: PluginRowFrames.self, value: [id: geometry.frame(in: .named(coordinates))])
                        }
                    }
                    .id(id)
            }
        }
        .coordinateSpace(name: coordinates)
        .onPreferenceChange(PluginRowFrames.self) { frames = $0 }
        .onChange(of: tracking) { _, active in
            if !active { drag = nil }
        }
    }

    private func titleDrag(for id: PluginID) -> PanelTitleDrag? {
        guard movable.count > 1, let index = movable.firstIndex(of: id) else { return nil }
        let gesture = DragGesture(minimumDistance: 5, coordinateSpace: .named(coordinates))
            .updating($tracking) { _, active, _ in active = true }
            .onChanged { value in
                if drag == nil { drag = Drag(source: id, order: movable) }
                if let current = drag, current.source == id {
                    let next = current.order == movable ? target(at: value.location) : nil
                    if current.target != next { drag?.target = next }
                }
            }
            .onEnded { value in
                defer { drag = nil }
                guard drag?.source == id, drag?.order == movable, let target = target(at: value.location),
                    let destination = movable.firstIndex(of: target), destination != index
                else { return }
                moveRow(id, by: destination - index)
            }
        return PanelTitleDrag(
            gesture: AnyGesture(gesture),
            up: index > 0 ? { moveRow(id, by: -1) } : nil,
            down: index + 1 < movable.count ? { moveRow(id, by: 1) } : nil)
    }

    private func moveRow(_ id: PluginID, by offset: Int) {
        withAnimation(reduceMotion ? nil : PanelMotion.reorder) { move(id, offset) }
    }

    private func target(at point: CGPoint) -> PluginID? {
        movable.first { frames[$0]?.contains(point) == true }
    }
}

private struct PluginRowFrames: PreferenceKey {
    static let defaultValue: [PluginID: CGRect] = [:]

    static func reduce(value: inout [PluginID: CGRect], nextValue: () -> [PluginID: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct PanelTitleDrag {
    let gesture: AnyGesture<DragGesture.Value>
    let up: (() -> Void)?
    let down: (() -> Void)?
}

private struct PanelTitleDragKey: EnvironmentKey {
    static var defaultValue: PanelTitleDrag? { nil }
}

extension EnvironmentValues {
    var panelTitleDrag: PanelTitleDrag? {
        get { self[PanelTitleDragKey.self] }
        set { self[PanelTitleDragKey.self] = newValue }
    }
}
