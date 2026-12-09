// [INPUT]: 离线注入的假浏览器通道（不启动真实 Chrome/ego lite）、模拟官方网页状态序列与 osacompile 语法检查。
// [OUTPUT]: 绑定当前页、专用标签页隔离刷新、初始瞬态 origin 探测、持续 busy/缺组/缺窗口拒收、isRunning 回退与 AppleScript 编译验证。
// [POS]: VorsmateCoreTests 的原生网页额度客户端隔离测试，绝不触碰真实浏览器或用户账号。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import Foundation
import Testing
import VorsmateCore

@testable import VorsmateSystem

private final class FakeBrowserTransport: AntigravityBrowserTransport, @unchecked Sendable {
    private let lock = NSLock()
    var installedBrowsers: Set<AntigravityBrowser> = [.chrome, .egoLite]
    var runningBrowsers: Set<AntigravityBrowser> = [.chrome, .egoLite]
    var activeURL: String?
    var dedicatedTabURLs: [String?] = []
    var originProbeResponses: [String] = ["OFFICIAL"]
    var inspectSequence: [AntigravityWebPageInspection] = []
    var openSettingsResponses: [String] = ["CLICKED"]
    var openModelsResponses: [String] = ["CLICKED"]
    var clickResult = AntigravityWebClickRefreshResult(clicked: true, disabledNow: false, spinningNow: false)
    var scriptError: Error?

    private(set) var createdTabURLs: [URL] = []
    private(set) var closedTabs: [AntigravityDedicatedTab] = []
    private(set) var executedScriptCount = 0
    private(set) var originProbeCount = 0
    private(set) var inspectCount = 0
    private(set) var openSettingsAttempts = 0
    private(set) var openModelsAttempts = 0
    private(set) var refreshClicks = 0
    private(set) var observerCleanups = 0

    func isInstalled(_ browser: AntigravityBrowser) -> Bool {
        lock.withLock { installedBrowsers.contains(browser) }
    }

    func isRunning(_ browser: AntigravityBrowser) async -> Bool {
        lock.withLock { runningBrowsers.contains(browser) }
    }

    func activeTabURL(in browser: AntigravityBrowser) async throws -> String? {
        lock.withLock { activeURL }
    }

    func createDedicatedTab(url: URL, in browser: AntigravityBrowser) async throws -> AntigravityDedicatedTab {
        lock.withLock {
            createdTabURLs.append(url)
            let n = createdTabURLs.count
            return AntigravityDedicatedTab(windowID: "win-text-\(n)", tabID: "tab-text-\(n)")
        }
    }

    func closeDedicatedTab(_ tab: AntigravityDedicatedTab, in browser: AntigravityBrowser, onlyIfOfficial: Bool) async {
        lock.withLock { closedTabs.append(tab) }
    }

    func tabURL(for tab: AntigravityDedicatedTab, in browser: AntigravityBrowser) async throws -> String? {
        lock.withLock {
            guard !dedicatedTabURLs.isEmpty else { return nil }
            if dedicatedTabURLs.count == 1 { return dedicatedTabURLs[0] }
            return dedicatedTabURLs.removeFirst()
        }
    }

