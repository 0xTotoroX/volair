// [INPUT]: 本机 Antigravity CLI (`agy usage --json`) 的结构化额度输出与可注入进程边界。
// [OUTPUT]: 当前登录的纯结构化额度快照（不伪造账号或套餐身份）与结构化失败分类。
// [POS]: VorsmateSystem/LocalTools 的只读额度适配器，收到完整成功回包即返回，子进程自行收尾，不经过 shell。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Darwin
import Foundation

package enum AntigravityAccountScope: Equatable, Sendable {
    /// `agy usage --json` 不返回经验证的账号或套餐身份，结果仅对应本机当前登录。
    case currentLogin
}

package struct AntigravityQuotaSnapshot: Equatable, Sendable {
    package let scope: AntigravityAccountScope
    package let groups: [AntigravityQuotaGroup]

    package init(scope: AntigravityAccountScope = .currentLogin, groups: [AntigravityQuotaGroup]) {
        self.scope = scope
        self.groups = groups
    }
}

package struct AntigravityQuotaGroup: Equatable, Sendable {
    package let id: String?
    package let name: String
    package let buckets: [AntigravityQuotaBucket]

    package init(id: String? = nil, name: String, buckets: [AntigravityQuotaBucket]) {
        self.id = id
        self.name = name
        self.buckets = buckets
    }
}

package struct AntigravityQuotaBucket: Equatable, Sendable {
    package let id: String?
    package let name: String
    package let remainingFraction: Double?
    package let remainingCount: Int?
    package let resetTime: Date?
    package let isDisabled: Bool

    package var isExhausted: Bool {
        !isDisabled && (remainingFraction.map { $0 == 0 } ?? (remainingCount == 0))
    }

    package init(
        id: String? = nil,
        name: String,
        remainingFraction: Double?,
        remainingCount: Int? = nil,
        resetTime: Date?,
        isDisabled: Bool = false
    ) {
        self.id = id
        self.name = name
        self.remainingFraction = remainingFraction
        self.remainingCount = remainingCount
        self.resetTime = resetTime
        self.isDisabled = isDisabled
    }
}

package enum AntigravityQuotaError: LocalizedError, Equatable, Sendable {
    case missingCLI
    case authenticationRequired
    case accountVerificationRequired
    case apiKeyMode
    case unsupportedCLI
    case unavailable

    package var errorDescription: String? {
        switch self {
        case .missingCLI: "未安装 Antigravity CLI"
        case .authenticationRequired: "请先登录 Antigravity CLI 或检查授权状态"
        case .accountVerificationRequired: "Google 要求先在浏览器验证此账号，完成后可刷新 CLI 额度"
        case .apiKeyMode: "使用 Gemini API 密钥时请在 Google AI Studio 查看用量"
        case .unsupportedCLI: "请更新 Antigravity CLI 至 1.5.22 或更新版本"
        case .unavailable: "Antigravity 额度暂不可用"
        }
    }
}

