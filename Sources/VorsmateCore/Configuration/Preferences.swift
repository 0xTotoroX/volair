// [INPUT]: Foundation 文件系统、SelectionPolicy、插件与额度来源选择 / 风扇 / 防锁屏 / 关机配置。
// [OUTPUT]: 带版本的 Preferences；在目录锁内核对预期值并原子写入配置。
// [POS]: 唯一配置持久化入口；损坏或未来版本不自动覆盖。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Darwin
import Foundation

// The directory stays in place when an atomic write replaces the file or promotes a v1 profile to v2.
func withConfigurationWriteLock(at url: URL, timeoutSeconds: TimeInterval = 1.5, _ write: () throws -> Void) throws {
    let directory = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    defer {
        flock(fd, LOCK_UN)
        close(fd)
    }
    let timeoutNanos = UInt64(max(0.05, timeoutSeconds) * 1_000_000_000)
    let deadline = DispatchTime.now().uptimeNanoseconds &+ timeoutNanos
    while flock(fd, LOCK_EX | LOCK_NB) != 0 {
        if errno == EINTR { continue }
        if errno != EWOULDBLOCK {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        if DispatchTime.now().uptimeNanoseconds >= deadline {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(ETIMEDOUT))
        }
        usleep(10_000)
    }
    try write()
}

extension Array where Element == PluginID {
    fileprivate mutating func extractPosition(of id: PluginID) -> Int? {
        guard let index = firstIndex(of: id) else { return nil }
        removeAll { $0 == id }
        return index
    }

    fileprivate mutating func restore(_ id: PluginID, at index: Int?) {
        guard let index else { return }
        insert(id, at: Swift.min(Swift.max(index, 0), count))
    }
}

