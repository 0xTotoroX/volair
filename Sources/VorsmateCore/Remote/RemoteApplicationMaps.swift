// [INPUT]: 默认键位、前台应用标识和用户对单项手势的覆盖。
// [OUTPUT]: 只覆盖已编辑项目的应用方案；支持一次校验一组配置修改。
// [POS]: 与 RemoteProfile 共用的前台应用方案覆盖与编辑规则。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation

package enum RemoteHoldMode: String, Codable, CaseIterable, Sendable {
    case once, repeatSingle, repeatLong
    package var title: String {
        switch self {
        case .once: "执行一次"
        case .repeatSingle: "连发单击动作"
        case .repeatLong: "连发长按动作"
        }
    }
}

package struct RemoteButtonOverride: Codable, Equatable, Sendable {
    package var actions: [String: RemoteAction] = [:]
    package var hold: RemoteHoldMode?
}

package struct RemoteApplicationMap: Codable, Equatable, Sendable {
    package var name: String
    package var buttons: [String: RemoteButtonOverride] = [:]
}

package enum RemoteMappingEdit: Codable, Equatable {
    case addApp(id: String, name: String)
    case removeApp(id: String)
    case action(app: String?, button: RemoteButton, gesture: RemoteGesture, value: RemoteAction?)
    case hold(app: String?, button: RemoteButton, mode: RemoteHoldMode?)
}

extension RemoteProfile {
    package func resolved(for app: String?) -> Self {
        var result = self
        result.applications = nil
        guard let app, let map = applications?[app] else { return result }
        for (key, override) in map.buttons {
            guard result.buttons[key] != nil || !override.actions.isEmpty else { continue }
            var binding = result.buttons[key] ?? RemoteBinding()
            for gesture in RemoteGesture.allCases {
                if let value = override.actions[gesture.rawValue] { binding[gesture] = value }
            }
            if let mode = override.hold { binding.hold = mode }
            result.buttons[key] = binding
        }
        return result
    }

    package func applying(_ edit: RemoteMappingEdit) throws -> Self {
        try applying([edit])
    }

    package func applying(_ edits: [RemoteMappingEdit]) throws -> Self {
        var next = self
        for edit in edits { try next.apply(edit) }
        if next.applications?.isEmpty == true { next.applications = nil }
        if next.applications != nil || next.buttons.values.contains(where: { $0.hold != nil }) {
            next.version = max(next.version, 2)
        }
        try next.validate()
        return next
    }

    private mutating func apply(_ edit: RemoteMappingEdit) throws {
        switch edit {
        case .addApp(let id, let name):
            guard !id.isEmpty, !name.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            var maps = applications ?? [:]
            if maps[id] == nil { maps[id] = RemoteApplicationMap(name: name) }
            applications = maps
        case .removeApp(let id):
            applications?.removeValue(forKey: id)
        case .action(let app, let button, let gesture, let value):
            guard button != .voice else { throw PreferenceError.changedOnDisk }
            if value?.kind == .vorsmate { version = 3 }
            if let app {
                try changeOverride(app, button) { $0.actions[gesture.rawValue] = value }
            } else {
                guard let value else { throw PreferenceError.changedOnDisk }
                buttons[button.rawValue, default: RemoteBinding()][gesture] = value
            }
        case .hold(let app, let button, let mode):
            guard button != .voice else { throw PreferenceError.changedOnDisk }
            if let app {
                try changeOverride(app, button) { $0.hold = mode }
            } else if buttons[button.rawValue] != nil {
                buttons[button.rawValue]?.hold = mode == .once ? nil : mode
            }
        }
    }

    private mutating func changeOverride(
        _ app: String, _ button: RemoteButton, update: (inout RemoteButtonOverride) -> Void
    ) throws {
        guard var map = applications?[app] else { throw PreferenceError.changedOnDisk }
        var override = map.buttons[button.rawValue] ?? RemoteButtonOverride()
        update(&override)
        map.buttons[button.rawValue] = override.actions.isEmpty && override.hold == nil ? nil : override
        applications?[app] = map
    }
}
