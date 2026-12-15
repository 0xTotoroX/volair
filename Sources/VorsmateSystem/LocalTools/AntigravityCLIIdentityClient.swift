// [INPUT]: 本机受信 `agy` 可执行文件，以及官方会话级 `--settings` + `statusLine` JSON 回调契约。
// [OUTPUT]: 从新开普通 `agy` 官方回调读取实际认证邮箱和该账号同帧额度的只读适配器（不改配置、不发对话、不读私有凭据）。
// [POS]: VorsmateSystem/LocalTools 的 CLI 身份核验器，独立验证新开普通 `agy` 的邮箱，额度查询时等待 usage 指定的窗口。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Darwin
import Foundation
import VorsmateCore

package protocol AntigravityCLIIdentityDriver: Sendable {
    func readAuthenticatedEmail() async throws -> String
}

package enum AntigravityCLIIdentityError: LocalizedError, Equatable, Sendable {
    case missingCLI
    case notAuthenticated
    case timedOut
    case unavailable

    package var errorDescription: String? {
        switch self {
        case .missingCLI: "未安装 Antigravity CLI"
        case .notAuthenticated: "新开 agy 当前未登录或未返回有效邮箱"
        case .timedOut: "读取新开 agy 登录邮箱超时"
        case .unavailable: "无法读取新开 agy 登录状态"
        }
    }
}

package struct AntigravityStatusLinePayload: Equatable, Sendable {
    struct Bucket: Decodable, Equatable, Sendable {
        let remainingFraction: Double?
        let resetTime: String?
        let disabled: Bool?

        enum CodingKeys: String, CodingKey {
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
            case disabled
        }
    }

    package let email: String?
    package let agentState: String?
    package let product: String?
    var quota: [String: Bucket] = [:]

    package var verifiedEmail: String? {
        guard let email else { return nil }
        let normalized = AntigravityOfficialOrigin.normalizeEmail(email)
        return AntigravityOfficialOrigin.isValidEmail(normalized) ? normalized : nil
    }
}

