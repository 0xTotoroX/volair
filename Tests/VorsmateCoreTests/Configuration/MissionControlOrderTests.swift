import Foundation
import Testing
import VorsmateCore

@Suite("调度中心排序兼容")
struct MissionControlOrderTests {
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