package struct AntigravityQuotaClient: Sendable {
    typealias Run = @Sendable (URL, [String], [String: String]?, TimeInterval?) async throws -> LocalToolResult
    typealias LocateExecutable = @Sendable () -> URL?

    package static let defaultTimeout: TimeInterval = 15

    private let timeout: TimeInterval
    private let locateExecutable: LocateExecutable
    private let run: @Sendable (URL, [String: String], TimeInterval) async throws -> AntigravityQuotaSnapshot

    package init(timeout: TimeInterval = defaultTimeout) {
        self.timeout = timeout
        locateExecutable = { Self.resolveTrustedExecutable() }
        run = Self.readUsage
    }

    init(
        timeout: TimeInterval = defaultTimeout,
        locateExecutable: @escaping LocateExecutable,
        run: @escaping Run
    ) {
        self.timeout = timeout
        self.locateExecutable = locateExecutable
        self.run = { executable, environment, timeout in
            let result = try await run(executable, ["usage", "--json"], environment, timeout)
            guard result.status == 0 else { throw Self.classifyFailure(output: result.output) }
            return try Self.decode(result.output)
        }
    }

    package func read() async throws -> AntigravityQuotaSnapshot {
        try Task.checkCancellation()
        guard let executable = locateExecutable() else {
            throw AntigravityQuotaError.missingCLI
        }

        var environment = ProcessInfo.processInfo.environment
        environment["NO_COLOR"] = "1"
        environment["TERM"] = "dumb"

        environment["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        do {
            let result = try await run(executable, environment, timeout)
            try Task.checkCancellation()
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AntigravityQuotaError {
            throw error
        } catch {
            throw AntigravityQuotaError.unavailable
        }
    }

    // agy 会在写完成功回包后继续收尾。只接受完整的 usage 结果，不能以首段输出判断成败。
    static func readUsage(_ executable: URL, environment: [String: String], timeout: TimeInterval)
        async throws -> AntigravityQuotaSnapshot
    {
        let child = Process()
        let pipe = Pipe()
        child.executableURL = executable
        child.arguments = ["usage", "--json"]
        child.environment = environment
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = pipe
        child.standardError = pipe
        let reader = pipe.fileHandleForReading
        let fd = reader.fileDescriptor
        guard fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) == 0 else { throw AntigravityQuotaError.unavailable }
        try child.run()
        var completed = false
        defer {
            try? reader.close()
            if child.isRunning {
                if !completed { child.terminate() }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
                    if child.isRunning { child.terminate() }
                }
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        var buffer = Data()
        var bytes = [UInt8](repeating: 0, count: 8192)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let count = Darwin.read(fd, &bytes, bytes.count)
            if count < 0 && (errno == EAGAIN || errno == EINTR) {
                try await Task.sleep(for: .milliseconds(40))
                continue
            }
            if count == 0 { return try decode(String(decoding: buffer, as: UTF8.self)) }
            guard count > 0, buffer.count + count <= 1_048_576 else { break }
            buffer.append(contentsOf: bytes.prefix(count))
            if buffer.last == 10, let snapshot = try? decode(String(decoding: buffer, as: UTF8.self)) {
                completed = true
                return snapshot
            }
        }
        throw AntigravityQuotaError.unavailable
    }

    static func trustedCandidateURLs(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [
            homeDirectory.appending(path: ".local/bin/agy"),
            URL(fileURLWithPath: "/opt/homebrew/bin/agy"),
            URL(fileURLWithPath: "/usr/local/bin/agy"),
        ]
    }

    static func resolveTrustedExecutable(
        candidates: [URL] = trustedCandidateURLs(),
        fileManager: FileManager = .default
    ) -> URL? {
        candidates.first { candidate in
            guard fileManager.isExecutableFile(atPath: candidate.path) else { return false }
            let resolved = candidate.resolvingSymlinksInPath()
            guard let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey]),
                values.isRegularFile == true
            else { return false }
            return fileManager.isExecutableFile(atPath: resolved.path)
        }
    }

    static func decode(_ output: String) throws -> AntigravityQuotaSnapshot {
        guard let root = decodeJSONObject(from: output) else {
            throw classifyFailure(output: output)
        }
        return try parseSnapshot(from: root)
    }

    private static func decodeJSONObject(from output: String) -> [String: JSONValue]? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let object = decodeSingleObject(Data(trimmed.utf8)) {
            return object
        }
        for line in trimmed.split(whereSeparator: \.isNewline).reversed() {
            let candidate = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.hasPrefix("{"), let object = decodeSingleObject(Data(candidate.utf8)) {
                return object
            }
        }
        return nil
    }

    private static func decodeSingleObject(_ data: Data) -> [String: JSONValue]? {
        guard case .object(let object) = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return nil
        }
        return object
    }

    private static func parseSnapshot(from root: [String: JSONValue]) throws -> AntigravityQuotaSnapshot {
        guard root.string(for: "status") == "SUCCESS" else {
            throw classifyFailure(object: root)
        }
        guard let command = root.object(for: "command"),
            command.string(for: "name") == "usage"
        else {
            throw AntigravityQuotaError.unavailable
        }
        if let commandStatus = command.string(for: "status"), commandStatus != "SUCCESS" {
            throw classifyFailure(object: root)
        }
        guard let data = command.object(for: "data"),
            let rawGroups = data.array(for: "groups")
        else {
            throw AntigravityQuotaError.unavailable
        }
        let groups = try rawGroups.map(parseGroup)
        return AntigravityQuotaSnapshot(scope: .currentLogin, groups: groups)
    }

    private static func parseGroup(_ value: JSONValue) throws -> AntigravityQuotaGroup {
        guard case .object(let object) = value else {
            throw AntigravityQuotaError.unavailable
        }
        let id = object.firstNonEmptyString(for: ["groupId", "group_id", "id"])
        let name = object.firstNonEmptyString(for: ["displayName", "display_name", "name"]) ?? id ?? ""
        let rawBuckets: [JSONValue]
        if let bucketsValue = object["buckets"], bucketsValue != .null {
            guard case .array(let array) = bucketsValue else {
                throw AntigravityQuotaError.unavailable
            }
            rawBuckets = array
        } else {
            rawBuckets = []
        }
        let buckets = try rawBuckets.map(parseBucket)
        return AntigravityQuotaGroup(id: id, name: name, buckets: buckets)
    }

    private static func parseBucket(_ value: JSONValue) throws -> AntigravityQuotaBucket {
        guard case .object(let object) = value else {
            throw AntigravityQuotaError.unavailable
        }
        let id = object.firstNonEmptyString(for: ["bucketId", "bucket_id", "id"])
        let name = object.firstNonEmptyString(for: ["displayName", "display_name", "name"]) ?? id ?? ""
        let isDisabled = object.bool(for: "disabled") ?? false
        let remainingFraction = remainingNumber(in: object, camel: "remainingFraction", snake: "remaining_fraction")
            .flatMap { (0...1).contains($0) ? $0 : nil }
        let remainingCount = remainingNumber(in: object, camel: "remainingCount", snake: "remaining_count")
            .flatMap { $0 >= 0 ? Int(exactly: $0) : nil }
        let rawResetTime = object["resetTime"] ?? object["reset_time"]
        return AntigravityQuotaBucket(
            id: id,
            name: name,
            remainingFraction: remainingFraction,
            remainingCount: remainingCount,
            resetTime: parseResetTime(rawResetTime),
            isDisabled: isDisabled)
    }

    private static func remainingNumber(in bucket: [String: JSONValue], camel: String, snake: String) -> Double? {
        if let value = bucket.number(for: camel) ?? bucket.number(for: snake) { return value }
        guard let remaining = bucket.object(for: "remaining") else { return nil }
        if let choice = remaining.string(for: "case") {
            return choice == camel || choice == snake ? remaining.number(for: "value") : nil
        }
        return remaining.number(for: camel) ?? remaining.number(for: snake)
    }

    private static func parseResetTime(_ value: JSONValue?) -> Date? {
        let time: Double
        switch value {
        case .number(let number): time = number
        case .string(let raw):
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let number = Double(text) else { return parseISO8601Date(text) }
            time = number
        default: return nil
        }
        guard time.isFinite, time > 0 else { return nil }
        let seconds = time < 100_000_000_000 ? time : time / 1_000
        return seconds < 253_402_300_800 ? Date(timeIntervalSince1970: seconds) : nil
    }

    static func parseISO8601Date(_ raw: String) -> Date? {
        let normalized = normalizeFractionalSeconds(raw)
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(normalized) {
            return date
        }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(normalized) {
            return date
        }
        return nil
    }

    private static func normalizeFractionalSeconds(_ raw: String) -> String {
        guard let dotIndex = raw.firstIndex(of: ".") else { return raw }
        let fractionStart = raw.index(after: dotIndex)
        var fractionEnd = fractionStart
        while fractionEnd < raw.endIndex, raw[fractionEnd].isASCII, raw[fractionEnd].isNumber {
            fractionEnd = raw.index(after: fractionEnd)
        }
        let digits = raw[fractionStart..<fractionEnd]
        guard digits.count > 3 else { return raw }
        let truncated = digits.prefix(3)
        return String(raw[..<fractionStart]) + truncated + String(raw[fractionEnd...])
    }

    private static func classifyFailure(output: String) -> AntigravityQuotaError {
        if let object = decodeJSONObject(from: output) {
            let error = classifyFailure(object: object)
            if error != .unavailable { return error }
        }
        return classifyDiagnostic(output)
    }

    private static func classifyFailure(object: [String: JSONValue]) -> AntigravityQuotaError {
        var diagnostics: [String] = []
        if let status = object.string(for: "status") { diagnostics.append(status) }
        if let error = object.string(for: "error") { diagnostics.append(error) }
        if let message = object.string(for: "message") { diagnostics.append(message) }
        if let command = object.object(for: "command") {
            if let status = command.string(for: "status") { diagnostics.append(status) }
            if let error = command.string(for: "error") { diagnostics.append(error) }
            if let message = command.string(for: "message") { diagnostics.append(message) }
        }
        return classifyDiagnostic(diagnostics.joined(separator: " "))
    }

    private static func classifyDiagnostic(_ text: String) -> AntigravityQuotaError {
        let lowered = text.lowercased()
        if lowered.contains("verify your account") && lowered.contains("eligibility check failed") {
            return .accountVerificationRequired
        }
        if lowered.contains("gemini api key") { return .apiKeyMode }
        if lowered.contains("unknown subcommand: usage") { return .unsupportedCLI }
        let signals = [
            "not logged in",
            "not signed in",
            "not authenticated",
            "unauthenticated",
            "authentication required",
            "auth required",
            "login required",
            "please log in",
            "please login",
            "please sign in",
            "token expired",
            "session expired",
            "invalid credentials",
            "missing credentials",
            "no credentials",
            "credentials expired",
            "unauthorized",
            "forbidden",
            "permission denied",
            "access denied",
            "keyring",
            "keychain",
            "agy acp --login",
        ]
        return signals.contains { lowered.contains($0) } ? .authenticationRequired : .unavailable
    }
}

private enum JSONValue: Decodable, Equatable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }
}

extension Dictionary where Key == String, Value == JSONValue {
    fileprivate func string(for key: String) -> String? {
        guard case .string(let value) = self[key] else { return nil }
        return value
    }

    fileprivate func firstNonEmptyString(for keys: [String]) -> String? {
        for key in keys {
            if let value = string(for: key)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    fileprivate func number(for key: String) -> Double? {
        guard case .number(let value) = self[key] else { return nil }
        return value
    }

    fileprivate func bool(for key: String) -> Bool? {
        guard case .bool(let value) = self[key] else { return nil }
        return value
    }

    fileprivate func object(for key: String) -> [String: JSONValue]? {
        guard case .object(let value) = self[key] else { return nil }
        return value
    }

    fileprivate func array(for key: String) -> [JSONValue]? {
        guard case .array(let value) = self[key] else { return nil }
        return value
    }
}
