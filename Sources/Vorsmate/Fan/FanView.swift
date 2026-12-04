// [INPUT]: FanModel 实测状态、单项展开绑定、PanelInlineCard/PanelInlineNotice 原语与主线程内的 SwiftUI 模式提交。
// [OUTPUT]: 单风扇行内选档、多风扇菜单与实测读数；展开后可按风扇查看和调速。
// [POS]: 总览中的风扇模块，摘要与展开区共用模式选择和模型提交。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

enum FanControlChoice: CaseIterable, Hashable {
    case automatic, balanced, enhanced, custom
    var title: String {
        switch self {
        case .automatic: "自动"
        case .balanced: "均衡"
        case .enhanced: "增强"
        case .custom: "自定义"
        }
    }
    init(profile: FanProfile) {
        switch profile.mode {
        case .system: self = .automatic
        case .fixed: self = .custom
        case .curve:
            switch profile.preset {
            case .balanced: self = .balanced
            case .cooling: self = .enhanced
            case nil: self = .custom
            }
        }
    }
    func profile(rpm: Double) -> FanProfile {
        switch self {
        case .automatic: FanProfile()
        case .balanced: FanCurvePreset.balanced.profile
        case .enhanced: FanCurvePreset.cooling.profile
        case .custom: FanProfile(mode: .fixed, rpm: rpm)
        }
    }
}

struct FanView: View {
    @ObservedObject var model: FanModel
    @Binding var expanded: Bool
    var enablesHelperInstallation = true
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding

    private var showsModes: Bool {
        model.helperEnabled && model.controlConfirmed && model.competingApp == nil
    }

    private var status: String {
        if model.needsApproval { return "等待授权" }
        if !model.helperEnabled { return "监控" }
        if !model.controlConfirmed { return "待确认" }
        let choices = model.snapshot.fans.map { fan in
            fan.selectedChoice(profile: model.snapshot.profiles[fan.id] ?? FanProfile())?.title ?? "外部控制"
        }
        if let choice = choices.first {
            return choices.allSatisfy { $0 == choice } ? choice : "分别设置"
        }
        return "暂无风扇"
    }

    private var singleFanWithMode: FanReading? {
        guard model.snapshot.fans.count == 1, let fan = model.snapshot.fans.first,
            fan.selectedChoice(profile: model.snapshot.profiles[fan.id] ?? FanProfile()) != nil
        else { return nil }
        return fan
    }

    private var reading: String {
        guard !model.snapshot.fans.isEmpty else { return "暂无读数" }
        let rpm = model.snapshot.fans.map { Int($0.actualRPM).formatted() }.joined(separator: " / ") + " RPM"
        return model.snapshot.temperature.map { "\(rpm) · \(Int($0))°C" } ?? rpm
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: "风扇", symbol: "fan",
                status: showsModes ? reading : status,
                value: showsModes ? nil : reading,
                pending: model.busy,
                summaryIdentifier: "fans.expand",
                accessibilityValue: "\(reading)，\(status)，\(expanded ? "已展开" : "已收起")",
                statusBelowControls: showsModes && singleFanWithMode != nil,
                open: { expanded.toggle() }
            ) {
                if showsModes && !model.snapshot.fans.isEmpty {
                    quickMode.disabled(model.busy)
                }
            }
            .help(
                model.snapshot.controlTemperature.map { "核心热点温度；增强散热参考温度为 \(Int($0))°C，按持续升温调速。" }
                    ?? "核心热点温度。此 Mac 暂无已核验的增强参考温度，自动模式由系统控制。")

