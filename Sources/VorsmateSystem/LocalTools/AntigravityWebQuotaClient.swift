// [INPUT]: 已运行的原生 Chromium 浏览器（Google Chrome / ego lite）与精确官方页 https://antigravity.google.com。
// [OUTPUT]: 默认浏览器中本次登录的账号识别、官网身份核对与逐账号额度刷新客户端（Apple Events + 有界 DOM 脚本）。
// [POS]: VorsmateSystem/LocalTools 的原生网页适配器；不读凭据/Cookie/私有接口，不扫描非官方标签页，仅操作己方专用标签页。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import VorsmateCore

package struct AntigravityDedicatedTab: Equatable, Sendable {
    package let windowID: String
    package let tabID: String

    package init(windowID: String, tabID: String) {
        self.windowID = windowID
        self.tabID = tabID
    }
}

package struct AntigravityWebClickRefreshResult: Codable, Equatable, Sendable {
    package let wrongOrigin: Bool
    package let clicked: Bool
    package let disabledNow: Bool
    package let spinningNow: Bool

    package init(
        wrongOrigin: Bool = false,
        clicked: Bool,
        disabledNow: Bool = false,
        spinningNow: Bool = false
    ) {
        self.wrongOrigin = wrongOrigin
        self.clicked = clicked
        self.disabledNow = disabledNow
        self.spinningNow = spinningNow
    }
}

package protocol AntigravityBrowserTransport: Sendable {
    func isInstalled(_ browser: AntigravityBrowser) -> Bool
    func isRunning(_ browser: AntigravityBrowser) async -> Bool
    func activeTabURL(in browser: AntigravityBrowser) async throws -> String?
    func createDedicatedTab(url: URL, in browser: AntigravityBrowser) async throws -> AntigravityDedicatedTab
    func closeDedicatedTab(_ tab: AntigravityDedicatedTab, in browser: AntigravityBrowser, onlyIfOfficial: Bool) async
    func tabURL(for tab: AntigravityDedicatedTab, in browser: AntigravityBrowser) async throws -> String?
    func runBoundedDOMScript(
        _ script: String, tab: AntigravityDedicatedTab, in browser: AntigravityBrowser
    ) async throws -> String
}

