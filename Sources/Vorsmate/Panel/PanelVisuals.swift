// [INPUT]: 额度读数、风扇实测比例和系统外观。
// [OUTPUT]: 按剩余比例连续变色的额度条与双环、低余量数字提示、叶片和轴心镂空、仅在悬停时转动的单色风扇。
// [POS]: 只把已有数据映射到视觉状态，不访问设备或触发读数。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

enum PanelPalette {
    // 色标与刷新频率、额度周期无关。节点间平滑插值，避免读数在边界附近波动时反复跳色。
    static func quotaRGB(fraction: Double, dark: Bool) -> SIMD3<Double> {
        let red = dark ? SIMD3(0.96, 0.42, 0.39) : SIMD3(0.80, 0.26, 0.25)
        let amber = dark ? SIMD3(0.88, 0.66, 0.32) : SIMD3(0.74, 0.49, 0.12)
        let leaf = dark ? SIMD3(0.47, 0.73, 0.46) : SIMD3(0.29, 0.55, 0.29)
        let green = dark ? SIMD3(0.27, 0.76, 0.53) : SIMD3(0.11, 0.55, 0.34)

        func blend(_ a: SIMD3<Double>, _ b: SIMD3<Double>, from: Double, to: Double) -> SIMD3<Double> {
            let t = min(1, max(0, (fraction - from) / (to - from)))
            return a + (b - a) * (t * t * (3 - 2 * t))
        }
        if fraction < 0.28 { return blend(red, amber, from: 0.10, to: 0.28) }
        if fraction < 0.50 { return blend(amber, leaf, from: 0.28, to: 0.50) }
        return blend(leaf, green, from: 0.50, to: 0.90)
    }

    static func quotaText(fraction: Double?) -> Color {
        guard let fraction else { return .secondary }
        return fraction <= 0.10 ? .red : .primary
    }
}

// 颜色和长度共用同一份插值。数字始终独立显示本次真实读数。
struct QuotaFill: View, Animatable {
    enum Form { case bar, ring }
    let form: Form
    nonisolated var fraction: Double
    nonisolated var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let rgb = PanelPalette.quotaRGB(fraction: fraction, dark: scheme == .dark)
        let tint = Color(red: rgb.x, green: rgb.y, blue: rgb.z)
        Group {
            switch form {
            case .bar:
                GeometryReader { proxy in
                    Capsule().fill(tint).frame(width: proxy.size.width * fraction)
                }
            case .ring:
                Circle().trim(from: 0, to: fraction)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .contrast(contrast == .increased ? 1.3 : 1)
        .transaction { $0.animation = nil }
    }
}

extension EnvironmentValues {
    @Entry var panelFanSpeed: Double = 0
}

struct PanelRotor: NSViewRepresentable {
    let speed: Double
    let size: CGFloat

    // 仅用于示意。多风扇按各自额定范围比较，不使用目标档位。
    static func speed(for fans: [FanReading]) -> Double {
        let fraction =
            fans.compactMap { fan -> Double? in
                guard fan.hasValidRange, fan.actualRPM.isFinite, fan.actualRPM > 0 else { return nil }
                return min(1, fan.actualRPM / fan.maximumRPM)
            }.max() ?? 0
        return fraction > 0 ? 0.1 + 0.7 * fraction : 0
    }

    static func hoverSpeed(measured: Double, hovering: Bool, reduceMotion: Bool) -> Double {
        guard hovering && !reduceMotion else { return 0 }
        // 设置列表和菜单栏不读取风扇。悬停动作只标识入口，实际转速以数值为准。
        return measured > 0 ? measured : 0.38
    }

    struct Phase {
        var start: TimeInterval = CACurrentMediaTime()
        var turns: Double = 0

        func rotation(at time: TimeInterval, speed: Double) -> Double {
            (turns + max(0, time - start) * speed).truncatingRemainder(dividingBy: 1)
        }

        mutating func rebase(at time: TimeInterval, previousSpeed: Double) {
            turns = rotation(at: time, speed: previousSpeed)
            start = time
        }
    }

    func makeNSView(context: Context) -> RotorView {
        RotorView(frame: .zero)
    }

    func updateNSView(_ view: RotorView, context: Context) {
        view.update(speed: speed)
    }

    static func dismantleNSView(_ view: RotorView, coordinator: ()) {
        view.update(speed: 0)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RotorView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }

    // 先画一片后掠叶，两端落在轴环上，再绕同一轴心复制四份。
    // 叶根保持开放，与圆环共用一段边界，缩小时不会叠成实心块。
    static func outline(in bounds: CGRect) -> CGPath {
        let root: CGFloat = 1.46
        let blade = CGMutablePath()
        blade.move(to: CGPoint(x: -root, y: -root))
        blade.addCurve(
            to: CGPoint(x: 0.3, y: -8.4),
            control1: CGPoint(x: -2.2, y: -3.9), control2: CGPoint(x: -1.65, y: -6.77))
        blade.addCurve(
            to: CGPoint(x: 6.2, y: -4.85),
            control1: CGPoint(x: 2.4, y: -9.7), control2: CGPoint(x: 6.6, y: -7.12))
        blade.addCurve(
            to: CGPoint(x: root, y: -root),
            control1: CGPoint(x: 5.84, y: -3.0), control2: CGPoint(x: 3.01, y: -4.02))

        let scale = min(bounds.width, bounds.height) / PanelIconStroke.grid
        let center = CGAffineTransform(translationX: bounds.midX, y: bounds.midY).scaledBy(x: scale, y: scale)
        let result = CGMutablePath()
        let radius = root * sqrt(2)
        result.addEllipse(in: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius), transform: center)
        for index in 0..<4 {
            result.addPath(blade, transform: center.rotated(by: CGFloat(index) * .pi / 2))
        }
        return result
    }

    final class RotorView: NSView {
        private let rotor = CAShapeLayer()
        private var phase = Phase()
        private var speed = 0.0

        override init(frame: CGRect) {
            super.init(frame: frame)
            wantsLayer = true
            rotor.fillColor = nil
            rotor.lineCap = .round
            rotor.lineJoin = .round
            updateTint()
            layer?.addSublayer(rotor)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            needsLayout = true
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateTint()
        }

        private func updateTint() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                rotor.strokeColor = NSColor.labelColor.cgColor
            }
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            rotor.bounds = bounds
            rotor.position = CGPoint(x: bounds.midX, y: bounds.midY)
            rotor.path = PanelRotor.outline(in: bounds)
            rotor.lineWidth = PanelIconStroke.regular * min(bounds.width, bounds.height) / PanelIconStroke.grid
            rotor.contentsScale = window?.backingScaleFactor ?? 2
            CATransaction.commit()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func update(speed next: Double) {
            guard speed != next else { return }
            phase.rebase(at: CACurrentMediaTime(), previousSpeed: speed)
            speed = next
            rotor.removeAnimation(forKey: "rotation")
            guard next > 0 else {
                phase = Phase()
                return
            }
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = phase.turns * 2 * Double.pi
            spin.byValue = 2 * Double.pi
            spin.duration = 1 / next
            spin.repeatCount = .infinity
            spin.timingFunction = CAMediaTimingFunction(name: .linear)
            rotor.add(spin, forKey: "rotation")
        }
    }
}
