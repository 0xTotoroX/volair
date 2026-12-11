// [INPUT]: 用户添加的邮箱，以及可选的已核验官网额度来源。
// [OUTPUT]: 严格限定 https://antigravity.google.com 的官方来源/账号邮箱校验与版本兼容的 AntigravityPreferences。
// [POS]: VorsmateCore 的 Antigravity 非秘密配置模型，仅存本机，不存凭据且不上云同步。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation

public enum AntigravityBrowser: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case chrome = "com.google.Chrome"
    case egoLite = "com.citrolabs.ego.lite"

    public var bundleIdentifier: String { rawValue }

    public var displayName: String {
        switch self {
        case .chrome: "Google Chrome"
        case .egoLite: "ego lite"
        }
    }

    public var appleEventsJSMenuHint: String {
        switch self {
        case .chrome:
            "请在 Google Chrome 菜单开启：显示 → 开发者 → 允许 Apple 事件中的 JavaScript"
        case .egoLite:
            "请在 ego lite 菜单开启：显示 → 开发者 → 允许 Apple 事件中的 JavaScript"
        }
    }
}

public enum AntigravityOfficialOrigin {
    public static let scheme = "https"
    public static let host = "antigravity.google.com"
    public static let homeURL = URL(string: "https://antigravity.google.com/")!
    public static let signInURL = URL(
        string: "https://accounts.google.com/AccountChooser?continue=https%3A%2F%2Fantigravity.google.com%2F")!

    public static func isAllowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == Self.scheme else { return false }
        guard let host = url.host?.lowercased(), host == Self.host else { return false }
        if let port = url.port, port != 443 { return false }
        if url.user != nil || url.password != nil { return false }
        return true
    }

    public static func isAllowed(urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else { return false }
        return isAllowed(url)
    }

    public static func isGoogleSignInURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" else { return false }
        guard let host = url.host?.lowercased() else { return false }
        return host == "accounts.google.com" || host == "accounts.youtube.com"
    }

    public static func isGoogleSignInURL(urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else { return false }
        return isGoogleSignInURL(url)
    }

    public static func extractSlotIndex(from url: URL) -> Int? {
        guard isAllowed(url) else { return nil }
        let segments = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard segments.count >= 2, segments[0] == "u" else { return nil }
        let rawSlot = segments[1]
        guard !rawSlot.isEmpty, rawSlot.allSatisfy({ $0.isASCII && $0.isNumber }),
            let index = Int(rawSlot), index >= 0
        else { return nil }
        return index
    }

    public static func canonicalAccountURL(from url: URL) -> URL? {
        guard isAllowed(url) else { return nil }
        if let slot = extractSlotIndex(from: url) {
            return URL(string: "https://antigravity.google.com/u/\(slot)/")
        }
        return homeURL
    }

    public static func canonicalAccountURL(from urlString: String) -> URL? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else { return nil }
        return canonicalAccountURL(from: url)
    }

    public static func normalizeEmail(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func isValidEmail(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed == raw, !trimmed.isEmpty, trimmed.count <= 320 else { return false }
        for scalar in trimmed.unicodeScalars {
            if scalar.value <= 0x20 || scalar.value == 0x7F { return false }
        }
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let local = parts[0]
        let domain = parts[1]
        guard !local.isEmpty, local.count <= 64, !domain.isEmpty, domain.count <= 255 else { return false }
        guard !local.hasPrefix("."), !local.hasSuffix("."), !local.contains("..") else { return false }
        guard domain.contains("."), !domain.hasPrefix("."), !domain.hasSuffix("."), !domain.contains("..") else {
            return false
        }
        let domainLabels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard domainLabels.count >= 2 else { return false }
        for label in domainLabels {
            guard !label.isEmpty, !label.hasPrefix("-"), !label.hasSuffix("-") else { return false }
            guard label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
                return false
            }
        }
        guard let tld = domainLabels.last, tld.count >= 2 else { return false }
        let allowedLocalPunctuation = Set("!#$%&'*+-/=?^_`{|}~.")
        guard local.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || allowedLocalPunctuation.contains($0)) })
        else {
            return false
        }
        return true
    }

    /// 仅从官方页面 `a[aria-label^="Google Account:"]` 的 aria-label 中提取唯一完整邮箱。
    /// 缺失前缀、缺少合法邮箱或存在多个不同邮箱时一律拒绝返回 nil。
    public static func extractVerifiedEmail(fromGoogleAccountAriaLabel rawLabel: String?) -> String? {
        guard let rawLabel else { return nil }
        let trimmed = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "Google Account:"
        guard trimmed.hasPrefix(prefix) else { return nil }
        let body = String(trimmed.dropFirst(prefix.count))
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "()<>[]{},;\"'"))
        var matched: [String] = []
        var seen: Set<String> = []
        for token in body.components(separatedBy: separators) where token.contains("@") {
            let candidate = token.trimmingCharacters(in: CharacterSet(charactersIn: ".:!?"))
            guard isValidEmail(candidate) else { continue }
            let normalized = normalizeEmail(candidate)
            if seen.insert(normalized).inserted {
                matched.append(normalized)
            }
        }
        guard matched.count == 1 else { return nil }
        return matched[0]
    }
}

