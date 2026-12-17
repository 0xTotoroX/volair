// [INPUT]: 功能符号、插件悬停区域、时间对照读数及系统减少动态效果偏好。
// [OUTPUT]: 共用描边规格、单次图标动画与精确复位、固定边界内的单色线稿和悬停反馈。
// [POS]: 总览与模块列表共用的矢量图形。只绘制已有读数，交互动画不表示设备活动。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

extension EnvironmentValues {
    @Entry var panelClockReading: ClockReading? = nil
    @Entry var panelIconHoverStart: Date? = nil
}

// 统一设计坐标。紧邻的平行笔画适当收细，保留柱心和柱间空隙。
enum PanelIconStroke {
    static let grid: CGFloat = 20
    static let regular: CGFloat = 1.6
    static let compact: CGFloat = 1.4
}

enum PanelGlyphKind: CaseIterable {
    case clock, weather, speaker, mic, keyboard, quota, gauge, capture, sun
    case markets, remote, tasks, shutdown, shield, drive, cleanup, drag, cover, close, photo, widgets

    // 圆形表盘和方形轮廓的视觉重量不同，中心与点击区域保持不变。
    var scale: CGFloat {
        switch self {
        case .keyboard, .speaker, .weather, .capture, .quota: 1.10
        default: 1
        }
    }

    init?(symbol: String) {
        switch symbol {
        case PluginID.time.symbol: self = .clock
        case PluginID.weather.symbol: self = .weather
        case PluginID.audioOutput.symbol: self = .speaker
        case PluginID.audioInput.symbol: self = .mic
        case PluginID.inputSource.symbol: self = .keyboard
        case PluginID.agentQuota.symbol: self = .quota
        case PluginID.antigravity.symbol: self = .gauge
        case PluginID.translate.symbol: self = .capture
        case PluginID.keepAwake.symbol: self = .sun
        case PluginID.markets.symbol: self = .markets
        case PluginID.remote.symbol: self = .remote
        case PluginID.tasks.symbol: self = .tasks
        case PluginID.quickShutdown.symbol: self = .shutdown
        case PluginID.unattendedAuth.symbol: self = .shield
        case PluginID.openList.symbol: self = .drive
        case PluginID.moleCleanup.symbol: self = .cleanup
        case PluginID.windowDrag.symbol: self = .drag
        case PluginID.coverArchive.symbol: self = .cover
        case PluginID.widgets.symbol: self = .widgets
        case PluginID.imageHost.symbol: self = .photo
        case PluginID.missionControlClose.symbol: self = .close
        default: return nil
        }
    }
}

// 悬停区包括标题、读数、右侧操作和展开内容。仅图标订阅时间，宿主不逐帧刷新。

private struct PanelIconHoverRegion: ViewModifier {
    @State private var start: Date?

    func body(content: Content) -> some View {
        content
            .environment(\.panelIconHoverStart, start)
            .background {
                IconTrackingArea { inside in
                    if inside != (start != nil) { start = inside ? .now : nil }
                }
                .accessibilityHidden(true)
            }
            .onDisappear { start = nil }
    }
}

// 菜单栏弹层可能没有键盘焦点。只跟踪滚动视口中可见的那部分，不接管按钮和拖动。
private struct IconTrackingArea: NSViewRepresentable {
    let hover: (Bool) -> Void
    func makeNSView(context: Context) -> IconTrackingView { IconTrackingView(frame: .zero) }
    func updateNSView(_ view: IconTrackingView, context: Context) { view.hover = hover }
    static func dismantleNSView(_ view: IconTrackingView, coordinator: ()) { view.hover = nil }
}

final class IconTrackingView: NSView {
    var hover: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self,
                userInfo: nil))
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func mouseEntered(with event: NSEvent) { hover?(true) }
    override func mouseExited(with event: NSEvent) { hover?(false) }
}

extension View {
    func panelIconHoverRegion() -> some View { modifier(PanelIconHoverRegion()) }
}

// 动画只占用图标的刷新周期。最后一帧由终态明确绘制，不依赖系统刚好在终点采样。
struct IconRun<Frame: View>: View {
    let start: Date
    let duration: TimeInterval
    @ViewBuilder let frame: (Double) -> Frame
    @State private var finished: Date?