public struct Preferences: Codable, Equatable, Sendable {
    // 0.6 直接按枚举解码这两个数组。新模块另存，旧正式版仍可读取整份配置。
    private static let addedIn07: Set<PluginID> = [.keepAwake, .missionControlClose, .moleCleanup]
    public var version = 1
    public var policies: [String: SelectionPolicy] = [:]
    private var legacyDisabledPlugins: Set<PluginID> = []
    private var additionalDisabledPlugins: Set<PluginID> = []
    public var disabledPlugins: Set<PluginID> {
        get { legacyDisabledPlugins.union(additionalDisabledPlugins) }
        set {
            legacyDisabledPlugins = newValue.subtracting(Self.addedIn07)
                .subtracting([.githubContributions, .antigravity, .agentQuota, .imageHost, .widgets])
            additionalDisabledPlugins = newValue.intersection(Self.addedIn07)
        }
    }
    public var missionControlCloseEnabled = false
    public var keepAwakeEnabled = false
    public var windowDragEnabled = false
    public var windowDragModifier: WindowDragModifier = .option
    public var remoteEnabled = false
    public var translateEnabled = false
    public var tasksEnabled = false
    public var weatherEnabled = false
    public var marketsEnabled = false
    public var githubContributionsEnabled = false
    public var widgetsEnabled = false
    package var widgetSources: [WidgetSource] = []
    public var imageHostEnabled = false
    public var agentQuotaEnabled = false
    public var hiddenAgentQuotaSources: Set<String> = []
    public var antigravityEnabled = false
    public var coverArchiveEnabled = false
    public var moleCleanupEnabled = false
    // 为仍使用旧清理界面的开发版保留已保存的选择。
    private var moleKeepTrash: Bool?
    private var moleProjectRoots: [String] = []
    public var openListEnabled = false
    public var weatherCity: WeatherCity?
    private static var optionalSwitches: [(PluginID, WritableKeyPath<Self, Bool>)] {
        [
            (.remote, \.remoteEnabled), (.translate, \.translateEnabled), (.tasks, \.tasksEnabled),
            (.weather, \.weatherEnabled), (.markets, \.marketsEnabled), (.windowDrag, \.windowDragEnabled),
            (.coverArchive, \.coverArchiveEnabled), (.openList, \.openListEnabled),
            (.missionControlClose, \.missionControlCloseEnabled), (.moleCleanup, \.moleCleanupEnabled),
            (.githubContributions, \.githubContributionsEnabled), (.antigravity, \.antigravityEnabled),
            (.agentQuota, \.agentQuotaEnabled), (.imageHost, \.imageHostEnabled), (.widgets, \.widgetsEnabled),
        ]
    }
    public var disabledAtRuntime: Set<PluginID> {
        get {
            var disabled = disabledPlugins
            for (id, enabled) in Self.optionalSwitches {
                if self[keyPath: enabled] { disabled.remove(id) } else { disabled.insert(id) }
            }
            return disabled
        }
        set {
            var builtins = newValue
            for (id, enabled) in Self.optionalSwitches {
                self[keyPath: enabled] = !newValue.contains(id)
                builtins.remove(id)
            }
            disabledPlugins = builtins
        }
    }
    public var fanProfiles: [Int: FanProfile] = [:]
    public var shutdownPolicy = ShutdownPolicy()
    public var translation = TranslationPreferences()
    public var unattendedAuth = UnattendedAuthPreferences()
    public var antigravity = AntigravityPreferences()
    private var legacyPluginOrder: [PluginID] = []
    private var keepAwakeOrderIndex: Int?
    private var missionControlCloseOrderIndex: Int?
    private var moleCleanupOrderIndex: Int?
    private var githubContributionsOrderIndex: Int?
    private var widgetsOrderIndex: Int?
    private var imageHostOrderIndex: Int?
    private var agentQuotaOrderIndex: Int?
    private var antigravityOrderIndex: Int?
    public var pluginOrder: [PluginID] {
        get {
            var order = legacyPluginOrder
            order.restore(.keepAwake, at: keepAwakeOrderIndex)
            order.restore(.missionControlClose, at: missionControlCloseOrderIndex)
            order.restore(.moleCleanup, at: moleCleanupOrderIndex)
            order.restore(.githubContributions, at: githubContributionsOrderIndex)
            order.restore(.antigravity, at: antigravityOrderIndex)
            order.restore(.agentQuota, at: agentQuotaOrderIndex)
            order.restore(.imageHost, at: imageHostOrderIndex)
            order.restore(.widgets, at: widgetsOrderIndex)
            return order
        }
        set {
            // 每个位置相对于加入该模块时的数组。提取与还原顺序相反，兼容已发行的字段。
            var order = newValue
            widgetsOrderIndex = order.extractPosition(of: .widgets)
            imageHostOrderIndex = order.extractPosition(of: .imageHost)
            agentQuotaOrderIndex = order.extractPosition(of: .agentQuota)
            antigravityOrderIndex = order.extractPosition(of: .antigravity)
            githubContributionsOrderIndex = order.extractPosition(of: .githubContributions)
            moleCleanupOrderIndex = order.extractPosition(of: .moleCleanup)
            missionControlCloseOrderIndex = order.extractPosition(of: .missionControlClose)
            keepAwakeOrderIndex = order.extractPosition(of: .keepAwake)
            legacyPluginOrder = order
        }
    }
    public init() {}
    private enum CodingKeys: String, CodingKey {
        case windowDragEnabled, windowDragModifier, missionControlCloseEnabled
        case legacyDisabledPlugins = "disabledPlugins"
        case additionalDisabledPlugins, keepAwakeEnabled, keepAwakeOrderIndex
        case version, policies, remoteEnabled, translateEnabled, tasksEnabled, fanProfiles,
            shutdownPolicy, translation, unattendedAuth
        case legacyPluginOrder = "pluginOrder"
        case missionControlCloseOrderIndex
        case weatherEnabled, marketsEnabled, weatherCity, githubContributionsEnabled, githubContributionsOrderIndex
        case widgetsEnabled, widgetsOrderIndex, widgetSources
        case imageHostEnabled, imageHostOrderIndex
        case agentQuotaEnabled, agentQuotaOrderIndex, hiddenAgentQuotaSources
        case antigravityEnabled, antigravityOrderIndex, antigravity
        case moleCleanupEnabled, moleCleanupOrderIndex, moleKeepTrash, moleProjectRoots
        case coverArchiveEnabled, openListEnabled
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        policies = try values.decodeIfPresent([String: SelectionPolicy].self, forKey: .policies) ?? [:]
        let disabled = try values.decodeIfPresent(Set<PluginID>.self, forKey: .legacyDisabledPlugins) ?? []
        let additional = try values.decodeIfPresent(Set<PluginID>.self, forKey: .additionalDisabledPlugins) ?? []
        disabledPlugins = disabled.union(additional)
        missionControlCloseEnabled = try values.decodeIfPresent(Bool.self, forKey: .missionControlCloseEnabled) ?? false
        keepAwakeEnabled = try values.decodeIfPresent(Bool.self, forKey: .keepAwakeEnabled) ?? false
        windowDragEnabled = try values.decodeIfPresent(Bool.self, forKey: .windowDragEnabled) ?? false
        windowDragModifier = try values.decodeIfPresent(WindowDragModifier.self, forKey: .windowDragModifier) ?? .option
        remoteEnabled = try values.decodeIfPresent(Bool.self, forKey: .remoteEnabled) ?? false
        translateEnabled = try values.decodeIfPresent(Bool.self, forKey: .translateEnabled) ?? false
        tasksEnabled = try values.decodeIfPresent(Bool.self, forKey: .tasksEnabled) ?? false
        weatherEnabled = try values.decodeIfPresent(Bool.self, forKey: .weatherEnabled) ?? false
        marketsEnabled = try values.decodeIfPresent(Bool.self, forKey: .marketsEnabled) ?? false
        githubContributionsEnabled = try values.decodeIfPresent(Bool.self, forKey: .githubContributionsEnabled) ?? false
        widgetsEnabled = try values.decodeIfPresent(Bool.self, forKey: .widgetsEnabled) ?? false
        widgetSources = try values.decodeIfPresent([WidgetSource].self, forKey: .widgetSources) ?? []
        imageHostEnabled = try values.decodeIfPresent(Bool.self, forKey: .imageHostEnabled) ?? false
        agentQuotaEnabled = try values.decodeIfPresent(Bool.self, forKey: .agentQuotaEnabled) ?? false
        hiddenAgentQuotaSources = try values.decodeIfPresent(Set<String>.self, forKey: .hiddenAgentQuotaSources) ?? []
        antigravityEnabled = try values.decodeIfPresent(Bool.self, forKey: .antigravityEnabled) ?? false
        coverArchiveEnabled = try values.decodeIfPresent(Bool.self, forKey: .coverArchiveEnabled) ?? false
        openListEnabled = try values.decodeIfPresent(Bool.self, forKey: .openListEnabled) ?? false
        moleCleanupEnabled = try values.decodeIfPresent(Bool.self, forKey: .moleCleanupEnabled) ?? false
        moleKeepTrash = try values.decodeIfPresent(Bool.self, forKey: .moleKeepTrash)
        moleProjectRoots = try values.decodeIfPresent([String].self, forKey: .moleProjectRoots) ?? []
        weatherCity = try values.decodeIfPresent(WeatherCity.self, forKey: .weatherCity)
        fanProfiles = try values.decodeIfPresent([Int: FanProfile].self, forKey: .fanProfiles) ?? [:]
        shutdownPolicy = try values.decodeIfPresent(ShutdownPolicy.self, forKey: .shutdownPolicy) ?? ShutdownPolicy()
        translation =
            try values.decodeIfPresent(TranslationPreferences.self, forKey: .translation)
            ?? TranslationPreferences()
        unattendedAuth =
            try values.decodeIfPresent(UnattendedAuthPreferences.self, forKey: .unattendedAuth)
            ?? UnattendedAuthPreferences()
        antigravity =
            try values.decodeIfPresent(AntigravityPreferences.self, forKey: .antigravity)
            ?? AntigravityPreferences()
        var order = try values.decodeIfPresent([PluginID].self, forKey: .legacyPluginOrder) ?? []
        for (id, key): (PluginID, CodingKeys) in [
            (.keepAwake, .keepAwakeOrderIndex), (.missionControlClose, .missionControlCloseOrderIndex),
            (.moleCleanup, .moleCleanupOrderIndex),
            (.githubContributions, .githubContributionsOrderIndex),
            (.antigravity, .antigravityOrderIndex), (.agentQuota, .agentQuotaOrderIndex),
            (.imageHost, .imageHostOrderIndex), (.widgets, .widgetsOrderIndex),
        ] {
            if let index = try values.decodeIfPresent(Int.self, forKey: key) {
                order.removeAll { $0 == id }
                order.restore(id, at: index)
            }
        }
        pluginOrder = order
    }

