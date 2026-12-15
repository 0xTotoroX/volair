// [INPUT]: UnattendedAuthController、总览展开绑定与面板交互保护回调。
// [OUTPUT]: 总览操作、五项批准设置、密码与截止选择，以及直接显示处理原因的活动记录。
// [POS]: PanelView 内「无人值守授权」视图；以布局、图标和原生控件传达状态，绝不显示密码。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore
import VorsmateSystem

private struct UnattendedAuthSummary: View {
    @ObservedObject var controller: UnattendedAuthController
    let expanded: Bool
    let open: () -> Void
    let enable: () -> Void
    let invalidDeadline: Bool
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding

    private var statusText: String {
        if controller.isResuming { return "正在恢复" }
        if controller.isStarting { return "正在验证" }
        if controller.isEnabled {
            if let deadline = controller.deadline {
                return "至 \(UnattendedAuthStatusFormatter.deadlineClockText(deadline, now: controller.now))"
            }
            return controller.isScreenLocked ? "屏幕已锁定" : ""
        }
        if controller.hasPendingAutoResume { return "等待恢复" }
        if controller.passwordInvalidated { return "密码已失效" }
        if !controller.hasSavedPassword { return "未设密码" }
        return ""
    }

    private var statusSymbol: String? {
        if controller.passwordInvalidated
            || (controller.isEnabled && !controller.accessibilityTrusted)
            || (controller.hasPendingAutoResume && !controller.isResuming
                && (!controller.accessibilityTrusted || controller.errorMessage != nil))
        {
            return "exclamationmark.triangle.fill"
        }
        if controller.isEnabled && controller.isScreenLocked {
            return "lock.fill"
        }
        return nil
    }

    private var statusColor: Color {
        if controller.passwordInvalidated
            || (controller.isEnabled && !controller.accessibilityTrusted)
            || (controller.hasPendingAutoResume && !controller.isResuming
                && (!controller.accessibilityTrusted || controller.errorMessage != nil))
        {
            return .red
        }
        return .secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: PluginID.unattendedAuth.title,
                symbol: PluginID.unattendedAuth.symbol,
                status: statusText,
                statusSymbol: statusSymbol,
                statusColor: statusColor,
                value: controller.isEnabled
                    ? controller.deadline.map {
                        UnattendedAuthStatusFormatter.remainingText(until: $0, now: controller.now)
                    } : nil,
                summaryIdentifier: "unattendedAuth.summary",
                accessibilityLabel: PluginID.unattendedAuth.title,
                accessibilityValue: [
                    controller.isEnabled ? controller.fullStatusText : statusText, expanded ? "已展开" : "已收起",
                ]
                .filter { !$0.isEmpty }.joined(separator: "，"),
                open: open
            ) {
                if controller.isEnabled {
                    Button("关闭") {
                        controller.disable(reason: .manual)
                    }
                    .accessibilityLabel("关闭无人值守授权")
                    .accessibilityIdentifier("unattendedAuth.summary.disable")
                } else if controller.isResuming || controller.hasPendingAutoResume {
                    Button("保持关闭") { controller.keepSessionClosed() }
                        .accessibilityIdentifier("unattendedAuth.summary.keepClosed")
                } else if controller.isStarting {
                    Button("取消开启") { controller.cancelStart() }
                } else {
                    Button("开启", action: enable)
                        .disabled(invalidDeadline)
                        .accessibilityLabel("开启无人值守授权")
                        .accessibilityIdentifier("unattendedAuth.summary.enable")
                }
            }

            if controller.isEnabled && !controller.accessibilityTrusted {
                PanelInlineNotice(text: "辅助功能未授权", isError: true)
                    .padding(.leading, horizontalPadding + PanelRowContent.titleInset)
                    .padding(.trailing, horizontalPadding)
                    .padding(.bottom, 10)
                    .accessibilityIdentifier("unattendedAuth.summary.accessibilityAlert")
            } else if !controller.isEnabled,
                let notice = controller.errorMessage ?? controller.statusBannerMessage
            {
                let isAlert = controller.errorMessage != nil || controller.passwordInvalidated
                PanelInlineNotice(
                    text: notice,
                    isError: isAlert
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, horizontalPadding + PanelRowContent.titleInset)
                .padding(.trailing, horizontalPadding)
                .padding(.bottom, 10)
                .accessibilityIdentifier("unattendedAuth.summary.notice")
            }
        }
    }
}

