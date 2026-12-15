// [INPUT]: 观测地天气代码、昼夜和当日最低、最高及当前温度。
// [OUTPUT]: 收起态温标和展开态的分层山景、随天气变化的天空。
// [POS]: 天气模块使用 Canvas 绘制静态山景、Core Animation 移动云层和降水，不触发取数。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateSystem

struct TemperatureRange: View {
    let low: Double
    let high: Double
    let position: Double

    static func fraction(_ value: Double, low: Double, high: Double) -> Double? {
        guard low.isFinite, high.isFinite, low < high, value >= low, value <= high else { return nil }
        return (value - low) / (high - low)
    }

    init?(_ reading: WeatherReading) {
        guard let low = reading.low, let high = reading.high,
            let position = Self.fraction(reading.temperature, low: low, high: high)
        else { return nil }
        self.low = low
        self.high = high
        self.position = position
    }

    var body: some View {
        HStack(spacing: 6) {
            Text("\(low, specifier: "%.0f")°")
            Capsule()
                .fill(
                    LinearGradient(colors: [.blue, .cyan, .yellow, .orange], startPoint: .leading, endPoint: .trailing)
                )
                .frame(width: 58, height: 5)
                .overlay(alignment: .leading) {
                    Circle().fill(.white).overlay(Circle().stroke(.black.opacity(0.50), lineWidth: 1))
                        .frame(width: 8, height: 8)
                        .offset(x: 50 * position)
                }
            Text("\(high, specifier: "%.0f")°")
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .foregroundStyle(.secondary)
    }
}

struct WeatherLandscape: View {
    let reading: WeatherReading
    let temperature: String
    let range: String?
    let stale: Bool
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var night: Bool { reading.daylight == false }
    private var clouds: Bool { reading.weatherCode > 0 }
    private var overcast: Bool { reading.weatherCode >= 3 }
    private var snow: Bool { (71...77).contains(reading.weatherCode) || (85...86).contains(reading.weatherCode) }
    private var rain: Bool {
        (51...67).contains(reading.weatherCode) || (80...82).contains(reading.weatherCode) || reading.weatherCode >= 95
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(temperature).font(.system(size: 35, weight: .medium, design: .rounded))
                    Text(reading.condition).font(.system(size: 14, weight: .medium))
                }
                if let range { Text(range).font(.system(size: 12, weight: .medium)) }
            }
            Spacer(minLength: 0)
            if stale {
                Text("上次数据").font(.callout.weight(.medium))
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(.black.opacity(0.55), in: Capsule())
            }
        }
        .foregroundStyle(.white)
        .monospacedDigit()
        .padding(.horizontal, 14)
        .frame(height: 86)
        .background {
            let moving = visible && !reduceMotion && !stale
            ZStack {
                sky
                if clouds {
                    WeatherLayers(night: night, rain: rain, snow: snow, moving: moving)
                        .frame(width: 166, height: 86)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                hills
            }.allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var sky: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let blue = Color(red: 0.16, green: 0.48, blue: 0.85)
            let dusk = Color(red: 0.20, green: 0.20, blue: 0.47)
            let slate = Color(red: 0.31, green: 0.39, blue: 0.52)
            let top = night ? dusk : overcast ? slate : blue
            let horizon = night ? Color.indigo : overcast ? Color.gray : Color.cyan
            let bounds = Path(CGRect(origin: .zero, size: size))
            context.fill(
                bounds,
                with: .linearGradient(
                    Gradient(colors: [top, horizon]), startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
            func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
                context.fill(
                    Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
            }
            if !overcast, let day = reading.daylight {
                if !day {
                    for i in 1...17 {
                        circle(
                            w - CGFloat(i * 79 % 149), CGFloat(i * 37 % 50), i.isMultiple(of: 4) ? 1.0 : 0.55,
                            .white.opacity(0.75))
                    }
                }
                let center = CGPoint(x: w - 56, y: 33)
                let light = day ? Color(red: 1, green: 0.88, blue: 0.48) : Color.white
                context.fill(
                    bounds,
                    with: .radialGradient(
                        Gradient(colors: [light.opacity(0.65), .clear]), center: center, startRadius: 10, endRadius: 52)
                )
                circle(center.x, center.y, day ? 16 : 12, light)
            }
        }
    }

    private var hills: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let bounds = Path(CGRect(origin: .zero, size: size))
            let ink = Color(red: 0.025, green: 0.10, blue: 0.24)
            for i in 0..<3 {
                var ridge = Path()
                let offset = CGFloat(i) * 11
                ridge.move(to: CGPoint(x: 0, y: h))
                ridge.addCurve(
                    to: CGPoint(x: w, y: 42 + offset),
                    control1: CGPoint(x: w * 0.63, y: 30 + offset * 4),
                    control2: CGPoint(x: w * 0.74, y: 98 - offset * 2))
                ridge.addLine(to: CGPoint(x: w, y: h))
                ridge.closeSubpath()
                context.fill(ridge, with: .color(ink.opacity(0.25 + 0.17 * Double(i))))
            }
            context.fill(
                bounds,
                with: .linearGradient(
                    Gradient(colors: [ink.opacity(contrast == .increased ? 0.94 : 0.70), .clear]),
                    startPoint: CGPoint(x: 76, y: 0), endPoint: CGPoint(x: w * 0.73, y: 0)))
        }
    }
}

