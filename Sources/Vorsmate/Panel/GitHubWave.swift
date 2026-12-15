// [INPUT]: Resources/mark-github.svg（Primer Octicons，见 LICENSES/Octicons-MIT.txt）、单次悬停进度。
// [OUTPUT]: 外圈与头部固定，仅左下触手沿原轮廓抬起、轻摆和复位。
// [POS]: 三种入口共用 16 点坐标。仅画交互反馈，不读取或模拟贡献数据。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI

struct GitHubWave: Shape {
    static let duration: TimeInterval = 0.94
    let progress: Double

    // 使用同一个轮廓绘制整段动作，避免图像整体缩放或位移。
    static func pose(_ t: Double) -> (lift: Double, bend: Double) {
        func ease(_ a: Double, _ b: Double) -> Double {
            let u = min(1, max(0, (t - a) / (b - a)))
            return 0.5 - 0.5 * cos(.pi * u)
        }
        let retract = ease(0.405, 0.57)
        let last = ease(0.57, 0.698)
        let rest = ease(0.698, 1)
        let lift = ease(0, 0.25) - 0.03 * retract + 0.03 * last - rest
        let bend = ease(0.25, 0.405) - 0.96 * retract + 0.75 * last - 0.79 * rest
        return (lift, bend)
    }

    func path(in rect: CGRect) -> Path {
        let (lift, d) = Self.pose(progress)
        var p = Path()
        func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            p.addCurve(to: .init(x: x, y: y), control1: .init(x: x1, y: y1), control2: .init(x: x2, y: y2))
        }
        p.move(to: .init(x: 6.766, y: 11.328))
        curve(4.703, 11.078, 3.25, 9.594, 3.25, 7.672)
        curve(3.25, 6.891, 3.531, 6.047, 4, 5.484)
        curve(3.797, 4.969, 3.828, 3.875, 4.063, 3.422)
        curve(4.688, 3.344, 5.531, 3.672, 6.031, 4.125)
        curve(6.625, 3.938, 7.25, 3.844, 8.016, 3.844)
        curve(8.781, 3.844, 9.406, 3.938, 9.969, 4.109)
        curve(10.453, 3.672, 11.313, 3.344, 11.938, 3.422)
        curve(12.156, 3.844, 12.188, 4.937, 11.984, 5.469)
        curve(12.484, 6.062, 12.75, 6.859, 12.75, 7.672)
        curve(12.75, 9.594, 11.297, 11.047, 9.203, 11.312)
        curve(9.734, 11.656, 10.093, 12.406, 10.093, 13.266)
        p.addLine(to: .init(x: 10.093, y: 14.891))
        curve(10.093, 15.359, 10.484, 15.625, 10.953, 15.438)
        curve(13.781, 14.359, 16, 11.53, 16, 8.03)
        curve(16, 3.61, 12.406, 0, 7.984, 0)
        curve(3.563, 0, 0, 3.61, 0, 8.031)
        curve(0, 11.36, 2.06, 14.31, 5.172, 15.453)
        curve(5.594, 15.609, 6, 15.328, 6, 14.906)
        p.addLine(to: .init(x: 6, y: 13.656))

        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * lift }
        curve(
            mix(5.781, 5.65), mix(13.75, 13.78), mix(5.5, 5.21), mix(13.812, 13.79), mix(5.25, 4.87), mix(13.812, 13.72)
        )
        curve(
            mix(4.219, 3.27), mix(13.812, 13.45), mix(3.61, 2.36), mix(13.25, 12.56), mix(3.172, 1.8 + 0.10 * d),
            mix(12.203, 11.18))
        curve(
            mix(3, 1.53 + 0.26 * d), mix(11.781, 10.53), mix(2.812, 1.26 + 0.5 * d), mix(11.531, 9.92),
            mix(2.453, 1.16 + 0.67 * d), mix(11.484, 9.24 - 0.31 * d))
        curve(
            mix(2.266, 0.98 + 0.84 * d), mix(11.469, 8.58 - 0.4 * d), mix(2.203, 0.93 + 0.97 * d),
            mix(11.391, 8.15 - 0.25 * d), mix(2.203, 1.15 + 0.94 * d), mix(11.297, 8.02 - 0.13 * d))
        curve(
            mix(2.203, 1.38 + 0.94 * d), mix(11.109, 7.87 - 0.02 * d), mix(2.516, 1.89 + 0.64 * d),
            mix(10.969, 8.21 + 0.12 * d), mix(2.828, 2.09 + 0.49 * d), mix(10.969, 8.95 - 0.14 * d))
        curve(
            mix(3.281, 2.28 + 0.48 * d), mix(10.969, 9.65), mix(3.672, 2.51 + 0.26 * d), mix(11.25, 10.46),
            mix(4.078, 3.18 + 0.12 * d), mix(11.829, 11.28))
        curve(mix(4.391, 3.78), mix(12.281, 12.02), mix(4.718, 4.34), mix(12.484, 12.44), 5.109, 12.484)
        curve(5.5, 12.484, 5.75, 12.344, 6.109, 11.984)
        curve(6.375, 11.719, 6.579, 11.484, 6.766, 11.328)
        p.closeSubpath()
        return p.applying(
            CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 16, y: rect.height / 16))
    }
}
