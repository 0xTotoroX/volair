// [INPUT]: 用户选择的清理动作、本机 Mole 和随包提供的项目范围适配器。
// [OUTPUT]: 一次非交互清理的空间统计或错误；不输出用户路径列表。
// [POS]: 磁盘清理的进程边界；测试可以替换执行器。
import Foundation

public enum MoleCleanupAction: Sendable {
    case system(keepTrash: Bool)
    case projects([String])
}

public enum MoleCleanupError: LocalizedError {
    case unavailable, noProjectRoots, invalidRoots, incompatible, incomplete, busy, failed

    public var errorDescription: String? {
        switch self {
        case .unavailable: "未找到 Mole CLI，可用 brew install mole 安装。"
        case .noProjectRoots: "未找到常用项目目录，可在「清理设置」中指定。"
        case .invalidRoots: "项目目录已移动或不可用，请重新选择。"
        case .incompatible: "当前 Mole 版本不支持限定项目范围，请检查更新。"
        case .incomplete: "部分项目未能处理，请检查目录访问权限后重试。"
        case .busy: "已有清理正在执行。"
        case .failed: "清理未完成，请检查 Mole 和磁盘访问权限。"
        }
    }
}

public struct MoleCleanupClient: Sendable {
    let executable: URL?
    let bridge: URL?
    let run: LocalToolProcess.Run
    let home: URL

    public init() {
        home = FileManager.default.homeDirectoryForCurrentUser
        executable = ["/opt/homebrew/bin/mo", "/usr/local/bin/mo", "/usr/local/bin/mole"]
            .map { URL(fileURLWithPath: $0) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
        bridge = Bundle.main.url(forResource: "mole-purge", withExtension: "sh")
        run = { command, arguments in
            let files = FileManager.default
            let lockDirectory = try files.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            .appendingPathComponent("Vorsmate/Mole")
            try files.createDirectory(at: lockDirectory, withIntermediateDirectories: true)
            let lock = lockDirectory.appendingPathComponent("cleanup.lock")
            var environment = ProcessInfo.processInfo.environment.filter {
                ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "__CF_USER_TEXT_ENCODING"].contains($0.key)
            }
            environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
            return try await LocalToolProcess.run(
                URL(fileURLWithPath: "/usr/bin/lockf"), ["-s", "-t", "0", lock.path, command.path] + arguments,
                environment: environment)
        }
    }

    init(
        executable: URL, bridge: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
        run: @escaping LocalToolProcess.Run
    ) {
        self.executable = executable
        self.bridge = bridge
        self.home = home
        self.run = run
    }

    public static func standardProjectRoots(in home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String]
    {
        let base = home.resolvingSymlinksInPath()
        let locations = [
            "Documents/Projects", "Projects", "Developer", "Development", "Code", "GitHub", "Repos", "Workspace", "dev",
            "Documents/GitHub", "Documents/Code", "Documents/Developer",
        ]
        return locations.compactMap { location in
            let url = base.appendingPathComponent(location)
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue,
                url.resolvingSymlinksInPath().path == url.path
            else { return nil }
            return url.path
        }
    }

    public func clean(_ action: MoleCleanupAction) async throws -> String {
        guard let executable else { throw MoleCleanupError.unavailable }
        let result: LocalToolResult
        switch action {
        case .system(keepTrash: true):
            // 仅此子进程看不到用户废纸篓，Mole 的白名单和其他软件的偏好保持各自生效。
            let trash = home.resolvingSymlinksInPath()
                .appendingPathComponent(".Trash").path
            let profile = #"(version 1)(allow default)(deny file-read-data file-write* (subpath (param "TRASH")))"#
            result = try await run(
                URL(fileURLWithPath: "/usr/bin/sandbox-exec"),
                ["-D", "TRASH=" + trash, "-p", profile, executable.path, "clean"])
        case .system(keepTrash: false):
            result = try await run(executable, ["clean"])
        case .projects(let paths):
            let roots = paths.isEmpty ? Self.standardProjectRoots(in: home) : paths
            guard !roots.isEmpty else { throw MoleCleanupError.noProjectRoots }
            guard let bridge else { throw MoleCleanupError.incompatible }
            let root = executable.resolvingSymlinksInPath().deletingLastPathComponent()
            result = try await run(URL(fileURLWithPath: "/bin/bash"), [bridge.path, root.path] + roots)
        }
        let output = result.output.replacingOccurrences(
            of: #"\x1B\[[0-?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)
        guard result.status == 0 else {
            if result.status == 75 { throw MoleCleanupError.busy }
            if case .projects = action {
                if result.status == 66 { throw MoleCleanupError.invalidRoots }
                if result.status == 69 { throw MoleCleanupError.incompatible }
                if output.contains("Purge incomplete") { throw MoleCleanupError.incomplete }
            }
            throw MoleCleanupError.failed
        }
        return Self.summary(output)
    }

    static func summary(_ output: String) -> String {
        let pattern = #"(?:Removed:|Estimated space freed:)\s*([0-9]+(?:\.[0-9]+)?\s*(?:[KMGTPE]i?)?B\+?)"#
        if let range = output.range(of: pattern, options: .regularExpression),
            let separator = output[range].firstIndex(of: ":")
        {
            let amount = output[output.index(after: separator)..<range.upperBound].trimmingCharacters(in: .whitespaces)
            return output[range].hasPrefix("Estimated") ? "约释放 " + amount : "已清理 " + amount
        }
        let emptyReports = [
            "no additional space freed", "No old project artifacts to clean", "No eligible project artifacts",
            "No artifacts found to purge", "No items selected", "No artifacts were removed",
        ]
        if emptyReports.contains(where: { output.localizedCaseInsensitiveContains($0) }) { return "本次清理 0 KB" }
        return "清理完成，空间未统计"
    }
}
