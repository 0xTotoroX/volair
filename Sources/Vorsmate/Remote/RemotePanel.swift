// [INPUT]: 已验证插件回读的配置、连接与权限状态，及同目录插件的 RC003 投影。
// [OUTPUT]: 工具页的三手势键位矩阵、长按连发编辑和居中缩放的机身选键。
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

    @ObservedObject var plugin: RemoteCompanion
    @Binding var appID: String?
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let protectInteraction: (Bool) -> Void
    @State private var editing: Editing?
    @State private var showsFace = false
    @State private var recording: UUID?
    @State private var pressedRow: RemoteButton?
    @State private var addingID: String?
    @State private var deleting: (id: String, revision: UUID)?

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
                Button("重新连接") { plugin.beginEditing() }
                    .buttonStyle(PanelCommandButtonStyle())
            } else {
                ProgressView("正在读取按键配置").controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: appID) { _, _ in cancelCapture() }
        .onChange(of: plugin.editor?.revision) { _, _ in
            guard let state = plugin.editor else { return }
            if let addingID, state.profile.applications?[addingID] != nil {
                appID = addingID
                self.addingID = nil
            } else if let appID, state.profile.applications?[appID] == nil {
                self.appID = nil
            }
        }
        .confirmationDialog(
            "移除这个应用的专属键位？",
            isPresented: Binding(
                get: { deleting != nil },
                set: {
                    if !$0 {
                        deleting = nil
                        protectInteraction(false)
                    }
                })
        ) {
            if let deleting {
                Button("移除方案", role: .destructive) {
                    plugin.configure(.removeApp(id: deleting.id), revision: deleting.revision)
                }
            }
            Button("取消", role: .cancel) {}
        }
        .onDisappear {
            cancelCapture()
            if deleting != nil {
                deleting = nil
                protectInteraction(false)
            }
        }
    }

    private func overview(_ state: RemoteEditorState) -> some View {
        let highlighted = Set(state.highlightedButtons ?? [])
        let mapping = state.profile.resolved(for: appID)
        return VStack(alignment: .leading, spacing: 10) {
            if let face = plugin.face {
                facePicker(face, highlighted: highlighted)
            }

            scopePicker(state)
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
                }
            }
        }
    }

    private func matrixCell(_ target: Editing, binding: RemoteBinding) -> some View {
        let selected = editing == target
        let mode = target.gesture == .long ? binding.hold ?? .once : .once
        let action = binding[mode == .repeatSingle ? .single : target.gesture].editableAction
        let prefix = mode != .once && action.canRepeat ? "连发 " : ""
        let fullTitle = action.kind == .openApplication && action.label != nil ? "打开 " + action.title : action.title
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
        editing = target
    }

    private func updatePressedKey(_ key: RemoteButton, down: Bool) {
        if down { pressedRow = key } else if pressedRow == key { pressedRow = nil }
    }

    private func detail(_ target: Editing, binding: RemoteBinding, state: RemoteEditorState) -> some View {
        let key = target.key
        let override = appID.flatMap { state.profile.applications?[$0]?.buttons[key.rawValue] }
        let action = binding[target.gesture].editableAction
        let editingSavedLongAction = target.gesture == .long && binding.hold == .repeatSingle
        let selectedTitle = action.kind == .vorsmate ? action.title : action.kind.title
        let menuTitle =
            appID != nil && override?.actions[target.gesture.rawValue] == nil
            ? "沿用默认 · " + selectedTitle : selectedTitle
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(editingSavedLongAction ? "长按预设" : target.gesture.name + "动作")
                    .accessibilityIdentifier("remote.editingGesture")
                Spacer()
                PanelChoiceMenu(
                    title: "按键动作",
                    current: menuTitle.count > 16 ? String(menuTitle.prefix(16)) + "…" : menuTitle
                ) {
                    if appID != nil {
                        Button("沿用默认动作") { setAction(nil, target: target, revision: state.revision) }
                    }
                    if plugin.supportsHostActions {
                        Menu("Vorsmate") { hostActionMenu(target, revision: state.revision) }
                            .accessibilityIdentifier("remote.hostActions")
                    }
                    ForEach(RemoteAction.Kind.choices, id: \.self) { kind in
                        Button(kind.title) { choose(kind, target: target, revision: state.revision) }
                    }
                }.accessibilityIdentifier("remote.action")
            }
            if menuTitle.count > 16 {
                Text(menuTitle).font(.callout).foregroundStyle(.secondary)
            }
            if let revision = recording {
                HStack {
                    KeyRecorder { captured in
                        guard recording != nil else { return }
                        cancelCapture()
                        setAction(captured, target: target, revision: revision)
                    }.frame(height: 24)
                    Button("取消") { cancelCapture() }
                        .buttonStyle(PanelCommandButtonStyle())
                }
            } else if action.kind == .shortcut {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("快捷键")
                        Text(action.keycaps.joined(separator: " "))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("remote.shortcutValue")
                    }
                    Spacer(minLength: 8)
                    Button("录入") { beginCapture(state.revision) }
                        .buttonStyle(PanelCommandButtonStyle())
                        .accessibilityIdentifier("remote.record")
                }
            } else if action.kind == .openApplication {
                LabeledContent("应用", value: action.title)
                Button("更换应用…") { choose(.openApplication, target: target, revision: state.revision) }
                    .buttonStyle(PanelCommandButtonStyle())
            }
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

    @ViewBuilder
    private func hostActionMenu(_ target: Editing, revision: UUID?) -> some View {
        hostActionButton(.screenshot, target: target, revision: revision)
        hostActionButton(.cleanup, target: target, revision: revision)
        hostActionButton(.toggleKeepAwake, target: target, revision: revision)
        hostActionButton(.cover, target: target, revision: revision)
        Menu("网盘") {
            hostActionButton(.drive(open: true), target: target, revision: revision)
            hostActionButton(.drive(open: false), target: target, revision: revision)
        }
        let fans = model.fan.snapshot.fans
        Menu("风扇") {
            if let fan = fans.first, fans.count == 1 {
                fanActions(fan.id, label: nil, target: target, revision: revision)
            } else {
                ForEach(fans) { fan in
                    let label = "风扇 \(fan.id + 1)"
                    Menu(label) { fanActions(fan.id, label: label, target: target, revision: revision) }
                }
            }
        }
        .disabled(fans.isEmpty)
        ForEach(Channel.allCases) { channel in
            Menu(channel.title) {
                ForEach(RemoteHostAction.DeviceMode.allCases, id: \.self) { mode in
                    hostActionButton(.deviceMode(channel, mode), title: mode.title, target: target, revision: revision)
                }
                if let snapshot = model.controllers.first(where: { $0.channel == channel })?.snapshot {
                    ForEach(snapshot.sources.filter { snapshot.isAvailable($0.id) }) { source in
                        hostActionButton(
                            .selectDevice(channel, id: source.id), title: source.name, label: source.name,
                            target: target, revision: revision)
                    }
                }
            }
        }
        Menu("电源") {
            ForEach(ShutdownAction.allCases, id: \.self) { action in
                hostActionButton(.power(action), target: target, revision: revision)
            }
            hostActionButton(.cancelPower, target: target, revision: revision)
        }
    }

    private func fanActions(_ id: Int, label: String?, target: Editing, revision: UUID?) -> some View {
        ForEach(RemoteHostAction.FanPreset.allCases, id: \.self) { preset in
            hostActionButton(
                .fan(id: id, preset: preset), title: preset.title, label: label, target: target, revision: revision)
        }
    }

    private func hostActionButton(
        _ action: RemoteHostAction, title: String? = nil, label: String? = nil, target: Editing, revision: UUID?
    ) -> some View {
        Button(title ?? action.title(label: label)) {
            cancelCapture()
            setAction(RemoteAction(hostAction: action, label: label), target: target, revision: revision)
        }
    }

    private func beginCapture(_ revision: UUID?) {
        guard let revision else { return }
        protectInteraction(true)
        recording = revision
    }

    private func cancelCapture() {
        if recording != nil {
            recording = nil
            protectInteraction(false)
        }
    }

    private func scopePicker(_ state: RemoteEditorState) -> some View {
        let maps = state.profile.applications ?? [:]
        let active = state.frontApp.flatMap { maps[$0]?.name } ?? "默认"
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("键位方案")
                Spacer()
                PanelChoiceMenu(title: "键位方案", current: appID.flatMap { maps[$0]?.name } ?? "默认") {
                    Button("默认") { appID = nil }
                    ForEach(maps.keys.sorted(), id: \.self) { id in
                        Button(maps[id]?.name ?? id) { appID = id }
                    }
                    Button("添加应用方案…") {
                        guard let app = pickApplication() else { return }
                        if maps[app.id] != nil {
                            appID = app.id
                            return
                        }
                        addingID = app.id
                        plugin.configure(.addApp(id: app.id, name: app.name), revision: state.revision)
                    }
                    if let appID, let revision = state.revision {
                        Button("移除当前应用方案…") {
                            cancelCapture()
                            protectInteraction(true)
                            deleting = (appID, revision)
                        }
                    }
                }.disabled(plugin.pending != nil).accessibilityIdentifier("remote.scope")
            }
            if state.frontApp.flatMap({ maps[$0] == nil ? nil : $0 }) != appID {
                Text("当前生效 · " + active).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func setAction(_ value: RemoteAction?, target: Editing, revision: UUID?) {
        guard editing == target else { return }
        plugin.configure(
            .action(app: appID, button: target.key, gesture: target.gesture, value: value), revision: revision)
    }

    private func pickApplication() -> (id: String, name: String, url: URL)? {
        cancelCapture()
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

    private func choose(_ kind: RemoteAction.Kind, target: Editing, revision: UUID?) {
        guard editing == target else { return }
        cancelCapture()
        if kind == .shortcut {
            beginCapture(revision)
            return
        }
        var action = RemoteAction(kind)
        if kind == .openApplication {
            guard let app = pickApplication() else { return }
            action.bundleID = app.id
            action.path = app.url.path
            action.label = app.name
        }
        setAction(action, target: target, revision: revision)
    }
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
    fileprivate var matrixTitle: String {
        switch kind {
        case .none: "—"
        case .playPause: "播放/暂停"
        case .shortcut:
            if keycaps.count <= 1 {
                title
            } else {
                keycaps.map { cap in
                    RemoteModifier.all.first { $0.title == cap }?.genericTitle ?? cap
                }.joined(separator: "\u{200B}")
            }
        default: title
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
