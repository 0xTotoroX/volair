// [INPUT]: 已验证插件回读的配置、连接与权限状态，及同目录插件的 RC003 投影。
// [OUTPUT]: 三手势键位矩阵、含 Typeless 的行内动作选择、长按连发和机身选键。
// [POS]: 遥控器总览行下的内容，配置提交通过配套进程。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import VorsmateCore
import VorsmateRemoteUI

struct RemotePanel: View {
    private struct Editing: Hashable {
        let key: RemoteButton
        let gesture: RemoteGesture
    }

    private enum ActionCategory: String, CaseIterable, Sendable {
        case tools = "工具"
        case system = "系统"
        case media = "媒体"
        case general = "通用"

        var standardActions: [RemoteAction.Kind] {
            switch self {
            case .media: [.playPause, .previousTrack, .nextTrack, .volumeUp, .volumeDown, .mute]
            case .general: [.none, .shortcut, .openApplication]
            case .tools, .system: []
            }
        }
    }

    private enum ActionPage: Hashable, Sendable {
        case list(ActionCategory)
        case drive, typeless, fan
        case device(Channel)
        case power

        var category: ActionCategory {
            switch self {
            case .list(let category): category
            case .drive, .typeless: .tools
            case .fan, .device, .power: .system
            }
        }

        var title: String {
            switch self {
            case .list(let category): category.rawValue
            case .drive: "网盘"
            case .typeless: "Typeless"
            case .fan: "风扇"
            case .device(let channel): channel.title
            case .power: "电源"
            }
        }
    }

    @ObservedObject var plugin: RemoteCompanion
    let appID: String?
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let protectInteraction: (Bool) -> Void
    let revealsFirstRow: Bool
    @Binding var recording: UUID?
    @Binding var choosingAction: Bool
    @State private var editing: Editing?
    @State private var actionPage: ActionPage = .list(.tools)
    @State private var deviceQuery = ""
    @State private var pendingAction: UUID?
    @State private var showsFace = false
    @State private var pressedRow: RemoteButton?

