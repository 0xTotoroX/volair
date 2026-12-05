// [INPUT]: 本机 CLI 的遥控器子命令和运行实例提供的键位读写。
// [OUTPUT]: 预设清单、生效键位与覆盖项，以及一次保存的单预设或全预设修改。
// [POS]: CLI 参数与遥控器配置模型的适配层，不发送实体键动作。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import VorsmateCore

enum RemoteCLI {
    struct Preset: Codable {
        let id: String
        let name: String
        var buttons: [String: RemoteBinding]? = nil
        var overrides: [String: RemoteButtonOverride]? = nil
    }

    private enum BindingChange {
        case action(RemoteGesture, RemoteAction?)
        case hold(RemoteHoldMode?)

        func edit(app: String?, button: RemoteButton, inherit: Bool = false) -> RemoteMappingEdit {
            switch self {
            case .action(let gesture, let action):
                .action(app: app, button: button, gesture: gesture, value: inherit ? nil : action)
            case .hold(let mode):
                .hold(app: app, button: button, mode: inherit ? nil : mode)
            }
        }
    }

    static let usage = """
        volair remote presets
        volair remote show [default|all|APP_ID] [BUTTON]
        volair remote set <default|all|APP_ID> <BUTTON> <FIELD=VALUE>...

        default 修改默认方案。all 同时清除各应用对本次指定字段的覆盖。
        应用方案使用 presets 返回的 ID。将字段设为 inherit 可恢复继承。
        手势字段：single、double、long。连发字段：hold=once|repeatSingle|repeatLong。
        动作：paste、copy、mission-control、screenshot、screenshot-clipboard、
        screenshot-translate、none、媒体动作（如 volumeUp）、shortcut:command+shift:0:A。
        自定义快捷键用 control、option、shift、command 或 none，键码为 macOS 虚拟键码。
        其他动作可传入 show 返回的动作 JSON 对象。
        按键：\(RemoteButton.allCases.filter { $0 != .voice }.map(\.rawValue).joined(separator: "、"))。

        例：volair remote set all home single=paste double=copy long=mission-control hold=once
        """

    static func execute(
        _ words: [String], read: () throws -> RemoteProfile, save: (RemoteProfile, RemoteProfile) throws -> Void
    ) throws -> CLIReply {
        switch words.first {
        case "presets" where words.count == 1:
            let profile = try read()
            return CLIReply(remotePresets: presetIDs(profile).map { preset(profile, app: $0) })
        case "show" where words.count <= 3:
            let button = try words.dropFirst(2).first.map(parseButton)
            let profile = try read()
            let ids = try presetIDs(profile, scope: words.dropFirst().first ?? "default")
            return reply(profile, ids: ids, button: button)
        case "set" where words.count >= 4:
            let scope = words[1]
            let button = try parseButton(words[2])
            let changes = try parseChanges(words.dropFirst(3), allowsInheritance: scope != "all" && scope != "default")
            let current = try read()
            let ids = try presetIDs(current, scope: scope)
            let hasDefaultBinding =
                current.buttons[button.rawValue] != nil
                || changes.contains {
                    if case .action = $0 { return true }
                    return false
                }
            let edits = ids.flatMap { app in
                changes.map { change in
                    guard scope == "all", let app else { return change.edit(app: app, button: button) }
                    // Hold settings alone must leave an unmapped default key native.
                    if !hasDefaultBinding, case .hold(let mode) = change, mode != .once,
                        current.applications?[app]?.buttons[button.rawValue]?.actions.isEmpty == false
                    {
                        return change.edit(app: app, button: button)
                    }
                    return change.edit(app: app, button: button, inherit: true)
                }
            }
            let updated = try current.applying(edits)
            if updated != current { try save(updated, current) }
            return reply(updated, ids: ids, button: button, state: updated == current ? "unchanged" : "saved")
        default:
            throw CLIError(message: "遥控器命令格式错误，请查看 volair remote --help。")
        }
    }

    private static func presetIDs(_ profile: RemoteProfile) -> [String?] {
        [nil] + (profile.applications ?? [:]).keys.sorted().map(Optional.some)
    }

    private static func presetIDs(_ profile: RemoteProfile, scope: String) throws -> [String?] {
        switch scope {
        case "all": return presetIDs(profile)
        case "default": return [nil]
        default:
            guard profile.applications?[scope] != nil else {
                throw CLIError(message: "找不到该应用预设，请用 volair remote presets 查看 ID。")
            }
            return [scope]
        }
    }

    private static func preset(_ profile: RemoteProfile, app: String?) -> Preset {
        guard let app, let entry = profile.applications?[app] else {
            return Preset(id: "default", name: "默认方案")
        }
        return Preset(id: app, name: entry.name)
    }