struct UnattendedAuthView: View {
    @ObservedObject var controller: UnattendedAuthController
    @Binding var expanded: Bool
    let protectInteraction: (Bool) -> Void
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum DeadlineMode: Hashable {
        case none, duration, specificDate

        var title: String {
            switch self {
            case .none: "不设截止"
            case .duration: "按时长"
            case .specificDate: "指定时刻"
            }
        }
    }

    private enum DurationPreset: Hashable {
        case minutes(Int)
        case custom

        var title: String {
            switch self {
            case .minutes(15): "15分"
            case .minutes(30): "30分"
            case .minutes(60): "1时"
            case .minutes(120): "2时"
            case .minutes(let value): "\(value)分"
            case .custom: "自定"
            }
        }
    }

    private enum FocusField: Hashable {
        case password
        case customMinutes
    }

    private static let durationPresets: [DurationPreset] = [
        .minutes(15), .minutes(30), .minutes(60), .minutes(120), .custom,
    ]

    @State private var passwordInput = ""
    @State private var editingPassword = false
    @State private var optionsExpanded = false
    @State private var deadlineMode: DeadlineMode = .duration
    @State private var durationPreset: DurationPreset = .minutes(30)
    @State private var customMinutesText = "45"
    @State private var specificDeadline = Date().addingTimeInterval(30 * 60)
    @FocusState private var focusedField: FocusField?

