// [INPUT]: 面板可见状态、单项展开绑定、交互保护回调、系统时钟／时区变化与 TimeComparison。
// [OUTPUT]: 悬停时扫过表盘的单色图标、可用遥控器展开的两地时间摘要与同步指针表盘，原地展开双时钟、并排日期、对比时区切换与共享游标的双时区刻度，关闭面板恢复现在。
// [POS]: 信息页复用标准摘要和单层内联卡片，按模块顺序展示。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

struct TimeComparisonView: View {
    @Binding var isExpanded: Bool
    let panelVisible: Bool
    var protectInteraction: (Bool) -> Void = { _ in }

    @AppStorage("vorsmate.time.comparisonZone") private var comparisonZoneRaw = ComparisonZone.pacific.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedDate: Date?
    @State private var editingRegion = ClockRegion.local
    @State private var localTimeZone = TimeZone.current
    @FocusState private var dateFocused: Bool
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding

    private var comparisonZone: ComparisonZone {
        ComparisonZone(rawValue: comparisonZoneRaw) ?? .pacific
    }

    var body: some View {
        Group {
            if panelVisible {
                TimelineView(.everyMinute) { content(at: $0.date) }
            } else {
                content(at: Date())
            }
        }
        .onChange(of: panelVisible) { _, visible in
            if !visible {
                selectedDate = nil
                editingRegion = .local
                dateFocused = false
                protectInteraction(false)
            }
        }
        .onChange(of: isExpanded) { _, expanded in
            if !expanded {
                dateFocused = false
                protectInteraction(false)
            }
        }
        .onChange(of: dateFocused) { _, focused in
            protectInteraction(focused && isExpanded)
        }
        .onDisappear {
            dateFocused = false
            protectInteraction(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            localTimeZone = .current
        }
    }

    private func content(at now: Date) -> some View {
        let date = selectedDate ?? now
        let value = TimeComparison(at: date, localTimeZone: localTimeZone, comparisonZone: comparisonZone)
        let reading = "当地 \(value.local.time) · \(comparisonZone.title) \(value.pacific.time)"
        let status = selectedDate == nil ? reading : "换算 · " + reading
        let accessibilityPrefix = selectedDate == nil ? "" : "换算，"
        return VStack(spacing: 0) {
            Button {
                isExpanded.toggle()
            } label: {
                PanelSummaryRow(
                    title: PluginID.time.title, symbol: PluginID.time.symbol, status: status, accessoryWidth: 82
                )
                .environment(\.panelClockReading, value.local)
                .overlay(alignment: .trailing) {
                    if !isExpanded {
                        HStack(spacing: 6) {
                            ClockFace(time: value.local)
                            ClockFace(time: value.pacific)
                        }
                        .padding(.trailing, horizontalPadding)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                    }
                }
            }
            .buttonStyle(PanelTitleButtonStyle())
            .accessibilityLabel(PluginID.time.title)
            .accessibilityValue(
                "\(accessibilityPrefix)当地 \(value.local.time)，\(comparisonZone.title) \(value.pacific.time)，\(value.dayLabel)，\(isExpanded ? "已展开" : "已收起")"
            )
            .accessibilityIdentifier("time.expand")
            .panelTarget("time.expand") { isExpanded.toggle() }

            if isExpanded {
                comparisonDetail(value, at: date)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.bottom, 12)
            }
        }
    }

    private func comparisonDetail(_ value: TimeComparison, at date: Date) -> some View {
        let day = LocalDayTimeline(
            at: date, region: editingRegion, localTimeZone: localTimeZone, comparisonZone: comparisonZone)
        return PanelInlineCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    clock("当地", reading: value.local, region: .local, showsDate: value.pacificDayDifference != 0)
                    Divider().frame(height: 42)
                    clock(
                        comparisonZone.title, reading: value.pacific, region: .pacific,
                        showsDate: value.pacificDayDifference != 0)
                }
                .panelDisclosureFirstRow(.time)