    func runBoundedDOMScript(
        _ script: String, tab: AntigravityDedicatedTab?, in browser: AntigravityBrowser
    ) async throws -> String {
        let error: Error? = lock.withLock {
            executedScriptCount += 1
            return scriptError
        }
        if let error { throw error }

        if script == AntigravityWebQuotaClient.probeOriginScript {
            return lock.withLock {
                originProbeCount += 1
                if originProbeResponses.count == 1 { return originProbeResponses[0] }
                return originProbeResponses.removeFirst()
            }
        }
        if script == AntigravityWebQuotaClient.openSettingsScript {
            return lock.withLock {
                openSettingsAttempts += 1
                if openSettingsResponses.count == 1 { return openSettingsResponses[0] }
                return openSettingsResponses.removeFirst()
            }
        }
        if script == AntigravityWebQuotaClient.openModelsTabScript {
            return lock.withLock {
                openModelsAttempts += 1
                if openModelsResponses.count == 1 { return openModelsResponses[0] }
                return openModelsResponses.removeFirst()
            }
        }
        if script == AntigravityWebQuotaClient.cleanupRefreshObserverScript {
            lock.withLock { observerCleanups += 1 }
            return "CLEANED"
        }
        if script == AntigravityWebQuotaClient.clickRefreshScript {
            let result = lock.withLock {
                refreshClicks += 1
                return clickResult
            }
            return String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        }
        let inspection: AntigravityWebPageInspection = lock.withLock {
            inspectCount += 1
            guard !inspectSequence.isEmpty else {
                return AntigravityWebPageInspection(url: "https://antigravity.google.com/")
            }
            if inspectSequence.count == 1 { return inspectSequence[0] }
            return inspectSequence.removeFirst()
        }
        return String(decoding: try JSONEncoder().encode(inspection), as: UTF8.self)
    }
}

private final class VirtualClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_796_800_000)) {
        self.current = start
    }

    func now() -> Date {
        lock.withLock { current }
    }

    func advance(by seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }
}

private let sampleFourBucketLines: [String] = [
    "Models & Usage",
    "Model Quota",
    "Gemini Models",
    "Weekly Limit Remaining",
    "Resets in 5 days",
    "100%",
    "Five Hour Limit Remaining",
    "Resets in 2 hours",
    "62%",
    "Claude and GPT models",
    "Weekly Limit Remaining",
    "Resets Dec 18",
    "0%",
    "Five Hour Limit Remaining",
    "71%",
]

@Test("绑定当前页严格校验官方来源与真实 DOM URL，非官方页不执行 JS，欢迎页绝不代同意")
func bindCurrentPageStrictOriginOnboardingAndNoFallbackURL() async throws {
    let transport = FakeBrowserTransport()
    let client = AntigravityWebQuotaClient(transport: transport, sleep: { _ in })

    // 1. 非官方页立即拒绝且不执行任何 DOM 脚本。
    transport.activeURL = "https://example.com/antigravity"
    await #expect(throws: AntigravityWebQuotaError.notOfficialPage) {
        _ = try await client.bindCurrentPage(in: .chrome)
    }
    #expect(transport.executedScriptCount == 0)

    // 2. 跳转登录页明确报未登录。
    transport.activeURL = "https://accounts.google.com/v3/signin"
    await #expect(throws: AntigravityWebQuotaError.signedOut) {
        _ = try await client.bindCurrentPage(in: .chrome)
    }
    #expect(transport.executedScriptCount == 0)

    // 3. 浏览器活动 URL 合法，但 DOM 检查返回的真实 URL 非官方时，绝不用候选 URL 替代（不做重试）。
    transport.activeURL = "https://antigravity.google.com/u/1/"
    transport.inspectSequence = [
        AntigravityWebPageInspection(
            url: "",
            wrongOrigin: true,
            accountAriaLabel: "Google Account: User (spoof@example.com)")
    ]
    await #expect(throws: AntigravityWebQuotaError.notOfficialPage) {
        _ = try await client.bindCurrentPage(in: .egoLite)
    }
    #expect(transport.originProbeCount == 0)

    // 4. 停留在 Next 欢迎页明确提示用户手动完成首次设置。
    transport.activeURL = "https://antigravity.google.com/u/1/"
    transport.inspectSequence = [
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/1/",
            accountAriaLabel: "Google Account: New User (new@example.com)",
            hasOnboardingNext: true)
    ]
    await #expect(throws: AntigravityWebQuotaError.onboardingRequired) {
        _ = try await client.bindCurrentPage(in: .egoLite)
    }
    #expect(transport.openSettingsAttempts == 0)

    // 5. 正常已登录官方页提取真实完整 email 并规范化 /u/1/。
    transport.activeURL = "https://antigravity.google.com/u/1/remote?settingsOpen=true&settingsScreen=General"
    transport.inspectSequence = [
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/1/remote",
            accountAriaLabel: "Google Account: Test User\n(Second@Example.com)")
    ]
    let binding = try await client.bindCurrentPage(in: .egoLite)
    #expect(binding.email == "second@example.com")
    #expect(binding.browser == .egoLite)
    #expect(binding.routeURLString == "https://antigravity.google.com/u/1/")
    #expect(binding.slotIndex == 1)
}

