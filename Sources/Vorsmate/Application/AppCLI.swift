// [INPUT]: 命令行参数、运行中的同路径 App 和本机控制器。
// [OUTPUT]: 本机自定义信息校验、模块、快捷键、遥控器预设和常用动作的 JSON 回执。
// [POS]: 通知仅唤醒同一用户临时目录中的请求。业务由运行实例执行，不直接写配置。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import VorsmateCore
import VorsmateSystem

struct CLIReply: Codable {
    struct Module: Codable {
        let id: String
        let title: String
        let category: String
        let available: Bool
        let enabled: Bool
    }

    struct Device: Codable {
        let id: String
        let name: String
        let available: Bool
        let selected: Bool
    }

    var values: [String: String] = [:]
    var modules: [Module]? = nil
    var devices: [Device]? = nil
    var remotePresets: [RemoteCLI.Preset]? = nil
    var error: String? = nil
}

struct CLIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@MainActor
final class AppCLI {
    private static let signal = Notification.Name("app.vorsmate.mac.cli")
    private static let maximumRequestBytes = 4096
    private var observer: NSObjectProtocol?
    private lazy var previewRemoteProfile = RemoteProfile.editorPreview
    private let folder = AppCLI.folder(for: ProcessInfo.processInfo.processIdentifier)

    private enum Command: String {
        case actions, status, modules, devices, module, shortcut, action, remote
    }

    private static let usage = """
        volair --help
        volair --inspect
        volair actions
        volair status
        volair modules
        volair widget check <FILE.json>
        volair devices <inputSource|audioInput|audioOutput>
        volair module <ID> <on|off>
        volair shortcut screenshot <get|clear|set MODIFIERS KEYCODE LABEL>
        volair shortcut window-drag <get|set MODIFIER>
        volair action <NAME> [ARGUMENTS]
        volair remote --help

        --inspect 直接读取设备与风扇。widget check 只校验本地文件。其他查询和动作使用运行中的同路径 Volair。
        截图组合键修饰位用 command、option、shift、control，以 + 连接。
        KEYCODE 是 macOS 虚拟键码，LABEL 是显示用的按键名。
        """

    private static let actions = """
        screenshot
        cover
        cleanup
        keep-awake <on|off>
        device <inputSource|audioInput|audioOutput> <off|auto|locked>
        select-device <inputSource|audioInput|audioOutput> <SOURCE_ID>
        fan <ID> <auto|balanced|enhanced>
        open-list <open|close>
        """

    static func runIfRequested(_ arguments: ArraySlice<String>) -> Int32? {
        guard let name = arguments.first else { return nil }
        if name == "help" || name == "--help" || name == "-h" {
            print(usage)
            return 0
        }
        if name == "widget" {
            guard arguments.count == 3, arguments.dropFirst().first == "check", let path = arguments.last else {
                fputs("用法：volair widget check <FILE.json>\n", stderr)
                return 2
            }
            do {
                let snapshot = try WidgetFile.read(URL(fileURLWithPath: path).standardizedFileURL.path)
                print(snapshot.isExpired(at: Date()) ? "格式正确，数据已过期" : "格式正确")
                return 0
            } catch {
                fputs(((error as? WidgetProblem)?.message ?? "校验失败") + "\n", stderr)
                return 1
            }
        }
        if name == "--cli" {
            fputs("请直接运行命令，例如 volair status。用 volair --help 查看列表。\n", stderr)
            return 2
        }
        // 既有的应用启动和维护参数由 AppMain 处理。
        if name.hasPrefix("-") { return nil }
        guard let command = Command(rawValue: name) else {
            fputs("未知命令。请查看 volair --help。\n", stderr)
            return 2
        }
        if command == .actions && arguments.count == 1 {
            print(actions)
            return 0
        }
        if command == .remote,
            arguments.count == 1
                || (arguments.count == 2 && ["help", "--help", "-h"].contains(arguments.last ?? ""))
        {
            print(RemoteCLI.usage)
            return 0
        }
        do {
            let reply = try send(Array(arguments))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            print(String(decoding: try encoder.encode(reply), as: UTF8.self))
            return reply.error == nil ? 0 : 1
        } catch {
            fputs(error.localizedDescription + "\n", stderr)
            return 1
        }
    }

