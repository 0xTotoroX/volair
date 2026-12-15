// [INPUT]: 插件键位档案、临时面板导航、安全输入状态、RC003 Report 1 的三个小端键值。
// [OUTPUT]: 实体按钮、互斥手势的动作、Typeless 快捷键预设和可回读的独立配置。
// [POS]: 默认仅启用确定键；迁移工具写入用户的完整配置。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation

public enum RemoteButton: String, CaseIterable, Codable, Sendable, Identifiable {
    case power, voice, up, left, ok, right, down, back
    case volumeUp = "volume_up"
    case home
    case volumeDown = "volume_down"
    case menu, tv
    package var isPanelControl: Bool {
        switch self {
        case .up, .down, .left, .right, .ok, .back: true
        default: false
        }
    }
    package static func panelPress(_ input: Set<Self>, previous: Set<Self>, secureInput: Bool) -> Self? {
        guard !secureInput, input.count == 1, let key = input.first, key.isPanelControl,
            !previous.contains(key)
        else { return nil }
        return key
    }
    public var id: Self { self }
    public var name: String {
        switch self {
        case .power: "电源键"
        case .voice: "语音键"
        case .up: "上键"
        case .left: "左键"
        case .ok: "确定键"
        case .right: "右键"
        case .down: "下键"
        case .back: "返回键"
        case .volumeUp: "音量 +"
        case .home: "主页键"
        case .volumeDown: "音量 −"
        case .menu: "菜单键"
        case .tv: "TV 键"
        }
    }
    public var usage: UInt16 {
        switch self {
        case .power: 0x66
        case .voice: 0x3e
        case .up: 0x52
        case .left: 0x50
        case .ok: 0x28
        case .right: 0x4f
        case .down: 0x51
        case .back: 0xf1
        case .volumeUp: 0x80
        case .home: 0x4a
        case .volumeDown: 0x81
        case .menu: 0x65
        case .tv: 0x35
        }
    }

    public static func pressed(reportID: UInt32, bytes: [UInt8]) -> Set<Self>? {
        guard reportID == 1 else { return nil }
        let offset: Int
        switch bytes.count {
        case 6: offset = 0
        case 7 where bytes[0] == 1: offset = 1
        default: return nil
        }
        var result = Set<Self>()
        for index in stride(from: offset, to: bytes.count, by: 2) {
            let usage = UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
            if (1...3).contains(usage) { return nil }
            if let key = Self.allCases.first(where: { $0.usage == usage }) { result.insert(key) }
        }
        return result
    }
}

public struct RemoteAction: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case none, typeless, shortcut, openApplication, volumeUp, volumeDown, mute, playPause, previousTrack, nextTrack
        case vorsmate
        package static var choices: [Self] { allCases.filter { $0 != .typeless && $0 != .vorsmate } }
    }
    package enum TypelessMode: String, Codable, CaseIterable, Sendable {
        case dictate, translate, askAnything
    }

    public var kind: Kind
    public var keyCode: UInt16?
    public var flags: UInt64?
    public var label: String?
    public var bundleID: String?
    public var path: String?
    package var hostAction: RemoteHostAction?
    package var typelessMode: TypelessMode?
    public init(_ kind: Kind) { self.kind = kind }

    package init(hostAction: RemoteHostAction, label: String? = nil) {
        self.init(.vorsmate)
        self.hostAction = hostAction
        self.label = label
    }

    package init(typelessMode: TypelessMode) {
        self.init(.shortcut)
        self.typelessMode = typelessMode
        let key: (code: UInt16, label: String) =
            switch typelessMode {
            case .dictate: (105, "F13")
            case .translate: (107, "F14")
            case .askAnything: (113, "F15")
            }
        keyCode = key.code
        flags = 0
        label = key.label
    }

    package var canRepeat: Bool { kind != .none && kind != .vorsmate }

    package static let dictationShortcut: Self = {
        var action = Self(.shortcut)
        action.keyCode = 9
        action.flags = RemoteModifier.flags(RemoteModifier.all.filter { [59, 58].contains($0.code) })
        action.label = "V"
        return action
    }()

    // Older profiles stored the Typeless shortcut as a named action.
    package var editableAction: Self { kind == .typeless ? .dictationShortcut : self }

    // macOS virtual key codes in USB keyboard usage order, F13 through F20.
    package static let nativeFunctionKeys: [UInt16] = [105, 107, 113, 106, 64, 79, 80, 90]

    fileprivate var nativeKeyboardUsage: UInt64? {
        guard kind == .shortcut, let keyCode else { return nil }
        // Function and non-coalesced event flags can be present on a standalone F-key.
        if let index = Self.nativeFunctionKeys.firstIndex(of: keyCode), (flags ?? 0) & ~UInt64(0x0080_0100) == 0 {
            return UInt64(0x68 + index)
        }
        guard (flags ?? 0) == 0 else { return nil }
        return RemoteModifier.all.first(where: { $0.code == keyCode })?.hidUsage
    }
}