                HStack(spacing: 8) {
                    Text(
                        value.pacificDayDifference == 0
                            ? value.differenceLabel : "\(value.differenceLabel) · \(value.dayLabel)")
                    Spacer(minLength: 4)
                    if selectedDate != nil {
                        Button("现在") {
                            selectedDate = nil
                            isExpanded = false
                        }
                        .buttonStyle(PanelCommandButtonStyle())
                        .accessibilityIdentifier("time.now")
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(minHeight: PanelControlMetrics.height)
                .animation(reduceMotion ? nil : PanelMotion.feedback, value: selectedDate != nil)

                dateEditor(region: editingRegion, date: date)
                TimeAlignmentStrip(
                    day: day, localZone: localTimeZone, comparison: comparisonZone, region: editingRegion,
                    value: value,
                    minute: Binding(
                        get: { day.minute(at: date).rounded(.down) },
                        set: { selectedDate = day.instant(at: $0) }),
                    tracking: protectInteraction)
            }
        }
    }

    private func clock(_ title: String, reading: ClockReading, region: ClockRegion, showsDate: Bool) -> some View {
        let active = editingRegion == region
        return Button {
            editingRegion = region
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 13)).foregroundStyle(.secondary)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .opacity(active ? 1 : 0)
                        .animation(reduceMotion ? nil : PanelMotion.feedback, value: active)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    if showsDate {
                        Text("\(reading.month)月\(reading.day)日")
                            .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .lineLimit(1)
                .frame(height: 17)
                HStack(spacing: 12) {
                    Text(reading.time).font(.system(size: 26, weight: .medium, design: .rounded)).monospacedDigit()
                    ClockFace(time: reading).accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(PanelTitleButtonStyle())
        .help("对齐\(title)日期和时间 · \(reading.abbreviation)")
        .accessibilityLabel("编辑\(title)时间")
        .accessibilityValue("\(reading.date) \(reading.time)")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("time.\(region.rawValue)")
    }

    private func dateEditor(region: ClockRegion, date: Date) -> some View {
        let title = region == .local ? "当地" : comparisonZone.title
        let zone = region.timeZone(localTimeZone: localTimeZone, comparisonZone: comparisonZone)
        let cal = region.calendar(localTimeZone: localTimeZone, comparisonZone: comparisonZone)
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                if region == .local {
                    Text("当地").font(.callout)
                } else {
                    PanelChoiceMenu(title: "切换对比时区", current: comparisonZone.title) {
                        Picker("对比时区", selection: $comparisonZoneRaw) {
                            ForEach(ComparisonZone.allCases) { option in
                                Text(option.title).tag(option.rawValue)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    .accessibilityIdentifier("time.zone")
                }

                Spacer(minLength: 4)
                DatePicker(
                    "日期和时间",
                    selection: Binding(get: { selectedDate ?? date }, set: { selectedDate = $0 }),
                    displayedComponents: [.date, .hourAndMinute]
                )
                .labelsHidden()
                .datePickerStyle(.field)
                .focused($dateFocused)
                .environment(\.timeZone, zone)
                .environment(\.calendar, cal)
                .environment(\.locale, Locale(identifier: "zh-CN-u-hc-h23"))
                .accessibilityLabel(title + "日期和时间")
            }
            HStack {
                Button("前一天") { shiftDay(-1, date: date, region: region) }
                Button("后一天") { shiftDay(1, date: date, region: region) }
                Spacer()
                Button("完成") { isExpanded = false }.accessibilityIdentifier("time.done")
            }
            .buttonStyle(PanelCommandButtonStyle())
        }
    }

    private func shiftDay(_ amount: Int, date: Date, region: ClockRegion) {
        selectedDate = region.calendar(localTimeZone: localTimeZone, comparisonZone: comparisonZone).date(
            byAdding: .day, value: amount, to: selectedDate ?? date)
    }
}

private struct ClockFace: View {
    let time: ClockReading

    var body: some View {
        let daytime = (6..<18).contains(time.hour)
        let ink = Color(red: 0.12, green: 0.18, blue: 0.32)
        let foreground = daytime ? ink : Color.white
        Canvas { context, size in
            let radius = size.width / 2
            context.translateBy(x: radius, y: radius)
            let dial = Path(
                ellipseIn: CGRect(x: -radius + 0.5, y: -radius + 0.5, width: size.width - 1, height: size.height - 1))
            context.fill(dial, with: .color(daytime ? .white : ink))
            context.stroke(dial, with: .color(.primary.opacity(0.18)), lineWidth: 1)
            func line(_ turns: Double, from: CGFloat, to: CGFloat, width: CGFloat, color: Color) {
                var pen = context
                pen.rotate(by: .degrees(turns * 360))
                var path = Path()
                path.move(to: CGPoint(x: 0, y: -from))
                path.addLine(to: CGPoint(x: 0, y: -to))
                pen.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            for i in 0..<12 {
                let major = i.isMultiple(of: 3)
                line(
                    Double(i) / 12, from: radius - 3, to: radius - (major ? 5 : 3.5), width: major ? 1.5 : 1,
                    color: foreground.opacity(major ? 0.75 : 0.4))
            }
            let minute = Double(time.minute) / 60
            line((Double(time.hour % 12) + minute) / 12, from: -1, to: radius * 0.44, width: 2.4, color: foreground)
            line(minute, from: -2, to: radius * 0.69, width: 1.5, color: foreground)
            context.fill(Path(ellipseIn: CGRect(x: -1.7, y: -1.7, width: 3.4, height: 3.4)), with: .color(.orange))
        }.frame(width: 34, height: 34)
    }
}