@Test("单行刷新等待外层 official 但内层仍为瞬态新标签页的过渡，再走 Settings/Models 延迟出现与 Observer 异步刷新")
func refreshHandlesTransientInnerOriginDelayedControlsAsyncObserverAndCleanup() async throws {
    let transport = FakeBrowserTransport()
    let clock = VirtualClock()
    let client = AntigravityWebQuotaClient(
        transport: transport,
        pageLoadTimeout: 6,
        refreshTimeout: 6,
        now: { clock.now() },
        sleep: { _ in clock.advance(by: 0.25) })

    let binding = try #require(
        AntigravityWebAccountBinding(
            email: "second@example.com",
            browser: .egoLite,
            routeURLString: "https://antigravity.google.com/u/1/"))

    let staleLines = [
        "Models & Usage",
        "Model Quota",
        "Gemini Models",
        "Weekly Limit Remaining",
        "90%",
        "Five Hour Limit Remaining",
        "95%",
        "Claude and GPT models",
        "Weekly Limit Remaining",
        "80%",
        "Five Hour Limit Remaining",
        "85%",
    ]

    // 外层先短暂 about:blank，然后外层已经 official，但内层前两轮仍是 TRANSIENT（about:blank / Ego chrome-extension 新标签页）。
    transport.dedicatedTabURLs = [
        "about:blank",
        "https://antigravity.google.com/u/1/remote?settingsOpen=true&settingsScreen=General",
    ]
    transport.originProbeResponses = ["TRANSIENT", "TRANSIENT", "OFFICIAL"]
    transport.openSettingsResponses = ["NOT_FOUND", "CLICKED"]
    transport.openModelsResponses = ["NOT_FOUND", "CLICKED"]
    transport.clickResult = AntigravityWebClickRefreshResult(clicked: true, disabledNow: false, spinningNow: false)

    transport.inspectSequence = [
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/1/remote",
            accountAriaLabel: "Google Account: User B (second@example.com)",
            hasDialog: false),
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/1/remote",
            accountAriaLabel: "Google Account: User B (second@example.com)",
            hasDialog: false),
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/1/remote",
            accountAriaLabel: "Google Account: User B (second@example.com)",
            hasDialog: true),
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/1/remote",
            accountAriaLabel: "Google Account: User B (second@example.com)",
            hasDialog: true),
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/1/remote",
            accountAriaLabel: "Google Account: User B (second@example.com)",
            hasDialog: true,
            hasModelsHeading: true,
            hasRefreshButton: true,
            dialogLines: staleLines),
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/1/remote",
            accountAriaLabel: "Google Account: User B (second@example.com)",
            hasDialog: true,
            hasModelsHeading: true,
            hasRefreshButton: true,
            refreshButtonDisabled: false,
            refreshButtonSpinning: false,
            refreshObserverSawBusy: true,
            refreshObserverSawCleared: true,
            refreshObserverSawRestored: true,
            dialogLines: sampleFourBucketLines),
    ]

    let reading = try await client.refreshAccount(binding)
    #expect(reading.email == "second@example.com")
    #expect(reading.browser == .egoLite)
    #expect(reading.freshness == .live)
    #expect(reading.groups.count == 2)
    #expect(reading.groups[0].windows[0].remainingFraction == 1.0)
    #expect(reading.groups[1].windows[0].remainingFraction == 0.0)
    #expect(reading.groups[1].windows[0].isExhausted)
    #expect(transport.originProbeCount == 3)
    #expect(transport.openSettingsAttempts == 2)
    #expect(transport.openModelsAttempts == 2)
    #expect(transport.refreshClicks == 1)
    #expect(transport.observerCleanups == 1)
    #expect(transport.closedTabs == [AntigravityDedicatedTab(windowID: "win-text-1", tabID: "tab-text-1")])
}