    fileprivate func repairingLegacyPluginFields(in data: Data) throws -> [String: Any]? {
        let separateOrder = Self.addedIn07.union([
            .githubContributions, .antigravity, .agentQuota, .imageHost, .widgets,
        ])
        guard !separateOrder.isDisjoint(with: pluginOrder) || !additionalDisabledPlugins.isEmpty,
            var json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let addedIDs = Set(Self.addedIn07.map(\.rawValue))
        let fixOrder = !Set(separateOrder.map(\.rawValue)).isDisjoint(with: json["pluginOrder"] as? [String] ?? [])
        let fixDisabled = !addedIDs.isDisjoint(with: json["disabledPlugins"] as? [String] ?? [])
        guard fixOrder || fixDisabled else { return nil }
        if fixOrder {
            json["pluginOrder"] = legacyPluginOrder.map(\.rawValue)
            json["keepAwakeOrderIndex"] = keepAwakeOrderIndex
            json["missionControlCloseOrderIndex"] = missionControlCloseOrderIndex
            json["moleCleanupOrderIndex"] = moleCleanupOrderIndex
            json["githubContributionsOrderIndex"] = githubContributionsOrderIndex
            json["agentQuotaOrderIndex"] = agentQuotaOrderIndex
            json["widgetsOrderIndex"] = widgetsOrderIndex
            json["imageHostOrderIndex"] = imageHostOrderIndex
            json["antigravityOrderIndex"] = antigravityOrderIndex
        }
        if fixDisabled {
            json["disabledPlugins"] = legacyDisabledPlugins.map(\.rawValue).sorted()
            json["additionalDisabledPlugins"] = additionalDisabledPlugins.map(\.rawValue).sorted()
        }
        return json
    }

