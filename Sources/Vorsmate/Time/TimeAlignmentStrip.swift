// [INPUT]: 当前编辑地区的实际日长、两地时区与同一绝对时刻。
// [OUTPUT]: 共用一根游标的两条时刻带；拖动、键盘和辅助功能都按真实分钟换算。
// [POS]: 时间对照专用控件。色带表达钟点，不推算日出日落，不读取位置。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

struct ClockBand {
    struct Tick {
        let position: Double
        let hour: Int
    }

    let ticks: [Tick]
    let gradient: Gradient

    init(day: LocalDayTimeline, zone: TimeZone) {
        // 以实际经过的分钟为轴，每个整点重新取时区偏移，允许夏令时跳过或重复同一钟点。
        let start = day.instant(at: 0)
        let span = day.lastMinute + 1
        var ticks: [Tick] = []
        var stops: [Gradient.Stop] = []
        var minute = 0.0
        while minute <= span {
            let instant = start.addingTimeInterval(minute * 60)
            let seconds = instant.timeIntervalSinceReferenceDate + Double(zone.secondsFromGMT(for: instant))
            let local = ((Int(seconds.rounded()) % 86400) + 86400) % 86400
            let location = min(1, minute / day.lastMinute)
            if local.isMultiple(of: 3600) && minute < span {
                ticks.append(Tick(position: location, hour: local / 3600))
            }
            stops.append(.init(color: Self.tint(hour: local / 3600), location: location))
            if minute == span { break }
            minute = min(span, minute + Double(3600 - (local % 3600)) / 60)
        }
        self.ticks = ticks
        gradient = Gradient(stops: stops)
    }

    private static func tint(hour: Int) -> Color {
        switch hour {
        case 0...3, 21...23: Color(red: 0.14, green: 0.19, blue: 0.32)
        case 4, 20: Color(red: 0.21, green: 0.29, blue: 0.44)
        case 5, 19: Color(red: 0.40, green: 0.44, blue: 0.59)
        case 6, 18: Color(red: 0.89, green: 0.66, blue: 0.45)
        case 7, 17: Color(red: 0.59, green: 0.69, blue: 0.80)
        case 8, 16: Color(red: 0.43, green: 0.62, blue: 0.79)
        default: Color(red: 0.27, green: 0.46, blue: 0.65)
        }
    }
}

struct TimeAlignmentStrip: View {
    let day: LocalDayTimeline
    let localZone: TimeZone
    let comparison: ComparisonZone
    let region: ClockRegion
    let value: TimeComparison
    @Binding var minute: Double
    let tracking: (Bool) -> Void
    @GestureState private var dragging = false
    @FocusState private var focused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    static func minute(at position: CGFloat, width: CGFloat, lastMinute: Double) -> Double {
        let ratio = min(1, max(0, (position - 4) / max(1, width - 8)))
        return (lastMinute * ratio).rounded()
    }

    private var label: String { "对齐\(region == .local ? "当地" : comparison.title)当天时间" }
    private var reading: String { "当地 \(value.local.time)，\(comparison.title) \(value.pacific.time)，\(value.dayLabel)" }

    var body: some View {
        HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 6) {
                Text("当地").frame(height: 20)
                Text(comparison.title).frame(height: 20)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 28, alignment: .leading)
            GeometryReader { proxy in
                let width = max(1, proxy.size.width - 8)
                let x = 4 + minute / day.lastMinute * width
                let local = ClockBand(day: day, zone: localZone)
                let other = ClockBand(day: day, zone: comparison.timeZone)
                Canvas { c, _ in
                    draw(local, in: &c, y: 4, width: width, cursor: x)
                    draw(other, in: &c, y: 30, width: width, cursor: x)
                    c.drawLayer { cursor in
                        cursor.addFilter(.shadow(color: .black.opacity(0.45), radius: 1.5, y: 1))
                        cursor.fill(
                            Path(roundedRect: CGRect(x: x - 1.5, y: 1, width: 3, height: 52), cornerRadius: 1.5),
                            with: .color(.white))
                        let dot = Path(ellipseIn: CGRect(x: x - 4, y: 23, width: 8, height: 8))
                        cursor.fill(dot, with: .color(.white))
                        cursor.fill(
                            Path(ellipseIn: CGRect(x: x - 2, y: 25, width: 4, height: 4)), with: .color(.accentColor))
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($dragging) { _, active, _ in active = true }
                        .onChanged { event in
                            focused = true
                            let next = Self.minute(
                                at: event.location.x, width: proxy.size.width, lastMinute: day.lastMinute)
                            if minute != next { minute = next }
                        })
            }
            .frame(height: 54)
            .focusable()
            .focused($focused)
            .onMoveCommand { direction in
                switch direction {
                case .left, .down: minute = max(0, minute.rounded() - 1)
                case .right, .up: minute = min(day.lastMinute, minute.rounded() + 1)
                default: break
                }
            }
        }
        .onChange(of: dragging) { _, active in tracking(active) }
        .help("拖动对齐两地钟点，方向键微调一分钟。色带按钟点变化，不代表实际日照。")
        .accessibilityRepresentation {
            Slider(value: $minute, in: 0...day.lastMinute, step: 1)
                .accessibilityLabel(label)
                .accessibilityValue(reading)
                .accessibilityIdentifier("time.slider")
        }
    }

    private func draw(_ band: ClockBand, in context: inout GraphicsContext, y: CGFloat, width: CGFloat, cursor: CGFloat)
    {
        let rect = CGRect(x: 4, y: y, width: width, height: 20)
        let mask = Path(roundedRect: rect, cornerRadius: 6)
        context.fill(
            mask,
            with: .linearGradient(
                band.gradient, startPoint: CGPoint(x: rect.minX, y: y), endPoint: CGPoint(x: rect.maxX, y: y)))
        let high = contrast == .increased
        context.stroke(mask, with: .color(.primary.opacity(high ? 0.55 : 0.10)), lineWidth: 1)
        for tick in band.ticks {
            let x = rect.minX + tick.position * width
            guard x > rect.minX + 3, x < rect.maxX - 3 else { continue }
            let point = CGPoint(x: x, y: y + 10)
            if tick.hour.isMultiple(of: 6), x > rect.minX + 8, x < rect.maxX - 8 {
                var ink = context
                ink.opacity = min(1, max(0, (abs(x - cursor) - 6) / 5))
                let text = Text(String(format: "%02d", tick.hour))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(tick.hour == 6 || tick.hour == 18 ? Color.black.opacity(0.84) : .white)
                ink.draw(text, at: point)
            } else {
                let size = high ? 2.0 : 1.5
                context.fill(
                    Path(ellipseIn: CGRect(x: x - size / 2, y: y + 10 - size / 2, width: size, height: size)),
                    with: .color(.white.opacity(high ? 0.96 : 0.60)))
            }
        }
    }
}
