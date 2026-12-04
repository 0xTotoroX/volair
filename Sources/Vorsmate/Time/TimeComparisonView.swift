// [INPUT]: 面板可见状态、单项展开绑定、交互保护回调、系统时钟／时区变化与 TimeComparison。
// [OUTPUT]: 两地时间摘要，原地展开双时钟、日期编辑、对比时区切换与当天滑杆，关闭面板恢复现在。
// [POS]: 信息页复用标准摘要和单层内联卡片，按模块顺序展示。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

struct TimeComparisonView: View {
    private let clockHorizontalPadding: CGFloat = 8

    @Binding var isExpanded: Bool
    let panelVisible: Bool
    var protectInteraction: (Bool) -> Void = { _ in }

    @AppStorage("vorsmate.time.comparisonZone") private var comparisonZoneRaw = ComparisonZone.pacific.rawValue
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
        let status = isExpanded ? "" : (selectedDate == nil ? reading : "换算 · " + reading)
        let accessibilityPrefix = selectedDate == nil ? "" : "换算，"
        return VStack(spacing: 0) {
            Button {
                isExpanded.toggle()
            } label: {
                PanelSummaryRow(
                    title: PluginID.time.title, symbol: PluginID.time.symbol, status: status,
                    statusColor: .primary, value: "", prominentReadout: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(PluginID.time.title)
            .accessibilityValue(
                "\(accessibilityPrefix)当地 \(value.local.time)，\(comparisonZone.title) \(value.pacific.time)，\(value.dayLabel)，\(isExpanded ? "已展开" : "已收起")"
            )
            .accessibilityIdentifier("time.expand")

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
        return VStack(spacing: 8) {
            HStack(spacing: 12) {
                clock("当地", reading: value.local, region: .local, showsDate: value.pacificDayDifference != 0)
                Divider().frame(height: 42)
                clock(
                    comparisonZone.title, reading: value.pacific, region: .pacific,
                    showsDate: value.pacificDayDifference != 0)
            }
            .padding(.leading, PanelRowContent.titleInset - clockHorizontalPadding)
            .padding(.trailing, 12)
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
            .padding(.leading, PanelRowContent.titleInset)
            .padding(.trailing, 12)

            PanelInlineCard {
                VStack(spacing: 10) {
                    dateEditor(region: editingRegion, date: date)
                    HStack(spacing: 10) {
                        Image(systemName: "clock")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Slider(
                            value: Binding(
                                get: { day.minute(at: date) },
                                set: { selectedDate = day.instant(at: $0) }
                            ), in: 0...day.lastMinute
                        )
                        .accessibilityLabel("对齐\(editingRegion == .local ? "当地" : comparisonZone.title)当天时间")
                        .accessibilityValue(
                            "当地 \(value.local.time)，\(comparisonZone.title) \(value.pacific.time)，\(value.dayLabel)"
                        )
                        .accessibilityIdentifier("time.slider")
                    }
                }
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
                    if active {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                }
                Text(reading.time).font(.system(size: 26, weight: .medium)).monospacedDigit()
                if showsDate {
                    Text("\(reading.month)月\(reading.day)日").font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, clockHorizontalPadding)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
