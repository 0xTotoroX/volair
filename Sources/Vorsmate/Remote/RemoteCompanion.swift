// [INPUT]: 同目录的配套签名应用（支持 Volair 与旧包名）、PluginHost 开关与显隐通知。
// [OUTPUT]: 可选插件发现、面板按键、保存回执、菜单栏活动、遥控器摘要与预设菜单及行内编辑保护。
// [POS]: 控制管道随宿主退出关闭；宿主不获取输入监控权限。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import Combine
import Security
import SwiftUI
import VorsmateCore

@MainActor
final class RemoteCompanion: ObservableObject, VorsmatePlugin {
    let id = PluginID.remote
    @Published private(set) var available = false
    @Published private(set) var status = "已停用"
    @Published private(set) var activeProfileLabel: String?
    @Published private(set) var editor: RemoteEditorState?
    @Published private(set) var editorError: String?
    @Published private(set) var actionError: String?
    @Published private(set) var issue: String?
    @Published private(set) var pending: UUID?
    private var discovery: Task<Void, Never>?
    private var observing = false
    private var panelSession: UUID?
    let panelKeys = PassthroughSubject<RemoteButton, Never>()

    private func observePanel() {
        send(.observe)
        if let panelSession { send(.navigatePanel(panelSession)) }
    }
    private(set) var face: NSImage?
    var voiceReadiness: (Bool?) -> Void = { _ in }
    var onActivity: (RemoteActivity) -> Void = { _ in }
    var onSessionClosed: () -> Void = {}
    var performHostAction: ((RemoteHostAction) throws -> Void)?
    private let preview: Bool
    private var wanted = false
    private var stopping = false
    private var child: Process?
    private var control: FileHandle?
    private var url: URL {
        let directory = Bundle.main.bundleURL.deletingLastPathComponent()
        let companion = directory.appending(path: "VolairRemote.app")
        return FileManager.default.fileExists(atPath: companion.path)
            ? companion : directory.appending(path: "VorsmateRemote.app")
    }

    init(preview: Bool) {
        self.preview = preview
        applyAvailability(Self.trusted(at: url))
    }

    var keyboardReady: Bool { status == "遥控器就绪" }

    var panelStatusMessage: String? {
        if let problem = issue ?? actionError { return problem }
        if keyboardReady || (preview && status == "预览") { return nil }
        return status
    }

    private var managesVoice: Bool {
        Bundle(url: url)?.object(forInfoDictionaryKey: "VorsmateRemoteVoiceProtocol") as? Int == 1
    }