    private static func reply(
        _ profile: RemoteProfile, ids: [String?], button: RemoteButton?, state: String? = nil
    ) -> CLIReply {
        let presets = ids.map { app in
            var entry = preset(profile, app: app)
            let resolved = profile.resolved(for: app)
            entry.buttons = resolved.buttons.filter { button == nil || $0.key == button?.rawValue }
            if let app, let map = profile.applications?[app] {
                entry.overrides = map.buttons.filter { button == nil || $0.key == button?.rawValue }
            }
            return entry
        }
        var values = ["voiceFn": String(profile.voiceFn)]
        values["state"] = state
        return CLIReply(values: values, remotePresets: presets)
    }

    private static func parseButton(_ value: String) throws -> RemoteButton {
        guard let button = RemoteButton(rawValue: value), button != .voice else {
            throw CLIError(message: "未知按键，请用 volair remote --help 查看可配置按键。")
        }
        return button
    }

    private static func parseChanges(
        _ words: ArraySlice<String>, allowsInheritance: Bool
    ) throws -> [BindingChange] {
        var seen: Set<String> = []
        var actions: [BindingChange] = []
        var hold: BindingChange?
        for word in words {
            let pair = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard pair.count == 2, !pair[1].isEmpty, seen.insert(pair[0]).inserted else {
                throw CLIError(message: "请使用互不重复的 FIELD=VALUE 参数。")
            }
            let value = pair[1]
            if value == "inherit", !allowsInheritance {
                throw CLIError(message: "inherit 适用于各个应用预设。")
            }
            if pair[0] == "hold" {
                let mode = RemoteHoldMode(rawValue: value)
                guard mode != nil || value == "inherit" else {
                    throw CLIError(message: "连发可选 once、repeatSingle、repeatLong、inherit。")
                }
                hold = .hold(mode)
            } else if let gesture = RemoteGesture(rawValue: pair[0]) {
                actions.append(.action(gesture, value == "inherit" ? nil : try parseAction(value)))
            } else {
                throw CLIError(message: "键位字段可选 single、double、long、hold。")
            }
        }
        if let hold { actions.append(hold) }
        return actions
    }

    private static func parseAction(_ value: String) throws -> RemoteAction {
        switch value {
        case "paste": return shortcut(UInt16(kVK_ANSI_V), flags: CGEventFlags.maskCommand.rawValue, label: "V")
        case "copy": return shortcut(UInt16(kVK_ANSI_C), flags: CGEventFlags.maskCommand.rawValue, label: "C")
        case "mission-control":
            var action = RemoteAction(.openApplication)
            action.bundleID = "com.apple.exposelauncher"
            action.path = "/System/Applications/Mission Control.app"
            action.label = "调度中心"
            return action
        case "screenshot": return RemoteAction(hostAction: .screenshot())
        case "screenshot-clipboard": return RemoteAction(hostAction: .screenshot(copiesSelection: true))
        case "screenshot-translate": return RemoteAction(hostAction: .screenshot(translatesSelection: true))
        default:
            if value.hasPrefix("shortcut:") { return try parseShortcut(value.dropFirst("shortcut:".count)) }
            if let kind = RemoteAction.Kind(rawValue: value),
                kind != .shortcut, kind != .openApplication, kind != .vorsmate
            {
                return RemoteAction(kind)
            }
            if value.hasPrefix("{") {
                do { return try JSONDecoder().decode(RemoteAction.self, from: Data(value.utf8)) } catch {
                    throw CLIError(message: "动作 JSON 无法读取，请参考 volair remote show 的动作对象。")
                }
            }
            throw CLIError(message: "未知动作，请查看 volair remote --help。")
        }
    }

    private static func parseShortcut(_ value: Substring) throws -> RemoteAction {
        let parts = value.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        let modifiers: [Substring: UInt64] = [
            "command": CGEventFlags.maskCommand.rawValue, "option": CGEventFlags.maskAlternate.rawValue,
            "shift": CGEventFlags.maskShift.rawValue, "control": CGEventFlags.maskControl.rawValue, "none": 0,
        ]
        guard parts.count >= 2, let code = UInt16(parts[1]), code <= 127 else {
            throw CLIError(message: "快捷键格式为 shortcut:MODIFIERS:KEYCODE[:LABEL]，键码范围为 0–127。")
        }
        let names = parts[0].split(separator: "+", omittingEmptySubsequences: false)
        let flags = names.compactMap { modifiers[$0] }
        guard names.count == flags.count, Set(names).count == names.count, !names.contains("none") || names.count == 1
        else { throw CLIError(message: "快捷键修饰键可选 command、option、shift、control 或 none。") }
        let label = parts.count == 3 ? String(parts[2]) : nil
        return shortcut(code, flags: flags.reduce(0, |), label: label)
    }

    private static func shortcut(_ code: UInt16, flags: UInt64, label: String?) -> RemoteAction {
        var action = RemoteAction(.shortcut)
        action.keyCode = code
        action.flags = flags
        action.label = label
        return action
    }
}
