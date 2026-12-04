// [INPUT]: 同目录的配套签名应用、PluginHost 开关与快捷键页编辑会话。
// [OUTPUT]: 配套进程的发现、连接异常、语音就绪与键位编辑回执。
// [POS]: 控制管道随宿主退出关闭；宿主不获取输入监控权限。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import Security
import SwiftUI
import VorsmateCore

@MainActor
final class RemoteCompanion: ObservableObject, VorsmatePlugin {
    let id = PluginID.remote
    @Published private(set) var available = false
    @Published private(set) var status = "已停用"
    @Published private(set) var editor: RemoteEditorState?
    @Published private(set) var editorError: String?
    @Published private(set) var actionError: String?
    @Published private(set) var pending: UUID?
    private var discovery: Task<Void, Never>?
    private var observing = false
    private(set) var face: NSImage?
    var voiceReadiness: (Bool?) -> Void = { _ in }
    var performHostAction: ((RemoteHostAction) throws -> Void)?
    private let preview: Bool
    private var wanted = false
    private var stopping = false
    private var child: Process?
    private var control: FileHandle?
    private var url: URL { Bundle.main.bundleURL.deletingLastPathComponent().appending(path: "VorsmateRemote.app") }

    init(preview: Bool) {
        self.preview = preview
        applyAvailability(Self.trusted(at: url))
    }

    var attentionMessage: String? {
        if let actionError { return actionError }
        switch status {
        case "需要输入监控权限", "无法打开遥控器，请检查输入监控权限", "请只连接一只 RC003",
            "请先退出 SayAll，再接管遥控器", "插件已退出", "插件启动失败":
            return status
        case _ where status.hasPrefix("无法读取按键配置："):
            return status
        default:
            return nil
        }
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
        } else if wanted {
            launch()
        }
    }
    func activate() {
        wanted = true
        launch()
    }
    func deactivate() {
        wanted = false
        voiceReadiness(nil)
        closeSession()
        status = "已停用"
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
            editorError = "请使用与 Vorsmate 配套的遥控器插件。"
            return
        }
        if child == nil {
            launch()
        } else if !stopping {
            send(.observe)
        }
    }

    func endEditing() {
        guard observing else { return }
        observing = false
        if child != nil, supportsEditor, !stopping { send(.stopObserving) }
        editor = nil
    }

    func configure(_ edit: RemoteMappingEdit, revision: UUID?) {
        guard observing, pending == nil, let revision else { return }
        let id = UUID()
        pending = id
        editorError = nil
        send(.configure(id: id, revision: revision, edit: edit))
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
        case .state(let state):
            if observing { editor = state }
        case .saved(let id, let state, let error):
            guard pending == id else { return }
            pending = nil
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
            }
        }
    }

    private func closeSession() {
        editor = nil
        pending = nil
        actionError = nil
        stopping = child != nil
        try? control?.close()
        control = nil
    }
    private func launch() {
        guard child == nil, available, Self.trusted(at: url) else { return }
        if !preview { voiceReadiness(managesVoice ? false : nil) }
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = url.appending(path: "Contents/MacOS/VorsmateRemote")
        process.arguments = preview ? ["--host-v1", "--preview"] : ["--host-v1"]
        if supportsEditor { process.arguments?.append("--editor-v1") }
        if supportsHostActions { process.arguments?.append("--host-actions-v1") }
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
                if self.observing { self.editorError = "插件已退出，请重新连接。" }
                try? self.control?.close()
                self.control = nil
                self.stopping = false
                if restart {
                    self.launch()
                } else if self.wanted && self.available {
                    self.status = "插件已退出"
                    self.voiceReadiness(self.managesVoice ? false : nil)
                }
            }
        }
        do { try process.run() } catch {
            status = "插件启动失败"
            editorError = status
            return
        }
        child = process
        control = input.fileHandleForWriting
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        status = "正在连接"
        if observing && supportsEditor {
            editorError = nil
            send(.observe)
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
                        if !line.hasPrefix("profile\t") { self.status = line }
                    }
                }
            } catch {}
        }
    }
}