@Test("在专用登录页等待官网身份，忽略其他活动标签与 Google 登录页")
func signInFollowsOnlyOwnedTab() async throws {
    let transport = FakeBrowserTransport()
    transport.activeURL = "https://antigravity.google.com/u/0/"
    let route = "https://antigravity.google.com/u/2/"
    transport.dedicatedTabURLs = ["about:blank", "https://accounts.google.com/", route]
    transport.inspectSequence = [
        .init(url: "https://antigravity.google.com/", accountAriaLabel: "Google Account: Previous (other@example.com)"),
        .init(url: route, accountAriaLabel: "Google Account: chosen (chosen@example.com)"),
    ]
    let clock = VirtualClock()
    let client = AntigravityWebQuotaClient(
        transport: transport, now: { clock.now() }, sleep: { _ in clock.advance(by: 1) })
    let account = try await client.signIn(in: .egoLite)
    #expect(transport.createdTabURLs == [AntigravityOfficialOrigin.signInURL])
    #expect(account.email == "chosen@example.com" && account.slotIndex == 2)
    #expect(transport.inspectCount == 3 && transport.closedTabs.count == 1)
}

@Test("用户关闭登录页立即结束，不读取其他标签页")
func cancelledSignInSkipsInspection() async throws {
    let transport = FakeBrowserTransport()
    transport.activeURL = "https://antigravity.google.com/u/1/"
    transport.dedicatedTabURLs = [nil]
    await #expect(throws: CancellationError.self) {
        try await AntigravityWebQuotaClient(transport: transport).signIn(in: .egoLite)
    }
    #expect(transport.inspectCount == 0 && transport.closedTabs.isEmpty)
}

@Test("官网只有远程控制时不产生额度读数")
func remoteControlOnlyHasNoQuota() async throws {
    let transport = FakeBrowserTransport()
    let route = "https://antigravity.google.com/u/2/"
    let source = try #require(
        AntigravityWebAccountBinding(email: "second@example.com", browser: .egoLite, routeURLString: route))
    transport.dedicatedTabURLs = [route]
    transport.inspectSequence = [
        .init(url: route, accountAriaLabel: "Google Account: Second (second@example.com)", remoteControlOnly: true)
    ]
    transport.openSettingsResponses = ["NOT_FOUND"]
    let clock = VirtualClock()
    let client = AntigravityWebQuotaClient(
        transport: transport, pageLoadTimeout: 1, now: { clock.now() }, sleep: { _ in clock.advance(by: 0.5) })
    await #expect(throws: AntigravityWebQuotaError.noWebQuota) { try await client.refreshAccount(source) }
    #expect(transport.refreshClicks == 0)
}

@Test("邮箱没有已知来源也能刷新，旧来源已关闭时使用另一个已登录会话")
func quotaWithoutBrowserBindingAndAfterBrowserChange() async throws {
    let account = try #require(AntigravityAccount(email: "second@example.com"))
    let old = try #require(
        AntigravityWebAccountBinding(
            email: account.email, browser: .chrome, routeURLString: "https://antigravity.google.com/u/0/"))
    for saved in [account, AntigravityAccount(source: old)] {
        let transport = FakeBrowserTransport()
        transport.runningBrowsers = [.egoLite]
        let route = "https://antigravity.google.com/u/2/"
        transport.activeURL = route
        transport.dedicatedTabURLs = [route]
        let visible = AntigravityWebPageInspection(
            url: route, accountAriaLabel: "Google Account: Second (second@example.com)",
            hasDialog: true, hasModelsHeading: true, hasRefreshButton: true,
            refreshObserverSawBusy: true, refreshObserverSawCleared: true,
            refreshObserverSawRestored: true, dialogLines: sampleFourBucketLines)
        transport.inspectSequence = [visible]
        let result = try await AntigravityWebQuotaClient(transport: transport).refreshQuota(for: saved)
        #expect(result.email == account.email)
        #expect(result.browser == .egoLite)
        #expect(transport.createdTabURLs.map(\.absoluteString) == [route])
        #expect(transport.closedTabs.count == 1)
    }
}