    private let buttons: [RemoteButton] = [
        .ok, .power, .up, .down, .left, .right, .back, .home, .volumeUp, .volumeDown, .menu, .tv,
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let state = plugin.editor {
                overview(state)
                if let problem = plugin.editorError ?? state.problem ?? state.feedback {
                    Text(problem).foregroundStyle(.red).font(.callout)
                }
                if state.needsInput {
                    Button("打开输入监控设置") { plugin.requestPermission(input: true) }
                        .buttonStyle(PanelCommandButtonStyle())
                }
                if state.needsPost {
                    Button("允许发送系统按键") { plugin.requestPermission(input: false) }
                        .buttonStyle(PanelCommandButtonStyle())
                }
            } else if let issue = plugin.editorError {
                Text(issue).font(.callout)
                    .panelDisclosureFirstRow(.remote, when: revealsFirstRow)
                Button("重新连接") { plugin.beginEditing() }
                    .buttonStyle(PanelCommandButtonStyle())
            } else {
                PanelLoadingShape {
                    VStack(spacing: 16) {
                        ForEach(0..<4, id: \.self) { _ in
                            HStack(spacing: 14) {
                                ForEach(0..<4, id: \.self) { _ in Capsule().frame(height: 8) }
                            }
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("正在读取按键配置")
                .panelDisclosureFirstRow(.remote, when: revealsFirstRow)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: appID) { _, _ in select(nil) }
        .onChange(of: plugin.editor == nil) { _, disconnected in
            if disconnected { select(nil) }
        }
        .onChange(of: plugin.pending) { previous, current in
            guard let previous, previous == pendingAction, current == nil else { return }
            pendingAction = nil
            if plugin.editorError == nil { select(nil) }
        }
        .onDisappear {
            cancelCapture()
            choosingAction = false
        }
    }

    private func overview(_ state: RemoteEditorState) -> some View {
        let highlighted = Set(state.highlightedButtons ?? [])
        let mapping = state.profile.resolved(for: appID)
        return VStack(alignment: .leading, spacing: 10) {
            if let face = plugin.face {
                facePicker(face, highlighted: highlighted)
                    .panelDisclosureFirstRow(.remote, when: revealsFirstRow)
            }

            keyMatrix(state, mapping: mapping, highlighted: highlighted)
            voiceRow(state, highlighted: highlighted.contains(.voice))
        }
    }

    private func facePicker(_ image: NSImage, highlighted: Set<RemoteButton>) -> some View {
        RemoteFaceZoom(progress: showsFace ? 1 : 0) { scale in
            RemoteFace(
                selected: Binding(
                    get: { editing?.key ?? .ok },
                    set: { key in
                        if editing?.key != key { select(Editing(key: key, gesture: .single)) }
                    }),
                image: image, scale: scale,
                highlighted: highlighted.union(pressedRow.map { [$0] } ?? []),
                allowsKeySelection: showsFace, onBackgroundClick: toggleFace
            )
            .accessibilityRepresentation {
                Button("小米遥控器", action: toggleFace)
                    .accessibilityValue(showsFace ? "已放大" : "已缩小")
                    .accessibilityIdentifier("remote.position")
            }
        }
    }

    private func toggleFace() {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.42)) {
            showsFace.toggle()
        }
    }

    private func keyMatrix(_ state: RemoteEditorState, mapping: RemoteProfile, highlighted: Set<RemoteButton>)
        -> some View
    {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("实体键").frame(width: 60, alignment: .leading)
                ForEach(RemoteGesture.allCases) { gesture in
                    Text(gesture.name)
                        .padding(.horizontal, 2)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("remote.column.\(gesture.rawValue)")
                }
            }
            .font(PanelControlMetrics.font)
            .foregroundStyle(.secondary)
            .frame(height: 28)
            .panelDisclosureFirstRow(.remote, when: revealsFirstRow && plugin.face == nil)

            ForEach(buttons) { key in
                let binding = mapping.buttons[key.rawValue] ?? RemoteBinding()
                HStack(spacing: 8) {
                    keyLabel(key, name: key.matrixName)
                        .frame(width: 60, alignment: .leading)
                        .accessibilityHidden(true)
                    ForEach(RemoteGesture.allCases) { gesture in
                        let target = Editing(key: key, gesture: gesture)
                        matrixCell(target, binding: binding)
                    }
                }
                .background {
                    if highlighted.contains(key) {
                        RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.12))
                    }
                }
                if let editing, editing.key == key {
                    detail(editing, binding: binding, state: state)
                        .id(editing)
                        .padding(.vertical, 8)
                        .transition(.opacity)
                }
            }
        }
    }

    private func matrixCell(_ target: Editing, binding: RemoteBinding) -> some View {
        let selected = editing == target
        let mode = target.gesture == .long ? binding.hold ?? .once : .once
        let action = binding[mode == .repeatSingle ? .single : target.gesture].editableAction
        let prefix = mode != .once && action.canRepeat ? "连发 " : ""
        let fullTitle =
            action.kind == .openApplication && action.label != nil ? "打开 " + action.title : action.panelTitle
        return Button {
            select(selected ? nil : target)
        } label: {
            Text(prefix + action.matrixTitle)
                .font(PanelControlMetrics.font)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
                .padding(.vertical, 3)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(
            RemoteRowPressStyle(selected: selected, muted: action.kind == .none) { down in
                updatePressedKey(target.key, down: down)
            }
        )
        .help(prefix + fullTitle)
        .accessibilityLabel("\(target.key.name)，\(target.gesture.name)")
        .accessibilityValue("\(prefix)\(fullTitle)，\(selected ? "已展开" : "已收起")")
        .accessibilityIdentifier("remote.key.\(target.key.rawValue).\(target.gesture.rawValue)")
    }

    private func voiceRow(_ state: RemoteEditorState, highlighted: Bool) -> some View {
        let target = Editing(key: .voice, gesture: .single)
        let selected = editing == target
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                select(selected ? nil : target)
            } label: {
                HStack(spacing: 8) {
                    keyLabel(.voice, name: RemoteButton.voice.name)
                    Spacer(minLength: 8)
                    Text("按住说话")
                }
                .font(PanelControlMetrics.font)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(
                RemoteRowPressStyle(selected: selected) { down in
                    updatePressedKey(.voice, down: down)
                }
            )
            .background(highlighted ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel("语音键")
            .accessibilityValue(selected ? "按住说话，已展开" : "按住说话，已收起")
            .accessibilityIdentifier("remote.key.voice")
            if selected {
                LabeledContent("按住说话", value: "MiRemoteV 2ch")
                Text(state.voice).font(.callout).foregroundStyle(.secondary)
                if state.profile.voiceFn { LabeledContent("同时发送", value: "Fn / 地球键") }
            }
        }
    }

    private func keyLabel(_ key: RemoteButton, name: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: key.symbol)
                .font(.system(size: PanelControlMetrics.fontSize))
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(name).font(PanelControlMetrics.font).fixedSize()
        }
    }

    private func select(_ target: Editing?) {
        cancelCapture()
        pendingAction = nil
        choosingAction = target.map { $0.key != .voice } ?? false
        showActions(initialActionPage(for: target))
        withAnimation(reduceMotion ? nil : PanelMotion.disclosure) { editing = target }
    }

    private func initialActionPage(for target: Editing?) -> ActionPage {
        let fallback: ActionCategory = plugin.supportsHostActions ? .tools : .general
        guard let target, let profile = plugin.editor?.profile else { return .list(fallback) }
        if let appID,
            profile.applications?[appID]?.buttons[target.key.rawValue]?.actions[target.gesture.rawValue] == nil
        {
            return .list(.general)
        }
        let binding = profile.resolved(for: appID).buttons[target.key.rawValue] ?? RemoteBinding()
        let action = binding[target.gesture].editableAction
        if action.typelessMode != nil && plugin.supportsHostActions { return .typeless }
        if let host = action.hostAction, plugin.supportsHostActions {
            switch host {
            case .screenshot, .cleanup, .cover, .drive: return .list(.tools)
            case .toggleKeepAwake, .fan, .deviceMode, .selectDevice, .power, .cancelPower: return .list(.system)
            }
        }
        if ActionCategory.media.standardActions.contains(action.kind) { return .list(.media) }
        return .list(action.kind == .none ? fallback : .general)
    }

    private func showActions(_ page: ActionPage) {
        deviceQuery = ""
        actionPage = page
    }

    private func updatePressedKey(_ key: RemoteButton, down: Bool) {
        if down { pressedRow = key } else if pressedRow == key { pressedRow = nil }
    }

    private func detail(_ target: Editing, binding: RemoteBinding, state: RemoteEditorState) -> some View {
        let key = target.key
        let override = appID.flatMap { state.profile.applications?[$0]?.buttons[key.rawValue] }
        let action = binding[target.gesture].editableAction
        let editingSavedLongAction = target.gesture == .long && binding.hold == .repeatSingle
        let inheritsAction = appID != nil && override?.actions[target.gesture.rawValue] == nil
        return VStack(alignment: .leading, spacing: 10) {
            actionPicker(
                target, action: action, inherits: inheritsAction, savedLong: editingSavedLongAction,
                revision: state.revision)
            if target.gesture == .long {
                repeatSettings(
                    binding, key: key, inherits: appID != nil && override?.hold == nil,
                    revision: state.revision)
            }
            if binding.rapid {
                Text("允许快速连按").font(.callout).foregroundStyle(.secondary)
            }
        }
        .disabled(plugin.pending != nil || state.problem != nil)
    }

    private func actionPicker(
        _ target: Editing, action: RemoteAction, inherits: Bool, savedLong: Bool, revision: UUID?
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(target.key.matrixName + " · " + (savedLong ? "长按预设" : target.gesture.name))
                    .accessibilityIdentifier("remote.editingGesture")
                Spacer(minLength: 8)
                Button("取消") {
                    if recording != nil { cancelCapture() } else { select(nil) }
                }
                .buttonStyle(PanelBorderlessButtonStyle())
                .keyboardShortcut(recording == nil ? .cancelAction : nil)
                .accessibilityIdentifier("remote.action.cancel")
            }
            .font(PanelControlMetrics.font)
            .frame(height: PanelControlMetrics.height)

            if let revision = recording {
                KeyRecorder { captured in
                    guard recording == revision else { return }
                    cancelCapture()
                    setAction(captured, target: target, revision: revision)
                }
                .frame(height: PanelControlMetrics.height)
            } else {
                actionList(target, action: action, inherits: inherits, revision: revision)
            }
        }
        .padding(8)
        .frame(height: 192, alignment: .topLeading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("remote.action")
    }

    private func actionList(_ target: Editing, action: RemoteAction, inherits: Bool, revision: UUID?) -> some View {
        let sources = availableDevices
        return VStack(spacing: 6) {
            if case .list(let category) = actionPage {
                categoryBar(selected: category)
            } else {
                HStack(spacing: 8) {
                    Button {
                        showActions(.list(actionPage.category))
                    } label: {
                        Label(actionPage.category.rawValue, systemImage: "chevron.left")
                    }
                    .buttonStyle(PanelBorderlessButtonStyle())
                    .accessibilityLabel("返回" + actionPage.category.rawValue)
                    .accessibilityIdentifier("remote.action.back")
                    Text(actionPage.title).font(PanelControlMetrics.font)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
                .frame(height: PanelControlMetrics.height)
            }
            if sources.count > 4 || !deviceQuery.isEmpty {
                TextField("搜索设备", text: $deviceQuery)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("remote.action.search")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    switch actionPage {
                    case .list(let category):
                        categoryActions(
                            category, target: target, action: action, inherits: inherits, revision: revision)
                    case .drive:
                        hostActionButton(
                            .drive(open: true), selected: action.hostAction, target: target, revision: revision)
                        hostActionButton(
                            .drive(open: false), selected: action.hostAction, target: target, revision: revision)
                    case .typeless:
                        ForEach(RemoteAction.TypelessMode.allCases, id: \.self) { mode in
                            actionOption(mode.title, selected: mode == action.typelessMode && !inherits) {
                                setAction(RemoteAction(typelessMode: mode), target: target, revision: revision)
                            }
                            .accessibilityIdentifier("remote.action.typeless.\(mode.rawValue)")
                        }
                    case .fan:
                        fanActions(target, selected: action.hostAction, revision: revision)
                    case .device(let channel):
                        deviceActions(
                            channel, sources: sources, target: target, selected: action.hostAction, revision: revision)
                    case .power:
                        ForEach(ShutdownAction.systemActions, id: \.self) { command in
                            hostActionButton(
                                .power(command), selected: action.hostAction, target: target, revision: revision)
                        }
                        hostActionButton(.cancelPower, selected: action.hostAction, target: target, revision: revision)
                    }
                }
            }
            .id(actionPage)
            .panelPageChange(actionPage)
        }
    }

    private func categoryBar(selected: ActionCategory) -> some View {
        let categories: [ActionCategory] = plugin.supportsHostActions ? ActionCategory.allCases : [.media, .general]
        return HStack(spacing: 0) {
            ForEach(categories, id: \.self) { category in
                Button {
                    if category != selected { showActions(.list(category)) }
                } label: {
                    Text(category.rawValue)
                        .font(PanelControlMetrics.font)
                        .foregroundStyle(category == selected ? Color.accentColor : .secondary)
                        .animation(reduceMotion ? nil : PanelMotion.feedback, value: category == selected)
                        .frame(maxWidth: .infinity)
                        .frame(height: PanelControlMetrics.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(category == selected ? .isSelected : [])
                .accessibilityIdentifier("remote.action.category.\(category.rawValue)")
            }
        }
    }

    private var availableDevices: [Source] {
        guard case .device(let channel) = actionPage,
            let snapshot = model.controllers.first(where: { $0.channel == channel })?.snapshot
        else { return [] }
        return snapshot.sources.filter { snapshot.isAvailable($0.id) }
    }

    @ViewBuilder
    private func categoryActions(
        _ category: ActionCategory, target: Editing, action: RemoteAction, inherits: Bool, revision: UUID?
    ) -> some View {
        switch category {
        case .tools:
            hostActionButton(.screenshot(), selected: action.hostAction, target: target, revision: revision)
            hostActionButton(
                .screenshot(copiesSelection: true), selected: action.hostAction, target: target, revision: revision)
            hostActionButton(
                .screenshot(translatesSelection: true), selected: action.hostAction, target: target, revision: revision)
            groupButton(.typeless)
            hostActionButton(.cleanup, selected: action.hostAction, target: target, revision: revision)
            hostActionButton(.cover, selected: action.hostAction, target: target, revision: revision)
            groupButton(.drive)
        case .system:
            groupButton(.fan).disabled(model.fan.snapshot.fans.isEmpty)
            ForEach(Channel.allCases) { channel in groupButton(.device(channel)) }
            hostActionButton(.toggleKeepAwake, selected: action.hostAction, target: target, revision: revision)
            groupButton(.power)
        case .media, .general:
            if category == .general && appID != nil {
                actionOption("沿用默认动作", selected: inherits) {
                    setAction(nil, target: target, revision: revision)
                }
            }
            ForEach(category.standardActions, id: \.self) { kind in
                let showsCurrent = kind == action.kind && (kind == .shortcut || kind == .openApplication)
                actionOption(
                    showsCurrent ? kind.panelTitle + " · " + action.title : kind.panelTitle,
                    selected: kind == action.kind && !inherits
                ) {
                    choose(kind, target: target, revision: revision)
                }
            }
        }
    }

    private func groupButton(_ page: ActionPage) -> some View {
        actionOption(page.title, symbol: "chevron.right") { showActions(page) }
            .accessibilityIdentifier("remote.action.group.\(page.title)")
    }

    private func actionOption(
        _ title: String, selected: Bool = false, symbol: String? = nil, perform: @escaping () -> Void
    ) -> some View {
        Button(action: perform) {
            HStack(spacing: 4) {
                Text(title)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let indicator = symbol ?? (selected ? "checkmark" : nil) {
                    Image(systemName: indicator)
                        .font(.caption)
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                        .accessibilityHidden(true)
                }
            }
            .font(PanelControlMetrics.font)
            .padding(.horizontal, 6)
            .frame(minHeight: 25)
            .contentShape(Rectangle())
        }
        .buttonStyle(RemoteRowPressStyle(selected: false) { _ in })
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func repeatSettings(_ binding: RemoteBinding, key: RemoteButton, inherits: Bool, revision: UUID?)
        -> some View
    {
        let mode = binding.hold ?? .once
        let repeated = mode == .repeatSingle ? binding.single : binding.long
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("连发")
                Spacer(minLength: 8)
                PanelChoiceMenu(title: "长按连发", current: (inherits ? "沿用默认 · " : "") + mode.repeatTitle) {
                    if appID != nil {
                        Button("沿用默认") { setRepeatMode(nil, key: key, revision: revision) }
                    }
                    ForEach(RemoteHoldMode.allCases, id: \.self) { option in
                        Button(option.repeatTitle) { setRepeatMode(option, key: key, revision: revision) }
                            .disabled(
                                (option == .repeatSingle && !binding.single.canRepeat)
                                    || (option == .repeatLong && !binding.long.canRepeat))
                    }
                }
                .accessibilityIdentifier("remote.hold")
            }
            if mode != .once && !repeated.canRepeat {
                Text(repeated.kind == .none ? "连发动作未设置" : "此动作只执行一次")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func setRepeatMode(_ mode: RemoteHoldMode?, key: RemoteButton, revision: UUID?) {
        cancelCapture()
        plugin.configure(.hold(app: appID, button: key, mode: mode), revision: revision)
    }

    private func fanActions(_ target: Editing, selected: RemoteHostAction?, revision: UUID?) -> some View {
        let fans = model.fan.snapshot.fans
        return ForEach(fans) { fan in
            let label = fans.count == 1 ? nil : "风扇 \(fan.id + 1)"
            ForEach(RemoteHostAction.FanPreset.allCases, id: \.self) { preset in
                hostActionButton(
                    .fan(id: fan.id, preset: preset), title: label.map { $0 + " · " + preset.title } ?? preset.title,
                    label: label, selected: selected, target: target, revision: revision)
            }
        }
    }

    @ViewBuilder
    private func deviceActions(
        _ channel: Channel, sources: [Source], target: Editing, selected: RemoteHostAction?, revision: UUID?
    ) -> some View {
        if deviceQuery.isEmpty {
            ForEach(RemoteHostAction.DeviceMode.allCases, id: \.self) { mode in
                hostActionButton(
                    .deviceMode(channel, mode), title: mode.title, selected: selected, target: target,
                    revision: revision)
            }
        }
        let matching = sources.filter { deviceQuery.isEmpty || $0.name.localizedStandardContains(deviceQuery) }
        ForEach(matching) { source in
            hostActionButton(
                .selectDevice(channel, id: source.id), title: source.name, label: source.name,
                selected: selected, target: target, revision: revision)
        }
        if !deviceQuery.isEmpty && matching.isEmpty {
            Text("没有匹配的设备").foregroundStyle(.secondary)
        }
    }

    private func hostActionButton(
        _ action: RemoteHostAction, title: String? = nil, label: String? = nil, selected: RemoteHostAction?,
        target: Editing, revision: UUID?
    ) -> some View {
        actionOption(title ?? action.panelTitle(label: label), selected: action == selected) {
            setAction(RemoteAction(hostAction: action, label: label), target: target, revision: revision)
        }
    }

    private func beginCapture(_ revision: UUID?) {
        guard let revision else { return }
        recording = revision
    }

    private func cancelCapture() {
        if recording != nil { recording = nil }
    }

    private func setAction(_ value: RemoteAction?, target: Editing, revision: UUID?) {
        guard editing == target else { return }
        pendingAction = plugin.configure(
            .action(app: appID, button: target.key, gesture: target.gesture, value: value), revision: revision)
    }

    private func choose(_ kind: RemoteAction.Kind, target: Editing, revision: UUID?) {
        guard editing == target else { return }
        cancelCapture()
        if kind == .shortcut {
            beginCapture(revision)
            return
        }
        var action = RemoteAction(kind)
        if kind == .openApplication {
            guard let app = pickRemoteApplication(protectInteraction: protectInteraction) else { return }
            action.bundleID = app.id
            action.path = app.url.path
            action.label = app.name
        }
        setAction(action, target: target, revision: revision)
    }
}

@MainActor
func pickRemoteApplication(protectInteraction: (Bool) -> Void) -> (id: String, name: String, url: URL)? {
    protectInteraction(true)
    defer { protectInteraction(false) }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.applicationBundle]
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url),
        let id = bundle.bundleIdentifier
    else { return nil }
    return (id, url.deletingPathExtension().lastPathComponent, url)
}

private struct RemoteFaceZoom<Content: View>: View, Animatable {
    var progress: CGFloat
    @ViewBuilder let content: (CGFloat) -> Content

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let progress = min(1, max(0, self.progress))
        let thumbnailScale = 47 / RemoteFaceLayout.size(at: 1).height
        let scale = thumbnailScale + (0.15 - thumbnailScale) * progress
        let size = RemoteFaceLayout.size(at: scale)
        GeometryReader { geometry in
            let centeredOffset = max(0, geometry.size.width - size.width) / 2
            content(scale)
                .offset(x: centeredOffset * progress)
        }
        .frame(height: size.height)
    }
}

