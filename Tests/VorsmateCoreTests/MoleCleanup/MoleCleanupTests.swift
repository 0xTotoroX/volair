import Foundation
import Testing
import VorsmateCore

@testable import VorsmateSystem

@Suite("Mole 清理范围与回执")
struct MoleCleanupTests {
    let executable = URL(fileURLWithPath: "/example/libexec/mole")
    let bridge = URL(fileURLWithPath: "/example/mole-purge.sh")

    @Test func keepTrash() async throws {
        let client = MoleCleanupClient(executable: executable, bridge: bridge) { command, args in
            #expect(command.path == "/usr/bin/sandbox-exec")
            #expect(args.contains { $0.hasPrefix("TRASH=") && $0.hasSuffix("/.Trash") })
            #expect(args.suffix(2) == ["/example/libexec/mole", "clean"])
            return LocalToolResult(status: 0, output: "Removed: \u{1B}[32m428MB\u{1B}[0m · 21 items")
        }
        #expect(try await client.clean(.system(keepTrash: true)) == "已清理 428MB")
    }

    @Test func allowTrash() async throws {
        let client = MoleCleanupClient(executable: executable, bridge: bridge) { url, args in
            #expect(url == executable && args == ["clean"])
            return LocalToolResult(status: 0, output: "System was already clean; no additional space freed.")
        }
        #expect(try await client.clean(.system(keepTrash: false)) == "本次清理 0 KB")
    }

    @Test func selectedRoots() async throws {
        let paths = ["/projects/A B", "/projects/绘画"]
        let client = MoleCleanupClient(executable: executable, bridge: bridge) { url, args in
            #expect(url.path == "/bin/bash")
            #expect(args == [bridge.path, "/example/libexec"] + paths)
            return LocalToolResult(status: 0, output: "Estimated space freed: 1.25 GB | Items: 2")
        }
        #expect(try await client.clean(.projects(paths)) == "约释放 1.25 GB")
    }

    @Test func automaticScopeUsesOnlyExistingProjectDirectories() async throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let applications = home.appendingPathComponent("Applications")
        try files.createDirectory(at: applications, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: home) }
        try files.createSymbolicLink(at: home.appendingPathComponent("Code"), withDestinationURL: applications)
        let roots = ["Documents/Projects", "Projects"].map { home.appendingPathComponent($0) }
        let client = MoleCleanupClient(executable: executable, bridge: bridge, home: home) { _, args in
            #expect(Array(args.dropFirst(2)) == roots.map(\.path))
            return LocalToolResult(status: 0, output: "No old project artifacts to clean")
        }
        await #expect(throws: MoleCleanupError.noProjectRoots) { try await client.clean(.projects([])) }
        for root in roots { try files.createDirectory(at: root, withIntermediateDirectories: true) }
        #expect(try await client.clean(.projects([])) == "本次清理 0 KB")
    }

    @Test func partialCleanupIsReported() async {
        let client = MoleCleanupClient(executable: executable, bridge: bridge) { _, _ in
            LocalToolResult(status: 1, output: "Purge incomplete\nEstimated space freed: 1GB")
        }
        await #expect(throws: MoleCleanupError.incomplete) { try await client.clean(.projects(["/project"])) }
    }

    @Test func prefsRoundTrip() throws {
        var p = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))
        #expect(!p.moleCleanupEnabled && p.moleKeepTrash == nil && p.moleProjectRoots.isEmpty)
        p.moleKeepTrash = true
        p.moleProjectRoots = ["/projects/A B"]
        p.disabledAtRuntime.remove(.moleCleanup)
        for order: [PluginID] in [
            [.moleCleanup, .missionControlClose, .fan], [.missionControlClose, .fan, .moleCleanup],
        ] {
            p.pluginOrder = order
            let json = try JSONEncoder().encode(p)
            let legacy = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
            #expect(legacy["pluginOrder"] as? [String] == ["fan"])
            let restored = try JSONDecoder().decode(Preferences.self, from: json)
            #expect(restored.pluginOrder == order && restored == p && restored.moleCleanupEnabled)
        }
    }
}
