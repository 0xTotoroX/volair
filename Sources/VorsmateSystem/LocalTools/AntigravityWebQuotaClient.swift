// [INPUT]: 已运行的原生 Chromium 浏览器（Google Chrome / ego lite）与精确官方页 https://antigravity.google.com。
// [OUTPUT]: 默认浏览器中本次登录的账号识别、官网身份核对与逐账号额度刷新客户端（Apple Events + 有界 DOM 脚本）。
// [POS]: VorsmateSystem/LocalTools 的原生网页适配器；不读凭据/Cookie/私有接口，不扫描非官方标签页，仅操作己方专用标签页。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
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
        _ script: String, tab: AntigravityDedicatedTab?, in browser: AntigravityBrowser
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

    package func installedBrowsers() -> [AntigravityBrowser] {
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

    /// 仅检查所选浏览器的当前活动标签页，不扫描任何其他标签或窗口；
    /// 必须同时核验浏览器层活动 URL 与 DOM 层真实 location.href 均为精确 `https://antigravity.google.com`，
    /// 绝不用候选 URL 替代未通过检查的真实 URL。
    package func bindCurrentPage(in browser: AntigravityBrowser) async throws -> AntigravityWebAccountBinding {
        try Task.checkCancellation()
        guard transport.isInstalled(browser) else {
            throw AntigravityWebQuotaError.browserNotInstalled(browser)
        }
        guard await transport.isRunning(browser) else {
            throw AntigravityWebQuotaError.browserNotRunning(browser)
        }

        guard let activeURLString = try await transport.activeTabURL(in: browser) else {
            throw AntigravityWebQuotaError.notOfficialPage
        }
        if AntigravityOfficialOrigin.isGoogleSignInURL(urlString: activeURLString) {
            throw AntigravityWebQuotaError.signedOut
        }
        guard AntigravityOfficialOrigin.isAllowed(urlString: activeURLString) else {
            throw AntigravityWebQuotaError.notOfficialPage
        }

        let inspection = try await inspect(tab: nil, in: browser)
        if inspection.wrongOrigin {
            throw AntigravityWebQuotaError.notOfficialPage
        }
        if AntigravityOfficialOrigin.isGoogleSignInURL(urlString: inspection.url) {
            throw AntigravityWebQuotaError.signedOut
        }
        guard let verifiedRoute = AntigravityOfficialOrigin.canonicalAccountURL(from: inspection.url) else {
            throw AntigravityWebQuotaError.notOfficialPage
        }
        if inspection.hasOnboardingNext {
            throw AntigravityWebQuotaError.onboardingRequired
        }
        guard let verifiedEmail = inspection.verifiedEmail else {
            if AntigravityWebQuotaParser.containsPageError(in: inspection) {
                throw AntigravityWebQuotaError.networkOrPageError
            }
            throw AntigravityWebQuotaError.signedOut
        }
        guard
            let binding = AntigravityWebAccountBinding(
                email: verifiedEmail,
                browser: browser,
                routeURLString: verifiedRoute.absoluteString)
        else {
            throw AntigravityWebQuotaError.unavailable
        }
        return binding
    }

    /// 优先使用上次核验成功的位置；位置失效时重新寻找该邮箱的官方会话。
    package func refreshQuota(for account: AntigravityAccount) async throws -> AntigravityWebAccountReading {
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
        var defaultPages: [AntigravityWebAccountBinding] = []
        // 在尝试默认会话前，优先使用已经显示目标邮箱的官网页（可能在另一个浏览器）。
        for browser in installedBrowsers() {
            try Task.checkCancellation()
            guard await transport.isRunning(browser) else { continue }
            do {
                let current = try await bindCurrentPage(in: browser)
                if current.email == account.email, attempted.insert(current).inserted {
                    return try await refreshAccount(current)
                }
            } catch let error as AntigravityWebQuotaError {
                switch error {
                case .automationPermissionDenied, .appleEventsJavaScriptDisabled:
                    accessError = error
                    continue
                case .signedOut, .accountMismatch, .notOfficialPage: break
                default: accessError = error
                }
            }
            if let home = AntigravityWebAccountBinding(
                email: account.email, browser: browser, routeURLString: AntigravityOfficialOrigin.homeURL.absoluteString
            ) {
                defaultPages.append(home)
            }
        }
        for source in defaultPages where attempted.insert(source).inserted {
            do { return try await refreshAccount(source) } catch let error as AntigravityWebQuotaError {
                switch error {
                case .signedOut, .accountMismatch, .notOfficialPage, .browserNotRunning: continue
                default: accessError = error
                }
            }
        }
        try Task.checkCancellation()
        throw accessError ?? AntigravityWebQuotaError.accountSessionUnavailable
    }

    /// 仅操作 Volair 自己新建的专用标签页刷新单个已绑定账号，绝不碰用户已有工作窗口或后来新开的标签页；
    /// 刷新前后均重新验证精确官方 origin 与完整 email，并通过 scoped MutationObserver 确认异步刷新过渡。
    package func refreshAccount(_ binding: AntigravityWebAccountBinding) async throws -> AntigravityWebAccountReading {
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
    ) async throws -> AntigravityWebAccountReading {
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

        return AntigravityWebAccountReading(
            email: finalEmail,
            browser: browser,
            routeURLString: finalRoute.absoluteString,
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

    private func inspect(tab: AntigravityDedicatedTab?, in browser: AntigravityBrowser) async throws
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

    // MARK: - 有界只读/受控官方 DOM 脚本（严禁读取 Cookie、Storage、凭据、完整网页或网络私有接口，且绝不输出未脱敏 URL/query）

    /// 仅用于新建己方专用标签页初始等待阶段：只返回安全标识，不输出任何非官方 URL 或查询参数。
    static let probeOriginScript: String = #"""
        (() => {
          if (location.origin === "https://antigravity.google.com") return "OFFICIAL";
          const proto = String(location.protocol || "");
          if (location.href === "about:blank" || proto === "chrome-extension:" || proto === "chrome:") {
            return "TRANSIENT";
          }
          return "OTHER";
        })()
        """#

    static let inspectScript: String = #"""
        (() => {
          if (location.origin !== "https://antigravity.google.com") {
            return JSON.stringify({
              url: "",
              wrongOrigin: true,
              accountAriaLabel: null,
              hasOnboardingNext: false,
              hasDialog: false,
              hasModelsHeading: false,
              hasRefreshButton: false,
              refreshButtonDisabled: false,
              refreshButtonSpinning: false,
              refreshObserverSawBusy: false,
              refreshObserverSawCleared: false,
              refreshObserverSawRestored: false,
              dialogLines: [],
              pageErrorHint: null
            });
          }
          const isVisible = (el) => {
            if (!el) return false;
            const style = window.getComputedStyle(el);
            if (!style || style.display === "none" || style.visibility === "hidden" || style.opacity === "0") return false;
            const rect = el.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0;
          };
          const norm = (s) => String(s || "").replace(/\s+/g, " ").trim();

          const accEl = Array.from(document.querySelectorAll('a[aria-label^="Google Account:"]')).find((el) => {
            const href = String(el.getAttribute("href") || "");
            return href === "https://accounts.google.com/SignOutOptions"
              || href.startsWith("https://accounts.google.com/SignOutOptions?");
          }) || null;
          const accountAriaLabel = accEl ? accEl.getAttribute("aria-label") : null;

          const dialogs = Array.from(document.querySelectorAll('[role="dialog"]')).filter(isVisible);
          const targetDialog = dialogs.find((d) =>
            d.querySelector('button[aria-label="Refresh quota and credits data"]') ||
            /Models\s*&\s*Usage|Model\s*Quota/i.test(d.innerText || "")
          ) || dialogs[dialogs.length - 1] || null;

          const refreshBtn = targetDialog
            ? targetDialog.querySelector('button[aria-label="Refresh quota and credits data"]')
            : null;
          const hasRefreshButton = Boolean(refreshBtn && isVisible(refreshBtn));
          const refreshButtonDisabled = hasRefreshButton
            ? Boolean(refreshBtn.disabled || refreshBtn.getAttribute("aria-disabled") === "true")
            : false;

          const isSpinning = (btn) => {
            if (!btn) return false;
            if (btn.getAttribute("aria-busy") === "true") return true;
            if (btn.querySelector('[role="progressbar"]')) return true;
            const nodes = [btn, ...Array.from(btn.querySelectorAll("svg, span, div, i"))];
            for (const node of nodes) {
              const cls = typeof node.className === "string" ? node.className : (node.getAttribute("class") || "");
              if (/spin|loading|rotate/i.test(cls)) return true;
              const st = window.getComputedStyle(node);
              if (st && st.animationName && st.animationName !== "none" && st.animationPlayState === "running") {
                return true;
              }
            }
            return false;
          };
          const refreshButtonSpinning = hasRefreshButton ? isSpinning(refreshBtn) : false;

          let dialogLines = [];
          let hasModelsHeading = false;
          if (targetDialog) {
            const rawLines = String(targetDialog.innerText || "")
              .split(/\r?\n/)
              .map(norm)
              .filter(Boolean);
            hasModelsHeading = rawLines.some((l) => /Models\s*&\s*Usage|Model\s*Quota/i.test(l));
            const anchor = rawLines.findIndex((l) => /Models\s*&\s*Usage|Model\s*Quota|Gemini Models|Claude and GPT models/i.test(l));
            const slice = anchor >= 0 ? rawLines.slice(anchor, anchor + 120) : rawLines.slice(0, 120);
            dialogLines = slice.map((l) => l.slice(0, 160));
          }

          const hasSettingsTrigger = Array.from(document.querySelectorAll('button, a, [role="button"]')).some((el) => {
            if (!isVisible(el)) return false;
            const t = norm(el.getAttribute("aria-label") || el.innerText);
            return /^Settings$/i.test(t);
          });
          const hasNextButton = Array.from(document.querySelectorAll('button, [role="button"]')).some((el) => {
            if (!isVisible(el)) return false;
            return /^Next$/i.test(norm(el.innerText));
          });
          const headingText = Array.from(document.querySelectorAll('h1, h2, [role="heading"]'))
            .filter(isVisible)
            .slice(0, 8)
            .map((el) => norm(el.innerText))
            .join(" ");
          const hasOnboardingCue = /Terms\s*&\s*Data\s*Use|Get\s*started|Welcome\s+to\s+Antigravity|what\s+best\s+describes/i.test(headingText);
          const hasOnboardingNext = !targetDialog && !hasSettingsTrigger && (hasNextButton || hasOnboardingCue);

          let pageErrorHint = null;
          if (navigator.onLine === false) {
            pageErrorHint = "offline";
          } else if (/Something went wrong|Unable to load|Failed to load|No internet|You are offline/i.test(headingText)) {
            pageErrorHint = "page_error";
          }

          const obsState = window.__volairQuotaRefreshState || null;
          const refreshObserverSawBusy = Boolean(obsState && obsState.sawBusy);
          const refreshObserverSawCleared = Boolean(obsState && obsState.sawCleared);
          const refreshObserverSawRestored = Boolean(obsState && obsState.sawRestored);

          return JSON.stringify({
            url: String(location.origin + (location.pathname || "/")),
            wrongOrigin: false,
            accountAriaLabel,
            hasOnboardingNext,
            remoteControlOnly: !targetDialog && !hasSettingsTrigger && /Remote Control Instances/i.test(headingText),
            hasDialog: Boolean(targetDialog),
            hasModelsHeading,
            hasRefreshButton,
            refreshButtonDisabled,
            refreshButtonSpinning,
            refreshObserverSawBusy,
            refreshObserverSawCleared,
            refreshObserverSawRestored,
            dialogLines,
            pageErrorHint
          });
        })()
        """#

    static let openSettingsScript: String = #"""
        (() => {
          if (location.origin !== "https://antigravity.google.com") return "WRONG_ORIGIN";
          const isVisible = (el) => {
            if (!el) return false;
            const style = window.getComputedStyle(el);
            if (!style || style.display === "none" || style.visibility === "hidden" || style.opacity === "0") return false;
            const rect = el.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0;
          };
          const norm = (s) => String(s || "").replace(/\s+/g, " ").trim();
          const candidates = Array.from(document.querySelectorAll('button, a, [role="button"], [role="menuitem"]'));
          const target = candidates.find((el) => {
            if (!isVisible(el)) return false;
            const label = norm(el.getAttribute("aria-label"));
            const text = norm(el.innerText);
            return /^Settings$/i.test(label) || /^Settings$/i.test(text);
          });
          if (!target) return "NOT_FOUND";
          target.click();
          return "CLICKED";
        })()
        """#

    static let openModelsTabScript: String = #"""
        (() => {
          if (location.origin !== "https://antigravity.google.com") return "WRONG_ORIGIN";
          const isVisible = (el) => {
            if (!el) return false;
            const style = window.getComputedStyle(el);
            if (!style || style.display === "none" || style.visibility === "hidden" || style.opacity === "0") return false;
            const rect = el.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0;
          };
          const norm = (s) => String(s || "").replace(/\s+/g, " ").trim();
          const dialogs = Array.from(document.querySelectorAll('[role="dialog"]')).filter(isVisible);
          const dialog = dialogs[dialogs.length - 1];
          if (!dialog) return "NO_DIALOG";
          const candidates = Array.from(dialog.querySelectorAll('button, a, [role="tab"], [role="menuitem"], [role="button"]'));
          const target = candidates.find((el) => {
            if (!isVisible(el)) return false;
            const label = norm(el.getAttribute("aria-label"));
            const text = norm(el.innerText);
            return /^Models$/i.test(text) || /^Models$/i.test(label) || /^Models\s*&\s*Usage$/i.test(text);
          });
          if (!target) return "NOT_FOUND";
          target.click();
          return "CLICKED";
        })()
        """#

    /// 点击前在当前 [role="dialog"] 上安装有界 scoped MutationObserver，捕获异步 disabled/spin、读数消失与恢复过程。
    static let clickRefreshScript: String = #"""
        (() => {
          if (location.origin !== "https://antigravity.google.com") {
            return JSON.stringify({ wrongOrigin: true, clicked: false, disabledNow: false, spinningNow: false });
          }
          const isVisible = (el) => {
            if (!el) return false;
            const style = window.getComputedStyle(el);
            if (!style || style.display === "none" || style.visibility === "hidden" || style.opacity === "0") return false;
            const rect = el.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0;
          };
          const dialogs = Array.from(document.querySelectorAll('[role="dialog"]')).filter(isVisible);
          let targetDialog = null;
          let btn = null;
          for (const d of dialogs) {
            const candidate = d.querySelector('button[aria-label="Refresh quota and credits data"]');
            if (candidate && isVisible(candidate)) { targetDialog = d; btn = candidate; break; }
          }
          if (!targetDialog || !btn) {
            return JSON.stringify({ wrongOrigin: false, clicked: false, disabledNow: false, spinningNow: false });
          }

          if (window.__volairQuotaObserver) {
            try { window.__volairQuotaObserver.disconnect(); } catch (_) {}
            window.__volairQuotaObserver = null;
          }
          if (window.__volairQuotaObserverTimer) {
            clearTimeout(window.__volairQuotaObserverTimer);
            window.__volairQuotaObserverTimer = null;
          }

          const checkBusy = () => {
            const currentBtn = targetDialog.querySelector('button[aria-label="Refresh quota and credits data"]');
            if (!currentBtn) return { disabled: false, spinning: false };
            const disabled = Boolean(currentBtn.disabled || currentBtn.getAttribute("aria-disabled") === "true");
            const nodes = [currentBtn, ...Array.from(currentBtn.querySelectorAll("svg, span, div, i"))];
            const spinning = currentBtn.getAttribute("aria-busy") === "true"
              || Boolean(currentBtn.querySelector('[role="progressbar"]'))
              || nodes.some((n) => {
                const cls = typeof n.className === "string" ? n.className : (n.getAttribute("class") || "");
                if (/spin|loading|rotate/i.test(cls)) return true;
                const st = window.getComputedStyle(n);
                return Boolean(st && st.animationName && st.animationName !== "none" && st.animationPlayState === "running");
              });
            return { disabled, spinning };
          };

          const countPercentLines = () => {
            const lines = String(targetDialog.innerText || "").split(/\r?\n/).map((s) => s.trim());
            let count = 0;
            for (const line of lines) {
              if (/^\d+(?:\.\d+)?%$/.test(line)) count += 1;
            }
            return count;
          };

          const initialPercentCount = countPercentLines();
          const state = { sawBusy: false, sawCleared: false, sawRestored: false };
          window.__volairQuotaRefreshState = state;

          const sample = () => {
            const busy = checkBusy();
            const pctCount = countPercentLines();
            if (busy.disabled || busy.spinning) state.sawBusy = true;
            if (initialPercentCount > 0 && pctCount === 0) state.sawCleared = true;
            if ((state.sawBusy || state.sawCleared) && !busy.disabled && !busy.spinning && pctCount > 0) {
              state.sawRestored = true;
            }
          };

          const observer = new MutationObserver(sample);
          observer.observe(targetDialog, {
            subtree: true,
            childList: true,
            characterData: true,
            attributes: true,
            attributeFilter: ["disabled", "aria-disabled", "aria-busy", "class"]
          });
          window.__volairQuotaObserver = observer;
          window.__volairQuotaObserverTimer = setTimeout(() => {
            if (window.__volairQuotaObserver === observer) {
              try { observer.disconnect(); } catch (_) {}
              window.__volairQuotaObserver = null;
            }
            window.__volairQuotaObserverTimer = null;
          }, 25000);

          btn.click();
          sample();
          const nowBusy = checkBusy();
          return JSON.stringify({
            wrongOrigin: false,
            clicked: true,
            disabledNow: nowBusy.disabled,
            spinningNow: nowBusy.spinning
          });
        })()
        """#

    static let cleanupRefreshObserverScript: String = #"""
        (() => {
          if (location.origin !== "https://antigravity.google.com") return "WRONG_ORIGIN";
          if (window.__volairQuotaObserver) {
            try { window.__volairQuotaObserver.disconnect(); } catch (_) {}
            window.__volairQuotaObserver = null;
          }
          if (window.__volairQuotaObserverTimer) {
            clearTimeout(window.__volairQuotaObserverTimer);
            window.__volairQuotaObserverTimer = null;
          }
          try { delete window.__volairQuotaRefreshState; } catch (_) { window.__volairQuotaRefreshState = null; }
          return "CLEANED";
        })()
        """#
}

// MARK: - 原生 macOS Apple Events 浏览器通道（Google Chrome / ego lite）

struct AppleEventsAntigravityBrowserTransport: AntigravityBrowserTransport {
    typealias RunProcess = @Sendable (URL, [String], [String: String]?, TimeInterval?) async throws -> LocalToolResult
    typealias ResolveAppURL = @Sendable (String) -> URL?
    typealias CheckRunning = @Sendable (String) async -> Bool

    private static let osascriptURL = URL(fileURLWithPath: "/usr/bin/osascript")
    private static let lsappinfoURL = URL(fileURLWithPath: "/usr/bin/lsappinfo")
    private static let defaultCommandTimeout: TimeInterval = 10
    private static let runningProbeTimeout: TimeInterval = 2

    private let runProcess: RunProcess
    private let resolveAppURL: ResolveAppURL
    private let checkRunning: CheckRunning

    init(
        runProcess: @escaping RunProcess = LocalToolProcess.run,
        resolveAppURL: @escaping ResolveAppURL = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
        checkRunning: @escaping CheckRunning = { await Self.defaultIsBrowserRunning(bundleIdentifier: $0) }
    ) {
        self.runProcess = runProcess
        self.resolveAppURL = resolveAppURL
        self.checkRunning = checkRunning
    }

    static func defaultIsBrowserRunning(
        bundleIdentifier: String,
        nsRunningCheck: @Sendable (String) -> Bool = {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        },
        runProcess: RunProcess = LocalToolProcess.run
    ) async -> Bool {
        if nsRunningCheck(bundleIdentifier) {
            return true
        }
        // NSRunningApplication 在部分 Chromium 变体（如 ego lite）下偶发返回空；
        // 用不主动启动应用的 AppleScript "application id ... is running" 与 lsappinfo 做有界只读回退。
        if let appleScriptResult = try? await runProcess(
            osascriptURL,
            ["-e", Self.isRunningScript, "--", bundleIdentifier],
            nil,
            runningProbeTimeout
        ), appleScriptResult.status == 0,
            appleScriptResult.output.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true"
        {
            return true
        }
        if let lsappResult = try? await runProcess(
            lsappinfoURL,
            ["find", "bundleid=\(bundleIdentifier)"],
            nil,
            runningProbeTimeout
        ), lsappResult.status == 0, lsappResult.output.contains("ASN:") {
            return true
        }
        return false
    }

    func isInstalled(_ browser: AntigravityBrowser) -> Bool {
        resolveAppURL(browser.bundleIdentifier) != nil
    }

    func isRunning(_ browser: AntigravityBrowser) async -> Bool {
        await checkRunning(browser.bundleIdentifier)
    }

    func activeTabURL(in browser: AntigravityBrowser) async throws -> String? {
        let termsBrowser = try resolveTermsBrowser(preferred: browser)
        let script = Self.activeTabURLScript(termsBrowser: termsBrowser)
        let output = try await executeAppleScript(script, arguments: [browser.bundleIdentifier], browser: browser)
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func createDedicatedTab(url: URL, in browser: AntigravityBrowser) async throws -> AntigravityDedicatedTab {
        let signingIn = url == AntigravityOfficialOrigin.signInURL
        guard signingIn || AntigravityOfficialOrigin.isAllowed(url) else {
            throw AntigravityWebQuotaError.notOfficialPage
        }
        let termsBrowser = try resolveTermsBrowser(preferred: browser)
        let script = Self.createDedicatedTabScript(termsBrowser: termsBrowser)
        let output = try await executeAppleScript(
            script, arguments: [browser.bundleIdentifier, url.absoluteString, signingIn ? "login" : "quota"],
            browser: browser)
        guard let tab = Self.parseDedicatedTabOutput(output) else {
            throw AntigravityWebQuotaError.unavailable
        }
        return tab
    }

    func closeDedicatedTab(_ tab: AntigravityDedicatedTab, in browser: AntigravityBrowser, onlyIfOfficial: Bool) async {
        guard let termsBrowser = try? resolveTermsBrowser(preferred: browser) else { return }
        let script = Self.closeDedicatedTabScript(termsBrowser: termsBrowser)
        _ = try? await executeAppleScript(
            script,
            arguments: [browser.bundleIdentifier, tab.windowID, tab.tabID, onlyIfOfficial ? "official" : "any"],
            browser: browser)
    }

    func tabURL(for tab: AntigravityDedicatedTab, in browser: AntigravityBrowser) async throws -> String? {
        let termsBrowser = try resolveTermsBrowser(preferred: browser)
        let script = Self.dedicatedTabURLScript(termsBrowser: termsBrowser)
        let output = try await executeAppleScript(
            script,
            arguments: [browser.bundleIdentifier, tab.windowID, tab.tabID],
            browser: browser)
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func runBoundedDOMScript(
        _ script: String, tab: AntigravityDedicatedTab?, in browser: AntigravityBrowser
    ) async throws -> String {
        let termsBrowser = try resolveTermsBrowser(preferred: browser)
        let appleScript = Self.runJSScript(termsBrowser: termsBrowser)
        let wid = tab?.windowID ?? ""
        let tid = tab?.tabID ?? ""
        return try await executeAppleScript(
            appleScript,
            arguments: [browser.bundleIdentifier, wid, tid, script],
            browser: browser)
    }

    private func resolveTermsBrowser(preferred: AntigravityBrowser) throws -> AntigravityBrowser {
        if isInstalled(preferred) { return preferred }
        if let fallback = AntigravityBrowser.allCases.first(where: { isInstalled($0) }) {
            return fallback
        }
        throw AntigravityWebQuotaError.browserNotInstalled(preferred)
    }

    static func parseDedicatedTabOutput(_ output: String) -> AntigravityDedicatedTab? {
        let parts = output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard parts.count == 2 else { return nil }
        return AntigravityDedicatedTab(windowID: parts[0], tabID: parts[1])
    }

    private func executeAppleScript(
        _ script: String,
        arguments: [String],
        browser: AntigravityBrowser
    ) async throws -> String {
        try Task.checkCancellation()
        var args = ["-e", script, "--"]
        args.append(contentsOf: arguments)
        let result: LocalToolResult
        do {
            result = try await runProcess(Self.osascriptURL, args, nil, Self.defaultCommandTimeout)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AntigravityWebQuotaError.unavailable
        }
        try Task.checkCancellation()
        guard result.status == 0 else {
            throw Self.classifyAppleScriptError(output: result.output, browser: browser)
        }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func classifyAppleScriptError(output: String, browser: AntigravityBrowser) -> AntigravityWebQuotaError {
        let lowered = output.lowercased()
        if lowered.contains("volair_signin_redirect") {
            return .signedOut
        }
        if lowered.contains("volair_wrong_origin") {
            return .notOfficialPage
        }
        if lowered.contains("volair_no_window") || lowered.contains("volair_tab_closed") {
            return .notOfficialPage
        }
        if lowered.contains("-1743")
            || lowered.contains("not authorized to send apple events")
            || lowered.contains("not permitted to send apple events")
            || lowered.contains("not authorised to send apple events")
        {
            return .automationPermissionDenied(browser)
        }
        if lowered.contains("allow javascript from apple events")
            || lowered.contains("javascript through applescript is turned off")
            || lowered.contains("executing javascript through applescript is turned off")
            || lowered.contains("apple 事件中的 javascript")
            || lowered.contains("apple 事件的 javascript")
        {
            return .appleEventsJavaScriptDisabled(browser)
        }
        if lowered.contains("application isn’t running")
            || lowered.contains("application isn't running")
            || lowered.contains("-600")
        {
            return .browserNotRunning(browser)
        }
        if lowered.contains("can’t get application id") || lowered.contains("can't get application id")
            || lowered.contains("-10814")
        {
            return .browserNotInstalled(browser)
        }
        return .unavailable
    }

    // MARK: - 使用 using terms from 的 Chromium AppleScript 模板（window id / tab id 均为 text，绝不误关其他 tab）

    static func allScriptTemplates(termsBrowser: AntigravityBrowser) -> [String] {
        [
            isRunningScript,
            activeTabURLScript(termsBrowser: termsBrowser),
            createDedicatedTabScript(termsBrowser: termsBrowser),
            closeDedicatedTabScript(termsBrowser: termsBrowser),
            dedicatedTabURLScript(termsBrowser: termsBrowser),
            runJSScript(termsBrowser: termsBrowser),
        ]
    }

    static let isRunningScript = """
        on run argv
            set bid to item 1 of argv
            return (application id bid is running) as text
        end run
        """

    static func activeTabURLScript(termsBrowser: AntigravityBrowser) -> String {
        let termsID = termsBrowser.bundleIdentifier
        return """
            on run argv
                set bid to item 1 of argv
                using terms from application id "\(termsID)"
                    tell application id bid
                        if (count of windows) is 0 then return ""
                        return URL of active tab of front window
                    end tell
                end using terms from
            end run
            """
    }

    static func createDedicatedTabScript(termsBrowser: AntigravityBrowser) -> String {
        let termsID = termsBrowser.bundleIdentifier
        return """
            on run argv
                set bid to item 1 of argv
                set targetURL to item 2 of argv
                using terms from application id "\(termsID)"
                    tell application id bid
                        if (item 3 of argv) is "login" then activate
                        set w to make new window
                        set t to active tab of w
                        set URL of t to targetURL
                        return ((id of w) as text) & linefeed & ((id of t) as text)
                    end tell
                end using terms from
            end run
            """
    }

    static func closeDedicatedTabScript(termsBrowser: AntigravityBrowser) -> String {
        let termsID = termsBrowser.bundleIdentifier
        return """
            on run argv
                set bid to item 1 of argv
                set wid to item 2 of argv
                set tid to item 3 of argv
                using terms from application id "\(termsID)"
                    tell application id bid
                        repeat with w in windows
                            if ((id of w) as text) is wid then
                                repeat with t in tabs of w
                                    if ((id of t) as text) is tid then
                                        if (item 4 of argv) is "official" then
                                            set addressText to URL of t
                                            if addressText does not start with "https://antigravity.google.com/" and addressText does not start with "https://antigravity.google.com:443/" then return ""
                                        end if
                                        close t
                                        return "CLOSED"
                                    end if
                                end repeat
                                exit repeat
                            end if
                        end repeat
                        return ""
                    end tell
                end using terms from
            end run
            """
    }

    static func dedicatedTabURLScript(termsBrowser: AntigravityBrowser) -> String {
        let termsID = termsBrowser.bundleIdentifier
        return """
            on run argv
                set bid to item 1 of argv
                set wid to item 2 of argv
                set tid to item 3 of argv
                using terms from application id "\(termsID)"
                    tell application id bid
                        repeat with w in windows
                            if ((id of w) as text) is wid then
                                repeat with t in tabs of w
                                    if ((id of t) as text) is tid then
                                        set addressText to URL of t
                                        if addressText starts with "https://accounts.google.com/" then return "https://accounts.google.com/"
                                        if addressText starts with "https://accounts.youtube.com/" then return "https://accounts.youtube.com/"
                                        if addressText starts with "https://antigravity.google.com/" or addressText starts with "https://antigravity.google.com:443/" then return addressText
                                        if addressText is "about:blank" or addressText starts with "chrome://newtab" or addressText starts with "chrome-extension://" then return "about:blank"
                                        return "external"
                                    end if
                                end repeat
                                exit repeat
                            end if
                        end repeat
                        return ""
                    end tell
                end using terms from
            end run
            """
    }

    static func runJSScript(termsBrowser: AntigravityBrowser) -> String {
        let termsID = termsBrowser.bundleIdentifier
        return """
            on run argv
                set bid to item 1 of argv
                set wid to item 2 of argv
                set tid to item 3 of argv
                set jsCode to item 4 of argv
                using terms from application id "\(termsID)"
                    tell application id bid
                        set targetTab to missing value
                        if wid is "" then
                            if (count of windows) is 0 then error "VOLAIR_NO_WINDOW"
                            set targetTab to active tab of front window
                        else
                            repeat with w in windows
                                if ((id of w) as text) is wid then
                                    repeat with t in tabs of w
                                        if ((id of t) as text) is tid then
                                            set targetTab to t
                                            exit repeat
                                        end if
                                    end repeat
                                    exit repeat
                                end if
                            end repeat
                            if targetTab is missing value then error "VOLAIR_TAB_CLOSED"
                        end if
                        set currentURL to URL of targetTab
                        if currentURL starts with "https://accounts.google.com" or currentURL starts with "https://accounts.youtube.com" then
                            error "VOLAIR_SIGNIN_REDIRECT"
                        end if
                        if currentURL is not "https://antigravity.google.com" and currentURL does not start with "https://antigravity.google.com/" and currentURL does not start with "https://antigravity.google.com?" and currentURL does not start with "https://antigravity.google.com#" then
                            error "VOLAIR_WRONG_ORIGIN"
                        end if
                        return execute targetTab javascript jsCode
                    end tell
                end using terms from
            end run
            """
    }
}
