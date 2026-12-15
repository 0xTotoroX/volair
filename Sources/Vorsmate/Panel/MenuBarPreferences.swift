// [INPUT]: 本机菜单栏显示偏好、已启用的模块和无人值守会话时刻。
// [OUTPUT]: 固定入口的显示顺序、常驻状态策略和临期判断。
// [POS]: 与面板浏览位置一样只保存在这台 Mac，不改变模块启停、授权或同步档案。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import VorsmateCore

enum UnattendedDisplay: String, CaseIterable, Identifiable {
    case always, issuesOnly, panelOnly
    var id: Self { self }
    var title: String {
        switch self {
        case .always: "始终显示"
        case .issuesOnly: "仅异常时显示"
        case .panelOnly: "仅面板显示"
        }
    }

    func showsTitle(deadline: Date?, now: Date) -> Bool {
        switch self {
        case .always: true
        case .issuesOnly: deadline.map { $0.timeIntervalSince(now) <= 300 } ?? false
        case .panelOnly: false
        }
    }

    func filter(_ cue: StatusCue?) -> StatusCue? {
        guard cue?.section == .unattendedAuth else { return cue }
        return self == .panelOnly ? nil : cue
    }
}

struct MenuBarPreferences: Equatable {
    static let pinsKey = "vorsmate.menuBar.pins"
    static let displayKey = "vorsmate.menuBar.unattendedDisplay"
    private(set) var pins: Set<PluginID>
    private(set) var unattended: UnattendedDisplay

    init(defaults: UserDefaults?) {
        let ids = defaults?.stringArray(forKey: Self.pinsKey) ?? []
        pins = Set(ids.compactMap(PluginID.init(rawValue:)))
        unattended = defaults?.string(forKey: Self.displayKey).flatMap(UnattendedDisplay.init(rawValue:)) ?? .always
    }

    mutating func setPin(_ id: PluginID, pinned: Bool, defaults: UserDefaults?) {
        if pinned { pins.insert(id) } else { pins.remove(id) }
        defaults?.set(pins.map(\.rawValue).sorted(), forKey: Self.pinsKey)
    }

    mutating func setDisplay(_ display: UnattendedDisplay, defaults: UserDefaults?) {
        unattended = display
        defaults?.set(display.rawValue, forKey: Self.displayKey)
    }

    // 临时不可用或停用时撤下图标，重新启用后沿用用户的固定选择。
    func visible(in enabled: [PluginID]) -> [PluginID] {
        PluginCategory.allCases.flatMap { $0.orderedPlugins(in: enabled) }.filter(pins.contains)
    }
}