    public func resolvedOrder(from candidates: [PluginID]) -> [PluginID] {
        let candidateSet = Set(candidates)
        var seen: Set<PluginID> = []
        var result: [PluginID] = []
        result.reserveCapacity(candidates.count)
        for id in pluginOrder where candidateSet.contains(id) && seen.insert(id).inserted {
            result.append(id)
        }
        for id in candidates where seen.insert(id).inserted {
            result.append(id)
        }
        return result
    }
    public static func movedOrder(_ current: [PluginID], moving id: PluginID, by offset: Int) -> [PluginID] {
        guard offset != 0, let index = current.firstIndex(of: id), !current.isEmpty else {
            return current
        }
        let target = min(current.count - 1, max(0, index + offset))
        guard target != index else { return current }
        var next = current
        let item = next.remove(at: index)
        next.insert(item, at: target)
        return next
    }
    public func reorderedPluginOrder(
        moving id: PluginID, within category: PluginCategory, by offset: Int,
        available: [PluginID] = PluginID.allCases
    ) -> [PluginID] {
        var fullOrder = resolvedOrder(from: PluginID.allCases)
        let visible = Set(available)
        let slots = fullOrder.indices.filter { category.canReorder(fullOrder[$0]) && visible.contains(fullOrder[$0]) }
        let members = slots.map { fullOrder[$0] }
        let reordered = Self.movedOrder(members, moving: id, by: offset)
        guard reordered != members else { return pluginOrder }

        for (slot, item) in zip(slots, reordered) {
            fullOrder[slot] = item
        }
        return fullOrder == PluginID.allCases ? [] : fullOrder
    }
    public subscript(channel: Channel) -> SelectionPolicy {
        get { policies[channel.rawValue] ?? SelectionPolicy() }
        set { policies[channel.rawValue] = newValue }
    }
}

public struct PreferencesStore: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }
    public static var standard: Self {
        Self(url: URL.applicationSupportDirectory.appending(path: "Vorsmate/settings.json"))
    }
    public func load() throws -> Preferences {
        guard FileManager.default.fileExists(atPath: url.path) else { return Preferences() }
        return try decode(Data(contentsOf: url))
    }
    private func decode(_ data: Data) throws -> Preferences {
        let value = try JSONDecoder().decode(Preferences.self, from: data)
        guard value.version == 1 else {
            throw PreferenceError.unsupportedVersion(value.version)
        }
        return value
    }
    public func loadForManagement() throws -> Preferences {
        guard FileManager.default.fileExists(atPath: url.path) else { return Preferences() }
        let data = try Data(contentsOf: url)
        let current = try decode(data)
        guard try current.repairingLegacyPluginFields(in: data) != nil else { return current }
        // 早期开发版已经写入的排序，在启动时原子修正；--inspect 等只读入口仍使用 load()。
        var result = current
        try withConfigurationWriteLock(at: url) {
            let latest = try Data(contentsOf: url)
            result = try decode(latest)
            guard let json = try result.repairingLegacyPluginFields(in: latest) else { return }
            try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
                .write(to: url, options: .atomic)
        }
        return result
    }

    public func save(_ value: Preferences, replacing expected: Preferences? = nil) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try withConfigurationWriteLock(at: url) {
            if let expected, try load() != expected { throw PreferenceError.changedOnDisk }
            try data.write(to: url, options: .atomic)
        }
    }
}

public enum PreferenceError: LocalizedError {
    case unsupportedVersion(Int)
    case changedOnDisk
    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version): "此配置需要更新的 Vorsmate（配置版本 \(version)）。"
        case .changedOnDisk: "配置已在其他位置修改。请重新打开 Vorsmate 以加载最新配置。"
        }
    }
}
