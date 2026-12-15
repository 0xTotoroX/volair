// [INPUT]: 内存预览选项、模块生命周期与完全离线的双账号 A/B 替身执行器。
// [OUTPUT]: 登录、账号切换勾选、额度内外圈归属、预览隔离、展开账号列表刷新与取消、单行刷新、历史读数和乱序响应的回归验证。
// [POS]: 测试 Volair AntigravityModel，不启动 CLI、真实浏览器或桌面应用。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateCore

@testable import Vorsmate
@testable import VorsmateSystem

private actor RefreshRecorder {
    private(set) var requestedEmails: [String] = []

    func record(_ email: String) {
        requestedEmails.append(email)
    }
}

private actor AsyncGate {
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var opened = false

    func wait() async {
        if opened { return }
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func open() {
        opened = true
        let pending = continuations
        continuations.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }
}

@MainActor
private func waitUntil(
    timeoutNanoseconds: UInt64 = 2_000_000_000,
    condition: () -> Bool
) async {
    let deadline = ContinuousClock.now + .nanoseconds(Int64(timeoutNanoseconds))
    while !condition(), ContinuousClock.now < deadline {
        await Task.yield()
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
}

@MainActor
@Test("Antigravity 预览刷新只用内存样例，绝不调用真实 CLI 或浏览器")
func antigravityPreviewDoesNotRunCLIOrBrowser() {
    let model = AntigravityModel(
        preview: true,
        signIn: {
            Issue.record("预览打开了浏览器")
            throw AntigravityCLILoginError.loginFailed
        },
        refreshWebAccount: { _, _ in
            Issue.record("预览刷新了真实浏览器账号")
            throw AntigravityWebQuotaError.unavailable
        })

    model.activate()
    model.beginLogin()
    model.cancelLogin()
    #expect(model.webAccounts.count == 2)

    model.refreshWebAccount(email: "beta@example.com")
    #expect(model.webAccounts[1].freshness == .live)
    #expect(model.webAccounts[1].groups.count == 2)

    model.deactivate()
    #expect(model.webAccounts[1].groups.isEmpty)
}

@Test("只返回一个额度窗口时，实际零值显示在对应的内圈或外圈", arguments: [true, false])
func antigravitySingleWindowKeepsItsRing(_ weekly: Bool) {
    let window = weekly ? "Weekly Limit Remaining" : "Five Hour Limit Remaining"
    let groups: [AntigravityQuotaGroupReading] = [
        .init(
            name: "Gemini Models",
            windows: [.init(name: window, remainingFraction: 0)])
    ]
    let gemini = AntigravityQuotaPool.gemini.readings(in: groups)
    let claude = AntigravityQuotaPool.claudeAndGPT.readings(in: groups)
    #expect(gemini.inner?.remainingFraction == (weekly ? nil : 0))
    #expect(gemini.outer?.remainingFraction == (weekly ? 0 : nil))
    #expect(claude.inner == nil && claude.outer == nil)
}

@MainActor
@Test("当前勾等切换完成后回读一致才移到目标账号", arguments: [true, false])
func antigravitySwitchMarkFollowsVerification(_ desktopConfirmed: Bool) async throws {
    let first = try #require(AntigravityAccount(email: "first@example.com"))
    let second = try #require(AntigravityAccount(email: "second@example.com"))
    let gate = AsyncGate()
    let model = AntigravityModel(
        preview: false,
        preferences: .init(accounts: [first, second]),
        readCLIAccount: { first },
        readDesktopAccount: { first.email },
        refreshWebAccount: { account, mode in
            #expect(account == second)
            #expect(mode == .nativeOnly)
            throw AntigravityQuotaError.unavailable
        },
        switchAccount: { email in
            await gate.wait()
            return AntigravityAccountSwitchOutcome(
                email: email, cliEmail: email,
                desktop: desktopConfirmed ? .verified(email: email) : .unverified(reason: "账号仍在加载"))
        })
    model.activate()
    defer { model.deactivate() }
    await waitUntil { model.currentAccountEmail == first.email }
    try #require(model.currentAccountEmail == first.email)

    model.switchAccount(email: second.email)
    #expect(model.switchingEmail == second.email)
    #expect(model.currentAccountEmail == first.email)
    await gate.open()
    await waitUntil { model.switchingEmail == nil }
    await waitUntil { model.webAccounts.last?.quotaUnavailable == true }
    #expect(model.webAccounts.last?.quotaUnavailable == true)
    #expect(model.currentCLIEmail == second.email)
    #expect(model.currentAccountEmail == (desktopConfirmed ? second.email : nil))
    #expect(model.loginNotice == nil)
    #expect((model.switchWarning == nil) == desktopConfirmed)
}

@MainActor
@Test("桌面端冷却会倒数，面板收起后继续计时，到期后可以切换")
func antigravitySwitchCooldownExpires() async throws {
    let account = try #require(AntigravityAccount(email: "target@example.com"))
    let attempts = SendableBox<Int>(0)
    let ticks = SendableBox<Int>(0)
    let firstTick = AsyncGate()
    let expiration = AsyncGate()
    let model = AntigravityModel(
        preview: false,
        preferences: .init(accounts: [account]),
        refreshWebAccount: { _, mode in
            #expect(mode == .nativeOnly)
            throw AntigravityQuotaError.unavailable
        },
        switchAccount: { email in
            if attempts.incrementAndGet() == 1 {
                throw AntigravityAccountSwitchError.desktopReloadCoolingDown(seconds: 2)
            }
            return .init(email: email, cliEmail: email, desktop: .verified(email: email))
        },
        sleepUntilCooldownTick: { _ in
            if ticks.incrementAndGet() == 1 {
                await firstTick.wait()
            } else {
                await expiration.wait()
            }
        })
    model.activate()
    defer { model.deactivate() }

    model.switchAccount(email: account.email)
    await waitUntil(timeoutNanoseconds: 5_000_000_000) { model.switchCooldownSeconds == 2 }
    #expect(model.switchCooldownSeconds == 2 && !model.canSwitchAccounts && model.webError == nil)
    model.panelDidChangeVisibility(false)
    model.switchAccount(email: account.email)
    #expect(attempts.get() == 1)

    await firstTick.open()
    await waitUntil(timeoutNanoseconds: 5_000_000_000) { model.switchCooldownSeconds == 1 }
    #expect(model.switchCooldownSeconds == 1 && !model.canSwitchAccounts)
    model.panelDidChangeVisibility(true)
    await expiration.open()
    await waitUntil(timeoutNanoseconds: 5_000_000_000) { model.canSwitchAccounts }
    #expect(model.switchCooldownSeconds == nil && model.canSwitchAccounts)
    #expect(attempts.get() == 1)
    model.switchAccount(email: account.email)
    await waitUntil(timeoutNanoseconds: 5_000_000_000) { model.currentAccountEmail == account.email }
    #expect(model.currentAccountEmail == account.email && attempts.get() == 2)
}

@MainActor
@Test("CLI 登录在面板关闭后仍能入列，重复登录保留原账号")
func loginAddsAccountWhilePanelIsClosed() async throws {
    let account = try #require(AntigravityAccount(email: "chosen@example.com"))
    let gate = AsyncGate()
    var saved: [AntigravityPreferences] = []
    let model = AntigravityModel(
        preview: false, persistPreferences: { saved.append($0) },
        signIn: {
            await gate.wait()
            return account
        },
        refreshWebAccount: { _, mode in
            #expect(mode == .nativeOnly)
            throw AntigravityQuotaError.unavailable
        })
    model.activate()
    model.beginLogin()
    model.panelDidChangeVisibility(false)
    #expect(model.waitingForLogin && saved.isEmpty)
    await gate.open()
    await waitUntil { model.webAccounts.first?.quotaUnavailable == true }
    #expect(saved.last?.accounts == [account])
    #expect(!model.waitingForLogin && model.currentCLIEmail == account.email)
    model.panelDidChangeVisibility(true)
    #expect(model.loginNotice == "已登录 chosen@example.com")
    model.beginLogin()
    await waitUntil { !model.waitingForLogin }
    #expect(saved.count == 1 && model.webAccounts.count == 1)
    model.removeWebAccount(email: account.email)
    #expect(model.webAccounts.isEmpty)
}

@MainActor
@Test("CLI 登录与 Volair 名单保存失败时分别反馈")
func loginFailureSaveFailureAndCancelDoNotShowSuccessNotice() async throws {
    struct SaveFailure: LocalizedError { var errorDescription: String? { "磁盘写入失败" } }
    let account = try #require(AntigravityAccount(email: "fail@example.com"))
    let model = AntigravityModel(
        preview: false, persistPreferences: { _ in throw SaveFailure() }, signIn: { account },
        refreshWebAccount: { _, _ in
            Issue.record("保存失败时不应触发额度刷新")
            throw AntigravityWebQuotaError.unavailable
        })
    model.activate()
    model.beginLogin()
    await waitUntil { !model.waitingForLogin }
    #expect(model.webAccounts.isEmpty && model.loginNotice == nil)
    #expect(model.currentCLIEmail == account.email && model.webError?.contains("磁盘写入失败") == true)

    let missing = AntigravityModel(preview: false, signIn: { throw AntigravityCLILoginError.missingCLI })
    missing.activate()
    missing.beginLogin()
    await waitUntil { !missing.waitingForLogin }
    #expect(missing.webAccounts.isEmpty && missing.loginNotice == nil)
    #expect(missing.webError == AntigravityCLILoginError.missingCLI.errorDescription)
}

@MainActor
@Test("取消后重新登录，只接受本次 CLI 身份")
func cancelledSignInCannotReplaceNewLogin() async throws {
    let first = try #require(AntigravityAccount(email: "cancelled@example.com"))
    let second = try #require(AntigravityAccount(email: "current@example.com"))
    let gate = AsyncGate()
    var started = 0
    var finishedFirst = false
    let model = AntigravityModel(
        preview: false,
        signIn: {
            started += 1
            if started == 1 {
                await gate.wait()
                finishedFirst = true
                return first
            }
            return second
        }, refreshWebAccount: { _, _ in throw AntigravityQuotaError.unavailable })
    model.activate()
    model.beginLogin()
    await waitUntil { started == 1 }
    model.cancelLogin()
    model.beginLogin()
    await waitUntil { model.currentCLIEmail == second.email }
    await gate.open()
    await waitUntil { finishedFirst }
    #expect(model.webAccounts.map(\.email) == [second.email])
    #expect(model.currentCLIEmail == second.email)
}

@MainActor
@Test("兼容旧邮箱清单，单独刷新并移除 B 时保留 A")
func bindPersistAndDualAccountRefreshIsolation() async throws {
    let t1 = Date(timeIntervalSince1970: 1_796_780_000)
    let t2 = Date(timeIntervalSince1970: 1_796_783_600)

    let bindingA = try #require(
        AntigravityWebAccountBinding(
            email: "a@example.com", browser: .chrome, routeURLString: "https://antigravity.google.com/u/0/"))
    let accountA = AntigravityAccount(source: bindingA)

    let accountB = try #require(AntigravityAccount(email: " B@EXAMPLE.COM "))
    let saved = AntigravityPreferences(accounts: [accountA, accountB])
    var savedPreferences: [AntigravityPreferences] = []
    let recorder = RefreshRecorder()
    let modeBox = SendableBox<Int>(0)

    let model = AntigravityModel(
        preview: false,
        preferences: saved,
        persistPreferences: { prefs in
            savedPreferences.append(prefs)
        },
        refreshWebAccount: { binding, mode in
            #expect(mode == .nativeOrWeb)
            await recorder.record(binding.email)
            switch modeBox.get() {
            case 0:
                return AntigravityAccountQuotaReading(
                    email: "b@example.com",
                    source: .web(browser: .egoLite, route: "https://antigravity.google.com/u/1/"),
                    groups: [
                        .init(
                            name: "Gemini Models",
                            windows: [
                                .init(
                                    name: "Weekly Limit Remaining", remainingFraction: 0.55, resetHint: "Resets in 3d")
                            ])
                    ],
                    readAt: t1,
                    freshness: .live)
            case 1:
                // 模拟返回身份不符：请求 B 却返回 A
                return AntigravityAccountQuotaReading(
                    email: "a@example.com",
                    source: .web(browser: .egoLite, route: "https://antigravity.google.com/u/0/"),
                    groups: [
                        .init(
                            name: "Gemini Models",
                            windows: [.init(name: "Weekly Limit Remaining", remainingFraction: 0.99)])
                    ],
                    readAt: t2,
                    freshness: .live)
            case 2:
                throw AntigravityWebQuotaError.onboardingRequired
            default:
                throw AntigravityWebQuotaError.missingQuotaReadings
            }
        })

    model.activate()
    #expect(saved.accounts.map(\.email) == ["a@example.com", "b@example.com"])
    #expect(saved.accounts.last?.quotaSource == nil)
    #expect(try JSONDecoder().decode(AntigravityPreferences.self, from: JSONEncoder().encode(saved)) == saved)

    let originalA = model.webAccounts[0]

    // 3. 单独刷新 B：B 更新为实时 55%@t1，A 保持原样
    model.refreshWebAccount(email: "b@example.com")
    await waitUntil { !model.webAccounts[1].refreshing && model.webAccounts[1].readAt == t1 }
    #expect(await recorder.requestedEmails == ["b@example.com"])
    #expect(model.webAccounts[0] == originalA)
    #expect(model.webAccounts[1].freshness == .live)
    #expect(model.webAccounts[1].groups.first?.windows.first?.remainingFraction == 0.55)
    #expect(savedPreferences.last?.accounts.last?.quotaSource?.browser == .egoLite)

    // 4. 账号不符：保留 B 原读数 55%@t1，降级为 .recorded，不改 A
    modeBox.set(1)
    model.refreshWebAccount(email: "b@example.com")
    await waitUntil { !model.webAccounts[1].refreshing && model.webAccounts[1].error != nil }
    #expect(model.webAccounts[0] == originalA)
    #expect(model.webAccounts[1].freshness == .recorded)
    #expect(model.webAccounts[1].groups.first?.windows.first?.remainingFraction == 0.55)
    #expect(model.webAccounts[1].readAt == t1)
    #expect(model.webAccounts[1].error == AntigravityWebQuotaError.accountMismatch.errorDescription)

    // 5. 欢迎页 Next / 无数字失败：均保留原读数并提示明确中文错误
    modeBox.set(2)
    model.refreshWebAccount(email: "b@example.com")
    await waitUntil {
        !model.webAccounts[1].refreshing
            && model.webAccounts[1].error == AntigravityWebQuotaError.onboardingRequired.errorDescription
    }
    #expect(model.webAccounts[1].groups.first?.windows.first?.remainingFraction == 0.55)
    #expect(model.webAccounts[1].readAt == t1)

    modeBox.set(3)
    model.refreshWebAccount(email: "b@example.com")
    await waitUntil {
        !model.webAccounts[1].refreshing
            && model.webAccounts[1].error == AntigravityWebQuotaError.missingQuotaReadings.errorDescription
    }
    #expect(model.webAccounts[1].groups.first?.windows.first?.remainingFraction == 0.55)
    #expect(model.webAccounts[1].readAt == t1)

    // 6. 移除账号 B 后持久化更新，A 保持不变
    model.removeWebAccount(email: "b@example.com")
    #expect(model.webAccounts.count == 1)
    #expect(model.webAccounts[0].email == "a@example.com")
    #expect(savedPreferences.last?.accounts == [accountA])
}

@MainActor
@Test("本机额度只更新当前行，保留原先已核对的官网位置")
func nativeQuotaPreservesWebSource() async throws {
    let binding = try #require(
        AntigravityWebAccountBinding(
            email: "current@example.com", browser: .egoLite, routeURLString: "https://antigravity.google.com/u/2/"))
    let account = AntigravityAccount(source: binding)
    let model = AntigravityModel(
        preview: false, preferences: .init(accounts: [account]),
        persistPreferences: { _ in Issue.record("本机额度刷新不应改写账号的官网位置") },
        refreshWebAccount: { account, _ in
            .init(
                email: account.email, source: .cli,
                groups: [
                    .init(
                        name: "Gemini Models", windows: [.init(name: "Weekly Limit Remaining", remainingFraction: 0.75)]
                    )
                ],
                readAt: .now, freshness: .live)
        })
    model.activate()
    model.refreshWebAccount(email: account.email)
    await waitUntil { model.webAccounts.first?.readingSource == .cli }
    let row = try #require(model.webAccounts.first)
    #expect(row.account == account && row.freshness == .live)
    #expect(row.groups.first?.windows.first?.remainingFraction == 0.75)
}

