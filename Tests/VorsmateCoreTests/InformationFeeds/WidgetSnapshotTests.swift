// [INPUT]: 合成信息数据和临时本地文件。
// [OUTPUT]: 解析、过期、替换、绑定和云端排除回归。
// [POS]: 自定义信息协议测试，不读取真实账号或用户配置。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateCore
import VorsmateSystem

@Suite("Volair Widgets v1")
struct WidgetSnapshotTests {
    private let valid = """
        {"version":1,"title":"演示","updatedAt":"2025-03-01T11:14:15.123456+08:00",
        "expiresAt":"2025-03-02T00:00:00+08:00","summary":{"text":"已完成","tone":"ok"},
        "extra":true,"items":[{"type":"row","label":"同步","value":"完成"},
        {"type":"text","text":"仅供演示"},{"type":"progress","label":"数量","value":2,"max":4}]}
        """
    @Test func dayBoundary() throws {
        let snapshot = try WidgetSnapshot(data: Data(valid.utf8))
        let cutoff = try Date("2025-03-01T16:00:00Z", strategy: .iso8601)
        #expect(snapshot.items.count == 3)
        #expect(!snapshot.isExpired(at: cutoff.addingTimeInterval(-1)))
        #expect(snapshot.isExpired(at: cutoff))
        #expect(snapshot.items.last == .progress("数量", 2, 4, ""))
    }
    @Test func invalidInputs() throws {
        for (old, new) in [
            ("\"version\":1", "\"version\":true"), ("\"version\":1", "\"version\":2"),
            ("2025-03-01T11:14:15.123456+08:00", "2025-02-30T11:14:15Z"),
            ("2025-03-02T00:00:00+08:00", "2025-03-02T00:00:00"),
            ("2025-03-02", "2025-02-20"), ("演示", String(repeating: "字", count: 41)),
            ("演示", "\\n"), ("\"max\":4", "\"max\":1"), ("\"max\":4", "\"max\":false"),
            ("\"tone\":\"ok\"", "\"tone\":\"private-secret\""), ("\"row\"", "\"html\""),
            ("\"items\":[", "\"items\":[" + String(repeating: "{\"type\":\"text\",\"text\":\"A\"},", count: 6)),
        ] {
            let data = Data(valid.replacingOccurrences(of: old, with: new).utf8)
            do {
                _ = try WidgetSnapshot(data: data)
                Issue.record("不应通过 \(new)")
            } catch let error as WidgetProblem { #expect(!error.message.contains("private-secret")) }
        }
        #expect(throws: WidgetProblem.self) { try WidgetSnapshot(data: Data(valid.utf8), now: .distantPast) }
    }

    @Test func calendar() throws {
        func sample(_ dates: [String]) throws -> WidgetSnapshot {
            let days = dates.map { ["date": $0, "text": "未核验", "tone": "neutral"] }
            var data = try #require(JSONSerialization.jsonObject(with: Data(valid.utf8)) as? [String: Any])
            data["items"] = [["type": "calendar", "label": "记录", "days": days] as [String: Any]]
            return try WidgetSnapshot(data: JSONSerialization.data(withJSONObject: data))
        }
        let days = ["2024-02-26", "2024-02-27", "2024-02-28", "2024-02-29", "2024-03-01", "2024-03-02", "2024-03-03"]
        #expect(try sample(days).items.count == 1)
        #expect(throws: WidgetProblem.self) { try sample(Array(days.dropFirst())) }
        #expect(throws: WidgetProblem.self) { try sample(Array(days.reversed())) }
        #expect(throws: WidgetProblem.self) { try sample(Array(repeating: days[0], count: 7)) }
    }
    @Test func fileReplacement() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("item.json")
        try Data(valid.utf8).write(to: file, options: .atomic)
        #expect(try WidgetFile.read(file.path).title == "演示")
        try Data(valid.replacingOccurrences(of: "演示", with: "更新").utf8).write(to: file, options: .atomic)
        let result = await WidgetFile.load(file.path)
        #expect(try result.get().title == "更新")
        let alias = dir.appendingPathComponent("alias.json")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        #expect(throws: WidgetProblem.self) { try WidgetFile.read(alias.path) }
        try Data(count: 65537).write(to: file, options: .atomic)
        #expect(throws: WidgetProblem.self) { try WidgetFile.read(file.path) }
        try FileManager.default.removeItem(at: file)
        #expect(throws: WidgetProblem.self) { try WidgetFile.read(file.path) }
    }
    @Test func localSettings() throws {
        var prefs = Preferences()
        #expect(prefs.disabledAtRuntime.contains(.widgets))
        prefs.disabledAtRuntime.remove(.widgets)
        prefs.pluginOrder = [.time, .widgets, .imageHost, .weather]
        prefs.widgetSources = [WidgetSource(path: "/private/one.json"), WidgetSource(path: "/private/two.json")]
        prefs.widgetSources[0].enabled = false
        let local = try JSONEncoder().encode(prefs)
        let dictionary = try #require(JSONSerialization.jsonObject(with: local) as? [String: Any])
        #expect(dictionary["pluginOrder"] as? [String] == ["time", "weather"])
        #expect(try JSONDecoder().decode(Preferences.self, from: local) == prefs)
        let portable = PortablePreferences(prefs)
        let encoded = String(decoding: try JSONEncoder().encode(portable), as: UTF8.self)
        #expect(!encoded.contains("private") && !encoded.contains("widgets") && !encoded.contains("widgetSources"))
        var other = Preferences()
        portable.apply(to: &other)
        #expect(other.widgetSources.isEmpty && !other.widgetsEnabled)
        portable.apply(to: &prefs)
        #expect(prefs.pluginOrder == [.time, .widgets, .imageHost, .weather])
    }
}
