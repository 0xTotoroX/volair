// [INPUT]: 本机 Magpie CLI 的公开只读额度命令（`magpie quota agy-cli --json` 与 `magpie quota refresh agy-cli <user> --json`）与可注入进程边界。
// [OUTPUT]: 按 provider 与规范化账号严格核对的逐账号额度读数、可信新鲜度分类与结构化失败错误。
// [POS]: VorsmateSystem/LocalTools 的只读 Magpie 逐账号额度适配器，复用 LocalToolProcess，不执行切换、不读取凭据。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation

package enum MagpieQuotaFreshness: Equatable, Sendable {
    /// 逐账号主动刷新且核实到本次请求窗口内的可用新读数（无缓存标记、无冷却复用、无错误、含非占位已知余额且 readAt 严格更新）。
    case live
    /// 来自缓存（asOf / readDeferred / 30 秒冷却提示）、缺少可用余额或无法证明 readAt 属于本次刷新。
    case cached
    /// 列表初始载入或仅保留的历史读数，不标为实时。
    case recorded
}

package struct MagpieAntigravityQuotaWindow: Equatable, Sendable {
    package let name: String
    package let pool: String?
    package let remainingFraction: Double?
    package let resetTime: Date?
    package let isUnlimited: Bool
    package let isPlaceholder: Bool
    package let notReadSince: Date?
    package let displayText: String?

    package var isExhausted: Bool {
        !isPlaceholder && !isUnlimited && remainingFraction == 0
    }

    package init(
        name: String,
        pool: String? = nil,
        remainingFraction: Double?,
        resetTime: Date?,
        isUnlimited: Bool = false,
        isPlaceholder: Bool = false,
        notReadSince: Date? = nil,
        displayText: String? = nil
    ) {
        self.name = name
        self.pool = pool
        self.remainingFraction = isPlaceholder || isUnlimited ? nil : remainingFraction
        self.resetTime = resetTime
        self.isUnlimited = isUnlimited
        self.isPlaceholder = isPlaceholder
        self.notReadSince = notReadSince
        self.displayText = displayText
    }
}

package struct MagpieAntigravityAccountQuota: Equatable, Sendable {
    package let provider: String
    package let user: String
    package let alias: String?
    package let name: String?
    package let plan: String?
    package let windows: [MagpieAntigravityQuotaWindow]
    package let readAt: Date?
    package let asOf: Date?
    package let freshness: MagpieQuotaFreshness
    package let cachedReason: String?
    package let error: String?

    package var normalizedUser: String {
        MagpieAntigravityQuotaClient.normalizeAccountUser(user)
    }

    package var effectiveTimestamp: Date? {
        readAt ?? asOf
    }

    package init(
        provider: String = MagpieAntigravityQuotaClient.providerID,
        user: String,
        alias: String? = nil,
        name: String? = nil,
        plan: String? = nil,
        windows: [MagpieAntigravityQuotaWindow],
        readAt: Date? = nil,
        asOf: Date? = nil,
        freshness: MagpieQuotaFreshness,
        cachedReason: String? = nil,
        error: String? = nil
    ) {
        self.provider = provider
        self.user = user
        self.alias = alias
        self.name = name
        self.plan = plan
        self.windows = windows
        self.readAt = readAt
        self.asOf = asOf
        self.freshness = freshness
        self.cachedReason = cachedReason
        self.error = error
    }
}

package enum MagpieAntigravityQuotaError: LocalizedError, Equatable, Sendable {
    case missingMagpie
    case invalidAccount
    case identityMismatch
    case accountRefreshFailed(String)
    case unavailable

    package var errorDescription: String? {
        switch self {
        case .missingMagpie: "未安装 Magpie，仅支持查看当前登录额度"
        case .invalidAccount: "仅允许刷新已列出的 agy-cli 账号"
        case .identityMismatch: "返回结果与所选账号不符"
        case .accountRefreshFailed(let message): message.isEmpty ? "账号额度刷新失败" : message
        case .unavailable: "Magpie 账号额度暂不可用"
        }
    }
}