@Test("没有官网会话时返回可恢复的提示")
func quotaWithoutAvailableBrowserSession() async throws {
    let transport = FakeBrowserTransport()
    transport.runningBrowsers = []
    let account = try #require(AntigravityAccount(email: "second@example.com"))
    await #expect(throws: AntigravityWebQuotaError.accountSessionUnavailable) {
        try await AntigravityWebQuotaClient(transport: transport).refreshQuota(for: account)
    }
    #expect(transport.createdTabURLs.isEmpty)
}

@Test("一直 busy 且原百分比仍在直至超时绝不返回 live，必须抛 refreshNotConfirmed")
func refreshAlwaysBusyWithExistingPercentagesNeverReturnsLive() async throws {
    let binding = try #require(
        AntigravityWebAccountBinding(
            email: "target@example.com",
            browser: .egoLite,
            routeURLString: "https://antigravity.google.com/u/1/"))

    let transport = FakeBrowserTransport()
    let clock = VirtualClock()
    transport.dedicatedTabURLs = ["https://antigravity.google.com/u/1/remote"]
    transport.clickResult = AntigravityWebClickRefreshResult(clicked: true, disabledNow: true, spinningNow: true)
    transport.inspectSequence = [
        // 刷新前完整四项
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/1/remote",
            accountAriaLabel: "Google Account: Target (target@example.com)",
            hasDialog: true,
            hasModelsHeading: true,
            hasRefreshButton: true,
            dialogLines: sampleFourBucketLines),
        // 点击刷新后一直处于 disabled=true/spinning=true，原四项百分比仍在直至超时
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/1/remote",
            accountAriaLabel: "Google Account: Target (target@example.com)",
            hasDialog: true,
            hasModelsHeading: true,
            hasRefreshButton: true,
            refreshButtonDisabled: true,
            refreshButtonSpinning: true,
            refreshObserverSawBusy: true,
            dialogLines: sampleFourBucketLines),
    ]

    let client = AntigravityWebQuotaClient(
        transport: transport,
        refreshTimeout: 1.0,
        now: { clock.now() },
        sleep: { _ in clock.advance(by: 0.5) })

    await #expect(throws: AntigravityWebQuotaError.refreshNotConfirmed) {
        _ = try await client.refreshAccount(binding)
    }
    #expect(transport.observerCleanups == 1)
    #expect(transport.closedTabs.count == 1)
}