package struct AntigravityWebQuotaClient: Sendable {
    package typealias Now = @Sendable () -> Date
    package typealias Sleep = @Sendable (UInt64) async throws -> Void

    package static let defaultPageLoadTimeout: TimeInterval = 14
    package static let defaultRefreshTimeout: TimeInterval = 18
    package static let defaultPollIntervalNanoseconds: UInt64 = 250_000_000

    private let transport: any AntigravityBrowserTransport
    private let pageLoadTimeout: TimeInterval
    private let refreshTimeout: TimeInterval
    private let pollIntervalNanoseconds: UInt64
    private let now: Now
    private let sleep: Sleep

    package init(
        pageLoadTimeout: TimeInterval = Self.defaultPageLoadTimeout,
        refreshTimeout: TimeInterval = Self.defaultRefreshTimeout
    ) {
        self.init(
            transport: AppleEventsAntigravityBrowserTransport(),
            pageLoadTimeout: pageLoadTimeout,
            refreshTimeout: refreshTimeout,
            pollIntervalNanoseconds: Self.defaultPollIntervalNanoseconds,
            now: Date.init,
            sleep: { try await Task.sleep(nanoseconds: $0) })
    }

    package init(
        transport: any AntigravityBrowserTransport,
        pageLoadTimeout: TimeInterval = Self.defaultPageLoadTimeout,
        refreshTimeout: TimeInterval = Self.defaultRefreshTimeout,
        pollIntervalNanoseconds: UInt64 = Self.defaultPollIntervalNanoseconds,
        now: @escaping Now = Date.init,
        sleep: @escaping Sleep = { try await Task.sleep(nanoseconds: $0) }
    ) {
        self.transport = transport
        self.pageLoadTimeout = pageLoadTimeout
        self.refreshTimeout = refreshTimeout
        self.pollIntervalNanoseconds = pollIntervalNanoseconds
        self.now = now
        self.sleep = sleep
    }

    private func installedBrowsers() -> [AntigravityBrowser] {
        AntigravityBrowser.allCases.filter { transport.isInstalled($0) }
    }

    /// 只跟随本次新开的登录标签。Google 身份验证页上不执行脚本。
    package func signIn(in browser: AntigravityBrowser) async throws -> AntigravityWebAccountBinding {
        try Task.checkCancellation()
        let tab = try await transport.createDedicatedTab(url: AntigravityOfficialOrigin.signInURL, in: browser)
        let deadline = now().addingTimeInterval(600)
        var previous: AntigravityWebAccountBinding?
        while now() < deadline {
            try Task.checkCancellation()
            guard let location = try await transport.tabURL(for: tab, in: browser) else { throw CancellationError() }
            var candidate: AntigravityWebAccountBinding?
            if AntigravityOfficialOrigin.isAllowed(urlString: location) {
                let page = try await inspect(tab: tab, in: browser)
                if !page.wrongOrigin, !page.hasOnboardingNext, let email = page.verifiedEmail,
                    let source = AntigravityWebAccountBinding(email: email, browser: browser, routeURLString: page.url)
                {
                    candidate = source
                }
            }
            // 账号选择器跳回官网时可能仍在重定向。两次读取到同一邮箱和官网位置才结束登录。
            if let candidate, candidate == previous {
                try Task.checkCancellation()
                await transport.closeDedicatedTab(tab, in: browser, onlyIfOfficial: true)
                return candidate
            }
            previous = candidate
            try await sleep(1_000_000_000)
        }
        throw AntigravityWebQuotaError.loginTimedOut
    }

    /// 优先使用上次核验成功的位置；位置失效时重新寻找该邮箱的官方会话。
    package func refreshQuota(for account: AntigravityAccount) async throws -> AntigravityAccountQuotaReading {
        var attempted = Set<AntigravityWebAccountBinding>()
        if let source = account.quotaSource {
            attempted.insert(source)
            do { return try await refreshAccount(source) } catch let error as AntigravityWebQuotaError {
                switch error {
                case .browserNotInstalled, .browserNotRunning, .signedOut, .accountMismatch, .notOfficialPage:
                    break
                default: throw error
                }
            }
        }

        var accessError: AntigravityWebQuotaError?
        for browser in installedBrowsers() {
            try Task.checkCancellation()
            guard await transport.isRunning(browser) else { continue }
            let visibleRoute: URL?
            do {
                visibleRoute = try await transport.activeTabURL(in: browser)
                    .flatMap { AntigravityOfficialOrigin.canonicalAccountURL(from: $0) }
            } catch let error as AntigravityWebQuotaError {
                accessError = error
                visibleRoute = nil
            }
            // 旧位置和可见官网地址只用于定位。身份和四项额度一律在新开的专用标签页内读取。
            for route in [visibleRoute, account.quotaSource?.routeURL, AntigravityOfficialOrigin.homeURL].compactMap({
                $0
            }) {
                guard
                    let source = AntigravityWebAccountBinding(
                        email: account.email, browser: browser, routeURLString: route.absoluteString
                    ), attempted.insert(source).inserted
                else { continue }
                do {
                    return try await refreshAccount(source)
                } catch let error as AntigravityWebQuotaError {
                    switch error {
                    case .signedOut, .accountMismatch, .notOfficialPage, .browserNotRunning: continue
                    default: accessError = error
                    }
                }
            }
        }
        try Task.checkCancellation()
        throw accessError ?? AntigravityWebQuotaError.accountSessionUnavailable
    }

    /// 仅操作 Volair 自己新建的专用标签页刷新单个已绑定账号，绝不碰用户已有工作窗口或后来新开的标签页；
    /// 刷新前后均重新验证精确官方 origin 与完整 email，并通过 scoped MutationObserver 确认异步刷新过渡。
    package func refreshAccount(_ binding: AntigravityWebAccountBinding) async throws -> AntigravityAccountQuotaReading
    {
        try Task.checkCancellation()
        guard let targetURL = binding.routeURL, AntigravityOfficialOrigin.isAllowed(targetURL) else {
            throw AntigravityWebQuotaError.notOfficialPage
        }
        let browser = binding.browser
        guard transport.isInstalled(browser) else {
            throw AntigravityWebQuotaError.browserNotInstalled(browser)
        }
        guard await transport.isRunning(browser) else {
            throw AntigravityWebQuotaError.browserNotRunning(browser)
        }

        let dedicatedTab = try await transport.createDedicatedTab(url: targetURL, in: browser)
        do {
            let reading = try await performRefresh(binding: binding, tab: dedicatedTab)
            await cleanupAndCloseDedicatedTab(dedicatedTab, in: browser)
            return reading
        } catch {
            await cleanupAndCloseDedicatedTab(dedicatedTab, in: browser)
            throw error
        }
    }

    private func cleanupAndCloseDedicatedTab(_ tab: AntigravityDedicatedTab, in browser: AntigravityBrowser) async {
        let cleanupTransport = transport
        await Task.detached(priority: .utility) {
            if let currentURL = try? await cleanupTransport.tabURL(for: tab, in: browser),
                AntigravityOfficialOrigin.isAllowed(urlString: currentURL)
            {
                _ = try? await cleanupTransport.runBoundedDOMScript(
                    Self.cleanupRefreshObserverScript, tab: tab, in: browser)
            }
            await cleanupTransport.closeDedicatedTab(tab, in: browser, onlyIfOfficial: false)
        }.value
    }

    private func performRefresh(
        binding: AntigravityWebAccountBinding,
        tab: AntigravityDedicatedTab
    ) async throws -> AntigravityAccountQuotaReading {
        let browser = binding.browser

        // 阶段 1：等待专用标签页从初始 about:blank 过渡到精确官方页并核验刷新前完整邮箱。
        var inspection = try await waitForAuthenticatedOfficialPage(
            tab: tab, expectedEmail: binding.normalizedEmail, in: browser)

        // 阶段 2：按 [role="dialog"] 语义打开 Settings -> Models（返回 CLICKED 才标记已触发，不猜 URL 参数）。
        inspection = try await ensureModelsPanelOpen(
            initial: inspection, tab: tab, expectedEmail: binding.normalizedEmail, in: browser)

        let baselineParsed = AntigravityWebQuotaParser.parseQuotaGroups(from: inspection.dialogLines)
        let baselineGroupNames = Set(baselineParsed.groups.map(\.name))

        // 阶段 3：安装 scoped MutationObserver 后点击刷新按钮，等待异步加载过渡与完整四项真实百分比恢复。
        let clickResult = try await clickRefreshButton(tab: tab, in: browser)
        if clickResult.wrongOrigin {
            throw AntigravityWebQuotaError.notOfficialPage
        }
        guard clickResult.clicked else {
            throw AntigravityWebQuotaError.modelsPanelUnavailable
        }

        let finalInspection = try await waitForRefreshCompletion(
            tab: tab,
            expectedEmail: binding.normalizedEmail,
            baselineGroupNames: baselineGroupNames,
            baselineWindowCount: baselineParsed.matchedWindowCount,
            initiallyBusy: clickResult.disabledNow || clickResult.spinningNow,
            in: browser)

        guard let finalEmail = finalInspection.verifiedEmail else {
            throw AntigravityWebQuotaError.signedOut
        }
        guard finalEmail == binding.normalizedEmail else {
            throw AntigravityWebQuotaError.accountMismatch
        }
        guard let finalRoute = AntigravityOfficialOrigin.canonicalAccountURL(from: finalInspection.url) else {
            throw AntigravityWebQuotaError.notOfficialPage
        }

        let finalParsed = AntigravityWebQuotaParser.parseQuotaGroups(from: finalInspection.dialogLines)
        guard !finalInspection.isRefreshBusy else {
            throw AntigravityWebQuotaError.refreshNotConfirmed
        }
        if AntigravityWebQuotaParser.containsPageError(in: finalInspection) {
            throw AntigravityWebQuotaError.networkOrPageError
        }
        guard
            Self.satisfiesCompleteQuota(
                finalParsed,
                baselineGroupNames: baselineGroupNames,
                baselineWindowCount: baselineParsed.matchedWindowCount)
        else {
            throw AntigravityWebQuotaError.missingQuotaReadings
        }

        return AntigravityAccountQuotaReading(
            email: finalEmail,
            source: .web(browser: browser, route: finalRoute.absoluteString),
            groups: finalParsed.groups,
            readAt: now(),
            freshness: .live)
    }

    private func waitForAuthenticatedOfficialPage(
        tab: AntigravityDedicatedTab,
        expectedEmail: String,
        in browser: AntigravityBrowser
    ) async throws -> AntigravityWebPageInspection {
        let deadline = now().addingTimeInterval(pageLoadTimeout)
        var lastError: AntigravityWebQuotaError = .signedOut

        while true {
            try Task.checkCancellation()
            let currentURL = try await transport.tabURL(for: tab, in: browser)
            if let currentURL, !currentURL.isEmpty {
                if AntigravityOfficialOrigin.isGoogleSignInURL(urlString: currentURL) {
                    throw AntigravityWebQuotaError.signedOut
                }
                if AntigravityOfficialOrigin.isAllowed(urlString: currentURL) {
                    // 仅在新建己方专用标签页初始等待阶段先探测内层 origin，避免外层已为官方而内层仍停在 about:blank/新标签页。
                    let originState = try await transport.runBoundedDOMScript(
                        Self.probeOriginScript, tab: tab, in: browser
                    )
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    switch originState {
                    case "TRANSIENT":
                        lastError = .notOfficialPage
                    case "OFFICIAL":
                        let inspection = try await inspect(tab: tab, in: browser)
                        if inspection.wrongOrigin {
                            lastError = .notOfficialPage
                            break
                        }
                        guard AntigravityOfficialOrigin.isAllowed(urlString: inspection.url) else {
                            if AntigravityOfficialOrigin.isGoogleSignInURL(urlString: inspection.url) {
                                throw AntigravityWebQuotaError.signedOut
                            }
                            throw AntigravityWebQuotaError.notOfficialPage
                        }
                        if inspection.hasOnboardingNext {
                            throw AntigravityWebQuotaError.onboardingRequired
                        }
                        if let email = inspection.verifiedEmail {
                            guard email == expectedEmail else {
                                throw AntigravityWebQuotaError.accountMismatch
                            }
                            if AntigravityWebQuotaParser.containsPageError(in: inspection) {
                                throw AntigravityWebQuotaError.networkOrPageError
                            }
                            return inspection
                        }
                        if AntigravityWebQuotaParser.containsPageError(in: inspection) {
                            lastError = .networkOrPageError
                        } else {
                            lastError = .signedOut
                        }
                    default:
                        throw AntigravityWebQuotaError.notOfficialPage
                    }
                } else if !Self.isTransientBlankDocumentURL(currentURL) {
                    // 仅允许己方新建标签页短暂处于 about:blank / 新标签页，任何外域立即中止且绝不执行 JS。
                    throw AntigravityWebQuotaError.notOfficialPage
                }
            }
            if now() >= deadline {
                throw lastError
            }
            try await sleep(pollIntervalNanoseconds)
        }
    }

    private func ensureModelsPanelOpen(
        initial: AntigravityWebPageInspection,
        tab: AntigravityDedicatedTab,
        expectedEmail: String,
        in browser: AntigravityBrowser
    ) async throws -> AntigravityWebPageInspection {
        var current = initial
        if current.hasDialog && current.hasModelsHeading && current.hasRefreshButton {
            return current
        }

        let deadline = now().addingTimeInterval(pageLoadTimeout)
        var clickedSettings = false
        var clickedModels = false
        var remoteOnlySince: Date?

        while true {
            try Task.checkCancellation()
            try verifyDedicatedTabOrigin(try await transport.tabURL(for: tab, in: browser))
            if current.hasOnboardingNext {
                throw AntigravityWebQuotaError.onboardingRequired
            }
            if let email = current.verifiedEmail, email != expectedEmail {
                throw AntigravityWebQuotaError.accountMismatch
            }
            if current.hasDialog && current.hasModelsHeading && current.hasRefreshButton {
                return current
            }
            if current.remoteControlOnly == true, current.verifiedEmail == expectedEmail {
                let firstSeen = remoteOnlySince ?? now()
                remoteOnlySince = firstSeen
                if now().timeIntervalSince(firstSeen) >= 1 { throw AntigravityWebQuotaError.noWebQuota }
            } else {
                remoteOnlySince = nil
            }
            if !current.hasDialog && !clickedSettings {
                let outcome = try await transport.runBoundedDOMScript(
                    Self.openSettingsScript, tab: tab, in: browser)
                if outcome == "WRONG_ORIGIN" {
                    throw AntigravityWebQuotaError.notOfficialPage
                }
                if outcome == "CLICKED" {
                    clickedSettings = true
                }
            } else if current.hasDialog && !current.hasRefreshButton && !clickedModels {
                let outcome = try await transport.runBoundedDOMScript(
                    Self.openModelsTabScript, tab: tab, in: browser)
                if outcome == "WRONG_ORIGIN" {
                    throw AntigravityWebQuotaError.notOfficialPage
                }
                if outcome == "CLICKED" {
                    clickedModels = true
                }
            }

            if now() >= deadline {
                if AntigravityWebQuotaParser.containsPageError(in: current) {
                    throw AntigravityWebQuotaError.networkOrPageError
                }
                if current.remoteControlOnly == true, current.verifiedEmail == expectedEmail {
                    throw AntigravityWebQuotaError.noWebQuota
                }
                throw AntigravityWebQuotaError.modelsPanelUnavailable
            }
            try await sleep(pollIntervalNanoseconds)
            current = try await inspect(tab: tab, in: browser)
            if current.wrongOrigin {
                throw AntigravityWebQuotaError.notOfficialPage
            }
        }
    }

    private func waitForRefreshCompletion(
        tab: AntigravityDedicatedTab,
        expectedEmail: String,
        baselineGroupNames: Set<String>,
        baselineWindowCount: Int,
        initiallyBusy: Bool,
        in browser: AntigravityBrowser
    ) async throws -> AntigravityWebPageInspection {
        let deadline = now().addingTimeInterval(refreshTimeout)
        let hadBaselineReadings = baselineWindowCount > 0
        var sawTransition = initiallyBusy
        var sawClearedReadings = false

        while true {
            try Task.checkCancellation()
            try verifyDedicatedTabOrigin(try await transport.tabURL(for: tab, in: browser))
            let inspection = try await inspect(tab: tab, in: browser)
            if inspection.wrongOrigin {
                throw AntigravityWebQuotaError.notOfficialPage
            }
            guard AntigravityOfficialOrigin.isAllowed(urlString: inspection.url) else {
                if AntigravityOfficialOrigin.isGoogleSignInURL(urlString: inspection.url) {
                    throw AntigravityWebQuotaError.signedOut
                }
                throw AntigravityWebQuotaError.notOfficialPage
            }
            if inspection.hasOnboardingNext {
                throw AntigravityWebQuotaError.onboardingRequired
            }
            guard let email = inspection.verifiedEmail else {
                throw AntigravityWebQuotaError.signedOut
            }
            guard email == expectedEmail else {
                throw AntigravityWebQuotaError.accountMismatch
            }
            if AntigravityWebQuotaParser.containsPageError(in: inspection) {
                throw AntigravityWebQuotaError.networkOrPageError
            }

            let parsed = AntigravityWebQuotaParser.parseQuotaGroups(from: inspection.dialogLines)
            if inspection.isRefreshBusy || inspection.observerSawTransition {
                sawTransition = true
            }
            if inspection.refreshObserverSawCleared || (hadBaselineReadings && parsed.matchedWindowCount == 0) {
                sawClearedReadings = true
                sawTransition = true
            }

            if sawTransition
                && !inspection.isRefreshBusy
                && Self.satisfiesCompleteQuota(
                    parsed, baselineGroupNames: baselineGroupNames, baselineWindowCount: baselineWindowCount)
            {
                return inspection
            }

            if now() >= deadline {
                // 超时分支绝不返回仍处于加载态或不完整的 inspection；真实错误优先。
                if AntigravityWebQuotaParser.containsPageError(in: inspection) {
                    throw AntigravityWebQuotaError.networkOrPageError
                }
                if inspection.isRefreshBusy || (!sawTransition && !sawClearedReadings) {
                    throw AntigravityWebQuotaError.refreshNotConfirmed
                }
                throw AntigravityWebQuotaError.missingQuotaReadings
            }
            try await sleep(pollIntervalNanoseconds)
        }
    }

    private static func satisfiesCompleteQuota(
        _ parsed: AntigravityWebQuotaParseResult,
        baselineGroupNames: Set<String>,
        baselineWindowCount: Int
    ) -> Bool {
        guard parsed.isCompleteOfficialQuota else { return false }
        if baselineWindowCount > 0 && parsed.matchedWindowCount < baselineWindowCount {
            return false
        }
        if !baselineGroupNames.isEmpty {
            let currentNames = Set(parsed.groups.map(\.name))
            guard baselineGroupNames.isSubset(of: currentNames) else { return false }
        }
        return true
    }

    private static func isTransientBlankDocumentURL(_ rawURL: String) -> Bool {
        let lowered = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowered == "about:blank"
            || lowered == "chrome://newtab/"
            || lowered == "chrome://newtab"
            || lowered.hasPrefix("chrome-extension://")
    }

    private func verifyDedicatedTabOrigin(_ rawURL: String?) throws {
        guard let rawURL, !rawURL.isEmpty else {
            throw AntigravityWebQuotaError.notOfficialPage
        }
        if AntigravityOfficialOrigin.isGoogleSignInURL(urlString: rawURL) {
            throw AntigravityWebQuotaError.signedOut
        }
        guard AntigravityOfficialOrigin.isAllowed(urlString: rawURL) else {
            throw AntigravityWebQuotaError.notOfficialPage
        }
    }

    private func inspect(tab: AntigravityDedicatedTab, in browser: AntigravityBrowser) async throws
        -> AntigravityWebPageInspection
    {
        let raw = try await transport.runBoundedDOMScript(Self.inspectScript, tab: tab, in: browser)
        guard let data = raw.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(AntigravityWebPageInspection.self, from: data)
        else {
            throw AntigravityWebQuotaError.unavailable
        }
        return decoded
    }

    private func clickRefreshButton(tab: AntigravityDedicatedTab, in browser: AntigravityBrowser) async throws
        -> AntigravityWebClickRefreshResult
    {
        let raw = try await transport.runBoundedDOMScript(Self.clickRefreshScript, tab: tab, in: browser)
        guard let data = raw.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(AntigravityWebClickRefreshResult.self, from: data)
        else {
            throw AntigravityWebQuotaError.unavailable
        }
        return decoded
    }
}
