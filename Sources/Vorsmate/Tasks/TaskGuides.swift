// [INPUT]: 已显示的目录图标、待办圆圈和各自的直接父项。
// [OUTPUT]: 跟随折叠、换行与缩进的树枝。每个父项只画一次树干，止于最后一个直属子项。
// [POS]: 待办面板内部的 SwiftUI 布局，无业务写入。见 Vorsmate/AGENTS.md。
import SwiftUI

private struct TaskParent: EnvironmentKey {
    static let defaultValue: TaskNode? = nil
}

extension EnvironmentValues {
    fileprivate var taskParent: TaskNode? {
        get { self[TaskParent.self] }
        set { self[TaskParent.self] = newValue }
    }
}

private struct TaskAnchor {
    let node: TaskNode?
    let parent: TaskNode?
    let icon: Anchor<CGRect>
}

private struct TaskAnchors: PreferenceKey {
    static let defaultValue: [TaskAnchor] = []
    static func reduce(value: inout [TaskAnchor], nextValue: () -> [TaskAnchor]) {
        value.append(contentsOf: nextValue())
    }
}

private struct TaskMarker: ViewModifier {
    let node: TaskNode?
    @Environment(\.taskParent) private var parent
    func body(content: Content) -> some View {
        content.anchorPreference(key: TaskAnchors.self, value: .bounds) {
            [TaskAnchor(node: node, parent: parent, icon: $0)]
        }
    }
}

extension View {
    func taskMarker(_ node: TaskNode?) -> some View {
        modifier(TaskMarker(node: node))
    }

    @ViewBuilder func taskChildren(of parent: TaskNode?) -> some View {
        if let parent {
            padding(.leading, 22).environment(\.taskParent, parent)
        } else {
            self
        }
    }

    func taskGuides() -> some View {
        backgroundPreferenceValue(TaskAnchors.self) { anchors in
            GeometryReader { proxy in
                TaskGuides(anchors: anchors, proxy: proxy)
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

private struct TaskGuides: View {
    let anchors: [TaskAnchor]
    let proxy: GeometryProxy
    @Environment(\.displayScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        var parents: [TaskNode: CGPoint] = [:]
        var children: [TaskNode: [CGPoint]] = [:]
        for anchor in anchors {
            let rect = proxy[anchor.icon]
            let center = CGPoint(x: rect.midX, y: rect.midY)
            if let node = anchor.node { parents[node] = center }
            if let parent = anchor.parent { children[parent, default: []].append(center) }
        }
        var path = Path()
        for (node, points) in children {
            if let parent = parents[node] {
                path.addPath(TaskGuidePath.branch(from: parent, to: points, scale: scale))
            }
        }
        // 树干与弯角在同一路径中合成，统一降低整条路径的不透明度。
        return path.stroke(Color.primary, lineWidth: 1)
            .opacity(contrast == .increased ? 0.36 : 0.17)
    }
}

enum TaskGuidePath {
    static func branch(from origin: CGPoint, to children: [CGPoint], scale: CGFloat) -> Path {
        // 一点描边的两条边均落在设备像素上，避免奇偶行之间的线宽变化。
        func snapped(_ value: CGFloat) -> CGFloat {
            ((value - 0.5) * scale).rounded() / scale + 0.5
        }
        let x = snapped(origin.x)
        let start = snapped(origin.y) + 11
        let radius: CGFloat = 6
        let targets = children.filter { $0.y > start + radius && $0.x > x + 10 }
        guard let last = targets.map(\.y).max() else { return Path() }
        return Path { path in
            path.move(to: CGPoint(x: x, y: start))
            path.addLine(to: CGPoint(x: x, y: snapped(last) - radius))
            for target in targets {
                let y = snapped(target.y)
                path.move(to: CGPoint(x: x, y: y - radius))
                path.addQuadCurve(to: CGPoint(x: x + radius, y: y), control: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: snapped(target.x) - 10, y: y))
            }
        }
    }
}
