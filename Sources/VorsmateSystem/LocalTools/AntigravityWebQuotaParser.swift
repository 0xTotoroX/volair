// [INPUT]: 来自精确官方页面 https://antigravity.google.com 的有界脱敏 DOM 检查快照与行文本。
// [OUTPUT]: 严格核验归属、0%/100%、重置提示行、空壳标题拒收与错误分类的网页额度模型与纯函数解析器。
// [POS]: VorsmateSystem/LocalTools 的纯 Swift 解析层，不访问浏览器、凭据、Cookie 或网络。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import VorsmateCore

package enum AntigravityWebQuotaFreshness: Equatable, Sendable {
    /// 本次刷新明确观测到点击刷新控件 -> 进入加载/清空过渡 -> 恢复并回读到完整有效百分比，且刷新前后邮箱一致。
    case live
    /// 上次保留读数或非本次实时刷新确认的读数。
    case recorded
}

package struct AntigravityWebQuotaWindow: Equatable, Sendable {
    package let name: String
    package let remainingFraction: Double
    package let resetHint: String?

    package var isExhausted: Bool {
        remainingFraction == 0
    }

    package init(name: String, remainingFraction: Double, resetHint: String? = nil) {
        self.name = name
        self.remainingFraction = min(max(remainingFraction, 0), 1)
        self.resetHint = resetHint?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
}

package struct AntigravityWebQuotaGroup: Equatable, Sendable {
    package let name: String
    package let windows: [AntigravityWebQuotaWindow]

    package init(name: String, windows: [AntigravityWebQuotaWindow]) {
        self.name = name
        self.windows = windows
    }
}

package struct AntigravityWebAccountReading: Equatable, Sendable {
    package let email: String
    package let browser: AntigravityBrowser
    package let routeURLString: String
    package let groups: [AntigravityWebQuotaGroup]
    package let readAt: Date
    package let freshness: AntigravityWebQuotaFreshness

    package var normalizedEmail: String {
        AntigravityOfficialOrigin.normalizeEmail(email)
    }

    package init(
        email: String,
        browser: AntigravityBrowser,
        routeURLString: String,
        groups: [AntigravityWebQuotaGroup],
        readAt: Date,
        freshness: AntigravityWebQuotaFreshness
    ) {
        self.email = AntigravityOfficialOrigin.normalizeEmail(email)
        self.browser = browser
        self.routeURLString = routeURLString
        self.groups = groups
        self.readAt = readAt
        self.freshness = freshness
    }
}

package struct AntigravityWebPageInspection: Codable, Equatable, Sendable {
    package let url: String
    package let wrongOrigin: Bool
    package let accountAriaLabel: String?
    package let remoteControlOnly: Bool?
    package let hasOnboardingNext: Bool
    package let hasDialog: Bool
    package let hasModelsHeading: Bool
    package let hasRefreshButton: Bool
    package let refreshButtonDisabled: Bool
    package let refreshButtonSpinning: Bool
    package let refreshObserverSawBusy: Bool
    package let refreshObserverSawCleared: Bool
    package let refreshObserverSawRestored: Bool
    package let dialogLines: [String]
    package let pageErrorHint: String?

    package init(
        url: String,
        wrongOrigin: Bool = false,
        accountAriaLabel: String? = nil,
        remoteControlOnly: Bool? = nil,
        hasOnboardingNext: Bool = false,
        hasDialog: Bool = false,
        hasModelsHeading: Bool = false,
        hasRefreshButton: Bool = false,
        refreshButtonDisabled: Bool = false,
        refreshButtonSpinning: Bool = false,
        refreshObserverSawBusy: Bool = false,
        refreshObserverSawCleared: Bool = false,
        refreshObserverSawRestored: Bool = false,
        dialogLines: [String] = [],
        pageErrorHint: String? = nil
    ) {
        self.url = url
        self.wrongOrigin = wrongOrigin
        self.accountAriaLabel = accountAriaLabel
        self.remoteControlOnly = remoteControlOnly
        self.hasOnboardingNext = hasOnboardingNext
        self.hasDialog = hasDialog
        self.hasModelsHeading = hasModelsHeading
        self.hasRefreshButton = hasRefreshButton
        self.refreshButtonDisabled = refreshButtonDisabled
        self.refreshButtonSpinning = refreshButtonSpinning
        self.refreshObserverSawBusy = refreshObserverSawBusy
        self.refreshObserverSawCleared = refreshObserverSawCleared
        self.refreshObserverSawRestored = refreshObserverSawRestored
        self.dialogLines = dialogLines
        self.pageErrorHint = pageErrorHint
    }

    package var verifiedEmail: String? {
        AntigravityOfficialOrigin.extractVerifiedEmail(fromGoogleAccountAriaLabel: accountAriaLabel)
    }

    package var isRefreshBusy: Bool {
        refreshButtonDisabled || refreshButtonSpinning
    }

    package var observerSawTransition: Bool {
        refreshObserverSawBusy || refreshObserverSawCleared
    }
}

package struct AntigravityWebQuotaParseResult: Equatable, Sendable {
    package let groups: [AntigravityWebQuotaGroup]
    package let matchedWindowCount: Int
    package let unresolvedWindowCount: Int

    package var hasValidReadings: Bool {
        matchedWindowCount > 0 && unresolvedWindowCount == 0 && !groups.isEmpty
    }

    /// 官网 Models & Usage 完整四项读数：Gemini Models 与 Claude and GPT models 两组均存在，
    /// 每组同时具备 Weekly Limit Remaining 与 Five Hour Limit Remaining 有效百分比，且无未解析窗口。
    package var isCompleteOfficialQuota: Bool {
        guard unresolvedWindowCount == 0 else { return false }
        let expectedGroups = Set(AntigravityWebQuotaParser.requiredGroupNames)
        let expectedWindows = Set(AntigravityWebQuotaParser.requiredWindowNames)
        let groupsByName = Dictionary(uniqueKeysWithValues: groups.map { ($0.name, $0) })
        guard expectedGroups.isSubset(of: Set(groupsByName.keys)) else { return false }
        for groupName in expectedGroups {
            guard let group = groupsByName[groupName] else { return false }
            let presentWindows = Set(group.windows.map(\.name))
            guard expectedWindows.isSubset(of: presentWindows) else { return false }
        }
        return matchedWindowCount >= expectedGroups.count * expectedWindows.count
    }
}

package enum AntigravityWebQuotaError: LocalizedError, Equatable, Sendable {
    case browserNotInstalled(AntigravityBrowser)
    case browserNotRunning(AntigravityBrowser)
    case automationPermissionDenied(AntigravityBrowser)
    case appleEventsJavaScriptDisabled(AntigravityBrowser)
    case notOfficialPage
    case signedOut
    case onboardingRequired
    case accountMismatch
    case accountSessionUnavailable
    case modelsPanelUnavailable
    case loginTimedOut
    case noWebQuota
    case refreshNotConfirmed
    case missingQuotaReadings
    case networkOrPageError
    case unavailable

    package var errorDescription: String? {
        switch self {
        case .browserNotInstalled(let browser):
            "未安装 \(browser.displayName)"
        case .browserNotRunning(let browser):
            "请先打开并登录 \(browser.displayName)"
        case .automationPermissionDenied(let browser):
            "请在系统设置 → 隐私与安全性 → 自动化中允许 Volair 控制 \(browser.displayName)"
        case .appleEventsJavaScriptDisabled(let browser):
            browser.appleEventsJSMenuHint
        case .notOfficialPage:
            "当前活动标签页不是 Antigravity 官网（https://antigravity.google.com）"
        case .signedOut:
            "该账号在浏览器中未登录或会话已退出"
        case .onboardingRequired:
            "该账号停留在官网首次设置页，请先在浏览器中手动完成设置"
        case .accountMismatch:
            "官网当前登录的邮箱与此账号不符"
        case .accountSessionUnavailable:
            "请用 Chrome 或 ego lite 在 Antigravity 官网登录此邮箱，再刷新额度"
        case .loginTimedOut:
            "登录等待已结束，点「添加账号」重试"
        case .noWebQuota:
            "官网当前仅显示远程控制，暂无额度读数"
        case .modelsPanelUnavailable:
            "未能打开官网 Settings → Models 额度面板"
        case .refreshNotConfirmed:
            "未能确认官网额度刷新完成，已保留上次读数"
        case .missingQuotaReadings:
            "官网未返回有效额度数字，请确认页面正常加载后重试"
        case .networkOrPageError:
            "官网页面加载异常或网络已断开"
        case .unavailable:
            "Antigravity 官网额度暂不可用"
        }
    }
}

package enum AntigravityWebQuotaParser {
    private static let maxLines = 120
    private static let maxLineLength = 160
    private static let maxScanAheadLines = 3

    package static let requiredGroupNames: [String] = [
        "Gemini Models",
        "Claude and GPT models",
    ]

    package static let requiredWindowNames: [String] = [
        "Weekly Limit Remaining",
        "Five Hour Limit Remaining",
    ]

    private static let canonicalGroupNames: [String: String] = [
        "gemini models": "Gemini Models",
        "claude and gpt models": "Claude and GPT models",
    ]

    private static let canonicalWindowNames: [String: String] = [
        "weekly limit remaining": "Weekly Limit Remaining",
        "five hour limit remaining": "Five Hour Limit Remaining",
    ]

    private static let pageErrorKeywords: [String] = [
        "network error",
        "failed to load",
        "unable to load",
        "unable to fetch",
        "failed to fetch",
        "something went wrong",
        "no internet",
        "you're offline",
        "you are offline",
        "err_internet_disconnected",
        "err_name_not_resolved",
        "err_connection_",
        "temporarily unavailable",
        "try again later",
        "quota unavailable",
        "couldn't load quota",
        "could not load quota",
    ]

    package static func parseQuotaGroups(from rawLines: [String]) -> AntigravityWebQuotaParseResult {
        let lines = sanitize(rawLines)
        var groupOrder: [String] = []
        var windowsByGroup: [String: [AntigravityWebQuotaWindow]] = [:]
        var seenWindowKeysByGroup: [String: Set<String>] = [:]
        var currentGroup: String?
        var matchedWindowCount = 0
        var unresolvedWindowCount = 0

        var index = 0
        while index < lines.count {
            let line = lines[index]

            if let groupName = matchGroupHeading(line) {
                currentGroup = groupName
                if windowsByGroup[groupName] == nil {
                    groupOrder.append(groupName)
                    windowsByGroup[groupName] = []
                    seenWindowKeysByGroup[groupName] = []
                }
                index += 1
                continue
            }

            if let inline = matchInlineWindowLine(line), let group = currentGroup {
                if seenWindowKeysByGroup[group]?.insert(inline.name.lowercased()).inserted == true {
                    windowsByGroup[group, default: []].append(inline)
                    matchedWindowCount += 1
                }
                index += 1
                continue
            }

            if let windowName = matchWindowHeading(line), let group = currentGroup {
                var fraction: Double?
                var resetHint: String?
                var consumed = 1
                let scanLimit = min(lines.count, index + 1 + maxScanAheadLines)

                var probe = index + 1
                while probe < scanLimit {
                    let candidate = lines[probe]
                    if matchGroupHeading(candidate) != nil || matchWindowHeading(candidate) != nil
                        || matchInlineWindowLine(candidate) != nil
                    {
                        break
                    }
                    if let pct = parseExactPercentage(candidate) {
                        fraction = pct
                        consumed = probe - index + 1
                        // 若重置提示紧随百分比之后，也可顺带记录。
                        let after = probe + 1
                        if resetHint == nil, after < lines.count, isResetHintLine(lines[after]) {
                            resetHint = lines[after]
                            consumed = after - index + 1
                        }
                        break
                    }
                    if resetHint == nil, isResetHintLine(candidate) {
                        resetHint = candidate
                        consumed = probe - index + 1
                        probe += 1
                        continue
                    }
                    // 遇到未知非百分比短行时仅在不超过扫描窗口内继续检查下一行是否紧跟百分比，避免误跨块。
                    probe += 1
                }

                if let fraction {
                    if seenWindowKeysByGroup[group]?.insert(windowName.lowercased()).inserted == true {
                        windowsByGroup[group, default: []].append(
                            AntigravityWebQuotaWindow(
                                name: windowName, remainingFraction: fraction, resetHint: resetHint))
                        matchedWindowCount += 1
                    }
                } else {
                    unresolvedWindowCount += 1
                }
                index += consumed
                continue
            }

            index += 1
        }

        let groups = groupOrder.compactMap { name -> AntigravityWebQuotaGroup? in
            guard let windows = windowsByGroup[name], !windows.isEmpty else { return nil }
            return AntigravityWebQuotaGroup(name: name, windows: windows)
        }
        return AntigravityWebQuotaParseResult(
            groups: groups,
            matchedWindowCount: matchedWindowCount,
            unresolvedWindowCount: unresolvedWindowCount)
    }

    package static func containsPageError(in inspection: AntigravityWebPageInspection) -> Bool {
        if let hint = inspection.pageErrorHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            return true
        }
        for line in sanitize(inspection.dialogLines) {
            let lowered = line.lowercased()
            if pageErrorKeywords.contains(where: { lowered.contains($0) }) {
                return true
            }
        }
        return false
    }

    static func parseExactPercentage(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("%"), trimmed.count >= 2, trimmed.count <= 10 else { return nil }
        let numberPart = trimmed.dropLast().trimmingCharacters(in: .whitespaces)
        guard !numberPart.isEmpty else { return nil }
        var sawDot = false
        for char in numberPart {
            if char == "." {
                if sawDot { return nil }
                sawDot = true
            } else if !(char.isASCII && char.isNumber) {
                return nil
            }
        }
        guard !numberPart.hasPrefix("."), !numberPart.hasSuffix(".") else { return nil }
        guard let value = Double(numberPart), value.isFinite, (0...100).contains(value) else { return nil }
        return value / 100.0
    }

    private static func sanitize(_ rawLines: [String]) -> [String] {
        var result: [String] = []
        result.reserveCapacity(min(rawLines.count, maxLines))
        for raw in rawLines {
            if result.count >= maxLines { break }
            let collapsed = collapseWhitespace(raw)
            guard !collapsed.isEmpty else { continue }
            if collapsed.count > maxLineLength {
                result.append(String(collapsed.prefix(maxLineLength)))
            } else {
                result.append(collapsed)
            }
        }
        return result
    }

    private static func matchGroupHeading(_ line: String) -> String? {
        canonicalGroupNames[line.lowercased()]
    }

    private static func matchWindowHeading(_ line: String) -> String? {
        canonicalWindowNames[line.lowercased()]
    }

    private static func matchInlineWindowLine(_ line: String) -> AntigravityWebQuotaWindow? {
        let lowered = line.lowercased()
        for (key, canonicalName) in canonicalWindowNames {
            guard lowered.hasPrefix(key), line.count > key.count else { continue }
            let remainder = String(line.dropFirst(key.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !remainder.isEmpty else { continue }
            if let pct = parseExactPercentage(remainder) {
                return AntigravityWebQuotaWindow(name: canonicalName, remainingFraction: pct, resetHint: nil)
            }
            let parts = remainder.split(separator: " ", omittingEmptySubsequences: true)
            if let last = parts.last, let pct = parseExactPercentage(String(last)) {
                let middle = parts.dropLast().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                let resetHint = isResetHintLine(middle) ? middle : nil
                return AntigravityWebQuotaWindow(name: canonicalName, remainingFraction: pct, resetHint: resetHint)
            }
        }
        return nil
    }

    private static func isResetHintLine(_ line: String) -> Bool {
        let lowered = line.lowercased()
        guard matchGroupHeading(line) == nil, matchWindowHeading(line) == nil, parseExactPercentage(line) == nil else {
            return false
        }
        return lowered.contains("reset") || lowered.contains("refresh") || lowered.contains("重置")
            || lowered.contains("刷新")
    }

    private static func collapseWhitespace(_ raw: String) -> String {
        raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension String {
    fileprivate var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