public enum RemoteGesture: String, Codable, CaseIterable, Identifiable, Sendable {
    case single, double, long
    public var id: Self { self }
    public var name: String {
        switch self {
        case .single: "单击"
        case .double: "双击"
        case .long: "长按"
        }
    }
}
public struct RemoteBinding: Codable, Equatable, Sendable {
    public var single = RemoteAction(.none)
    public var double = RemoteAction(.none)
    public var long = RemoteAction(.none)
    package var hold: RemoteHoldMode?
    public var rapid = false
    public init() {}
    public subscript(_ gesture: RemoteGesture) -> RemoteAction {
        get {
            switch gesture {
            case .single: single
            case .double: double
            case .long: long
            }
        }
        set {
            switch gesture {
            case .single: single = newValue
            case .double: double = newValue
            case .long: long = newValue
            }
        }
    }
}
public struct RemoteProfile: Codable, Equatable, Sendable {
    public var version = 1
    public var buttons: [String: RemoteBinding] = [:]
    public var doubleMilliseconds = 300
    public var longMilliseconds = 550
    package var applications: [String: RemoteApplicationMap]?
    public var voiceFn = false
    public init() {
        var ok = RemoteBinding()
        ok.single = .dictationShortcut
        buttons[RemoteButton.ok.rawValue] = ok
    }
    public var deviceMap: [UInt64: UInt64] { deviceMap(canPost: true) }

    package func deviceMap(canPost: Bool, secureInput: Bool = false, panel: Bool = false) -> [UInt64: UInt64] {
        var values: [UInt64: UInt64] = [:]
        for button in RemoteButton.allCases {
            let source = UInt64(7) << 32 | UInt64(button.usage)
            if panel && !secureInput && button.isPanelControl {
                values[source] = 0
            } else if button == .voice {
                if voiceFn { values[source] = 0xff_0000_0003 }
            } else if let binding = buttons[button.rawValue] {
                // 安全输入期间收不到手势报告，只让系统直接处理与原生功能一致的音量键。
                if secureInput {
                    switch (button, binding.single.kind) {
                    case (.volumeUp, .volumeUp), (.volumeDown, .volumeDown): continue
                    default: break
                    }
                }
                if (binding.hold ?? .once) == .once,
                    binding.double.kind == .none, binding.long.kind == .none,
                    let usage = binding.single.nativeKeyboardUsage
                {
                    values[source] = UInt64(7) << 32 | usage
                    continue
                }
                // Keep configured Return and explicitly disabled keys suppressed even without posting access.
                if !canPost && button != .ok {
                    let actions = RemoteGesture.allCases.map { binding[$0].kind }.filter { $0 != .none }
                    if !actions.isEmpty,
                        actions.allSatisfy({ $0 != .openApplication && $0 != .typeless && $0 != .vorsmate })
                    {
                        continue
                    }
                }
                values[source] = 0
            }
        }
        return values
    }

    public func validate() throws {
        guard (1...3).contains(version), (1...3000).contains(doubleMilliseconds), (1...5000).contains(longMilliseconds)
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        for (id, map) in applications ?? [:] {
            guard version >= 2, !id.isEmpty, !map.name.isEmpty,
                map.buttons.allSatisfy({ key, override in
                    guard let button = RemoteButton(rawValue: key), button != .voice else { return false }
                    return override.actions.keys.allSatisfy { RemoteGesture(rawValue: $0) != nil }
                })
            else { throw CocoaError(.fileReadCorruptFile) }
            try resolved(for: id).validateBindings()
        }
        try validateBindings()
    }

    private func validateBindings() throws {
        for binding in buttons.values {
            if binding.hold != nil && version < 2 { throw CocoaError(.fileReadCorruptFile) }
            for gesture in RemoteGesture.allCases {
                let action = binding[gesture]
                if (action.kind == .vorsmate) != (action.hostAction != nil)
                    || (action.kind == .vorsmate && version < 3)
                {
                    throw CocoaError(.fileReadCorruptFile)
                }
                if action.kind == .shortcut && action.keyCode.map({ $0 <= 127 }) != true {
                    throw CocoaError(.fileReadCorruptFile)
                }
                if action.kind == .openApplication
                    && (action.bundleID?.isEmpty != false || action.path?.hasPrefix("/") != true)
                {
                    throw CocoaError(.fileReadCorruptFile)
                }
            }
        }
    }
    public static var location: URL { URL.applicationSupportDirectory.appending(path: "VorsmateRemote/buttons.json") }
    // Preserve the existing v1 file for the previous app when advanced mappings are first saved.
    package static func advancedLocation(for url: URL) -> URL {
        versionedLocation(for: url, suffix: "-v2")
    }

    package static func hostActionsLocation(for url: URL) -> URL {
        versionedLocation(for: url, suffix: "-v3")
    }

    private static func versionedLocation(for url: URL, suffix: String) -> URL {
        let stem = url.deletingPathExtension().lastPathComponent
        if stem.hasSuffix(suffix) { return url }
        let versioned = stem.hasSuffix("-v2") || stem.hasSuffix("-v3")
        return url.deletingLastPathComponent().appending(
            path: (versioned ? String(stem.dropLast(3)) : stem) + suffix + ".json")
    }

    public static func read(from base: URL = location) throws -> Self {
        let host = hostActionsLocation(for: base)
        let advanced = advancedLocation(for: base)
        let url = [host, advanced, base].first(where: { FileManager.default.fileExists(atPath: $0.path) })
        guard let url else { return Self() }
        let p = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try p.validate()
        return p
    }
    public func save(replacing previous: Self, at url: URL = location) throws {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try withConfigurationWriteLock(at: url) {
            guard try Self.read(from: url) == previous else { throw PreferenceError.changedOnDisk }
            let host = Self.hostActionsLocation(for: url)
            let advanced = Self.advancedLocation(for: url)
            let destination =
                if version >= 3 || FileManager.default.fileExists(atPath: host.path) {
                    host
                } else if version >= 2 || FileManager.default.fileExists(atPath: advanced.path) { advanced } else {
                    url
                }
            try data.write(to: destination, options: .atomic)
        }
    }
}