    nonisolated private static func trusted(at url: URL) -> Bool {
        guard let bundle = Bundle(url: url), bundle.bundleIdentifier == "app.vorsmate.remote",
            bundle.object(forInfoDictionaryKey: "VorsmateRemoteProtocol") as? Int == 1,
            bundle.executableURL?.lastPathComponent == "VorsmateRemote"
        else { return false }
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
            SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess,
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
            let remote = info as? [String: Any], let hash = remote[kSecCodeInfoUnique as String] as? Data
        else { return false }

        var host: SecCode?
        var hostStatic: SecStaticCode?
        var hostInfo: CFDictionary?
        guard SecCodeCopySelf([], &host) == errSecSuccess, let host,
            SecCodeCopyStaticCode(host, [], &hostStatic) == errSecSuccess, let hostStatic,
            SecCodeCopySigningInformation(hostStatic, SecCSFlags(rawValue: kSecCSSigningInformation), &hostInfo)
                == errSecSuccess
        else { return false }
        if let team = (hostInfo as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String {
            var requirement: SecRequirement?
            let rule =
                "anchor apple generic and identifier \"app.vorsmate.remote\" and certificate leaf[subject.OU] = \"\(team)\""
            return SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess
                && SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
        }
        let pinned = Bundle.main.object(forInfoDictionaryKey: "VorsmateRemoteDevelopmentHashes") as? [String]
        return pinned?.contains(hash.map { String(format: "%02x", $0) }.joined()) == true
    }

    // 发现配套包也服务于已停用模块的管理页。启动子进程前仍会重新验签。
    func discover() {
        guard discovery == nil else { return }
        let url = self.url
        discovery = Task {
            let exists = await Task.detached(priority: .utility) { Self.trusted(at: url) }.value
            guard !Task.isCancelled else { return }
            applyAvailability(exists)
            discovery = nil
        }
    }

    func stopDiscovery() {
        discovery?.cancel()
        discovery = nil
    }

    private func applyAvailability(_ exists: Bool) {
        if available == exists { return }
        face =
            exists
            ? Bundle(url: url)?.url(forResource: "RC003", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
            : nil
        available = exists
        if !exists {
            voiceReadiness(nil)
            closeSession()
            if wanted { issue = "遥控器插件不可用，请检查配套应用" }
        } else if wanted {
            launch()
        }
    }
    func activate() {
        wanted = true
        if !available { issue = "未找到可用的遥控器插件" }
        launch()
    }
    func deactivate() {
        wanted = false
        voiceReadiness(nil)
        closeSession()
        activeProfileLabel = nil
        status = "已停用"
    }

    func panelDidChangeVisibility(_ visible: Bool) {
        if visible {
            if panelSession == nil { panelSession = UUID() }
            beginEditing()
        } else {
            endEditing()
        }
    }

    private var supportsEditor: Bool {
        Bundle(url: url)?.object(forInfoDictionaryKey: "VorsmateRemoteMappingProtocol") as? Int == 1
    }

    var supportsHostActions: Bool {
        supportsEditor
            && Bundle(url: url)?.object(forInfoDictionaryKey: "VorsmateRemoteHostActionsProtocol") as? Int == 1
    }

    func beginEditing() {
        observing = true
        editorError = nil
        guard available && wanted && supportsEditor else {
            editorError = "请使用与 Volair 配套的遥控器插件。"
            return
        }
        if child == nil {
            launch()
        } else if !stopping {
            observePanel()
        }
    }

    func endEditing() {
        panelSession = nil
        observing = false
        if child != nil, supportsEditor { send(.stopObserving) }
        editor = nil
    }

    func reloadSavedMapping() {
        guard child != nil, !stopping, supportsEditor, pending == nil else { return }
        // 复用配套插件的回读入口，并恢复收起面板时的订阅状态。
        send(.observe)
        if !observing { send(.stopObserving) }
    }

    @discardableResult
    func configure(_ edit: RemoteMappingEdit, revision: UUID?) -> UUID? {
        guard observing, pending == nil, let revision else { return nil }
        let id = UUID()
        pending = id
        editorError = nil
        send(.configure(id: id, revision: revision, edit: edit))
        return pending
    }

    func requestPermission(input: Bool) { send(input ? .inputPermission : .postPermission) }

    private func send(_ request: RemoteEditorCommand) {
        do {
            guard let control, !stopping else { throw CocoaError(.fileWriteUnknown) }
            var data = try JSONEncoder().encode(request)
            data.append(0x0a)
            try control.write(contentsOf: data)
        } catch {
            pending = nil
            editorError = "无法与遥控器插件通信"
        }
    }

    private func receive(_ reply: RemoteEditorReply) {
        switch reply {
        case .panelKey(let session, let key):
            guard observing, session == panelSession, key.isPanelControl else { return }
            panelKeys.send(key)
        case .state(let state):
            activeProfileLabel = state.frontApp.flatMap { state.profile.applications?[$0]?.name } ?? "默认方案"
            if observing { editor = state }
        case .saved(let id, let state, let error):
            guard pending == id else { return }
            pending = nil
            activeProfileLabel = state.frontApp.flatMap { state.profile.applications?[$0]?.name } ?? "默认方案"
            if observing {
                editor = state
                editorError = error
            }
        case .perform(let action):
            guard supportsHostActions, let performHostAction else { return }
            do {
                try performHostAction(action)
                actionError = nil
            } catch {
                actionError = error.localizedDescription
                onActivity(.actionFailed(error.localizedDescription))
            }
        case .activity(let event):
            switch event {
            case .issue(let message):
                if issue != message { issue = message }
            case .actionFailed(let message): actionError = message
            case .shortcutSent: actionError = nil
            case .recording: break
            }
            onActivity(event)
        }
    }

    private func closeSession() {
        editor = nil
        pending = nil
        actionError = nil
        issue = nil
        onSessionClosed()
        stopping = child != nil
        try? control?.close()
        control = nil
    }
    private func launch() {
        guard child == nil, available else { return }
        guard Self.trusted(at: url) else {
            issue = "遥控器插件签名验证失败"
            return
        }
        if !preview { voiceReadiness(managesVoice ? false : nil) }
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = url.appending(path: "Contents/MacOS/VorsmateRemote")
        process.arguments = preview ? ["--host-v1", "--preview"] : ["--host-v1"]
        if supportsEditor { process.arguments?.append("--editor-v1") }
        if supportsHostActions { process.arguments?.append("--host-actions-v1") }
        if !preview { process.arguments?.append("--status-feedback-v1") }
        if !preview, managesVoice { process.arguments?.append("--voice-status-v1") }
        process.standardInput = input
        process.standardOutput = output
        process.terminationHandler = { [weak self] process in
            Task { @MainActor in
                guard let self, self.child === process else { return }
                let restart = self.stopping && self.wanted && self.available
                self.child = nil
                self.pending = nil
                self.editor = nil
                self.onSessionClosed()
                if self.observing { self.editorError = "插件已退出，请重新连接。" }
                try? self.control?.close()
                self.control = nil
                self.stopping = false
                if restart {
                    self.launch()
                } else if self.wanted && self.available {
                    self.status = "插件已退出"
                    self.issue = "遥控器插件已退出，请重新连接"
                    self.voiceReadiness(self.managesVoice ? false : nil)
                }
            }
        }
        do { try process.run() } catch {
            status = "插件启动失败"
            editorError = status
            issue = status
            return
        }
        child = process
        control = input.fileHandleForWriting
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        status = "正在连接"
        issue = nil
        if observing && supportsEditor {
            editorError = nil
            observePanel()
        }
        Task { [weak self] in
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    guard let self, self.child === process, self.wanted, !self.stopping else { continue }
                    if line.hasPrefix("{") {
                        if let reply = try? JSONDecoder().decode(RemoteEditorReply.self, from: Data(line.utf8)) {
                            self.receive(reply)
                        }
                        continue
                    }
                    switch line {
                    case "voice=ready": self.voiceReadiness(true)
                    case "voice=offline": self.voiceReadiness(false)
                    case "voice=external": self.voiceReadiness(nil)
                    default:
                        if line.hasPrefix("profile\t") {
                            let name = String(line.dropFirst("profile\t".count))
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            self.activeProfileLabel = name.isEmpty ? nil : name
                        } else {
                            self.status = line
                        }
                    }
                }
            } catch {}
        }
    }
}

