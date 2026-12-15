// [INPUT]: 本机 Codex、agy、gh 的只读额度输出及 Grok CLI 已有的 xAI 登录。
// [OUTPUT]: 按来源区分的余量、估算标识与原始重置时刻。Antigravity 同时核对目标邮箱、同帧身份和实际窗口。
// [POS]: 信息页 Agent 额度的独立数据源。不切号、不续签、不落盘。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation

package enum AgentQuotaError: Error { case unavailable, signedOut, identityChanged }

package struct AgentQuotaLimit: Sendable, Equatable {
    package let group: String?
    package let window: String
    package var label: String { group.map { "\($0) · " + window } ?? window }
    package let remaining: Double
    package let isEstimated: Bool
    package let resetAt: Date?
    private let rawReset: String?
    package var reset: String? { resetAt?.formatted(date: .abbreviated, time: .shortened) ?? rawReset }

    init?(
        _ label: String, remaining: Double?, resetAt: Date? = nil, rawReset: String? = nil, group: String? = nil,
        isEstimated: Bool = false
    ) {
        guard let remaining, (0...100).contains(remaining) else { return nil }
        self.window = label
        self.group = group
        self.remaining = remaining
        self.isEstimated = isEstimated
        self.resetAt = resetAt
        self.rawReset = rawReset
    }
}

