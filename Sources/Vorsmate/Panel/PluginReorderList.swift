// [INPUT]: 当前分类中的模块与可移动顺序，以及一次性保存操作。
// [OUTPUT]: 左缘拖动入口、放置目标反馈和辅助功能上移／下移。
// [POS]: 总览行内排序交互。配置继续由 AppModel 保存。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

struct PluginReorderList<Content: View>: View {
    let plugins: [PluginID]
    let movable: [PluginID]
    let move: (PluginID, Int) -> Void
    @ViewBuilder let row: (PluginID) -> Content

    @Namespace private var coordinates
    @State private var frames: [PluginID: CGRect] = [:]
    @State private var hovered: PluginID?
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
                    .overlay(alignment: .topLeading) {
                        if movable.count > 1, let index = movable.firstIndex(of: id) {
                            handle(id, index: index)
                        }
                    }
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: PluginRowFrames.self, value: [id: geometry.frame(in: .named(coordinates))])
                        }
                    }
                    .onHover { inside in
                        if inside { hovered = id } else if hovered == id { hovered = nil }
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

    private func handle(_ id: PluginID, index: Int) -> some View {
        Color.clear
            .frame(width: 14, height: 38)
            .overlay {
                if hovered == id || drag?.source == id {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.top, 6)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(coordinates))
                    .updating($tracking) { _, active, _ in active = true }
                    .onChanged { value in
                        if drag == nil { drag = Drag(source: id, order: movable) }
                        if let current = drag, current.source == id {
                            drag?.target = current.order == movable ? target(at: value.location) : nil
                        }
                    }
                    .onEnded { value in
                        defer { drag = nil }
                        guard drag?.source == id, drag?.order == movable, let target = target(at: value.location),
                            let destination = movable.firstIndex(of: target), destination != index
                        else { return }
                        move(id, destination - index)
                    }
            )
            .help("拖动\(id.title)调整顺序")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("调整\(id.title)顺序")
            .accessibilityIdentifier("panel.reorder.\(id.rawValue)")
            .accessibilityActions {
                if index > 0 { Button("上移") { move(id, -1) } }
                if index + 1 < movable.count { Button("下移") { move(id, 1) } }
            }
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