package struct AntigravityCLIIdentityClient: AntigravityCLIIdentityDriver, Sendable {
    typealias LocateExecutable = @Sendable () -> URL?
    typealias RequiredBuckets = @Sendable () -> Set<String>?
    typealias CaptureStatusLine =
        @Sendable (URL, TimeInterval, @escaping RequiredBuckets) async throws -> AntigravityStatusLinePayload?

    package static let defaultTimeout: TimeInterval = 14

    private let timeout: TimeInterval
    private let locateExecutable: LocateExecutable
    private let captureStatusLine: CaptureStatusLine

    package init(timeout: TimeInterval = Self.defaultTimeout) {
        self.init(
            timeout: timeout,
            locateExecutable: { AntigravityQuotaClient.resolveTrustedExecutable() },
            captureStatusLine: Self.captureViaEphemeralPTY)
    }

    init(
        timeout: TimeInterval = Self.defaultTimeout,
        locateExecutable: @escaping LocateExecutable,
        captureStatusLine: @escaping CaptureStatusLine
    ) {
        self.timeout = timeout
        self.locateExecutable = locateExecutable
        self.captureStatusLine = captureStatusLine
    }

    package func readAuthenticatedEmail() async throws -> String {
        let status = try await readStatus { [] }
        guard let email = status.verifiedEmail else { throw AntigravityCLIIdentityError.notAuthenticated }
        return email
    }

    func readStatus(requiredBuckets: @escaping RequiredBuckets) async throws -> AntigravityStatusLinePayload {
        try Task.checkCancellation()
        guard let executable = locateExecutable() else {
            throw AntigravityCLIIdentityError.missingCLI
        }
        let payload = try await captureStatusLine(executable, timeout, requiredBuckets)
        try Task.checkCancellation()
        guard let payload else {
            throw AntigravityCLIIdentityError.timedOut
        }
        return payload
    }

    static func parseStatusLinePayload(_ data: Data) -> AntigravityStatusLinePayload? {
        guard let raw = try? JSONDecoder().decode(RawStatusLinePayload.self, from: data) else {
            return nil
        }
        return AntigravityStatusLinePayload(
            email: raw.email?.trimmingCharacters(in: .whitespacesAndNewlines),
            agentState: raw.agentState?.trimmingCharacters(in: .whitespacesAndNewlines),
            product: raw.product?.trimmingCharacters(in: .whitespacesAndNewlines),
            quota: (try? JSONDecoder().decode(QuotaFields.self, from: data).quota) ?? [:])
    }

    static let statusCaptureScript = """
        #!/bin/sh
        set -eu
        umask 077
        /bin/cat > "$VOLAIR_STATUS_TMP" && /bin/mv -f "$VOLAIR_STATUS_TMP" "$VOLAIR_STATUS_OUT"
        printf 'ok\\n'
        """

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func inlineStatusLineSettingsJSON(commandPath: String) throws -> String {
        let payload = InlineStatusLineSettings(
            statusLine: .init(type: "command", command: shellQuote(commandPath), enabled: true))
        let data = try JSONEncoder().encode(payload)
        return String(decoding: data, as: UTF8.self)
    }

    /// 在独占 0700 临时目录中以官方会话级 `--settings`（绝不写入 settings.json）启动短时普通 `agy` PTY，
    /// 不发送任何对话，收到包含合法邮箱的 `statusLine` 回调后仅终止本次创建的子进程 PID 并清理全部临时文件。
    private static func captureViaEphemeralPTY(
        executable: URL,
        timeout: TimeInterval,
        requiredBuckets: @escaping RequiredBuckets
    ) async throws -> AntigravityStatusLinePayload? {
        let cancelled = CancellationFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(
                        with: Result {
                            try runEphemeralStatusLineProbe(
                                executable: executable, timeout: timeout, requiredBuckets: requiredBuckets,
                                cancelled: cancelled)
                        })
                }
            }
        } onCancel: {
            cancelled.cancel()
        }
    }

    private static func runEphemeralStatusLineProbe(
        executable: URL,
        timeout: TimeInterval,
        requiredBuckets: @escaping RequiredBuckets,
        cancelled: CancellationFlag
    ) throws -> AntigravityStatusLinePayload? {
        if cancelled.isCancelled { throw CancellationError() }
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appending(
            path: "volair-agy-id-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: tempDir) }

        let statusFile = tempDir.appending(path: "status.json")
        let tempStatusFile = tempDir.appending(path: "status.json.tmp")
        let helperScript = tempDir.appending(path: "capture.sh")
        // 使用固定脚本并通过进程环境变量传递输出路径，绝不将动态路径拼入 shell 正文；
        // 且仅将官方 statusLine JSON 原子写入独占 0700 临时目录，不输出邮箱到 stdout/stderr。
        try Data(Self.statusCaptureScript.utf8).write(to: helperScript, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helperScript.path)

        let settingsJSON = try inlineStatusLineSettingsJSON(commandPath: helperScript.path)

        var masterFD: Int32 = -1
        var slaveFD: Int32 = -1
        guard openpty(&masterFD, &slaveFD, nil, nil, nil) == 0 else {
            throw AntigravityCLIIdentityError.unavailable
        }
        defer {
            if masterFD >= 0 { close(masterFD) }
            if slaveFD >= 0 { close(slaveFD) }
        }

        // 必须成功配置非阻塞读端，否则立即终止，避免排空 PTY 输出时永久阻塞。
        let flags = fcntl(masterFD, F_GETFL)
        guard flags >= 0, fcntl(masterFD, F_SETFL, flags | O_NONBLOCK) == 0 else {
            throw AntigravityCLIIdentityError.unavailable
        }

        let slaveHandle = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: false)
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--settings", settingsJSON]
        process.currentDirectoryURL = tempDir
        var env = ProcessInfo.processInfo.environment
        env["NO_COLOR"] = "1"
        env["TERM"] = "xterm-256color"
        env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        env["VOLAIR_STATUS_OUT"] = statusFile.path
        env["VOLAIR_STATUS_TMP"] = tempStatusFile.path
        process.environment = env
        process.standardInput = slaveHandle
        process.standardOutput = slaveHandle
        process.standardError = slaveHandle

        do {
            try process.run()
        } catch {
            throw AntigravityCLIIdentityError.unavailable
        }
        // 子进程已继承 slaveFD，父进程及时关闭它。
        close(slaveFD)
        slaveFD = -1

        defer {
            terminateProcessSafely(process)
        }

        let deadline = Date().addingTimeInterval(max(1.0, timeout))
        var drainBuffer = [UInt8](repeating: 0, count: 4096)
        var lastPayload: AntigravityStatusLinePayload?

        while Date() < deadline {
            if cancelled.isCancelled { throw CancellationError() }
            while read(masterFD, &drainBuffer, drainBuffer.count) > 0 {}

            if let data = try? Data(contentsOf: statusFile), !data.isEmpty,
                let payload = parseStatusLinePayload(data)
            {
                lastPayload = payload
                if payload.verifiedEmail != nil, let ids = requiredBuckets(), ids.isSubset(of: payload.quota.keys) {
                    return payload
                }
                if payload.agentState?.lowercased() == "error" {
                    return payload
                }
            }

            if !process.isRunning {
                break
            }
            usleep(120_000)
        }

        // 退出前最后读一次防止竞态漏帧。
        if let data = try? Data(contentsOf: statusFile), !data.isEmpty,
            let payload = parseStatusLinePayload(data)
        {
            return payload
        }
        return lastPayload
    }

    /// 仅向本次探针自己拉起的单个子进程 PID 发送 SIGTERM（1 秒宽限期后必要时 SIGKILL），
    /// 绝不向进程组或其他已运行的 agy / 桌面会话发信号。
    private static func terminateProcessSafely(_ process: Process) {
        let pid = process.processIdentifier
        guard pid > 0, process.isRunning else { return }
        process.terminate()
        // 额度和邮箱已取到，退出宽限期不应阻塞展示。
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
            if process.isRunning && process.processIdentifier == pid { kill(pid, SIGKILL) }
        }
    }
}

private struct QuotaFields: Decodable {
    let quota: [String: AntigravityStatusLinePayload.Bucket]?
}

private struct RawStatusLinePayload: Decodable {
    let email: String?
    let agentState: String?
    let product: String?

    private enum CodingKeys: String, CodingKey {
        case email
        case agentState = "agent_state"
        case product
    }
}

private struct InlineStatusLineSettings: Encodable {
    struct StatusLine: Encodable {
        let type: String
        let command: String
        let enabled: Bool
    }

    let statusLine: StatusLine
}

private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    func cancel() {
        lock.withLock { cancelled = true }
    }
}