    var body: some View {
        Group {
            if finished == start {
                frame(1)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { tick in
                    frame(min(1, max(0, tick.date.timeIntervalSince(start) / duration)))
                }
            }
        }
        .task(id: start) {
            let remaining = start.addingTimeInterval(duration).timeIntervalSinceNow
            if remaining > 0 {
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            }
            if !Task.isCancelled { finished = start }
        }
    }
}

struct PanelIconMotion<Content: View>: View {
    @Environment(\.panelIconHoverStart) private var start
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewBuilder let frame: (Double) -> Content

    // 每轮动作之间短暂停顿。移开时直接撤下时间线，避免旧图标继续动。
    static func progress(since start: Date, at now: Date) -> Double {
        let elapsed = max(0, now.timeIntervalSince(start))
        return min(1, elapsed.truncatingRemainder(dividingBy: 1.38) / 1.06)
    }

    var body: some View {
        if let start, !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                frame(Self.progress(since: start, at: tick.date))
            }
        } else {
            frame(0)
        }
    }
}

struct PanelCategoryIcon: View {
    let category: PluginCategory
    var body: some View {
        PanelIconMotion { progress in
            let pulse = PanelGlyph.pulse(progress)
            switch category {
            case .tasks:
                PanelGlyph(kind: .tasks, progress: progress).frame(width: 15, height: 15)
            case .information:
                Image(systemName: category.symbol).offset(y: -1.6 * pulse)
            case .tools:
                Image(systemName: category.symbol).rotationEffect(.degrees(-15 * pulse))
            case .system:
                Image(systemName: category.symbol).rotationEffect(.degrees(36 * pulse))
            }
        }
        .font(.system(size: 13, weight: .medium))
        .frame(width: 16, height: 16)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct PanelGlyph: View {
    let kind: PanelGlyphKind
    let progress: Double
    @Environment(\.panelClockReading) private var time

    // 正弦包络让首尾保持相同轮廓。相邻笔画错开少许，外框始终不动。
    static func pulse(_ progress: Double, delay: Double = 0) -> Double {
        let t = (progress - delay) / 0.68
        guard t > 0, t < 1 else { return 0 }
        return pow(sin(t * .pi), 2)
    }

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / PanelIconStroke.grid, y: size.height / PanelIconStroke.grid)
            let pulse = Self.pulse(progress, delay: 0.12)
            func stroke(_ path: Path, width: CGFloat = PanelIconStroke.regular, opacity: Double = 1) {
                var pen = context
                pen.opacity = opacity
                pen.stroke(
                    path, with: .foreground, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            func line(
                _ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ dy: CGFloat, width: CGFloat = PanelIconStroke.regular
            ) {
                var path = Path()
                path.move(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x + dx, y: y + dy))
                stroke(path, width: width)
            }
            func radial(_ angle: Double, from: CGFloat, to: CGFloat, width: CGFloat = PanelIconStroke.regular) {
                let x = sin(angle)
                let y = -cos(angle)
                line(10 + x * from, 10 + y * from, x * (to - from), y * (to - from), width: width)
            }
            func ring(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            func polyline(_ points: (CGFloat, CGFloat)...) {
                var p = Path()
                p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                stroke(p)
            }
            switch kind {
            case .clock:
                stroke(ring(10, 10, 8.9))
                let minute = Double(time?.minute ?? 0) / 60
                radial((Double((time?.hour ?? 9) % 12) + minute) * .pi / 6, from: 0, to: 4.1)
                radial(minute * 2 * .pi, from: 0, to: 6.1)
                // 保留读数，悬停时沿表盘扫过一段短弧。
                if pulse > 0 {
                    var arc = Path()
                    arc.addArc(
                        center: CGPoint(x: 10, y: 10), radius: 6.5,
                        startAngle: .degrees(-135 + progress * 200),
                        endAngle: .degrees(-135 + progress * 200 + pulse * 85), clockwise: false)
                    stroke(arc, width: 1.45, opacity: pulse)
                }
            case .weather:
                var sun = context
                sun.translateBy(x: 13.5, y: 7.2 - 0.7 * pulse)
                sun.rotate(by: .degrees(17 * pulse))
                var rays = ring(0, 0, 3.25)
                for i in 0..<8 {
                    let angle = Double(i) * .pi / 4
                    rays.move(to: CGPoint(x: cos(angle) * 5, y: sin(angle) * 5))
                    rays.addLine(to: CGPoint(x: cos(angle) * 5.85, y: sin(angle) * 5.85))
                }
                sun.stroke(rays, with: .foreground, style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
                var cloud = Path()
                cloud.move(to: CGPoint(x: 4, y: 17.5))
                cloud.addCurve(
                    to: CGPoint(x: 3.6, y: 11.6), control1: CGPoint(x: 0, y: 17.5), control2: CGPoint(x: 0, y: 12))
                cloud.addCurve(
                    to: CGPoint(x: 13, y: 11), control1: CGPoint(x: 4, y: 5.6), control2: CGPoint(x: 12, y: 5.4))
                cloud.addCurve(
                    to: CGPoint(x: 13, y: 17.5), control1: CGPoint(x: 17.6, y: 11), control2: CGPoint(x: 17.6, y: 17.5))
                cloud.closeSubpath()
                context.translateBy(x: 1.45 * pulse, y: 0)
                context.blendMode = .clear
                context.fill(cloud, with: .foreground)
                context.blendMode = .normal
                stroke(cloud)
            case .speaker:
                var cone = Path()
                cone.addLines([
                    CGPoint(x: 1, y: 7), CGPoint(x: 4.5, y: 7), CGPoint(x: 9, y: 3), CGPoint(x: 9, y: 17),
                    CGPoint(x: 4.5, y: 13), CGPoint(x: 1, y: 13),
                ])
                cone.closeSubpath()
                stroke(cone)
                for i in 0...1 {
                    let wave = Self.pulse(progress, delay: 0.28 * Double(i))
                    var arc = Path()
                    arc.addArc(
                        center: CGPoint(x: 8, y: 10), radius: 5.5 + 4 * Double(i) + wave, startAngle: .degrees(-35),
                        endAngle: .degrees(35), clockwise: false)
                    stroke(arc, width: 1.5 + 0.45 * wave, opacity: 0.78 + 0.22 * wave)
                }
            case .mic:
                let capsule = Path(roundedRect: CGRect(x: 6.9, y: 1.1, width: 6.2, height: 11.1), cornerRadius: 3.1)
                stroke(capsule)
                var cradle = Path()
                cradle.move(to: CGPoint(x: 4, y: 8.6))
                cradle.addArc(
                    center: CGPoint(x: 10, y: 9.3), radius: 6, startAngle: .degrees(180), endAngle: .zero,
                    clockwise: true)
                cradle.addLine(to: CGPoint(x: 16, y: 8.6))
                stroke(cradle)
                line(10, 15.3, 0, 3.5)
                line(7, 18.8, 6, 0)
                if pulse > 0 {
                    let level = CGRect(x: 8.55, y: 10.5 - 7.6 * pulse, width: 2.9, height: 7.6 * pulse)
                    context.fill(Path(roundedRect: level, cornerRadius: 1.45), with: .foreground)
                }
            case .keyboard:
                stroke(Path(roundedRect: CGRect(x: 0.9, y: 4, width: 18.2, height: 12), cornerRadius: 2))
                for column in 0..<5 {
                    let hit = Self.pulse(progress, delay: Double(column) * 0.075)
                    let x = 3.6 + 3.2 * Double(column)
                    for y in [7.2, 10.1] {
                        context.fill(ring(x, y + hit * 0.8, 0.82 + hit * 0.48), with: .foreground)
                    }
                }
                line(7, 13, 6, 0, width: 1.4 + 0.6 * pulse)
            case .quota:
                for i in 0..<3 {
                    let height = 6.5 + 4 * Double(i) + (i == 2 ? -2 : 3) * Self.pulse(progress, delay: 0.15 * Double(i))
                    let bar = CGRect(x: 1.8 + 6.4 * Double(i), y: 17.5 - height, width: 3.6, height: height)
                    stroke(Path(roundedRect: bar, cornerRadius: 0.95), width: PanelIconStroke.compact)
                }
            case .gauge:
                stroke(ring(10, 10, 8.9))
                for i in -2...2 { radial(Double(i) * .pi / 5, from: 6, to: 6.5, width: 1.25) }
                line(10, 11.6, sin(0.67 * pulse) * 6, -cos(0.67 * pulse) * 6)
                context.fill(ring(10, 11.6, 1.5), with: .foreground)
            case .capture:
                for _ in 0..<4 {
                    var corner = Path()
                    corner.move(to: CGPoint(x: 1.7, y: 6.5))
                    corner.addQuadCurve(to: CGPoint(x: 6.5, y: 1.7), control: CGPoint(x: 1.7, y: 1.7))
                    stroke(corner)
                    context.translateBy(x: 20, y: 0)
                    context.rotate(by: .degrees(90))
                }
                var scan = Path()
                let y = 4 + progress * 12
                scan.addLines([CGPoint(x: 4, y: y), CGPoint(x: 16, y: y)])
                stroke(scan, width: 1.3, opacity: pulse)
            case .markets:
                polyline((1.5, 2.8), (1.5, 17.7), (18.5, 17.7))
                let peak = 8.3 - 2.2 * Self.pulse(progress, delay: 0.02)
                let end = 5.9 - 3.25 * Self.pulse(progress, delay: 0.25)
                polyline((4.5, 12.9), (9, peak), (12.2, 10.2), (18.2, end))
                polyline((14.7, end), (18.2, end), (18.2, end + 3.5))
            case .tasks:
                for i in 0..<3 {
                    let y = 4.0 + 6.0 * Double(i)
                    let hit = Self.pulse(progress, delay: Double(i) * 0.145)
                    stroke(ring(3.1, y, 1.65), width: 1.4)
                    line(8, y, 10 - 4.2 * hit, 0, width: 1.7)
                    if hit > 0 { context.fill(ring(3.1, y, 1.6 * hit), with: .foreground) }
                }
            case .remote:
                stroke(Path(roundedRect: CGRect(x: 5.2, y: 1, width: 9.6, height: 18), cornerRadius: 3.1))
                stroke(ring(10, 6.1, 2.65), width: 1.3)
                context.fill(ring(10, 6.1, 0.65 + 1.25 * pulse), with: .foreground)
                for i in 0...1 {
                    let dot = Self.pulse(progress, delay: 0.28 * Double(i))
                    context.fill(ring(8.35 + 3.3 * Double(i), 11.6, 0.83 + 0.55 * dot), with: .foreground)
                }
                line(8.5, 15.2, 3, 0, width: 1.3)
            case .shutdown:
                let y = 11.7 + 3.3 * pulse
                var disk = Path()
                disk.addArc(
                    center: CGPoint(x: 10, y: y), radius: 4.6, startAngle: .degrees(180), endAngle: .degrees(360),
                    clockwise: false)
                var sky = context
                sky.clip(to: Path(CGRect(x: 0, y: 0, width: 20, height: 12)))
                sky.stroke(disk, with: .foreground, lineWidth: 1.55)
                for i in -1...1 {
                    let a = Double(i) * 0.88
                    line(10 + sin(a) * 6.8, y - cos(a) * 6.8, 1.5 * sin(a), -1.5 * cos(a), width: 1.45)
                }
                line(1.1, 12.1, 17.8, 0)
                line(4, 15.3, 12, 0, width: 1.35)
                line(7, 18.1, 6, 0, width: 1.25)
            case .shield:
                var shield = Path()
                shield.addLines([CGPoint(x: 10, y: 1.2), CGPoint(x: 17.4, y: 4.1), CGPoint(x: 17.4, y: 9.2)])
                shield.addCurve(
                    to: CGPoint(x: 10, y: 18.8), control1: CGPoint(x: 17.4, y: 14.2),
                    control2: CGPoint(x: 13.2, y: 17.2))
                shield.addCurve(
                    to: CGPoint(x: 2.6, y: 9.2), control1: CGPoint(x: 6.8, y: 17.2), control2: CGPoint(x: 2.6, y: 14.2))
                shield.addLine(to: CGPoint(x: 2.6, y: 4.1))
                shield.closeSubpath()
                stroke(shield)
                // 只在闭合的锁孔内移动高光，不模拟授权状态的改变。
                var shackle = Path()
                shackle.move(to: .init(x: 8, y: 9))
                shackle.addLine(to: .init(x: 8, y: 7.6))
                shackle.addArc(
                    center: .init(x: 10, y: 7.6), radius: 2, startAngle: .degrees(180), endAngle: .degrees(360),
                    clockwise: false)
                shackle.addLine(to: .init(x: 12, y: 9))
                stroke(shackle, width: 1.3)
                let lock = Path(roundedRect: CGRect(x: 6.5, y: 8.7, width: 7, height: 5.4), cornerRadius: 1.3)
                context.fill(lock, with: .foreground)
                context.clip(to: lock)
                context.blendMode = .destinationOut
                line(4 + progress * 15, 8, -3, 7, width: 2.1)
            case .drive, .cleanup:
                stroke(Path(roundedRect: CGRect(x: 1.3, y: 3.4, width: 17.4, height: 9.4), cornerRadius: 2.6))
                let x = 4.8 + 6.5 * pulse
                if kind == .cleanup {
                    let sweep = 3.4 * pulse
                    line(3.8 + sweep, 16.2, 10.8 - sweep * 1.7, 0, width: 1.5)
                    line(8.4, 18.5, 3.2, 0, width: 1.15)
                    line(x, 6.1, -1.35, 3.9, width: 1.8)
                } else {
                    line(4.1, 8.2, 3.3 + 4 * pulse, 0, width: 1.45)
                    line(10, 12.8, 0, 3.8, width: 1.35)
                    line(3, 16.6, 14, 0, width: 1.35)
                    context.fill(ring(10, 16.6, 1.8), with: .foreground)
                }
                context.fill(ring(15.1, 8.2, 1 + 0.6 * pulse), with: .foreground)
            case .drag:
                for _ in 0..<4 {
                    let edge = 2.7 - 1.65 * pulse
                    polyline((7.4, edge + 2.4), (10, edge), (12.6, edge + 2.4))
                    line(10, edge, 0, 10 - edge)
                    context.translateBy(x: 20, y: 0)
                    context.rotate(by: .degrees(90))
                }
            case .widgets:
                for y: CGFloat in [2.5, 11.5] {
                    stroke(Path(roundedRect: CGRect(x: 1.5, y: y, width: 17, height: 6), cornerRadius: 2))
                    line(5, y + 3, 3 + 6 * pulse, 0, width: PanelIconStroke.compact)
                }
            case .photo:
                let lift = CGFloat(pulse) * 1.6
                stroke(Path(roundedRect: CGRect(x: 2, y: 3.2, width: 16, height: 13.6), cornerRadius: 2.4))
                stroke(ring(6.3 + lift, 7.7 - lift * 0.45, 1.2), width: PanelIconStroke.compact)
                polyline((2.4, 14.2), (6.7, 10.9), (9.3, 13), (13.3, 8.8 - lift), (17.8, 13.6 - lift))
            case .cover:
                for i in 0..<3 {
                    let delta = Self.pulse(progress, delay: Double(i) * 0.15)
                    line(1.7, 5.4 + 3.25 * Double(i), (i == 2 ? 4.3 : 7.0) - 3.2 * delta, 0, width: 1.5)
                }
                context.translateBy(x: 0, y: -1.65 * pulse)
                stroke(Path(ellipseIn: CGRect(x: 8, y: 13, width: 5.1, height: 4.5)))
                var note = Path()
                note.addLines([CGPoint(x: 13.1, y: 15), CGPoint(x: 13.1, y: 3.1)])
                note.addQuadCurve(to: CGPoint(x: 18, y: 8), control: CGPoint(x: 18, y: 3.5))
                stroke(note)
            case .close:
                var window = Path()
                window.addLines([CGPoint(x: 3.4, y: 8.1), CGPoint(x: 3.4, y: 4)])
                window.addQuadCurve(to: CGPoint(x: 5, y: 2.4), control: CGPoint(x: 3.4, y: 2.4))
                window.addLine(to: CGPoint(x: 16.5, y: 2.4))
                window.addQuadCurve(to: CGPoint(x: 18.2, y: 4), control: CGPoint(x: 18.2, y: 2.4))
                window.addLine(to: CGPoint(x: 18.2, y: 13.2))
                window.addQuadCurve(to: CGPoint(x: 16.5, y: 14.9), control: CGPoint(x: 18.2, y: 14.9))
                window.addLine(to: CGPoint(x: 11.6, y: 14.9))
                stroke(window)
                stroke(ring(5.6, 14.5, 4.0), width: 1.4)
                context.translateBy(x: 5.6, y: 14.5)
                context.rotate(by: .degrees(60 * pulse))
                line(-1.3, -1.3, 2.6, 2.6, width: 1.3)
                line(-1.3, 1.3, 2.6, -2.6, width: 1.3)
            case .sun:
                stroke(ring(10, 10, 4.6))
                for i in 0..<8 {
                    radial(
                        (Double(i) + progress * progress * (3 - 2 * progress)) * .pi / 4, from: 7.5, to: 9.1,
                        width: 1.45)
                }
            }
        }.allowsHitTesting(false)
    }
}