@Test("刷新后缺组或缺窗口（少于完整四项）绝不返回 live，必须抛 missingQuotaReadings")
func refreshRejectsMissingGroupOrMissingWindowAfterTransition() async throws {
    let binding = try #require(
        AntigravityWebAccountBinding(
            email: "target@example.com",
            browser: .chrome,
            routeURLString: "https://antigravity.google.com/u/0/"))

    // 1. 缺组：只有 Gemini Models 2 项，缺少 Claude and GPT models
    let missingGroupTransport = FakeBrowserTransport()
    let clock1 = VirtualClock()
    missingGroupTransport.dedicatedTabURLs = ["https://antigravity.google.com/u/0/remote"]
    missingGroupTransport.inspectSequence = [
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/0/remote",
            accountAriaLabel: "Google Account: Target (target@example.com)",
            hasDialog: true,
            hasModelsHeading: true,
            hasRefreshButton: true,
            dialogLines: sampleFourBucketLines),
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/0/remote",
            accountAriaLabel: "Google Account: Target (target@example.com)",
            hasDialog: true,
            hasModelsHeading: true,
            hasRefreshButton: true,
            refreshObserverSawBusy: true,
            refreshObserverSawCleared: true,
            dialogLines: [
                "Models & Usage",
                "Model Quota",
                "Gemini Models",
                "Weekly Limit Remaining",
                "80%",
                "Five Hour Limit Remaining",
                "60%",
            ]),
    ]
    let client1 = AntigravityWebQuotaClient(
        transport: missingGroupTransport,
        refreshTimeout: 1.0,
        now: { clock1.now() },
        sleep: { _ in clock1.advance(by: 0.5) })
    await #expect(throws: AntigravityWebQuotaError.missingQuotaReadings) {
        _ = try await client1.refreshAccount(binding)
    }
    #expect(missingGroupTransport.closedTabs.count == 1)

    // 2. 缺窗口：两组都在，但 Claude and GPT models 缺少 Five Hour Limit Remaining（只有 3 项）
    let missingWindowTransport = FakeBrowserTransport()
    let clock2 = VirtualClock()
    missingWindowTransport.dedicatedTabURLs = ["https://antigravity.google.com/u/0/remote"]
    missingWindowTransport.inspectSequence = [
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/0/remote",
            accountAriaLabel: "Google Account: Target (target@example.com)",
            hasDialog: true,
            hasModelsHeading: true,
            hasRefreshButton: true,
            dialogLines: sampleFourBucketLines),
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/0/remote",
            accountAriaLabel: "Google Account: Target (target@example.com)",
            hasDialog: true,
            hasModelsHeading: true,
            hasRefreshButton: true,
            refreshObserverSawBusy: true,
            refreshObserverSawCleared: true,
            dialogLines: [
                "Models & Usage",
                "Model Quota",
                "Gemini Models",
                "Weekly Limit Remaining",
                "80%",
                "Five Hour Limit Remaining",
                "60%",
                "Claude and GPT models",
                "Weekly Limit Remaining",
                "0%",
            ]),
    ]
    let client2 = AntigravityWebQuotaClient(
        transport: missingWindowTransport,
        refreshTimeout: 1.0,
        now: { clock2.now() },
        sleep: { _ in clock2.advance(by: 0.5) })
    await #expect(throws: AntigravityWebQuotaError.missingQuotaReadings) {
        _ = try await client2.refreshAccount(binding)
    }
    #expect(missingWindowTransport.closedTabs.count == 1)
}

@Test("槽位换序、外域跳转、内层非瞬态非官方与静态旧缓存均拒绝并清理己方标签页")
func refreshRejectsMismatchExternalRedirectInnerOtherAndStaticCache() async throws {
    let binding = try #require(
        AntigravityWebAccountBinding(
            email: "target@example.com",
            browser: .chrome,
            routeURLString: "https://antigravity.google.com/u/1/"))

    // 1. 槽位换序：实际打开的是 another@example.com
    let mismatchTransport = FakeBrowserTransport()
    mismatchTransport.dedicatedTabURLs = ["https://antigravity.google.com/u/1/remote"]
    mismatchTransport.inspectSequence = [
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/1/remote",
            accountAriaLabel: "Google Account: Other (another@example.com)")
    ]
    let mismatchClient = AntigravityWebQuotaClient(transport: mismatchTransport, sleep: { _ in })
    await #expect(throws: AntigravityWebQuotaError.accountMismatch) {
        _ = try await mismatchClient.refreshAccount(binding)
    }
    #expect(mismatchTransport.closedTabs.count == 1)

    // 2. 新标签页外层跳到非官方外域：立即拒绝且不执行任何 DOM 脚本。
    let externalTransport = FakeBrowserTransport()
    externalTransport.dedicatedTabURLs = ["https://example.org/phish"]
    let externalClient = AntigravityWebQuotaClient(transport: externalTransport, sleep: { _ in })
    await #expect(throws: AntigravityWebQuotaError.notOfficialPage) {
        _ = try await externalClient.refreshAccount(binding)
    }
    #expect(externalTransport.executedScriptCount == 0)
    #expect(externalTransport.closedTabs.count == 1)

    // 3. 外层已官方但内层探测返回 OTHER（非瞬态外域）：立即拒绝且不读 DOM。
    let innerOtherTransport = FakeBrowserTransport()
    innerOtherTransport.dedicatedTabURLs = ["https://antigravity.google.com/u/1/remote"]
    innerOtherTransport.originProbeResponses = ["OTHER"]
    let innerOtherClient = AntigravityWebQuotaClient(transport: innerOtherTransport, sleep: { _ in })
    await #expect(throws: AntigravityWebQuotaError.notOfficialPage) {
        _ = try await innerOtherClient.refreshAccount(binding)
    }
    #expect(innerOtherTransport.inspectCount == 0)
    #expect(innerOtherTransport.closedTabs.count == 1)

    // 4. 点击刷新后既未见 busy 也未见 observer 过渡或读数清空（静态旧缓存）
    let staticTransport = FakeBrowserTransport()
    let staticClock = VirtualClock()
    staticTransport.clickResult = AntigravityWebClickRefreshResult(
        clicked: true, disabledNow: false, spinningNow: false)
    staticTransport.dedicatedTabURLs = ["https://antigravity.google.com/u/1/remote"]
    staticTransport.inspectSequence = [
        AntigravityWebPageInspection(
            url: "https://antigravity.google.com/u/1/remote",
            accountAriaLabel: "Google Account: Target (target@example.com)",
            hasDialog: true,
            hasModelsHeading: true,
            hasRefreshButton: true,
            dialogLines: sampleFourBucketLines)
    ]
    let staticClient = AntigravityWebQuotaClient(
        transport: staticTransport,
        refreshTimeout: 1.0,
        now: { staticClock.now() },
        sleep: { _ in staticClock.advance(by: 0.5) })
    await #expect(throws: AntigravityWebQuotaError.refreshNotConfirmed) {
        _ = try await staticClient.refreshAccount(binding)
    }
    #expect(staticTransport.observerCleanups == 1)
    #expect(staticTransport.closedTabs.count == 1)
}

