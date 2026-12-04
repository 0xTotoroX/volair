// [INPUT]: 已验证插件回读的配置、连接与权限状态，及同目录插件的 RC003 投影。
// [OUTPUT]: 快捷键页内的方案、位置选键与单手势编辑。
// [POS]: 快捷键页的遥控器设置区，配置提交通过配套进程。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import VorsmateCore
import VorsmateRemoteUI

struct RemoteShortcutSettings: View {
    @ObservedObject var plugin: RemoteCompanion
    @ObservedObject var model: AppModel
    let protectInteraction: (Bool) -> Void
    let onOpenTypeless: () -> Void
    @State private var selectedKey = RemoteButton.ok
    @State private var gesture = RemoteGesture.single
    @State private var appID: String?
    @State private var showsFace = false
    @State private var recording: UUID?
    @State private var addingID: String?
    @State private var deleting: (id: String, revision: UUID)?

    private let buttons: [RemoteButton] = [
        .ok, .power, .up, .down, .left, .right, .back, .home, .volumeUp, .volumeDown, .menu, .tv, .voice,
    ]

    private var enabled: Bool { model.enabledPlugins.contains(.remote) }

    var body: some View {
        PanelSectionCard {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("小米遥控器")
                            .font(.system(size: 16, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("shortcuts.remoteKeys")
                        Text(plugin.editor?.status ?? plugin.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !enabled {
                        Button("开启") { model.setPlugin(.remote, enabled: true) }
                            .buttonStyle(PanelCommandButtonStyle())
                            .accessibilityIdentifier("remote.enable")
                    }
                }
                if enabled {
                    editor
                    Button(action: onOpenTypeless) {
                        HStack {
                            Label("Typeless 诊断与恢复", systemImage: "waveform.path.ecg")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        .font(.callout)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("remote.typeless")
                }
            }
            .padding(14)
        }
        .onChange(of: enabled, initial: true) { _, enabled in
            if enabled { plugin.beginEditing() } else { plugin.endEditing() }
        }
        .onChange(of: selectedKey) { _, _ in cancelCapture() }
        .onChange(of: gesture) { _, _ in cancelCapture() }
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
            plugin.endEditing()
            cancelCapture()
            if deleting != nil {
                deleting = nil
                protectInteraction(false)
            }
        }
    }

    private var gestures: some View {
        HStack {
            Text("手势").font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            PanelChoiceMenu(title: "遥控器按键手势", current: gesture.name) {
                Picker("手势", selection: $gesture) {
                    ForEach(RemoteGesture.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .accessibilityIdentifier("remote.gesture")
        }
    }

    @ViewBuilder private var editor: some View {
        if let state = plugin.editor {
            scopePicker(state)
            HStack {
                Text("按键").font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                PanelChoiceMenu(title: "实体键", current: selectedKey.name) {
                    Picker("实体键", selection: $selectedKey) {
                        ForEach(buttons) { button in Text(button.name).tag(button) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .accessibilityIdentifier("remote.key")
            }
            if plugin.face != nil {
                DisclosureGroup("机身选键", isExpanded: $showsFace) {
                    RemoteFace(
                        selected: $selectedKey, image: plugin.face, scale: 0.15,
                        highlighted: Set(state.highlightedButtons ?? [])
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
                }
                .font(.callout)
                .accessibilityIdentifier("remote.position")
            }
            keySettings(selectedKey, state)
            if let problem = plugin.editorError ?? state.problem {
                PanelInlineNotice(text: problem, isError: true)
            } else if let feedback = state.feedback {
                PanelInlineNotice(text: feedback)
            }
            if state.needsInput || state.needsPost {
                HStack(spacing: 8) {
                    if state.needsInput {
                        Button("输入监控设置") { plugin.requestPermission(input: true) }
                    }
                    if state.needsPost {
                        Button("辅助功能设置") { plugin.requestPermission(input: false) }
                    }
                }
                .buttonStyle(PanelCommandButtonStyle())
            }
        } else if let issue = plugin.editorError {
            PanelInlineNotice(text: issue, isError: true)
            Button("重新连接") { plugin.beginEditing() }
                .buttonStyle(PanelCommandButtonStyle())
        } else {
            ProgressView("正在读取按键配置").controlSize(.small)
        }
    }

    @ViewBuilder private func keySettings(_ key: RemoteButton, _ state: RemoteEditorState) -> some View {
        if key == .voice {
            LabeledContent("按住说话", value: "MiRemoteV 2ch")
            Text(state.voice).font(.callout).foregroundStyle(.secondary)
            if state.profile.voiceFn { LabeledContent("同时发送", value: "Fn / 地球键") }
        } else {
            gestures
            let binding = state.profile.resolved(for: appID).buttons[key.rawValue] ?? RemoteBinding()
            let override = appID.flatMap { state.profile.applications?[$0]?.buttons[key.rawValue] }
            let saved = binding[gesture]
            let action = saved.editableAction
            let selectedTitle = action.kind == .vorsmate ? action.title : action.kind.title
            let menuTitle =
                appID != nil && override?.actions[gesture.rawValue] == nil
                ? "沿用默认 · " + selectedTitle : selectedTitle
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("动作").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    PanelChoiceMenu(
                        title: "按键动作",
                        current: menuTitle.count > 22 ? String(menuTitle.prefix(22)) + "…" : menuTitle
                    ) {
                        if appID != nil {
                            Button("沿用默认动作") { setAction(nil, key: key, revision: state.revision) }
                        }
                        if plugin.supportsHostActions {
                            Menu("Vorsmate") { hostActionMenu(key, revision: state.revision) }
                                .accessibilityIdentifier("remote.hostActions")
                        }
                        ForEach(RemoteAction.Kind.choices, id: \.self) { kind in
                            Button(kind.title) { choose(kind, key: key, revision: state.revision) }
                        }
                    }.accessibilityIdentifier("remote.action")
                }
                if let revision = recording {
                    HStack {
                        KeyRecorder { captured in
                            guard recording != nil else { return }
                            cancelCapture()
                            setAction(captured, key: key, revision: revision)
                        }.frame(height: 24)
                        Button("取消") { cancelCapture() }
                            .buttonStyle(PanelCommandButtonStyle())
                    }
                } else if action.kind == .shortcut {
                    HStack {
                        Text("组合键").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        PanelChoiceMenu(title: "按键快捷键", current: "设置") {
                            Text(action.keycaps.joined(separator: " "))
                            Button("录入") { beginCapture(state.revision) }
                        }
                        .accessibilityIdentifier("remote.record")
                    }
                } else if action.kind == .openApplication {
                    LabeledContent("应用", value: action.title)
                    Button("更换应用…") { choose(.openApplication, key: key, revision: state.revision) }
                        .buttonStyle(PanelCommandButtonStyle())
                }
                HStack {
                    Text("按住时").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    let mode = binding.hold ?? .once
                    let inherited = appID != nil && override?.hold == nil
                    PanelChoiceMenu(title: "按住时", current: (inherited ? "沿用默认 · " : "") + mode.title) {
                        if appID != nil {
                            Button("沿用默认方式") {
                                plugin.configure(
                                    .hold(app: appID, button: key, mode: nil), revision: state.revision)
                            }
                        }
                        ForEach(RemoteHoldMode.allCases, id: \.self) { mode in
                            Button(mode.title) {
                                plugin.configure(
                                    .hold(app: appID, button: key, mode: mode), revision: state.revision)
                            }.disabled(
                                (mode == .repeatSingle && !binding.single.canRepeat)
                                    || (mode == .repeatLong && !binding.long.canRepeat))
                        }
                    }.accessibilityIdentifier("remote.hold")
                }
                if let mode = binding.hold, mode != .once {
                    let repeated = mode == .repeatSingle ? binding.single : binding.long
                    let note =
                        if repeated.kind == .none { "先设置要连发的动作" } else if repeated.canRepeat {
                            "按住后连续执行「" + repeated.title + "」，松手停止"
                        } else { "按住只执行一次「" + repeated.title + "」" }
                    Text(note)
                        .font(.callout).foregroundStyle(.secondary)
                }
                if binding.rapid {
                    Text("允许快速连按").font(.callout).foregroundStyle(.secondary)
                }
            }
            .disabled(plugin.pending != nil || state.problem != nil)
        }
    }

    @ViewBuilder
    private func hostActionMenu(_ key: RemoteButton, revision: UUID?) -> some View {
        hostActionButton(.screenshot, key: key, revision: revision)
        hostActionButton(.cleanup, key: key, revision: revision)
        hostActionButton(.toggleKeepAwake, key: key, revision: revision)
        hostActionButton(.cover, key: key, revision: revision)
        Menu("网盘") {
            hostActionButton(.drive(open: true), key: key, revision: revision)
            hostActionButton(.drive(open: false), key: key, revision: revision)
        }
        let fans = model.fan.snapshot.fans
        Menu("风扇") {
            if let fan = fans.first, fans.count == 1 {
                fanActions(fan.id, label: nil, key: key, revision: revision)
            } else {
                ForEach(fans) { fan in
                    let label = "风扇 \(fan.id + 1)"
                    Menu(label) { fanActions(fan.id, label: label, key: key, revision: revision) }
                }
            }
        }
        .disabled(fans.isEmpty)
        ForEach(Channel.allCases) { channel in
            Menu(channel.title) {
                ForEach(RemoteHostAction.DeviceMode.allCases, id: \.self) { mode in
                    hostActionButton(.deviceMode(channel, mode), title: mode.title, key: key, revision: revision)
                }
                if let snapshot = model.controllers.first(where: { $0.channel == channel })?.snapshot {
                    ForEach(snapshot.sources.filter { snapshot.isAvailable($0.id) }) { source in
                        hostActionButton(
                            .selectDevice(channel, id: source.id), title: source.name, label: source.name,
                            key: key, revision: revision)
                    }
                }
            }
        }
        Menu("电源") {
            ForEach(ShutdownAction.allCases, id: \.self) { action in
                hostActionButton(.power(action), key: key, revision: revision)
            }
            hostActionButton(.cancelPower, key: key, revision: revision)
        }
    }

    private func fanActions(_ id: Int, label: String?, key: RemoteButton, revision: UUID?) -> some View {
        ForEach(RemoteHostAction.FanPreset.allCases, id: \.self) { preset in
            hostActionButton(
                .fan(id: id, preset: preset), title: preset.title, label: label, key: key, revision: revision)
        }
    }

    private func hostActionButton(
        _ action: RemoteHostAction, title: String? = nil, label: String? = nil, key: RemoteButton, revision: UUID?
    ) -> some View {
        Button(title ?? action.title(label: label)) {
            cancelCapture()
            setAction(RemoteAction(hostAction: action, label: label), key: key, revision: revision)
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
                Text("键位方案").font(.callout).foregroundStyle(.secondary)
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

    private func setAction(_ value: RemoteAction?, key: RemoteButton, revision: UUID?) {
        plugin.configure(.action(app: appID, button: key, gesture: gesture, value: value), revision: revision)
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

    private func choose(_ kind: RemoteAction.Kind, key: RemoteButton, revision: UUID?) {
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
        setAction(action, key: key, revision: revision)
    }
}