    private static func send(_ words: [String]) throws -> CLIReply {
        guard let bundleID = Bundle.main.bundleIdentifier, Bundle.main.bundleURL.pathExtension == "app" else {
            throw CLIError(message: "请通过 Volair 安装包内的可执行文件调用。")
        }
        let path = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let pid = ProcessInfo.processInfo.processIdentifier
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter {
            $0.processIdentifier != pid && !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == path
        }
        guard running.count == 1, let target = running.first else {
            throw CLIError(message: "请先打开同一路径的 Volair，且只保留一个运行实例。")
        }
        let folder = folder(for: target.processIdentifier)
        guard isPrivateFolder(folder) else { throw CLIError(message: "此 Volair 实例的命令入口未就绪。") }
        let data = try JSONEncoder().encode(words)
        guard data.count <= maximumRequestBytes else { throw CLIError(message: "命令参数过长。") }
        let token = UUID().uuidString
        let request = folder.appending(path: token, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: request, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: request) }
        try data.write(to: request.appending(path: "request.json"), options: .atomic)
        DistributedNotificationCenter.default().postNotificationName(
            signal, object: String(target.processIdentifier), userInfo: ["request": token], deliverImmediately: true
        )
        let response = request.appending(path: "reply.json")
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        while ProcessInfo.processInfo.systemUptime < deadline {
            if FileManager.default.fileExists(atPath: response.path) {
                return try JSONDecoder().decode(CLIReply.self, from: Data(contentsOf: response))
            }
            if target.isTerminated { break }
            Thread.sleep(forTimeInterval: 0.025)
        }
        throw CLIError(message: "未收到 Volair 回执，请先用 status 核对当前状态。")
    }

    func start(model: AppModel) {
        let manager = FileManager.default
        if !manager.fileExists(atPath: folder.path) {
            try? manager.createDirectory(
                at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        guard Self.isPrivateFolder(folder) else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Self.signal, object: String(ProcessInfo.processInfo.processIdentifier), queue: .main
        ) { [weak self, weak model] note in
            guard let token = note.userInfo?["request"] as? String, let id = UUID(uuidString: token) else { return }
            MainActor.assumeIsolated {
                if let model { self?.receive(id, model: model) }
            }
        }
    }

    func stop() {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
            self.observer = nil
            if Self.isPrivateFolder(folder) { try? FileManager.default.removeItem(at: folder) }
        }
    }

    private func receive(_ id: UUID, model: AppModel) {
        let request = folder.appending(path: id.uuidString, directoryHint: .isDirectory)
        guard Self.isPrivateFolder(request) else { return }
        let input = request.appending(path: "request.json")
        let output = request.appending(path: "reply.json")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: input.path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let size = attributes[.size] as? Int, size <= Self.maximumRequestBytes,
            let data = try? Data(contentsOf: input), data.count <= Self.maximumRequestBytes
        else { return }
        // 先取走请求。同一个通知重复到达也只执行一次。
        guard (try? FileManager.default.removeItem(at: input)) != nil else { return }
        let result: CLIReply
        do {
            let words = try JSONDecoder().decode([String].self, from: data)
            result = try execute(words, model: model)
        } catch {
            result = CLIReply(error: error.localizedDescription)
        }
        if let data = try? JSONEncoder().encode(result) {
            try? data.write(to: output, options: .atomic)
        }
    }

    private static func folder(for pid: pid_t) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "vorsmate-cli-\(pid)", directoryHint: .isDirectory)
    }

    private static func isPrivateFolder(_ url: URL) -> Bool {
        guard let values = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        return values[.type] as? FileAttributeType == .typeDirectory
            && (values[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
            && (values[.posixPermissions] as? NSNumber)?.uint16Value == 0o700
    }

    private func execute(_ words: [String], model: AppModel) throws -> CLIReply {
        switch words.first.flatMap(Command.init(rawValue:)) {
        case .status where words.count == 1:
            var values = Dictionary(uniqueKeysWithValues: model.controllers.map { ($0.channel.rawValue, $0.mode) })
            values["screenshotShortcut"] = model.translation.preferences.screenshotShortcut.displayTitle
            values["windowDragModifier"] = model.windowDrag.modifier.rawValue
            values["keepAwake"] = model.keepAwake.isEnabled ? "on" : "off"
            values["openList"] = model.openList.summary
            if let status = model.openList.status {
                values["openListVolumes"] = "\(status.mounted) / \(status.total)"
            }
            values["screenshot"] = model.translation.statusText
            values["cover"] = model.coverArchive.phase.status
            values["cleanup"] = model.moleCleanup.status
            values["fanState"] =
                if model.fan.busy { "pending" } else if let error = model.fan.error {
                    error
                } else if !model.fan.helperEnabled { "monitor" } else {
                    model.fan.controlConfirmed ? "ready" : "unconfirmed"
                }
            for fan in model.fan.snapshot.fans {
                if fan.hardwareMode == 1 && model.fan.snapshot.profiles[fan.id] == nil {
                    values["fan.\(fan.id)"] = "外部控制"
                } else {
                    values["fan.\(fan.id)"] =
                        FanControlChoice(profile: model.fan.snapshot.profiles[fan.id] ?? FanProfile()).title
                }
            }
            return CLIReply(values: values)
        case .modules where words.count == 1:
            let available = model.orderedAvailablePlugins
            return CLIReply(
                modules: (available + PluginID.allCases.filter { !available.contains($0) }).map {
                    CLIReply.Module(
                        id: $0.rawValue, title: $0.title, category: $0.defaultCategory.rawValue,
                        available: available.contains($0), enabled: model.enabledPlugins.contains($0))
                })
        case .devices where words.count == 2:
            let controller = try channel(words[1], model: model)
            let snapshot = controller.snapshot
            return CLIReply(
                values: [
                    "mode": controller.mode, "pending": String(controller.pending),
                    "recovering": String(controller.recovering),
                ],
                devices: snapshot.sources.map {
                    CLIReply.Device(
                        id: $0.id, name: $0.name, available: snapshot.isAvailable($0.id),
                        selected: snapshot.selectedID == $0.id)
                })
        case .module where words.count == 3:
            guard let id = PluginID(rawValue: words[1]), model.availablePlugins.contains(id)
            else { throw CLIError(message: "模块未找到或当前不可用，请用 modules 查看。") }
            let enabled = try switchValue(words[2])
            model.setPlugin(id, enabled: enabled)
            guard model.enabledPlugins.contains(id) == enabled
            else { throw CLIError(message: model.configurationError ?? "模块状态未更新。") }
            return CLIReply(values: ["module": id.rawValue, "state": words[2]])
        case .shortcut:
            return try shortcut(Array(words.dropFirst()), model: model)
        case .action:
            return try action(Array(words.dropFirst()), model: model)
        case .remote:
            return try RemoteCLI.execute(
                Array(words.dropFirst()),
                read: { model.preview ? self.previewRemoteProfile : try RemoteProfile.read() },
                save: { next, previous in
                    if model.preview {
                        self.previewRemoteProfile = next
                    } else {
                        guard model.remote.pending == nil else {
                            throw CLIError(message: "遥控器面板正在保存键位，请稍后重试。")
                        }
                        try next.save(replacing: previous)
                        model.remote.reloadSavedMapping()
                    }
                })
        default:
            throw CLIError(message: "命令或参数错误，请查看 volair --help。")
        }
    }

    private func shortcut(_ words: [String], model: AppModel) throws -> CLIReply {
        switch words.first {
        case "window-drag":
            if words.count == 3, words[1] == "set", let modifier = WindowDragModifier(rawValue: words[2]) {
                model.setWindowDragModifier(modifier)
                guard model.windowDrag.modifier == modifier
                else { throw CLIError(message: model.configurationError ?? "触发键未保存。") }
            } else if words != ["window-drag", "get"] {
                let names = WindowDragModifier.allCases.map(\.rawValue).joined(separator: " / ")
                throw CLIError(message: "窗口拖动触发键可选 \(names)。")
            }
            let modifier = model.windowDrag.modifier
            return CLIReply(values: ["modifier": modifier.rawValue, "display": modifier.title])
        case "screenshot":
            if words != ["screenshot", "get"] {
                var next = model.translation.preferences
                if words == ["screenshot", "clear"] {
                    next.screenshotShortcut.enabled = false
                } else if words.count == 5, words[1] == "set" {
                    next.screenshotShortcut = try screenshotShortcut(
                        modifiers: words[2], key: words[3], label: words[4])
                } else {
                    throw CLIError(message: "快捷键参数错误，请查看 volair --help。")
                }
                model.translation.updatePreferences(next)
                guard model.translation.preferences.screenshotShortcut == next.screenshotShortcut
                else { throw CLIError(message: model.translation.feedbackMessage ?? "截图快捷键未保存。") }
            }
            let key = model.translation.preferences.screenshotShortcut
            var values = [
                "display": key.displayTitle, "keyCode": String(key.keyCode),
                "carbonModifiers": String(key.carbonModifiers), "enabled": String(key.enabled),
            ]
            values["conflict"] = model.translation.hotKeyConflict
            return CLIReply(values: values)
        default:
            throw CLIError(message: "快捷键项目可选 screenshot / window-drag。")
        }
    }

    private func screenshotShortcut(modifiers: String, key: String, label: String) throws -> TranslationShortcut {
        let bits: [String: UInt32] = [
            "command": TranslationShortcut.cmdBit, "option": TranslationShortcut.optionBit,
            "shift": TranslationShortcut.shiftBit, "control": TranslationShortcut.controlBit,
        ]
        let words = modifiers.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        let flags = words.compactMap { bits[$0] }
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, flags.count == words.count, let code = UInt16(key), code <= 127,
            !trimmed.isEmpty, trimmed.count <= 16,
            !trimmed.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw CLIError(message: "无效的组合键，使用命名修饰键、0–127 虚拟键码及简短显示名。") }
        return TranslationShortcut(
            enabled: true, keyCode: UInt32(code), carbonModifiers: flags.reduce(0, |), label: trimmed)
    }

    private func action(_ words: [String], model: AppModel) throws -> CLIReply {
        func require(_ id: PluginID) throws {
            guard model.enabledPlugins.contains(id) else { throw CLIError(message: "请先启用「\(id.title)」。") }
        }
        switch words.first {
        case "screenshot" where words.count == 1:
            try require(.translate)
            guard !model.translation.busy else { throw CLIError(message: "截图正在处理。") }
            model.translation.triggerScreenshot()
            if model.translation.needsScreenCapturePermission { throw CLIError(message: "需要录屏权限。") }
        case "cover" where words.count == 1:
            try require(.coverArchive)
            guard model.coverArchive.phase != .saving else { throw CLIError(message: "封面正在收藏。") }
            model.coverArchive.save()
        case "cleanup" where words.count == 1:
            try require(.moleCleanup)
            guard !model.moleCleanup.busy else { throw CLIError(message: "正在清理。") }
            model.moleCleanup.clean()
        case "keep-awake" where words.count == 2:
            try require(.keepAwake)
            let enabled = try switchValue(words[1])
            guard model.keepAwake.setEnabled(enabled) else {
                throw CLIError(message: model.keepAwake.error ?? "防锁屏状态未更新。")
            }
            return CLIReply(values: ["state": words[1]])
        case "device" where words.count == 3 && ["off", "auto", "locked"].contains(words[2]):
            let controller = try channel(words[1], model: model)
            controller.setMode(words[2])
            if let error = controller.error { throw CLIError(message: error) }
            return CLIReply(values: ["mode": controller.mode])
        case "select-device" where words.count == 3:
            let controller = try channel(words[1], model: model)
            guard controller.snapshot.sources.contains(where: { $0.id == words[2] }),
                controller.snapshot.isAvailable(words[2])
            else { throw CLIError(message: "设备当前不可用，请用 devices 查看。") }
            controller.select(words[2])
            if let error = controller.error { throw CLIError(message: error) }
            return CLIReply(values: [
                "locked": controller.policy.lockedID ?? "", "mode": controller.mode,
                "state": controller.snapshot.selectedID == words[2] ? "selected" : "accepted",
            ])
        case "fan" where words.count == 3:
            try require(.fan)
            let choices: [String: FanControlChoice] = [
                "auto": .automatic, "balanced": .balanced, "enhanced": .enhanced,
            ]
            guard let choice = choices[words[2]], let id = Int(words[1]),
                model.fan.snapshot.fans.contains(where: { $0.id == id })
            else { throw CLIError(message: "风扇编号或档位无效，请查看 volair status 和 volair actions。") }
            guard model.fan.helperEnabled, model.fan.controlConfirmed, model.fan.competingApp == nil, !model.fan.busy
            else { throw CLIError(message: "风扇控制当前不可用，请在面板确认助手和设备状态。") }
            model.fan.configure(id: id, profile: choice.profile(rpm: 0))
            guard model.fan.busy else { throw CLIError(message: model.fan.error ?? "风扇未接受切档。") }
        case "open-list" where words.count == 2 && ["open", "close"].contains(words[1]):
            try require(.openList)
            guard model.openList.pending == nil else { throw CLIError(message: "网盘正在处理。") }
            model.openList.perform(words[1] == "open" ? .start : .stop)
        default:
            throw CLIError(message: "未知动作或参数错误，请查看 volair actions。")
        }
        return CLIReply(values: ["action": words[0], "state": "accepted"])
    }

    private func switchValue(_ value: String) throws -> Bool {
        switch value {
        case "on": true
        case "off": false
        default: throw CLIError(message: "开关参数可选 on / off。")
        }
    }

    private func channel(_ name: String, model: AppModel) throws -> ChannelController {
        guard let plugin = PluginID(rawValue: name), let id = plugin.channel,
            let controller = model.controllers.first(where: { $0.channel == id })
        else { throw CLIError(message: "设备通道可选 inputSource / audioInput / audioOutput。") }
        guard model.enabledPlugins.contains(plugin) else { throw CLIError(message: "请先启用「\(plugin.title)」。") }
        return controller
    }
}
