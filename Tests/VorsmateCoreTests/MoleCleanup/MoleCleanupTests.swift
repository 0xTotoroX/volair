// [INPUT]: 模拟 Mole 路径、命令执行与回执。
// [OUTPUT]: 默认清理参数、错误和清理量的验证。
// [POS]: 使用替身测试系统客户端，不执行真实清理。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateCore

@testable import VorsmateSystem

@Suite("Mole 默认清理与回执")
struct MoleCleanupTests {
    let executable = URL(fileURLWithPath: "/example/libexec/mole")

    @Test func runsDefaultClean() async throws {
        let client = MoleCleanupClient(executable: executable) { command, args in
            #expect(command == executable && args == ["clean"])
            return LocalToolResult(status: 0, output: "Removed: \u{1B}[32m428MB\u{1B}[0m · 21 items")
        }
        #expect(try await client.clean() == "已清理 428MB")
        #expect(MoleCleanupClient.summary("System was already clean; no additional space freed.") == "本次清理 0 KB")
    }

    @Test func failedCommandCannotReportSuccess() async {
        for code: Int32 in [1, 75] {
            let client = MoleCleanupClient(executable: executable) { _, _ in
                LocalToolResult(status: code, output: "Removed: 1 GB")
            }
            let error: MoleCleanupError = code == 75 ? .busy : .failed
            await #expect(throws: error) { try await client.clean() }
        }
    }
    @Test func prefsRoundTrip() throws {
        let previous = #"{"moleKeepTrash":true,"moleProjectRoots":["/projects/A B"]}"#
        var p = try JSONDecoder().decode(Preferences.self, from: Data(previous.utf8))
        #expect(!p.moleCleanupEnabled)
        p.disabledAtRuntime.remove(.moleCleanup)
        for order: [PluginID] in [
            [.moleCleanup, .missionControlClose, .fan], [.missionControlClose, .fan, .moleCleanup],
        ] {
            p.pluginOrder = order
            let json = try JSONEncoder().encode(p)
            let legacy = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
            #expect(legacy["moleKeepTrash"] as? Bool == true)
            #expect(legacy["moleProjectRoots"] as? [String] == ["/projects/A B"])
            #expect(legacy["pluginOrder"] as? [String] == ["fan"])
            let restored = try JSONDecoder().decode(Preferences.self, from: json)
            #expect(restored.pluginOrder == order && restored == p && restored.moleCleanupEnabled)
        }
    }
}