@Test("isRunning 回退链在 NSRunningApplication 偶发为空时通过 AppleScript 与 lsappinfo 正确识别运行态")
func isRunningFallbackHandlesNSRunningApplicationMiss() async {
    let viaAppleScript = await AppleEventsAntigravityBrowserTransport.defaultIsBrowserRunning(
        bundleIdentifier: AntigravityBrowser.egoLite.bundleIdentifier,
        nsRunningCheck: { _ in false },
        runProcess: { executable, arguments, _, _ in
            if executable.lastPathComponent == "osascript" {
                #expect(arguments.last == AntigravityBrowser.egoLite.bundleIdentifier)
                return LocalToolResult(status: 0, output: "true\n")
            }
            Issue.record("AppleScript 已确认运行时不应再调用 lsappinfo")
            return LocalToolResult(status: 1, output: "")
        })
    #expect(viaAppleScript)

    let viaLsappinfo = await AppleEventsAntigravityBrowserTransport.defaultIsBrowserRunning(
        bundleIdentifier: AntigravityBrowser.egoLite.bundleIdentifier,
        nsRunningCheck: { _ in false },
        runProcess: { executable, arguments, _, _ in
            if executable.lastPathComponent == "osascript" {
                return LocalToolResult(status: 0, output: "false\n")
            }
            #expect(executable.lastPathComponent == "lsappinfo")
            #expect(arguments == ["find", "bundleid=com.citrolabs.ego.lite"])
            return LocalToolResult(status: 0, output: "ASN:0x0-0x12345:\n")
        })
    #expect(viaLsappinfo)

    let notRunning = await AppleEventsAntigravityBrowserTransport.defaultIsBrowserRunning(
        bundleIdentifier: AntigravityBrowser.egoLite.bundleIdentifier,
        nsRunningCheck: { _ in false },
        runProcess: { _, _, _, _ in
            LocalToolResult(status: 0, output: "false\n")
        })
    #expect(!notRunning)
}