            if expanded {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 12) {
                        if !model.helperEnabled {
                            HStack {
                                Text(model.needsApproval ? "等待系统授权" : "监控中").foregroundStyle(.secondary)
                                Spacer()
                                if enablesHelperInstallation {
                                    Button(model.needsApproval ? "打开授权设置" : "启用调速") { model.installHelper() }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                }
                            }
                        }
                        if let competitor = model.competingApp {
                            PanelInlineNotice(text: "\(competitor) 正在运行，调速前请先退出它。")
                        }
                        ForEach(model.snapshot.fans) { fan in
                            FanControlRow(
                                model: model, fan: fan, showsPicker: model.snapshot.fans.count > 1 || !showsModes
                            )
                            .disabled(!showsModes || model.busy)
                        }
                    }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }

            if let message = model.error ?? model.snapshot.message {
                PanelInlineNotice(
                    text: message,
                    isError: message != model.snapshot.safetyPause?.message
                )
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder
    private var quickMode: some View {
        if let fan = singleFanWithMode {
            ViewThatFits(in: .horizontal) {
                FanModePicker(
                    fan: fan, current: model.snapshot.profiles[fan.id] ?? FanProfile(),
                    select: { select($0, for: fan) }
                )
                .fixedSize()
                modeMenu
            }
            .layoutPriority(1)
            .accessibilityIdentifier("fans.quickMode")
        } else {
            modeMenu.accessibilityIdentifier("fans.quickMode")
        }
    }

    private var modeMenu: some View {
        Menu {
            if model.snapshot.fans.count == 1, let fan = model.snapshot.fans.first {
                modeOptions(for: fan)
            } else {
                ForEach(model.snapshot.fans) { fan in
                    Menu("风扇 \(fan.id + 1)") { modeOptions(for: fan) }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(status)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            }
            .modifier(PanelControlSurface())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .controlSize(.small)
        .fixedSize()
        .accessibilityLabel("风扇档位")
        .accessibilityValue(status)
    }

    @ViewBuilder
    private func modeOptions(for fan: FanReading) -> some View {
        let current = model.snapshot.profiles[fan.id] ?? FanProfile()
        let selected = fan.selectedChoice(profile: current)
        ForEach(FanControlChoice.allCases, id: \.self) { choice in
            Button {
                select(choice, for: fan)
            } label: {
                if choice == selected {
                    Label(choice.title, systemImage: "checkmark")
                } else {
                    Text(choice.title)
                }
            }
            .disabled(choice == .custom && !fan.hasValidRange)
        }
    }

    private func select(_ choice: FanControlChoice, for fan: FanReading) {
        if choice == .custom {
            guard fan.hasValidRange else { return }
            expanded = true
            if let current = model.snapshot.profiles[fan.id], FanControlChoice(profile: current) == .custom { return }
        }
        model.configure(id: fan.id, profile: choice.profile(rpm: fan.initialFixedRPM))
    }
}

extension FanReading {
    fileprivate func selectedChoice(profile: FanProfile) -> FanControlChoice? {
        if hardwareMode == 1 && profile.mode == .system { return nil }
        return FanControlChoice(profile: profile)
    }

    fileprivate var initialFixedRPM: Double {
        min(maximumRPM, max(max(500, minimumRPM), actualRPM.rounded()))
    }
}

private struct FanModePicker: View {
    let fan: FanReading
    let current: FanProfile
    let select: (FanControlChoice) -> Void

    var body: some View {
        Picker(
            "风扇 \(fan.id + 1) 模式",
            selection: Binding(
                get: { fan.selectedChoice(profile: current) }, set: { if let choice = $0 { select(choice) } })
        ) {
            ForEach(FanControlChoice.allCases, id: \.self) { choice in
                Text(choice.title).tag(Optional(choice)).disabled(choice == .custom && !fan.hasValidRange)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .controlSize(.small)
        .tint(Color(nsColor: .darkGray))
        .modifier(PanelControlSurface(horizontalPadding: 2))
        .help("自动由系统调速，增强比均衡更早增加散热，自定义设置固定转速。")
    }
}

private struct FanControlRow: View {
    @ObservedObject var model: FanModel
    let fan: FanReading
    let showsPicker: Bool
    @State private var rpm = 2000.0
    private var current: FanProfile { model.snapshot.profiles[fan.id] ?? FanProfile() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsPicker {
                HStack {
                    if model.snapshot.fans.count > 1 { Text("风扇 \(fan.id + 1)") }
                    FanModePicker(fan: fan, current: current, select: { setChoice($0) })
                        .accessibilityIdentifier("fans.mode.\(fan.id)")
                }
            }
            if current.mode == .fixed, fan.hasValidRange {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Slider(
                            value: $rpm, in: max(500, fan.minimumRPM)...fan.maximumRPM, step: 100,
                            onEditingChanged: { editing in
                                if !editing { model.configure(id: fan.id, profile: FanProfile(mode: .fixed, rpm: rpm)) }
                            }
                        )
                        .accessibilityLabel("风扇 \(fan.id + 1) 目标转速")
                        Text("\(Int(rpm)) RPM").monospacedDigit().frame(width: 82, alignment: .trailing)
                    }
                    Text(
                        "当前实测 \(Int(fan.actualRPM)) RPM · 范围 \(Int(max(500, fan.minimumRPM)))–\(Int(fan.maximumRPM))"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }
            } else if current.mode == .curve, current.preset == nil {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("温控 \(Int(current.rampStart))–\(Int(current.fullSpeed))°C")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("设置固定转速") { setChoice(.custom) }
                            .disabled(!fan.hasValidRange)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    Text("设为固定转速将替换旧温控曲线")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if fan.hardwareMode == 1, current.mode == .system {
                HStack {
                    Text("当前为外部手动转速").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复自动") { setChoice(.automatic) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            } else if !showsPicker {
                Text(
                    fan.hasValidRange ? "转速范围 \(Int(max(500, fan.minimumRPM)))–\(Int(fan.maximumRPM)) RPM" : "暂无可用转速范围"
                )
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .onAppear {
            rpm = current.mode == .fixed ? current.rpm : fan.initialFixedRPM
        }
        .onChange(of: current) { _, value in
            if value.mode == .fixed { rpm = value.rpm }
        }
    }

    private func setChoice(_ choice: FanControlChoice) {
        if choice == .custom && !fan.hasValidRange { return }
        model.configure(id: fan.id, profile: choice.profile(rpm: rpm))
    }
}