struct RemoteRow: View {
    @ObservedObject var plugin: RemoteCompanion
    @ObservedObject var model: AppModel
    @Binding var expanded: Bool
    let protectInteraction: (Bool) -> Void
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding
    @State private var appID: String?
    @State private var recording: UUID?
    @State private var choosingAction = false
    @State private var addingID: String?
    @State private var deleting: (id: String, revision: UUID)?

    var body: some View {
        let editor = plugin.editor
        let applications = editor?.profile.applications ?? [:]
        let active = editor?.frontApp.flatMap { applications[$0] == nil ? nil : $0 }
        let message = plugin.panelStatusMessage
        let battery = message == nil ? editor?.validBatteryPercent : nil
        let batterySymbol = battery.map { percent in
            let quarters = Int((Double(percent) / 25).rounded())
            return "battery.\(quarters * 25)percent"
        }
        let status = message ?? battery.map { "\($0)%" } ?? ""
        let accessibilityStatus = message ?? (expanded ? nil : editor?.batteryLabel)
        let activePreset = message == nil ? plugin.activeProfileLabel : nil
        let editingName = appID.flatMap { applications[$0]?.name } ?? "默认方案"
        let showsEditingPreset = editor != nil && appID != active
        let profileStatus = expanded && showsEditingPreset ? "编辑 " + editingName : activePreset
        return VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: "遥控器", symbol: PluginID.remote.symbol, status: status,
                statusSymbol: batterySymbol,
                statusColor: plugin.issue == nil && plugin.actionError == nil ? .secondary : .red,
                value: profileStatus,
                summaryIdentifier: "remote.open",
                accessibilityValue: [accessibilityStatus, profileStatus, expanded ? "已展开" : "已收起"]
                    .compactMap { $0 }.joined(separator: "，"),
                open: { expanded.toggle() }
            ) {
                PanelChoiceMenu(title: "遥控器预设", current: "预设") {
                    Button {
                        open(nil)
                    } label: {
                        presetLabel("默认方案", selected: appID == nil)
                    }
                    ForEach(applications.keys.sorted(), id: \.self) { id in
                        if let preset = applications[id] {
                            Button {
                                open(id)
                            } label: {
                                presetLabel(preset.name, selected: appID == id)
                            }
                        }
                    }
                    if let revision = editor?.revision {
                        Divider()
                        Button("添加应用方案…") { addPreset(revision: revision) }
                            .accessibilityIdentifier("remote.presets.add")
                        if let appID, applications[appID] != nil {
                            Button("移除当前应用方案…", role: .destructive) {
                                setRecording(nil)
                                deleting = (appID, revision)
                                updateInteractionProtection()
                            }
                            .accessibilityIdentifier("remote.presets.remove")
                        }
                    }
                }
                .disabled(plugin.pending != nil)
                .accessibilityIdentifier("remote.presets")
            }
            if expanded {
                let actionError = plugin.actionError
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 8) {
                        if let actionError {
                            PanelInlineNotice(text: actionError, isError: true).panelDisclosureFirstRow(.remote)
                        }
                        if showsEditingPreset {
                            Text("编辑 " + editingName).font(.callout)
                                .panelDisclosureFirstRow(.remote, when: actionError == nil)
                        }
                        RemotePanel(
                            plugin: plugin, appID: appID, model: model,
                            protectInteraction: { updateInteractionProtection(forDialog: $0) },
                            revealsFirstRow: actionError == nil && !showsEditingPreset,
                            recording: Binding(get: { recording }, set: { setRecording($0) }),
                            choosingAction: Binding(
                                get: { choosingAction },
                                set: {
                                    choosingAction = $0
                                    updateInteractionProtection()
                                }))
                    }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }
        }
        .onChange(of: editor?.profile.applications, initial: true) { _, applications in
            guard plugin.editor != nil else { return }
            if let addingID, applications?[addingID] != nil {
                self.addingID = nil
                open(addingID)
            } else if let appID, applications?[appID] == nil {
                setRecording(nil)
                self.appID = nil
            }
        }
        .onChange(of: plugin.editorError) { _, error in
            if error != nil { addingID = nil }
        }
        .confirmationDialog(
            "移除这个应用的专属键位？",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { dismissRemoval() } })
        ) {
            if let deleting {
                Button("移除方案", role: .destructive) {
                    expanded = true
                    plugin.configure(.removeApp(id: deleting.id), revision: deleting.revision)
                }
                .accessibilityIdentifier("remote.presets.confirmRemove")
            }
            Button("取消", role: .cancel) {}
                .accessibilityIdentifier("remote.presets.cancelRemove")
        }
        .onDisappear {
            setRecording(nil)
            dismissRemoval()
            if choosingAction {
                choosingAction = false
                updateInteractionProtection()
            }
        }
    }

    private func open(_ app: String?) {
        setRecording(nil)
        appID = app
        expanded = true
    }

    private func addPreset(revision: UUID) {
        setRecording(nil)
        guard let app = pickRemoteApplication(protectInteraction: { updateInteractionProtection(forDialog: $0) })
        else { return }
        if plugin.editor?.profile.applications?[app.id] != nil {
            open(app.id)
            return
        }
        expanded = true
        addingID = app.id
        plugin.configure(.addApp(id: app.id, name: app.name), revision: revision)
        if plugin.pending == nil { addingID = nil }
    }

    private func setRecording(_ revision: UUID?) {
        let changed = (recording != nil) != (revision != nil)
        recording = revision
        if changed { updateInteractionProtection() }
    }

    private func dismissRemoval() {
        guard deleting != nil else { return }
        deleting = nil
        updateInteractionProtection()
    }

    private func updateInteractionProtection(forDialog: Bool = false) {
        protectInteraction(forDialog || choosingAction || recording != nil || deleting != nil)
    }

    @ViewBuilder
    private func presetLabel(_ name: String, selected: Bool) -> some View {
        if selected {
            Label(name, systemImage: "checkmark")
        } else {
            Text(name)
        }
    }
}
