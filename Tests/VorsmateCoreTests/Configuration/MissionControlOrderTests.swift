// [INPUT]: 新旧版本的模块偏好样例。
// [OUTPUT]: 跨版本启停和排序的兼容性断言。
// [POS]: 不接触系统的配置回归测试。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateCore

@Suite("调度中心排序兼容")
struct MissionControlOrderTests {
    @Test("禁用和重排 0.7 新模块后，0.6 的字段只包含旧模块，新版可完整还原")
    func newPluginCompatibility() throws {
        let modern: Set<PluginID> = [.keepAwake, .missionControlClose, .moleCleanup]
        var prefs = Preferences()
        prefs.disabledAtRuntime.insert(.keepAwake)
        prefs.disabledAtRuntime.insert(.fan)
        let mic = Source(id: "studio", name: "外接麦克风")
        prefs[.audioInput] = SelectionPolicy(enabled: true, priority: [mic], lockedID: mic.id)
        for order: [PluginID] in [
            [.moleCleanup, .missionControlClose, .keepAwake, .time, .fan],
            [.fan, .keepAwake, .moleCleanup, .time, .missionControlClose],
            [.time, .missionControlClose, .fan, .moleCleanup, .keepAwake],
        ] {
            prefs.pluginOrder = order
            let data = try JSONEncoder().encode(prefs)
            let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(fields["pluginOrder"] as? [String] == order.filter { !modern.contains($0) }.map(\.rawValue))
            #expect(fields["disabledPlugins"] as? [String] == ["fan"])
            #expect(try JSONDecoder().decode(Preferences.self, from: data) == prefs)
        }
    }

    @Test("早期开发版内嵌模块与独立位置混用时，仅在管理启动时迁移并保留其他字段")
    func migrateMixedOrder() throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = PreferencesStore(url: dir.appending(path: "settings.json"))
        let data = Data(
            """
            {"version":1,"pluginOrder":["keepAwake","fan","missionControlClose","time"],"moleCleanupOrderIndex":1,
             "disabledPlugins":["fan","keepAwake"],"custom":{"enabled":true}}
            """.utf8)
        try data.write(to: store.url)
        let expected: [PluginID] = [.keepAwake, .moleCleanup, .fan, .missionControlClose, .time]
        #expect(try store.load().pluginOrder == expected)
        #expect(try Data(contentsOf: store.url) == data)
        let migrated = try store.loadForManagement()
        #expect(migrated.pluginOrder == expected && migrated.disabledAtRuntime.contains(.keepAwake))
        let normalized = try Data(contentsOf: store.url)
        let fields = try #require(JSONSerialization.jsonObject(with: normalized) as? [String: Any])
        #expect(fields["custom"] as? [String: Bool] == ["enabled": true])
        #expect(fields["pluginOrder"] as? [String] == ["fan", "time"])
        #expect(fields["disabledPlugins"] as? [String] == ["fan"])
        #expect(try store.loadForManagement() == migrated)
        #expect(try Data(contentsOf: store.url) == normalized)
    }

    @Test("旧版排序保持可解码，新版保留准确位置")
    func orderRoundTrip() throws {
        for i in 0...3 {
            var p = Preferences()
            var order: [PluginID] = [.windowDrag, .translate, .fan]
            order.insert(.missionControlClose, at: i)
            p.pluginOrder = order
            let data = try JSONEncoder().encode(p)
            let legacy = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            #expect(legacy?["pluginOrder"] as? [String] == ["windowDrag", "translate", "fan"])
            #expect(try JSONDecoder().decode(Preferences.self, from: data) == p)
        }
    }

    @Test("日常启动修正旧开发版落盘的排序，同时保留其他字段，只读检查不改文件")
    func migrateOnStart() throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = PreferencesStore(url: dir.appending(path: "settings.json"))
        let data = Data(#"{"version":1,"pluginOrder":["translate","missionControlClose","fan"],"extra":{"x":17}}"#.utf8)
        try data.write(to: store.url)
        let old = try store.load()
        #expect(try Data(contentsOf: store.url) == data)
        #expect(try store.loadForManagement() == old)
        let saved = try Data(contentsOf: store.url)
        let json = try JSONSerialization.jsonObject(with: saved) as? [String: Any]
        #expect(json?["pluginOrder"] as? [String] == ["translate", "fan"])
        #expect(json?["extra"] as? [String: Int] == ["x": 17])
        #expect(try store.loadForManagement().pluginOrder == [.translate, .missionControlClose, .fan])
        #expect(try Data(contentsOf: store.url) == saved)
    }
}