@Test("Apple Events 错误分类、脱敏契约与有界 DOM 脚本安全不变量")
func appleScriptErrorsRedactionAndScriptSafetyInvariants() {
    #expect(
        AppleEventsAntigravityBrowserTransport.parseDedicatedTabOutput("w-abc-123\ntab-999\n")
            == AntigravityDedicatedTab(windowID: "w-abc-123", tabID: "tab-999"))
    #expect(AppleEventsAntigravityBrowserTransport.parseDedicatedTabOutput("only-one-line") == nil)

    #expect(
        AppleEventsAntigravityBrowserTransport.classifyAppleScriptError(
            output: "execution error: Not authorized to send Apple events to Google Chrome. (-1743)",
            browser: .chrome) == .automationPermissionDenied(.chrome))
    #expect(
        AppleEventsAntigravityBrowserTransport.classifyAppleScriptError(
            output:
                "execution error: Executing JavaScript through AppleScript is turned off. To turn it on, from the menu bar, go to View > Developer > Allow JavaScript from Apple Events.",
            browser: .egoLite) == .appleEventsJavaScriptDisabled(.egoLite))
    #expect(
        AppleEventsAntigravityBrowserTransport.classifyAppleScriptError(
            output: "VOLAIR_SIGNIN_REDIRECT",
            browser: .chrome) == .signedOut)
    #expect(
        AppleEventsAntigravityBrowserTransport.classifyAppleScriptError(
            output: "VOLAIR_WRONG_ORIGIN",
            browser: .chrome) == .notOfficialPage)
    #expect(
        AppleEventsAntigravityBrowserTransport.classifyAppleScriptError(
            output: "VOLAIR_TAB_CLOSED",
            browser: .egoLite) == .notOfficialPage)

    // AppleScript 错误分支绝不拼接未脱敏 URL 或 query 参数。
    let runJS = AppleEventsAntigravityBrowserTransport.runJSScript(termsBrowser: .egoLite)
    #expect(!runJS.contains("VOLAIR_WRONG_ORIGIN:"))
    #expect(runJS.contains("VOLAIR_SIGNIN_REDIRECT"))
    #expect(runJS.contains("VOLAIR_WRONG_ORIGIN"))

    let guardedScripts = [
        AntigravityWebQuotaClient.inspectScript,
        AntigravityWebQuotaClient.openSettingsScript,
        AntigravityWebQuotaClient.openModelsTabScript,
        AntigravityWebQuotaClient.clickRefreshScript,
        AntigravityWebQuotaClient.cleanupRefreshObserverScript,
    ]
    let forbiddenTokens = [
        "document.cookie", "localStorage", "sessionStorage", "indexedDB", "fetch(", "XMLHttpRequest",
        "document.body.innerText", "location.href",
    ]
    for script in guardedScripts {
        #expect(script.contains(#"location.origin !== "https://antigravity.google.com""#))
        for forbidden in forbiddenTokens {
            #expect(!script.contains(forbidden))
        }
    }
    #expect(AntigravityWebQuotaClient.inspectScript.contains("https://accounts.google.com/SignOutOptions"))
    #expect(!AntigravityWebQuotaClient.probeOriginScript.contains("document.cookie"))
}

@Test("全部内嵌 Chromium AppleScript 模板经 osacompile 编译通过，不要求安装 Chrome")
func embeddedAppleScriptTemplatesCompileWithOsacompile() throws {
    let installedBrowsers = AntigravityBrowser.allCases.filter {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleIdentifier) != nil
    }
    guard !installedBrowsers.isEmpty else { return }

    let fm = FileManager.default
    let tempDir = fm.temporaryDirectory.appending(
        path: "volair-osacompile-\(UUID().uuidString)", directoryHint: .isDirectory)
    try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tempDir) }

    for browser in installedBrowsers {
        let templates = AppleEventsAntigravityBrowserTransport.allScriptTemplates(termsBrowser: browser)
        #expect(templates.count == 6)
        for (index, source) in templates.enumerated() {
            let outputFile = tempDir.appending(path: "\(browser.rawValue)-\(index).scpt")
            let process = Process()
            let errPipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
            process.arguments = ["-o", outputFile.path, "-e", source]
            process.standardOutput = Pipe()
            process.standardError = errPipe
            try process.run()
            process.waitUntilExit()
            let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(process.terminationStatus == 0, "osacompile failed for \(browser.rawValue)[\(index)]: \(errText)")
        }
    }
}
