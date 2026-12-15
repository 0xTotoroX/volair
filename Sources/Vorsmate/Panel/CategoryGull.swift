// [INPUT]: 当前分类、可见分类的实际图标位置和系统减少动态效果偏好。
// [OUTPUT]: 一只与分类图标互换的海鸥，连切时从当前画面接续。
// [POS]: 仅绘制顶栏指示，不控制分类、焦点、内容高度或点击。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

struct CategoryIconAnchors: PreferenceKey {
    static let defaultValue: [PluginCategory: Anchor<CGPoint>] = [:]

    static func reduce(
        value: inout [PluginCategory: Anchor<CGPoint>], nextValue: () -> [PluginCategory: Anchor<CGPoint>]
    ) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct GullFlight: Equatable {
    let from: CGPoint
    let to: CGPoint
    let start: Date

    var duration: TimeInterval { 0.24 + min(0.13, abs(to.x - from.x) * 0.00052) }

    func position(at now: Date) -> CGPoint {
        position(progress: now.timeIntervalSince(start) / duration)
    }

    func position(progress t: Double) -> CGPoint {
        guard t > 0 else { return from }
        guard t < 1 else { return to }
        func ease(_ v: CGFloat) -> CGFloat {
            let u = min(1, max(0, v))
            return u * u * (3 - 2 * u)
        }
        // 起飞和落地时少走横向距离，避免穿过分类文字。短距离折返不先回到原来的图标。
        let glide = ease((t - 0.16) / 0.68)
        let top = min(from.y, to.y - 16)
        let rise = ease(t / 0.29)
        let land = ease((t - 0.71) / 0.29)
        return CGPoint(
            x: from.x + (to.x - from.x) * glide,
            y: from.y + (top - from.y) * rise + (to.y - top) * land)
    }
}

struct CategoryGull: View {
    let selected: PluginCategory
    let centers: [PluginCategory: CGPoint]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var flight: GullFlight?

    var body: some View {
        Group {
            if let goal = centers[selected] {
                if let flight, !reduceMotion {
                    IconRun(start: flight.start, duration: flight.duration) { t in
                        mark.position(flight.position(progress: t))
                    }
                } else {
                    mark.position(goal)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: selected) { old, next in
            guard !reduceMotion, let origin = centers[old], let goal = centers[next] else {
                flight = nil
                return
            }
            let now = Date()
            flight = GullFlight(from: flight?.position(at: now) ?? origin, to: goal, start: now)
        }
        .onChange(of: centers) { _, _ in flight = nil }
        .onChange(of: reduceMotion) { _, _ in flight = nil }
    }

    private var mark: some View {
        Image(nsImage: BrandIcon.template)
            .resizable().scaledToFit().frame(width: 21, height: 16)
            .foregroundStyle(contrast == .increased ? Color.primary : Color.accentColor)
    }
}