extension RemoteButton {
    fileprivate var matrixName: String {
        name.hasSuffix("键") ? name.dropLast().trimmingCharacters(in: .whitespaces) : name
    }

    fileprivate var symbol: String {
        switch self {
        case .ok: "circle.inset.filled"
        case .power: "power"
        case .voice: "mic"
        case .up: "chevron.up"
        case .down: "chevron.down"
        case .left: "arrow.left"
        case .right: "arrow.right"
        case .back: "arrow.uturn.backward"
        case .home: "house"
        case .volumeUp: "plus"
        case .volumeDown: "minus"
        case .menu: "line.3.horizontal"
        case .tv: "tv"
        }
    }
}

extension RemoteAction {
    fileprivate var panelTitle: String {
        if let hostAction { return hostAction.panelTitle(label: label) }
        return kind == .playPause ? kind.panelTitle : title
    }

    fileprivate var matrixTitle: String {
        if let typelessMode { return typelessMode.title }
        return switch kind {
        case .none: "—"
        case .shortcut:
            if keycaps.count <= 1 {
                title
            } else {
                keycaps.map { cap in
                    RemoteModifier.all.first { $0.title == cap }?.genericTitle ?? cap
                }.joined(separator: "\u{200B}")
            }
        default: panelTitle
        }
    }
}

extension RemoteAction.Kind {
    fileprivate var panelTitle: String { self == .playPause ? "播放/暂停" : title }
}

extension RemoteHostAction {
    fileprivate func panelTitle(label: String?) -> String {
        switch self {
        case .cleanup: "清理"
        case .cover: "收藏封面"
        default: title(label: label)
        }
    }
}

extension RemoteHoldMode {
    fileprivate var repeatTitle: String { self == .once ? "关闭" : title }
}

private struct RemoteRowPressStyle: ButtonStyle {
    let selected: Bool
    var muted = false
    let pressing: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        let active = configuration.isPressed || selected
        configuration.label
            .foregroundStyle(active ? Color.accentColor : muted ? .secondary : .primary)
            .background(active ? Color.accentColor.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .onChange(of: configuration.isPressed) { _, down in pressing(down) }
            .onDisappear { pressing(false) }
    }
}