package struct MagpieAntigravityQuotaClient: Sendable {
    typealias Run = @Sendable (URL, [String], [String: String]?, TimeInterval?) async throws -> LocalToolResult
    typealias LocateExecutable = @Sendable () -> URL?
    typealias Now = @Sendable () -> Date

    package static let providerID = "agy-cli"
    /// 覆盖 Magpie 上游 45 秒厂商查询超时并留出进程收尾余量。
    package static let defaultTimeout: TimeInterval = 50
    /// 允许 CLI 秒级时间戳截断或进程调度带来的微小误差。
    static let freshnessTimeTolerance: TimeInterval = 2
    /// 单次 CLI 输出解析上限，防止异常输出造成过度分配。
    static let maxOutputBytes = 2 * 1024 * 1024

    private let timeout: TimeInterval
    private let locateExecutable: LocateExecutable
    private let run: Run
    private let now: Now

    package init(timeout: TimeInterval = defaultTimeout) {
        self.init(
            timeout: timeout,
            locateExecutable: { Self.resolveTrustedExecutable() },
            run: LocalToolProcess.run,
            now: Date.init)
    }

    init(
        timeout: TimeInterval = defaultTimeout,
        locateExecutable: @escaping LocateExecutable,
        run: @escaping Run
    ) {
        self.init(timeout: timeout, locateExecutable: locateExecutable, run: run, now: Date.init)
    }

    init(
        timeout: TimeInterval = defaultTimeout,
        locateExecutable: @escaping LocateExecutable,
        run: @escaping Run,
        now: @escaping Now
    ) {
        self.timeout = timeout
        self.locateExecutable = locateExecutable
        self.run = run
        self.now = now
    }

    package func listAccounts() async throws -> [MagpieAntigravityAccountQuota] {
        try Task.checkCancellation()
        guard let executable = locateExecutable() else {
            throw MagpieAntigravityQuotaError.missingMagpie
        }

        let result = try await invoke(executable: executable, arguments: ["quota", Self.providerID, "--json"])
        guard result.status == 0 else {
            throw Self.classifyListFailure(output: result.output)
        }
        return try Self.decodeAccountList(result.output)
    }

    package func refreshAccount(
        user: String,
        allowedUsers: Set<String>,
        previousReadAt: Date? = nil
    ) async throws -> MagpieAntigravityAccountQuota {
        try Task.checkCancellation()
        guard let validatedUser = Self.validateAccountUser(user) else {
            throw MagpieAntigravityQuotaError.invalidAccount
        }
        let normalizedAllowed = Set(
            allowedUsers.compactMap { Self.validateAccountUser($0).map(Self.normalizeAccountUser) })
        guard normalizedAllowed.contains(Self.normalizeAccountUser(validatedUser)) else {
            throw MagpieAntigravityQuotaError.invalidAccount
        }
        guard let executable = locateExecutable() else {
            throw MagpieAntigravityQuotaError.missingMagpie
        }

        let requestStartedAt = now()
        let result = try await invoke(
            executable: executable,
            arguments: ["quota", "refresh", Self.providerID, validatedUser, "--json"])
        let requestFinishedAt = now()
        guard result.status == 0 else {
            throw Self.classifyRefreshFailure(output: result.output)
        }
        let requestWindow: ClosedRange<Date>? =
            requestFinishedAt >= requestStartedAt ? requestStartedAt...requestFinishedAt : nil
        return try Self.decodeRefreshResult(
            result.output,
            expectedUser: validatedUser,
            previousReadAt: previousReadAt,
            requestWindow: requestWindow)
    }

    private func invoke(executable: URL, arguments: [String]) async throws -> LocalToolResult {
        var environment = ProcessInfo.processInfo.environment
        environment["NO_COLOR"] = "1"
        environment["TERM"] = "dumb"

        let result: LocalToolResult
        do {
            result = try await run(executable, arguments, environment, timeout)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MagpieAntigravityQuotaError.unavailable
        }
        try Task.checkCancellation()
        return result
    }

    package static func normalizeAccountUser(_ user: String) -> String {
        user.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    package static func validateAccountUser(_ raw: String) -> String? {
        guard !raw.isEmpty, raw.count <= 320 else { return nil }
        guard raw == raw.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        guard !raw.hasPrefix("-") else { return nil }
        guard raw.lowercased() != "help" else { return nil }
        guard !raw.contains("/") else { return nil }
        for scalar in raw.unicodeScalars {
            if scalar.value <= 0x20 || scalar.value == 0x7F {
                return nil
            }
        }
        return raw
    }

    static func trustedCandidateURLs(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [
            URL(fileURLWithPath: "/Applications/magpie.app/Contents/MacOS/magpie"),
            homeDirectory.appending(path: "Applications/magpie.app/Contents/MacOS/magpie"),
            homeDirectory.appending(path: ".local/bin/magpie"),
            URL(fileURLWithPath: "/opt/homebrew/bin/magpie"),
            URL(fileURLWithPath: "/usr/local/bin/magpie"),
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

    static func decodeAccountList(_ output: String) throws -> [MagpieAntigravityAccountQuota] {
        guard let decoded = decodeTopLevelCards(from: output) else {
            throw classifyListFailure(output: output)
        }
        var accounts: [MagpieAntigravityAccountQuota] = []
        var seenUsers: Set<String> = []
        for rawCard in decoded.cards {
            guard let card = rawCard.normalized() else { continue }
            guard normalizeProvider(card.provider) == providerID else { continue }
            guard let validUser = validateAccountUser(card.user) else { continue }
            let key = normalizeAccountUser(validUser)
            guard seenUsers.insert(key).inserted else { continue }
            let isCached = card.hasAsOf || card.readDeferred
            let freshness: MagpieQuotaFreshness = isCached ? .cached : .recorded
            let cachedReason: String? = isCached ? (card.readDeferred ? "读取已延迟" : "缓存读数") : nil
            accounts.append(
                MagpieAntigravityAccountQuota(
                    provider: providerID,
                    user: validUser,
                    alias: card.alias,
                    name: card.name,
                    plan: card.plan,
                    windows: card.windows,
                    readAt: card.readAt,
                    asOf: card.asOf,
                    freshness: freshness,
                    cachedReason: cachedReason,
                    error: card.error.map { localizeUpstreamError($0, fallback: "账号额度读取失败") }))
        }
        return accounts
    }

    static func decodeRefreshResult(
        _ output: String,
        expectedUser: String,
        previousReadAt: Date? = nil,
        requestWindow: ClosedRange<Date>? = Self.instantRequestWindow()
    ) throws -> MagpieAntigravityAccountQuota {
        guard let validatedExpected = validateAccountUser(expectedUser) else {
            throw MagpieAntigravityQuotaError.invalidAccount
        }
        guard let decoded = decodeTopLevelCards(from: output) else {
            throw classifyRefreshFailure(output: output)
        }

        let cooldownCached = decoded.sawCooldownNotice
        let targetKey = normalizeAccountUser(validatedExpected)
        let matches = decoded.cards.compactMap { $0.normalized() }.filter { card in
            guard normalizeProvider(card.provider) == providerID else { return false }
            guard let validUser = validateAccountUser(card.user) else { return false }
            // 严格按 provider 与规范化 user 核对，禁止按 alias 匹配。
            return normalizeAccountUser(validUser) == targetKey
        }

        guard matches.count == 1, let card = matches.first else {
            throw MagpieAntigravityQuotaError.identityMismatch
        }

        if let error = card.error {
            throw MagpieAntigravityQuotaError.accountRefreshFailed(
                localizeUpstreamError(error, fallback: "账号额度刷新失败"))
        }

        let hasUsableReading = card.windows.contains {
            !$0.isPlaceholder && ($0.isUnlimited || $0.remainingFraction != nil)
        }
        let readAtInWindow = isReadAtWithinRequestWindow(card.readAt, window: requestWindow)
        let readAtIsStrictlyNewer =
            card.readAt.map { readAt in
                previousReadAt.map { readAt > $0 } ?? true
            } ?? false

        let isCached =
            cooldownCached
            || card.hasAsOf
            || card.readDeferred
            || !hasUsableReading
            || !readAtInWindow
            || !readAtIsStrictlyNewer
        let freshness: MagpieQuotaFreshness = isCached ? .cached : .live
        let cachedReason: String?
        if cooldownCached {
            cachedReason = "30 秒冷却内返回缓存"
        } else if card.hasAsOf {
            cachedReason = "返回缓存快照"
        } else if card.readDeferred {
            cachedReason = "刷新已延迟"
        } else if !hasUsableReading {
            cachedReason = "暂无可用额度读数"
        } else if card.readAt == nil {
            cachedReason = "缺少可信读取时间"
        } else if !readAtInWindow {
            cachedReason = "读取时间不在本次刷新范围内"
        } else if !readAtIsStrictlyNewer {
            cachedReason = "读数时间未更新"
        } else {
            cachedReason = nil
        }

        return MagpieAntigravityAccountQuota(
            provider: providerID,
            user: card.user,
            alias: card.alias,
            name: card.name,
            plan: card.plan,
            windows: card.windows,
            readAt: card.readAt,
            asOf: card.asOf,
            freshness: freshness,
            cachedReason: cachedReason,
            error: nil)
    }

    static func instantRequestWindow(now: Date = Date()) -> ClosedRange<Date> {
        now...now
    }

    static func containsCooldownNotice(_ output: String) -> Bool {
        guard output.utf8.count <= maxOutputBytes else { return false }
        for line in output.split(whereSeparator: \.isNewline) {
            if isCooldownNoticeLine(line) {
                return true
            }
        }
        return false
    }

    private static func isReadAtWithinRequestWindow(_ readAt: Date?, window: ClosedRange<Date>?) -> Bool {
        guard let readAt, let window else { return false }
        let lowerBound = window.lowerBound.addingTimeInterval(-freshnessTimeTolerance)
        let upperBound = window.upperBound.addingTimeInterval(freshnessTimeTolerance)
        return readAt >= lowerBound && readAt <= upperBound
    }

    private static func isCooldownNoticeLine(_ line: Substring) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return false }
        if first == "{" || first == "}" || first == "[" || first == "]" || first == "\"" {
            return false
        }
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("read ") || lowered.contains(": read "),
            lowered.contains("ago: not asked again")
        {
            return true
        }
        if lowered.contains("not asked again before"), lowered.contains("shown as it was read") {
            return true
        }
        return false
    }

    private struct DecodedCardBatch {
        let cards: [RawQuotaCard]
        let sawCooldownNotice: Bool
    }

    /// 线性剥离已知 CLI 冷却提示行后，仅接受完整顶层 JSON 数组；拒绝任意嵌套数组与截断输出。
    private static func decodeTopLevelCards(from output: String) -> DecodedCardBatch? {
        guard output.utf8.count <= maxOutputBytes else { return nil }
        var keptLines: [Substring] = []
        var sawCooldownNotice = false
        for line in output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if isCooldownNoticeLine(line) {
                sawCooldownNotice = true
            } else {
                keptLines.append(line)
            }
        }
        let cleaned = keptLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.first == "[", cleaned.last == "]" else {
            return nil
        }
        guard let cards = try? JSONDecoder().decode([RawQuotaCard].self, from: Data(cleaned.utf8)) else {
            return nil
        }
        return DecodedCardBatch(cards: cards, sawCooldownNotice: sawCooldownNotice)
    }

    private static func normalizeProvider(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static let upstreamErrorRules: [(keywords: [String], message: String)] = [
        (["timed out", "timeout", "deadline exceeded", "still reading"], "账号额度刷新超时，请稍后重试"),
        (["verification required", "verify your account", "needs to be verified"], "账号需要在浏览器中完成验证"),
        (["violation of terms", "has been disabled"], "账号已被停用"),
        (
            ["valid license", "#3501", "not eligible", "eligibility", "unsupported", "refuses this"],
            "账号暂不可用于 Antigravity"
        ),
        (
            [
                "not signed in", "not logged in", "unauthenticated", "authentication", "login required",
                "sign in", "invalid_grant", "expired", "due to be renewed", "couldn't be renewed",
                "signed in to another", "keychain",
            ],
            "账号登录已失效或待重新登录"
        ),
        (["gateway"], "当前桌面端网关配置拦截了额度读取"),
        (["agy cli not found", "too old", "update agy"], "Antigravity CLI 未就绪或版本过旧"),
        (
            ["network", "proxy", "connection", "no such host", "tls", "ssl", "certificate", "eof"],
            "网络或代理异常，无法读取额度"
        ),
        (["limits not available", "no enabled, measured quota buckets"], "暂无可显示的额度读数"),
    ]

    /// 只将上游错误归类为本地已知中文提示，绝不把原始 error/readError 文本透传到界面。
    private static func localizeUpstreamError(_ error: RawErrorValue, fallback: String) -> String {
        guard case .message(let raw) = error else { return fallback }
        let lowered = raw.lowercased()
        for rule in upstreamErrorRules where rule.keywords.contains(where: lowered.contains) {
            return rule.message
        }
        return fallback
    }

    fileprivate static func parseTimestampString(_ raw: String) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let number = Double(text), number.isFinite, number > 0 {
            let seconds = number < 100_000_000_000 ? number : number / 1_000
            return seconds < 253_402_300_800 ? Date(timeIntervalSince1970: seconds) : nil
        }
        return parseISO8601Date(text)
    }

    fileprivate static func parseTimestampNumber(_ number: Double) -> Date? {
        guard number.isFinite, number > 0 else { return nil }
        let seconds = number < 100_000_000_000 ? number : number / 1_000
        return seconds < 253_402_300_800 ? Date(timeIntervalSince1970: seconds) : nil
    }

    private static func parseISO8601Date(_ raw: String) -> Date? {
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

    private static func classifyListFailure(output: String) -> MagpieAntigravityQuotaError {
        guard output.utf8.count <= maxOutputBytes else { return .unavailable }
        let lowered = output.lowercased()
        if lowered.contains("no subscription, plan or key balance of agy-cli")
            || lowered.contains("nothing to tell")
        {
            return .accountRefreshFailed("Magpie 中暂无已登记的 agy-cli 账号")
        }
        return .unavailable
    }

    private static func classifyRefreshFailure(output: String) -> MagpieAntigravityQuotaError {
        guard output.utf8.count <= maxOutputBytes else { return .unavailable }
        let lowered = output.lowercased()
        if lowered.contains("no card of agy-cli") {
            return .identityMismatch
        }
        return .unavailable
    }
}

private struct NormalizedQuotaCard {
    let provider: String
    let user: String
    let alias: String?
    let name: String?
    let plan: String?
    let windows: [MagpieAntigravityQuotaWindow]
    let readAt: Date?
    let asOf: Date?
    let hasAsOf: Bool
    let readDeferred: Bool
    let error: RawErrorValue?
}

private struct RawQuotaCard: Decodable {
    let provider: String?
    let user: String?
    let alias: String?
    let name: String?
    let plan: String?
    let windows: [RawQuotaWindow]?
    let readAt: RawTimestamp?
    let asOf: RawTimestamp?
    let readDeferred: Bool?
    let readError: RawErrorValue?
    let error: RawErrorValue?

    func normalized() -> NormalizedQuotaCard? {
        guard let provider = nonEmptyTrimmed(provider),
            let user = nonEmptyTrimmed(user)
        else { return nil }

        let resolvedError = readError?.presence ?? error?.presence
        return NormalizedQuotaCard(
            provider: provider,
            user: user,
            alias: nonEmptyTrimmed(alias),
            name: nonEmptyTrimmed(name),
            plan: nonEmptyTrimmed(plan),
            windows: (windows ?? []).map { $0.normalized() },
            readAt: readAt?.date,
            asOf: asOf?.date,
            hasAsOf: asOf?.hasValue ?? false,
            readDeferred: readDeferred ?? false,
            error: resolvedError)
    }
}

private struct RawQuotaWindow: Decodable {
    let name: String?
    let pool: String?
    let remaining: Double?
    let used: Double?
    let unlimited: Bool?
    let notReadSince: RawTimestamp?
    let resetsAt: RawTimestamp?
    let display: String?
    let text: RawTextField?

    func normalized() -> MagpieAntigravityQuotaWindow {
        let normalizedPool = nonEmptyTrimmed(pool)
        let normalizedName = nonEmptyTrimmed(name) ?? normalizedPool ?? ""
        let isUnlimited = unlimited ?? false
        let isPlaceholder = notReadSince?.hasValue ?? false
        let isTextOnly = text?.isFlag == true
        let displayText = nonEmptyTrimmed(display) ?? text?.displayText

        let remainingFraction: Double?
        if isPlaceholder || isUnlimited || isTextOnly {
            remainingFraction = nil
        } else if let remaining, remaining.isFinite, (0...100).contains(remaining) {
            remainingFraction = remaining / 100
        } else if let used, used.isFinite, (0...100).contains(used) {
            remainingFraction = (100 - used) / 100
        } else {
            remainingFraction = nil
        }

        return MagpieAntigravityQuotaWindow(
            name: normalizedName,
            pool: normalizedPool,
            remainingFraction: remainingFraction,
            resetTime: resetsAt?.date,
            isUnlimited: isUnlimited,
            isPlaceholder: isPlaceholder,
            notReadSince: notReadSince?.date,
            displayText: displayText)
    }
}

private struct RawTimestamp: Decodable {
    let date: Date?
    let hasValue: Bool

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self.date = nil
            self.hasValue = false
        } else if let raw = try? container.decode(String.self) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            self.hasValue = !trimmed.isEmpty
            self.date = MagpieAntigravityQuotaClient.parseTimestampString(trimmed)
        } else if let number = try? container.decode(Double.self) {
            let parsed = MagpieAntigravityQuotaClient.parseTimestampNumber(number)
            self.date = parsed
            self.hasValue = parsed != nil
        } else {
            self.date = nil
            self.hasValue = false
        }
    }
}

private enum RawErrorValue: Decodable {
    case none
    case message(String)
    case opaque

    var presence: RawErrorValue? {
        switch self {
        case .none: nil
        case .message, .opaque: self
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .none
        } else if let raw = try? container.decode(String.self) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            self = trimmed.isEmpty ? .none : .message(trimmed)
        } else if let flag = try? container.decode(Bool.self) {
            self = flag ? .opaque : .none
        } else {
            self = .opaque
        }
    }
}

private enum RawTextField: Decodable {
    case string(String)
    case flag(Bool)

    var displayText: String? {
        guard case .string(let value) = self else { return nil }
        return nonEmptyTrimmed(value)
    }

    var isFlag: Bool {
        guard case .flag(let value) = self else { return false }
        return value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flag = try? container.decode(Bool.self) {
            self = .flag(flag)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else {
            self = .flag(false)
        }
    }
}

private func nonEmptyTrimmed(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}