@MainActor
@Test("并发刷新与乱序过期响应不会覆盖较新读数，也不会串写其他账号")
func concurrentAndStaleWebResponsesAreHandledSafely() async throws {
    let t2 = Date(timeIntervalSince1970: 1_796_783_600)
    let t3 = Date(timeIntervalSince1970: 1_796_787_200)

    let bindingA = try #require(
        AntigravityWebAccountBinding(
            email: "a@example.com", browser: .chrome, routeURLString: "https://antigravity.google.com/u/0/"))
    let bindingB = try #require(
        AntigravityWebAccountBinding(
            email: "b@example.com", browser: .chrome, routeURLString: "https://antigravity.google.com/u/1/"))

    let staleGateB = AsyncGate()
    let startedFirstB = AsyncGate()
    let bCallCount = SendableBox<Int>(0)

    let model = AntigravityModel(
        preview: false,
        preferences: AntigravityPreferences(accounts: [bindingA, bindingB].map(AntigravityAccount.init(source:))),
        refreshWebAccount: { binding, _ in
            if binding.email == "a@example.com" {
                return AntigravityAccountQuotaReading(
                    email: "a@example.com",
                    source: .web(browser: .chrome, route: "https://antigravity.google.com/u/0/"),
                    groups: [
                        .init(
                            name: "Gemini Models",
                            windows: [.init(name: "Five Hour Limit Remaining", remainingFraction: 0.65)])
                    ],
                    readAt: t2,
                    freshness: .live)
            }
            let call = bCallCount.incrementAndGet()
            if call == 1 {
                await startedFirstB.open()
                await staleGateB.wait()
                return AntigravityAccountQuotaReading(
                    email: "b@example.com",
                    source: .web(browser: .chrome, route: "https://antigravity.google.com/u/1/"),
                    groups: [
                        .init(
                            name: "Gemini Models",
                            windows: [.init(name: "Five Hour Limit Remaining", remainingFraction: 0.10)])
                    ],
                    readAt: t2,
                    freshness: .live)
            }
            return AntigravityAccountQuotaReading(
                email: "b@example.com",
                source: .web(browser: .chrome, route: "https://antigravity.google.com/u/1/"),
                groups: [
                    .init(
                        name: "Gemini Models",
                        windows: [.init(name: "Five Hour Limit Remaining", remainingFraction: 0.85)])
                ],
                readAt: t3,
                freshness: .live)
        })

    model.activate()
    model.refreshWebAccount(email: "b@example.com")
    model.refreshWebAccount(email: "a@example.com")
    await startedFirstB.wait()
    await waitUntil { !model.webAccounts[0].refreshing && model.webAccounts[0].readAt == t2 }
    #expect(model.webAccounts[0].groups.first?.windows.first?.remainingFraction == 0.65)

    // B 第二次刷新抢先完成（85%@t3）
    model.refreshWebAccount(email: "b@example.com")
    await waitUntil { !model.webAccounts[1].refreshing && model.webAccounts[1].readAt == t3 }
    #expect(model.webAccounts[1].groups.first?.windows.first?.remainingFraction == 0.85)

    // 释放 B 第一次慢请求（10%@t2），确认被请求代际丢弃
    await staleGateB.open()
    try? await Task.sleep(nanoseconds: 50_000_000)
    #expect(model.webAccounts[1].groups.first?.windows.first?.remainingFraction == 0.85)
    #expect(model.webAccounts[1].readAt == t3)
    #expect(model.webAccounts[0].groups.first?.windows.first?.remainingFraction == 0.65)
}