package enum AgentQuotaSource: String, CaseIterable, Sendable {
    case codex = "Codex"
    case grok = "Grok"
    case copilot = "GitHub Copilot"
    case antigravity = "Antigravity"

    package var preferenceKey: String {
        switch self {
        case .codex: "codex"
        case .grok: "grok"
        case .copilot: "copilot"
        case .antigravity: "antigravity"
        }
    }

    package static func selected(excluding hidden: Set<String>, preview: Bool) -> [Self] {
        allCases.filter { !hidden.contains($0.preferenceKey) && (preview || $0.available) }
    }

    private static var grokFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".grok/auth.json")
    }

    private var executable: URL? {
        let paths: [String]
        switch self {
        case .codex:
            paths = [
                FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/codex").path,
                "/opt/homebrew/bin/codex", "/usr/local/bin/codex", "/Applications/Codex.app/Contents/Resources/codex",
            ]
        case .copilot: paths = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]
        case .antigravity: return AntigravityQuotaClient.resolveTrustedExecutable()
        case .grok: return nil
        }
        return paths.first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    package var available: Bool {
        self == .grok ? FileManager.default.isReadableFile(atPath: Self.grokFile.path) : executable != nil
    }

    // 状态栏与 usage 相符后交回身份。信息页还要与查询开始和结束时的当前账号对照。
    package static func verifiedAntigravity() async throws -> (owner: String, limits: [AgentQuotaLimit]) {
        let snapshot = try await AntigravityAccountQuotaClient.readVerifiedCLI()
        return (snapshot.reading.normalizedEmail, antigravityLimits(snapshot.usage))
    }

    package func read() async throws -> [AgentQuotaLimit] {
        try Task.checkCancellation()
        let limits: [AgentQuotaLimit]
        switch self {
        case .codex:
            guard let executable else { throw AgentQuotaError.unavailable }
            limits = try await Self.codexLimits(CodexQuotaReader.read(executable: executable))
        case .grok:
            limits = try await Self.grokLimits(Self.grokUsage())
        case .copilot:
            guard let executable else { throw AgentQuotaError.unavailable }
            var env = ProcessInfo.processInfo.environment
            for key in ["GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN"] {
                env.removeValue(forKey: key)
            }
            env["GH_PROMPT_DISABLED"] = "1"
            env["GH_NO_UPDATE_NOTIFIER"] = "1"
            let response = try await LocalToolProcess.runCancellable(
                executable, ["api", "--hostname", "github.com", "/copilot_internal/user"], environment: env, timeout: 12
            )
            guard response.status == 0 else { throw AgentQuotaError.unavailable }
            limits = try Self.copilotLimits(Data(response.output.utf8))
        case .antigravity:
            limits = try await Self.verifiedAntigravity().limits
        }
        try Task.checkCancellation()
        guard !limits.isEmpty else { throw AgentQuotaError.unavailable }
        return limits
    }

    static func codexLimits(_ data: Data) throws -> [AgentQuotaLimit] {
        struct Response: Decodable {
            struct Window: Decodable {
                let usedPercent: Double
                let windowDurationMins: Int?
                let resetsAt: TimeInterval?
            }
            struct Limits: Decodable { let primary, secondary: Window? }
            struct Result: Decodable { let rateLimits: Limits }
            let result: Result
        }
        let limits = try JSONDecoder().decode(Response.self, from: data).result.rateLimits
        return [limits.primary, limits.secondary].compactMap { window -> AgentQuotaLimit? in
            guard let window else { return nil }
            let label: String
            if let minutes = window.windowDurationMins, minutes > 0 {
                if minutes % 1440 == 0 {
                    label = "\(minutes / 1440)d"
                } else if minutes % 60 == 0 {
                    label = "\(minutes / 60)h"
                } else {
                    label = "\(minutes)min"
                }
            } else {
                label = "当前周期"
            }
            return AgentQuotaLimit(
                label, remaining: 100 - window.usedPercent,
                resetAt: window.resetsAt.flatMap {
                    $0 > 0 && $0 < 253_402_300_800 ? Date(timeIntervalSince1970: $0) : nil
                })
        }
    }

    static func copilotLimits(_ data: Data) throws -> [AgentQuotaLimit] {
        struct Response: Decodable {
            struct Snapshot: Decodable {
                let hasQuota: Bool?
                let unlimited: Bool?
                let percentRemaining: Double?
                let entitlement: Int?
            }
            let quotaSnapshots: [String: Snapshot]
            let quotaResetDate: String?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let response = try decoder.decode(Response.self, from: data)
        return [("premium_interactions", "高级请求"), ("chat", "聊天"), ("completions", "补全")].compactMap { id, label in
            guard let item = response.quotaSnapshots[id], item.hasQuota != false, item.unlimited != true,
                item.hasQuota == true || (item.entitlement ?? 0) > 0
            else { return nil }
            return AgentQuotaLimit(
                label, remaining: item.percentRemaining,
                resetAt: response.quotaResetDate.flatMap(AntigravityQuotaClient.parseISO8601Date),
                rawReset: response.quotaResetDate)
        }
    }

    static func antigravityLimits(_ snapshot: AntigravityQuotaSnapshot) -> [AgentQuotaLimit] {
        var limits: [AgentQuotaLimit] = []
        for (name, title) in [("Gemini Models", "Gemini"), ("Claude and GPT models", "Claude / GPT")] {
            guard let group = snapshot.groups.first(where: { $0.name == name }) else { continue }
            for (window, period) in [("Five Hour Limit Remaining", "5h"), ("Weekly Limit Remaining", "7d")] {
                guard let bucket = group.buckets.first(where: { $0.name == window && !$0.isDisabled }),
                    let value = bucket.remainingFraction,
                    let limit = AgentQuotaLimit(
                        period, remaining: value * 100, resetAt: bucket.resetTime, group: title)
                else { continue }
                limits.append(limit)
            }
        }
        return limits
    }

    private static func grokUsage() async throws -> Data {
        struct Login: Decodable {
            let oidcIssuer: String?
            let key: String?
        }
        let file = try Data(contentsOf: grokFile)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let logins = try decoder.decode([String: Login].self, from: file)
        let issuer = "https://auth.x.ai"
        let matches = logins.filter { $0.key.hasPrefix(issuer + "::") && $0.value.oidcIssuer == issuer }
        guard matches.count == 1, let key = matches.first?.value.key, !key.isEmpty,
            !key.contains(where: { $0.isWhitespace || $0.isNewline })
        else { throw AgentQuotaError.signedOut }
        var request = URLRequest(url: URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits")!)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: LocalHTTPRedirectGuard(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw AgentQuotaError.unavailable }
        return data
    }

    static func grokLimits(_ data: Data, now: Date = .now) throws -> [AgentQuotaLimit] {
        struct Response: Decodable {
            struct Period: Decodable { let type, start, end: String? }
            struct Config: Decodable {
                let currentPeriod: Period?
                let creditUsagePercent: Double?
                let billingPeriodEnd: String?
                let omitsWeeklyUsage: Bool

                enum CodingKeys: String, CodingKey {
                    case currentPeriod, creditUsagePercent, billingPeriodEnd, isUnifiedBillingUser
                    case productUsage, used, monthlyLimit
                }

                init(from decoder: Decoder) throws {
                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                    currentPeriod = try fields.decodeIfPresent(Period.self, forKey: .currentPeriod)
                    creditUsagePercent = try fields.decodeIfPresent(Double.self, forKey: .creditUsagePercent)
                    billingPeriodEnd = try fields.decodeIfPresent(String.self, forKey: .billingPeriodEnd)
                    // 周期刚重置时服务可能省略零值。显式 null、其他用量或旧计费结构都不据此推算。
                    omitsWeeklyUsage =
                        try !fields.contains(.creditUsagePercent)
                        && currentPeriod?.type == "USAGE_PERIOD_TYPE_WEEKLY"
                        && fields.decodeIfPresent(Bool.self, forKey: .isUnifiedBillingUser) == true
                        && !fields.contains(.productUsage) && !fields.contains(.used) && !fields.contains(.monthlyLimit)
                }
            }
            let config: Config
        }
        let config = try JSONDecoder().decode(Response.self, from: data).config
        let label =
            switch config.currentPeriod?.type {
            case "USAGE_PERIOD_TYPE_WEEKLY": "7d"
            case "USAGE_PERIOD_TYPE_MONTHLY": "每月"
            default: "当前周期"
            }
        let end = config.currentPeriod?.end.flatMap(AntigravityQuotaClient.parseISO8601Date)
        if let used = config.creditUsagePercent {
            let reset = end ?? config.billingPeriodEnd.flatMap(AntigravityQuotaClient.parseISO8601Date)
            guard let limit = AgentQuotaLimit(label, remaining: 100 - used, resetAt: reset) else { return [] }
            return [limit]
        }
        guard config.omitsWeeklyUsage,
            let start = config.currentPeriod?.start.flatMap(AntigravityQuotaClient.parseISO8601Date),
            let end, start <= now, now < end,
            let estimate = AgentQuotaLimit(label, remaining: 100, resetAt: end, isEstimated: true)
        else { return [] }
        return [estimate]
    }

    private static let previewAnchor = Date()

    package var preview: [AgentQuotaLimit] {
        let values: [(String, Double, String?)] =
            switch self {
            case .codex: [("5h", 84, nil), ("7d", 54, nil)]
            case .grok: [("7d", 28, nil)]
            case .copilot: [("聊天", 80, nil), ("补全", 100, nil)]
            case .antigravity:
                [("5h", 62.3, "Gemini"), ("7d", 0, "Gemini"), ("5h", 100, "Claude / GPT"), ("7d", 9, "Claude / GPT")]
            }

        let now = Self.previewAnchor
        return values.compactMap { label, amount, group in
            let long = label == "7d" || label == "每月"
            let seconds = long ? 203_400 : (group == nil ? 8_760 : 2_345)
            return AgentQuotaLimit(
                label, remaining: amount, resetAt: now.addingTimeInterval(Double(seconds)), group: group)
        }
    }
}