    private var parsedCustomMinutes: Int? {
        let trimmed = customMinutesText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed), (1...UnattendedAuthPolicy.maxCustomMinutes).contains(value) else {
            return nil
        }
        return value
    }

    private var selectedDeadlineChoice: UnattendedAuthDeadlineChoice {
        switch deadlineMode {
        case .none:
            return .none
        case .duration:
            switch durationPreset {
            case .minutes(let minutes): return .durationMinutes(minutes)
            case .custom: return .durationMinutes(parsedCustomMinutes ?? 0)
            }
        case .specificDate:
            return .specificDate(specificDeadline)
        }
    }

    private var isCustomDurationInvalid: Bool {
        deadlineMode == .duration && durationPreset == .custom && parsedCustomMinutes == nil
    }

    private var showsPasswordEditor: Bool {
        !controller.hasSavedPassword || controller.passwordInvalidated || editingPassword
    }

    private var needsInteractionProtection: Bool {
        expanded
            && (focusedField != nil
                || editingPassword
                || (!controller.isEnabled && deadlineMode == .specificDate)
                || (!controller.hasSavedPassword && !passwordInput.isEmpty))
    }

    private var invalidDeadline: Bool {
        isCustomDurationInvalid || (deadlineMode == .specificDate && specificDeadline <= controller.now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            UnattendedAuthSummary(
                controller: controller, expanded: expanded, open: { expanded.toggle() }, enable: enable,
                invalidDeadline: expanded && invalidDeadline)
            if expanded {
                let activeDeadline = controller.isEnabled ? controller.deadline : nil
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 14) {
                        if let deadline = activeDeadline {
                            LabeledContent(
                                "剩余时间",
                                value: UnattendedAuthStatusFormatter.remainingText(until: deadline, now: controller.now)
                            ).monospacedDigit().panelDisclosureFirstRow(.unattendedAuth)
                        }
                        if controller.hasSavedPassword {
                            passwordMenu.panelDisclosureFirstRow(.unattendedAuth, when: activeDeadline == nil)
                        }
                        if showsPasswordEditor {
                            passwordBar.panelDisclosureFirstRow(
                                .unattendedAuth, when: activeDeadline == nil && !controller.hasSavedPassword)
                        }
                        if !controller.accessibilityTrusted { accessibilityBar }
                        if !controller.isEnabled && !controller.isResuming && !controller.hasPendingAutoResume {
                            deadlineBar.disabled(controller.isStarting)
                        }
                        approvalOptionsSection
                        if controller.currentSession?.events.isEmpty == false || !controller.history.isEmpty {
                            activitySection
                        }
                    }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }
        }
        .onChange(of: expanded, initial: true) { _, isExpanded in
            if isExpanded {
                loadDeadlinePreference()
            } else {
                clearEditor()
            }
        }
        .onChange(of: needsInteractionProtection) { _, active in
            protectInteraction(active)
        }
        .onChange(of: selectedDeadlineChoice) { _, choice in
            guard expanded, !controller.isEnabled, !controller.isStarting, !controller.hasPendingAutoResume,
                !invalidDeadline
            else { return }
            controller.updatePreferences { $0.deadlineChoice = choice }
        }
        .onChange(of: controller.hasSavedPassword) { _, hasSaved in
            if !hasSaved { clearPasswordEditor() }
        }
        .onDisappear {
            protectInteraction(false)
            clearEditor()
        }
    }

    private func enable() {
        let choice = expanded ? selectedDeadlineChoice : controller.preferredDeadlineChoice
        guard controller.hasSavedPassword, !controller.passwordInvalidated, controller.accessibilityTrusted else {
            expanded = true
            return
        }
        if case .specificDate(let deadline) = choice, deadline <= controller.now {
            expanded = true
            return
        }
        if expanded && invalidDeadline { return }
        controller.requestEnable(deadlineChoice: choice)
    }

    private func loadDeadlinePreference() {
        switch controller.preferredDeadlineChoice {
        case .none:
            deadlineMode = .none
        case .durationMinutes(let minutes):
            deadlineMode = .duration
            let preset = DurationPreset.minutes(minutes)
            durationPreset = Self.durationPresets.contains(preset) ? preset : .custom
            customMinutesText = String(minutes)
        case .specificDate(let date):
            deadlineMode = .specificDate
            specificDeadline = date
        }
    }

    private func clearEditor() {
        clearPasswordEditor()
        optionsExpanded = false
        focusedField = nil
    }

    private func clearPasswordEditor() {
        passwordInput = ""
        editingPassword = false
        if focusedField == .password { focusedField = nil }
    }

    private var passwordMenu: some View {
        HStack(spacing: 8) {
            Text("管理员密码").font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            PanelChoiceMenu(
                title: "管理员密码管理",
                current: controller.passwordInvalidated ? "密码失效" : "管理",
                tint: controller.passwordInvalidated ? .red : nil
            ) {
                Button("更换密码") {
                    passwordInput = ""
                    editingPassword = true
                    focusedField = .password
                }
                .accessibilityIdentifier("unattendedAuth.replacePassword")

                Button("删除密码", role: .destructive) {
                    controller.deletePassword()
                }
                .accessibilityIdentifier("unattendedAuth.deletePassword")
            }
            .help(controller.passwordInvalidated ? "密码已失效，点击更新" : "管理员密码已存本机钥匙串")
            .accessibilityIdentifier("unattendedAuth.passwordMenu")
        }
    }

    private var passwordBar: some View {
        HStack(spacing: 8) {
            Image(systemName: controller.passwordInvalidated ? "key.slash.fill" : "key.fill")
                .font(.system(size: 13))
                .foregroundStyle(controller.passwordInvalidated ? Color.red : Color.secondary)
                .help("本机钥匙串加密保存，不上云、不写日志")

            SecureField(
                controller.hasSavedPassword ? "新管理员密码" : "管理员密码",
                text: $passwordInput
            )
            .textFieldStyle(.roundedBorder)
            .focused($focusedField, equals: .password)
            .onSubmit(submitPassword)
            .accessibilityIdentifier("unattendedAuth.passwordField")

            Button("保存", action: submitPassword)
                .buttonStyle(PanelCommandButtonStyle(tint: .accentColor))
                .disabled(passwordInput.isEmpty)
                .accessibilityIdentifier("unattendedAuth.savePassword")

            if editingPassword && controller.hasSavedPassword && !controller.passwordInvalidated {
                Button {
                    passwordInput = ""
                    editingPassword = false
                    focusedField = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(PanelBorderlessButtonStyle(iconOnly: true))
                .accessibilityLabel("取消")
                .accessibilityIdentifier("unattendedAuth.cancelReplacePassword")
            }
        }
    }

    private var accessibilityBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.red)
            Text("辅助功能")
                .font(.callout.weight(.medium))
                .foregroundStyle(.red)
            Spacer()
            Button("授权") {
                controller.requestAccessibilityTrust()
            }
            .buttonStyle(PanelCommandButtonStyle())
            .accessibilityIdentifier("unattendedAuth.requestAccessibility")

            Button("系统设置") {
                controller.openAccessibilitySettings()
            }
            .buttonStyle(PanelCommandButtonStyle())
            .accessibilityIdentifier("unattendedAuth.openAccessibility")
        }
    }

    private var deadlineBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("截止").font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                PanelChoiceMenu(title: "截止方式", current: deadlineMode.title) {
                    Picker("截止方式", selection: $deadlineMode) {
                        Text(DeadlineMode.none.title).tag(DeadlineMode.none)
                        Text(DeadlineMode.duration.title).tag(DeadlineMode.duration)
                        Text(DeadlineMode.specificDate.title).tag(DeadlineMode.specificDate)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .accessibilityIdentifier("unattendedAuth.deadlineMode")
            }

            if deadlineMode == .duration {
                HStack(spacing: 8) {
                    Text("时长").font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    PanelChoiceMenu(title: "开启时长", current: durationPreset.title) {
                        Picker("开启时长", selection: $durationPreset) {
                            ForEach(Self.durationPresets, id: \.self) { preset in
                                Text(preset.title).tag(preset)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    .accessibilityIdentifier("unattendedAuth.durationPreset")
                }
                if durationPreset == .custom {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            TextField("45", text: $customMinutesText)
                                .textFieldStyle(.roundedBorder)
                                .monospacedDigit()
                                .frame(width: 68)
                                .focused($focusedField, equals: .customMinutes)
                                .accessibilityIdentifier("unattendedAuth.customMinutes")
                            Text("分钟")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        if isCustomDurationInvalid {
                            Text("请输入 1–\(UnattendedAuthPolicy.maxCustomMinutes) 之间的整数分钟")
                                .font(.caption)
                                .foregroundStyle(.red)
                                .accessibilityIdentifier("unattendedAuth.customMinutesError")
                        }
                    }
                }
            } else if deadlineMode == .specificDate {
                DatePicker(
                    "截止时刻",
                    selection: $specificDeadline,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .labelsHidden()
                .datePickerStyle(.field)
                .environment(\.locale, Locale(identifier: "zh-CN-u-hc-h23"))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("截止时刻")
                .accessibilityIdentifier("unattendedAuth.specificDate")
                if specificDeadline <= controller.now {
                    Text("此截止时刻已过，请选择新的时间。").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var approvalOptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(reduceMotion ? nil : PanelMotion.disclosure) {
                    optionsExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Text("自动批准选项")
                        .font(.callout.weight(.medium))
                    Spacer(minLength: 8)
                    Text(controller.preferences.optionsSummaryText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(optionsExpanded ? -180 : 0))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PanelTitleButtonStyle())
            .accessibilityValue(optionsExpanded ? "已展开" : "已收起")
            .accessibilityIdentifier("unattendedAuth.optionsToggle")

            if optionsExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    approvalOptionRow(
                        "隐私与安全",
                        hint: "系统设置中的权限修改请求",
                        key: \.approvePrivacySettings,
                        id: "privacySettings"
                    )
                    approvalOptionRow(
                        "软件权限许可",
                        hint: "应用访问提醒事项、文件等系统许可弹窗",
                        key: \.approveAppPermissions,
                        id: "appPermissions"
                    )
                    approvalOptionRow(
                        "密码与通行密钥",
                        hint: "通行密钥、Apple 密码、应用内验证及计划今晚更新 macOS",
                        key: \.approveCredentialAndAppAuth,
                        id: "credentialAndAppAuth"
                    )
                    approvalOptionRow(
                        "系统与应用保护覆盖",
                        hint: "逐项确认后允许应用覆盖数据、控制与监控保护",
                        key: \.approveSystemProtectionOverride,
                        id: "systemProtectionOverride"
                    )
                    approvalOptionRow(
                        "已弹出的请求",
                        hint: "开启前屏幕上已出现的弹窗",
                        key: \.approveExistingDialogs,
                        id: "existingDialogs"
                    )
                }
                .padding(.top, 2)
            }
        }
    }

    private func approvalOptionRow(
        _ title: String,
        hint: String,
        key: WritableKeyPath<UnattendedAuthPreferences, Bool>,
        id: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.callout.weight(.medium))
                Spacer(minLength: 8)
                Toggle(
                    title,
                    isOn: Binding(
                        get: { controller.preferences[keyPath: key] },
                        set: { next in controller.updatePreferences { $0[keyPath: key] = next } }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityLabel(title)
                .accessibilityIdentifier("unattendedAuth.option.\(id)")
            }
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("活动记录")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !controller.history.isEmpty {
                    Button {
                        controller.clearHistory()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(PanelBorderlessButtonStyle(iconOnly: true))
                    .help("清空记录")
                    .accessibilityLabel("清空记录")
                    .accessibilityIdentifier("unattendedAuth.clearHistory")
                }
            }

            if let current = controller.currentSession, !current.events.isEmpty {
                sessionRow(current, isCurrent: true)
            }

            ForEach(controller.history) { session in
                sessionRow(session, isCurrent: false)
            }
        }
    }

    private func sessionRow(_ session: UnattendedAuthSessionRecord, isCurrent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if isCurrent {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(UnattendedAuthDateFormatters.sessionTime(session.startedAt, relativeTo: controller.now))
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                    Spacer()
                    Text(
                        session.deadline.map {
                            "至 \(UnattendedAuthStatusFormatter.deadlineClockText($0, now: controller.now))"
                        } ?? "手动关闭"
                    )
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
                } else {
                    Text(sessionRangeText(session))
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(session.stopReason?.title ?? "已结束")
                        .font(.caption)
                        .foregroundStyle(session.stopReason == .passwordInvalid ? Color.red : Color.secondary)
                }
            }

            ForEach(session.events) { event in
                eventRow(event)
            }
        }
    }

    private func eventRow(_ event: UnattendedAuthDialogEvent) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: outcomeSymbol(event.outcome))
                .font(.system(size: 11))
                .foregroundStyle(outcomeColor(event.outcome))
                .frame(width: 14, alignment: .center)
                .padding(.top, 2)
                .help(event.detail ?? event.outcome.title)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(event.source)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(UnattendedAuthDateFormatters.eventTime(event.timestamp))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
                Text(event.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .help(event.summary)
                if event.outcome != .approved {
                    Text(event.detail ?? event.outcome.title)
                        .font(.caption2)
                        .foregroundStyle(outcomeColor(event.outcome))
                }
            }
        }
    }

    private func submitPassword() {
        let value = passwordInput
        if controller.savePassword(value) {
            passwordInput = ""
            editingPassword = false
            focusedField = nil
        }
    }

    private func sessionRangeText(_ session: UnattendedAuthSessionRecord) -> String {
        let start = UnattendedAuthDateFormatters.sessionTime(session.startedAt, relativeTo: controller.now)
        guard let endedAt = session.endedAt else { return start }
        let end = UnattendedAuthDateFormatters.sessionTime(endedAt, relativeTo: session.startedAt)
        return "\(start) – \(end)"
    }

    private func outcomeSymbol(_ outcome: UnattendedAuthEventOutcome) -> String {
        switch outcome {
        case .approved: "checkmark.circle.fill"
        case .blocked: "exclamationmark.triangle.fill"
        case .leftForUser: "person.fill"
        case .passwordInvalid: "key.slash.fill"
        }
    }

    private func outcomeColor(_ outcome: UnattendedAuthEventOutcome) -> Color {
        switch outcome {
        case .approved: .green
        case .blocked: .orange
        case .leftForUser: .secondary
        case .passwordInvalid: .red
        }
    }
}

@MainActor
private enum UnattendedAuthDateFormatters {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let monthDayTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    private static let eventTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    static func sessionTime(_ date: Date, relativeTo reference: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: reference) {
            return timeFormatter.string(from: date)
        }
        return monthDayTimeFormatter.string(from: date)
    }

    static func eventTime(_ date: Date) -> String {
        eventTimeFormatter.string(from: date)
    }
}
