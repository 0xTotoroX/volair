// [INPUT]: 本机 Mole CLI 的默认系统清理命令。
// [OUTPUT]: 一次非交互清理的空间统计或错误；不输出用户路径列表。
// [POS]: 磁盘清理的进程边界；测试可以替换执行器。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation

public enum MoleCleanupError: LocalizedError {
    case unavailable, busy, failed

    public var errorDescription: String? {
        switch self {
        case .unavailable: "未找到 Mole CLI，可用 brew install mole 安装。"
        case .busy: "已有清理正在执行。"
        case .failed: "清理未完成，请检查 Mole 和磁盘访问权限。"
        }
    }
}

public struct MoleCleanupClient: Sendable {
    let executable: URL?
    let run: LocalToolProcess.Run

    public init() {
        executable = ["/opt/homebrew/bin/mo", "/usr/local/bin/mo", "/usr/local/bin/mole"]
            .map { URL(fileURLWithPath: $0) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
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

    init(executable: URL?, run: @escaping LocalToolProcess.Run) {
        self.executable = executable
        self.run = run
    }

    public func clean() async throws -> String {
        guard let executable else { throw MoleCleanupError.unavailable }
        let result = try await run(executable, ["clean"])
        guard result.status == 0 else {
            throw result.status == 75 ? MoleCleanupError.busy : .failed
        }
        let output = result.output.replacingOccurrences(
            of: #"\x1B\[[0-?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)
        return Self.summary(output)
    }

    static func summary(_ output: String) -> String {
        let pattern = #"Removed:\s*([0-9]+(?:\.[0-9]+)?\s*(?:[KMGTPE]i?)?B\+?)"#
        if let range = output.range(of: pattern, options: .regularExpression),
            let separator = output[range].firstIndex(of: ":")
        {
            let amount = output[output.index(after: separator)..<range.upperBound].trimmingCharacters(in: .whitespaces)
            return "已清理 " + amount
        }
        if output.localizedCaseInsensitiveContains("no additional space freed") { return "本次清理 0 KB" }
        return "清理完成，空间未统计"
    }
}