@MainActor
@Test("移除账号持久化失败时不取消在途刷新，重新载入账号作废旧请求")
func removeFailurePreservesInFlightRefreshAndRebindInvalidatesStaleBrowserRequest() async throws {
    struct SaveFailure: LocalizedError {
        var errorDescription: String? { "磁盘写入失败" }
    }

    let t1 = Date(timeIntervalSince1970: 1_796_780_000)
    let t2 = Date(timeIntervalSince1970: 1_796_783_600)

    let chromeBinding = try #require(
        AntigravityWebAccountBinding(
            email: "a@example.com", browser: .chrome, routeURLString: "https://antigravity.google.com/u/0/"))
    let egoBinding = try #require(
        AntigravityWebAccountBinding(
            email: "a@example.com", browser: .egoLite, routeURLString: "https://antigravity.google.com/u/1/"))

    let shouldFailSave = SendableBox<Bool>(true)
    let startedRefresh = AsyncGate()
    let releaseRefresh = AsyncGate()

    let model = AntigravityModel(
        preview: false,
        preferences: AntigravityPreferences(accounts: [AntigravityAccount(source: chromeBinding)]),
        persistPreferences: { _ in
            if shouldFailSave.get() {
                throw SaveFailure()
            }
        },
        refreshWebAccount: { binding, _ in
            await startedRefresh.open()
            await releaseRefresh.wait()
            return AntigravityAccountQuotaReading(
                email: binding.email,
                source: .web(browser: chromeBinding.browser, route: chromeBinding.routeURLString),
                groups: [
                    .init(
                        name: "Gemini Models",
                        windows: [.init(name: "Five Hour Limit Remaining", remainingFraction: 0.72)])
                ],
                readAt: t1,
                freshness: .live)
        })

    model.activate()
    model.refreshWebAccount(email: "a@example.com")
    await startedRefresh.wait()
    #expect(model.webAccounts[0].refreshing)

    // 1. 移除持久化失败：绝不取消在途刷新，也不卡死 refreshing
    model.removeWebAccount(email: "a@example.com")
    #expect(model.webAccounts.count == 1)
    #expect(model.webAccounts[0].refreshing)
    #expect(model.webError?.contains("磁盘写入失败") == true)

    await releaseRefresh.open()
    await waitUntil { !model.webAccounts[0].refreshing && model.webAccounts[0].readAt == t1 }
    #expect(model.webAccounts[0].groups.first?.windows.first?.remainingFraction == 0.72)

    // 重新载入期间，旧来源的迟到响应不可覆盖新的账号记录。
    let startedOldBrowser = AsyncGate()
    let releaseOldBrowser = AsyncGate()

    let model2 = AntigravityModel(
        preview: false,
        preferences: AntigravityPreferences(accounts: [AntigravityAccount(source: chromeBinding)]),
        refreshWebAccount: { binding, _ in
            await startedOldBrowser.open()
            await releaseOldBrowser.wait()
            return AntigravityAccountQuotaReading(
                email: binding.email,
                source: .web(browser: chromeBinding.browser, route: chromeBinding.routeURLString),
                groups: [
                    .init(
                        name: "Gemini Models",
                        windows: [.init(name: "Five Hour Limit Remaining", remainingFraction: 0.15)])
                ],
                readAt: t2,
                freshness: .live)
        })

    model2.activate()
    model2.refreshWebAccount(email: "a@example.com")
    await startedOldBrowser.wait()
    #expect(model2.webAccounts[0].refreshing)

    model2.reloadPreferences(AntigravityPreferences(accounts: [AntigravityAccount(source: egoBinding)]))
    #expect(!model2.webAccounts[0].refreshing)

    // 释放旧 Chrome 绑定的迟到响应，确认不会覆盖新绑定结果
    await releaseOldBrowser.open()
    try? await Task.sleep(nanoseconds: 50_000_000)
    #expect(model2.webAccounts[0].account.quotaSource == egoBinding)
    #expect(model2.webAccounts[0].groups.isEmpty)
    #expect(model2.webAccounts[0].readAt == nil)
}