public struct AntigravityWebAccountBinding: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { normalizedEmail }
    public let email: String
    public var browser: AntigravityBrowser
    public var routeURLString: String

    public var normalizedEmail: String {
        AntigravityOfficialOrigin.normalizeEmail(email)
    }

    public var routeURL: URL? {
        AntigravityOfficialOrigin.canonicalAccountURL(from: routeURLString)
    }

    public var slotIndex: Int? {
        routeURL.flatMap { AntigravityOfficialOrigin.extractSlotIndex(from: $0) }
    }

    public init?(email: String, browser: AntigravityBrowser, routeURLString: String) {
        let normalized = AntigravityOfficialOrigin.normalizeEmail(email)
        guard AntigravityOfficialOrigin.isValidEmail(normalized),
            let canonical = AntigravityOfficialOrigin.canonicalAccountURL(from: routeURLString)
        else { return nil }
        self.email = normalized
        self.browser = browser
        self.routeURLString = canonical.absoluteString
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawEmail = try container.decode(String.self, forKey: .email)
        let browser = try container.decode(AntigravityBrowser.self, forKey: .browser)
        let rawRoute = try container.decode(String.self, forKey: .routeURLString)
        guard let validated = Self(email: rawEmail, browser: browser, routeURLString: rawRoute) else {
            throw DecodingError.dataCorruptedError(
                forKey: .email, in: container, debugDescription: "Invalid Antigravity web account binding")
        }
        self = validated
    }
}

/// 账号由邮箱标识。最近一次核验成功的官网位置仅用于加快额度刷新。
public struct AntigravityAccount: Codable, Equatable, Identifiable, Sendable {
    public var id: String { email }
    public let email: String
    public let quotaSource: AntigravityWebAccountBinding?

    public init?(email: String) {
        let normalized = AntigravityOfficialOrigin.normalizeEmail(email)
        guard AntigravityOfficialOrigin.isValidEmail(normalized) else { return nil }
        self.email = normalized
        self.quotaSource = nil
    }

    public init(source: AntigravityWebAccountBinding) {
        email = source.normalizedEmail
        quotaSource = source
    }

    private enum CodingKeys: String, CodingKey { case email, browser, routeURLString }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let rawEmail = try fields.decode(String.self, forKey: .email)
        guard let account = Self(email: rawEmail) else {
            throw DecodingError.dataCorruptedError(forKey: .email, in: fields, debugDescription: "Invalid email")
        }
        // 浏览器或网页位置失效时只丢弃额度来源，账号本身仍然保留。
        if let browser = try? fields.decode(AntigravityBrowser.self, forKey: .browser),
            let route = try? fields.decode(String.self, forKey: .routeURLString),
            let source = AntigravityWebAccountBinding(email: account.email, browser: browser, routeURLString: route)
        {
            self.init(source: source)
        } else {
            self = account
        }
    }

    public func encode(to encoder: Encoder) throws {
        if let quotaSource {
            try quotaSource.encode(to: encoder)
        } else {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(email, forKey: .email)
        }
    }
}

public struct AntigravityPreferences: Codable, Equatable, Sendable {
    public var accounts: [AntigravityAccount]

    public init(accounts: [AntigravityAccount] = []) {
        self.accounts = Self.deduplicate(accounts)
    }

    private enum CodingKeys: String, CodingKey {
        case accounts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawAccounts = try container.decodeIfPresent([LossyAccount].self, forKey: .accounts) ?? []
        accounts = Self.deduplicate(rawAccounts.compactMap(\.value))
    }

    private static func deduplicate(_ items: [AntigravityAccount]) -> [AntigravityAccount] {
        var positions: [String: Int] = [:]
        var result: [AntigravityAccount] = []
        for item in items {
            if let index = positions[item.id] {
                if result[index].quotaSource == nil, item.quotaSource != nil {
                    result[index] = item
                }
            } else {
                positions[item.id] = result.count
                result.append(item)
            }
        }
        return result
    }

    private struct LossyAccount: Decodable {
        let value: AntigravityAccount?
        init(from decoder: Decoder) {
            value = try? AntigravityAccount(from: decoder)
        }
    }
}