// 只平移已经画好的图层，云和降水均不驱动整张天空逐帧重绘。
struct WeatherLayers: NSViewRepresentable, Equatable {
    let night: Bool
    let rain: Bool
    let snow: Bool
    let moving: Bool

    func makeNSView(context: Context) -> SkyView { SkyView(frame: .zero) }

    func updateNSView(_ view: SkyView, context: Context) {
        view.render(self)
    }

    final class SkyView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        private var style: WeatherLayers?

        func render(_ next: WeatherLayers) {
            guard next != style else { return }
            style = next
            wantsLayer = true
            guard let layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            layer.masksToBounds = true
            layer.sublayers = nil
            for i in 0..<3 {
                let x = [60.0, 151.0, 84.0][i]
                let y = [23.0, 31.0, 44.0][i]
                var cloud = Path()
                cloud.addRoundedRect(
                    in: CGRect(x: x - 24, y: y, width: 51, height: 10), cornerSize: CGSize(width: 5, height: 5))
                cloud.addEllipse(in: CGRect(x: x - 13, y: y - 9, width: 21, height: 18))
                cloud.addEllipse(in: CGRect(x: x + 2, y: y - 5, width: 17, height: 14))
                let bank = CAShapeLayer()
                bank.path = cloud.cgPath
                bank.fillColor = NSColor.white.withAlphaComponent((next.night ? 0.12 : 0.35) + 0.15 * Double(i)).cgColor
                layer.addSublayer(bank)
                if next.moving {
                    let drift = CABasicAnimation(keyPath: "transform.translation.x")
                    drift.fromValue = -10
                    drift.toValue = 10
                    drift.duration = 3.5 + Double(i)
                    drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    drift.autoreverses = true
                    drift.repeatCount = .infinity
                    bank.add(drift, forKey: "drift")
                }
            }
            guard next.rain || next.snow else { return }
            // 上下两份相同的雨雪图案，相隔一个画面高度，首尾连续。
            let drops = CAShapeLayer()
            var path = Path()
            for i in 0..<84 {
                let x = CGFloat(164 - (i % 42 * 67) % 157)
                let y = CGFloat(i % 42 * 47 % 86 - (i < 42 ? 86 : 0))
                if next.snow {
                    path.addEllipse(in: CGRect(x: x, y: y, width: 2.3, height: 2.3))
                } else {
                    path.move(to: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x - 2, y: y + 5))
                }
            }
            drops.path = path.cgPath
            drops.fillColor = next.snow ? NSColor.white.withAlphaComponent(0.8).cgColor : nil
            drops.strokeColor = next.snow ? nil : NSColor.white.withAlphaComponent(0.55).cgColor
            layer.addSublayer(drops)
            if next.moving {
                let fall = CABasicAnimation(keyPath: "transform.translation.y")
                fall.fromValue = 0
                fall.toValue = 86
                fall.duration = next.snow ? 6 : 1.2
                fall.repeatCount = .infinity
                fall.timingFunction = CAMediaTimingFunction(name: .linear)
                drops.add(fall, forKey: "precipitation")
            }
        }
    }
}