private final class SendableBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func get() -> Value {
        lock.withLock { value }
    }

    func set(_ newValue: Value) {
        lock.withLock { value = newValue }
    }
}

extension SendableBox where Value == Int {
    func incrementAndGet() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }
}

@MainActor
@Test("重开显示对应邮箱的上次额度，部分读数或失败不能覆盖，移除后清空")
func restoreLastVerifiedAccountQuota() async throws {
    let suite = "volair-quota-test-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let history = AntigravityQuotaHistory(defaults: defaults)
    let a = try #require(AntigravityAccount(email: "alpha@example.com"))
    let b = try #require(AntigravityAccount(email: "beta@example.com"))
    let date = Date(timeIntervalSince1970: 1_750_000_000)
    let groups = ["Gemini Models", "Claude and GPT models"].map { name in
        AntigravityQuotaGroupReading(
            name: name,
            windows: [
                .init(name: "Weekly Limit Remaining", remainingFraction: 0, resetHint: "In 3 days"),
                .init(name: "Five Hour Limit Remaining", remainingFraction: 1),
            ])
    }
    let prefs = AntigravityPreferences(accounts: [a, b])
    let first = AntigravityModel(
        preview: false, preferences: prefs, history: history,
        refreshWebAccount: { _, _ in
            .init(email: a.email, source: .cli, groups: groups, readAt: date, freshness: .live)
        })
    first.activate()
    first.refreshWebAccount(email: a.email)
    await waitUntil { first.webAccounts.first?.freshness == .live }
    // 身份不符的实时结果不能进入 B 的记录。
    first.refreshWebAccount(email: b.email)
    await waitUntil { first.webAccounts.last?.error != nil }
    first.deactivate()
    history.save(.init(email: a.email, source: .cli, groups: [groups[0], groups[0]], readAt: .now, freshness: .live))
    let next = AntigravityModel(
        preview: false, preferences: prefs, history: history,
        refreshWebAccount: { _, mode in
            #expect(mode == .nativeOrWeb)
            throw AntigravityWebQuotaError.noWebQuota
        })
    let row = try #require(next.webAccounts.first)
    #expect(row.readAt == date && row.freshness == .recorded && row.readingSource == .cli)
    #expect(row.groups.flatMap(\.windows).map(\.remainingFraction) == [0, 1, 0, 1])
    #expect(row.groups.flatMap(\.windows).allSatisfy { $0.resetHint == nil })
    #expect(next.webAccounts.last?.groups.isEmpty == true)
    next.activate()
    next.panelDidChangeVisibility(true)
    next.panelDidChangeVisibility(false)
    next.panelDidChangeVisibility(true)
    #expect(next.webAccounts.first == row)
    #expect(next.webAccounts.allSatisfy { !$0.refreshing })
    next.refreshWebAccount(email: a.email)
    await waitUntil { next.webAccounts[0].error != nil }
    #expect(next.webAccounts[0].readAt == date && next.webAccounts[0].freshness == .recorded)
    next.removeWebAccount(email: a.email)
    #expect(history.restore(a).readAt == nil)
}

@Test("重开后保留已核实的单项原生额度，不把其他窗口补为零")
func singleCLIWindowSurvivesReopen() throws {
    let suite = "volair.weekly-history." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let history = AntigravityQuotaHistory(defaults: defaults)
    let account = try #require(AntigravityAccount(email: "weekly@example.com"))
    let groups = [
        AntigravityQuotaGroupReading(
            name: "Gemini Models", windows: [.init(name: "Weekly Limit Remaining", remainingFraction: 0)])
    ]
    history.save(
        .init(
            email: account.email, source: .cli, groups: groups, readAt: Date().addingTimeInterval(-1), freshness: .live)
    )
    #expect(history.restore(account).groups == groups)
}

@MainActor
@Test("仅主动展开账号列表才更新当前 CLI 账号，收起取消，重新展开不接受旧回复")
func antigravityQuotaFollowsDisclosure() async throws {
    let a = try #require(AntigravityAccount(email: "first@example.com"))
    let b = try #require(AntigravityAccount(email: "second@example.com"))
    let current = SendableBox(a)
    let calls = SendableBox(0)
    let first = AsyncGate()
    let cancelled = SendableBox(false)
    let model = AntigravityModel(
        preview: false, preferences: .init(accounts: [a, b]), readCLIAccount: { current.get() },
        refreshWebAccount: { account, mode in
            #expect(mode == .nativeOnly)
            let attempt = calls.incrementAndGet()
            if attempt == 1 {
                await first.wait()
                cancelled.set(Task.isCancelled)
            }
            return .init(
                email: account.email, source: .cli,
                groups: [
                    .init(
                        name: "Gemini Models",
                        windows: [
                            .init(name: "Weekly Limit Remaining", remainingFraction: Double(attempt) / 10)
                        ])
                ], readAt: .now, freshness: .live)
        })
    model.activate()
    defer { model.deactivate() }
    await waitUntil { model.currentCLIEmail == a.email }
    #expect(calls.get() == 0)
    model.panelDidChangeVisibility(true)
    await Task.yield()
    #expect(calls.get() == 0 && !model.webAccounts[0].refreshing)
    model.accountListOpened()
    #expect(model.checkingQuotaAccount)
    await waitUntil { calls.get() == 1 }
    #expect(!model.checkingQuotaAccount)
    #expect(model.webAccounts.map(\.refreshing) == [true, false])
    model.accountListClosed()
    #expect(model.webAccounts.allSatisfy { !$0.refreshing })
    model.accountListOpened()
    await waitUntil { model.webAccounts[0].readAt != nil }
    let row = model.webAccounts[0]
    #expect(row.groups.first?.windows.first?.remainingFraction == 0.2)
    await first.open()
    await waitUntil { cancelled.get() }
    #expect(cancelled.get() && calls.get() == 2)
    model.panelDidChangeVisibility(false)
    current.set(b)
    model.panelDidChangeVisibility(true)
    model.accountListOpened()
    await waitUntil { model.webAccounts[1].readAt != nil }
    #expect(model.webAccounts[0] == row)
    #expect(model.webAccounts[1].groups.first?.windows.first?.remainingFraction == 0.3)
    #expect(calls.get() == 3)
}

@MainActor
@Test("展开账号列表时已有手动刷新，沿用原请求，收起不取消手动操作")
func antigravityPanelPreservesManualRefresh() async throws {
    let account = try #require(AntigravityAccount(email: "manual@example.com"))
    let gate = AsyncGate()
    let checks = SendableBox(0)
    let model = AntigravityModel(
        preview: false, preferences: .init(accounts: [account]), readCLIAccount: { account },
        readDesktopAccount: {
            _ = checks.incrementAndGet()
            return account.email
        },
        refreshWebAccount: { _, mode in
            #expect(mode == .nativeOrWeb)
            await gate.wait()
            #expect(!Task.isCancelled)
            throw AntigravityQuotaError.unavailable
        })
    model.activate()
    defer { model.deactivate() }
    await waitUntil { checks.get() == 1 }
    model.refreshWebAccount(email: account.email)
    model.panelDidChangeVisibility(true)
    model.accountListOpened()
    await waitUntil { checks.get() == 2 }
    model.panelDidChangeVisibility(false)
    #expect(model.webAccounts[0].refreshing)
    await gate.open()
    await waitUntil { !model.webAccounts[0].refreshing }
    #expect(model.webAccounts[0].error != nil)
}
