// [INPUT]: 内存预览选项、模块生命周期与完全离线的双账号 A/B 替身执行器。
// [OUTPUT]: 默认浏览器登录后自动入列、预览隔离、邮箱管理与官网来源缓存持久化、单行刷新隔离、错误回退保留原读数与乱序响应丢弃的回归验证。
// [POS]: 测试 Volair AntigravityModel，不启动 CLI、真实浏览器或桌面应用。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateCore
import VorsmateSystem

@testable import Vorsmate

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
            return .manualEntry
        },
        refreshWebAccount: { _ in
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

@MainActor
@Test("登录自动入列且立即查询额度，面板关闭及重复登录不影响结果")
func loginAddsAccountWhilePanelIsClosed() async throws {
    let source = try #require(
        AntigravityWebAccountBinding(
            email: "chosen@example.com", browser: .egoLite, routeURLString: "https://antigravity.google.com/u/2/"))
    let gate = AsyncGate()
    var saved: [AntigravityPreferences] = []
    let model = AntigravityModel(
        preview: false, persistPreferences: { saved.append($0) },
        signIn: {
            await gate.wait()
            return .signedIn(source)
        },
        refreshWebAccount: { _ in throw AntigravityWebQuotaError.noWebQuota })
    model.activate()
    model.beginLogin()
    model.panelDidChangeVisibility(false)
    #expect(model.waitingForLogin && saved.isEmpty && model.loginNotice == nil)
    await gate.open()
    await waitUntil { model.webAccounts.first?.quotaUnavailable == true }
    #expect(saved.last?.accounts == [AntigravityAccount(source: source)])
    #expect(!model.waitingForLogin && model.pendingEmail == nil)
    #expect(model.loginNotice == "已添加 chosen@example.com")
    // 面板临时收起再重新打开，添加结果提示仍可见。
    model.panelDidChangeVisibility(true)
    #expect(model.loginNotice == "已添加 chosen@example.com")

    model.beginLogin()
    await waitUntil { !model.waitingForLogin }
    #expect(saved.count == 1 && model.webAccounts.count == 1)
    #expect(model.loginNotice == "chosen@example.com 已在列表")
}

@MainActor
@Test("添加账号保存失败、登录失败与取消均不显示成功反馈")
func loginFailureSaveFailureAndCancelDoNotShowSuccessNotice() async throws {
    struct SaveFailure: LocalizedError {
        var errorDescription: String? { "磁盘写入失败" }
    }

    let source = try #require(
        AntigravityWebAccountBinding(
            email: "fail@example.com", browser: .chrome, routeURLString: "https://antigravity.google.com/"))

    // 1. 持久化失败时不显示已添加或已在列表
    let saveFailModel = AntigravityModel(
        preview: false,
        persistPreferences: { _ in throw SaveFailure() },
        signIn: { .signedIn(source) },
        refreshWebAccount: { _ in
            Issue.record("保存失败时不应触发额度刷新")
            throw AntigravityWebQuotaError.unavailable
        })
    saveFailModel.activate()
    saveFailModel.beginLogin()
    await waitUntil { !saveFailModel.waitingForLogin && saveFailModel.webError != nil }
    #expect(saveFailModel.webAccounts.isEmpty)
    #expect(saveFailModel.loginNotice == nil)
    #expect(saveFailModel.webError?.contains("磁盘写入失败") == true)

    // 2. 登录本身失败时不显示成功反馈
    let loginFailModel = AntigravityModel(
        preview: false,
        signIn: { throw AntigravityWebQuotaError.loginTimedOut })
    loginFailModel.activate()
    loginFailModel.beginLogin()
    await waitUntil { !loginFailModel.waitingForLogin && loginFailModel.webError != nil }
    #expect(loginFailModel.loginNotice == nil)
    #expect(loginFailModel.webError == AntigravityWebQuotaError.loginTimedOut.errorDescription)

    // 3. 手工保存失败时不显示成功反馈，保存成功才显示已添加
    let shouldFailManual = SendableBox<Bool>(true)
    let manualModel = AntigravityModel(
        preview: false,
        persistPreferences: { _ in
            if shouldFailManual.get() { throw SaveFailure() }
        },
        signIn: { .manualEntry })
    manualModel.activate()
    manualModel.beginLogin()
    await waitUntil { manualModel.pendingEmail != nil }
    #expect(manualModel.addAccount(email: "manual@example.com") != nil)
    #expect(manualModel.loginNotice == nil)
    shouldFailManual.set(false)
    #expect(manualModel.addAccount(email: "manual@example.com") == nil)
    #expect(manualModel.loginNotice == "已添加 manual@example.com")
}

@MainActor
@Test("取消登录丢弃迟到的身份，其他默认浏览器保留手工入口")
func cancelledAndManualSignIn() async throws {
    let gate = AsyncGate()
    let source = try #require(
        AntigravityWebAccountBinding(
            email: "cancelled@example.com", browser: .chrome, routeURLString: "https://antigravity.google.com/"))
    let model = AntigravityModel(
        preview: false,
        signIn: {
            await gate.wait()
            return .signedIn(source)
        })
    model.activate()
    model.beginLogin()
    model.cancelLogin()
    await gate.open()
    await Task.yield()
    #expect(!model.waitingForLogin && model.webAccounts.isEmpty && model.loginNotice == nil)

    let manual = AntigravityModel(preview: false, signIn: { .manualEntry })
    manual.activate()
    manual.beginLogin()
    await waitUntil { manual.pendingEmail != nil }
    manual.editPendingEmail("manual@example.com")
    #expect(manual.addAccount(email: manual.pendingEmail ?? "") == nil)
    #expect(manual.webAccounts.first?.email == "manual@example.com")
    #expect(manual.webAccounts.first?.account.quotaSource == nil)
    #expect(manual.loginNotice == "已添加 manual@example.com")
}

@MainActor
@Test("仅凭邮箱添加和移除账号，刷新 B 单独核验身份并保存来源")
func bindPersistAndDualAccountRefreshIsolation() async throws {
    let t1 = Date(timeIntervalSince1970: 1_796_780_000)
    let t2 = Date(timeIntervalSince1970: 1_796_783_600)

    let bindingA = try #require(
        AntigravityWebAccountBinding(
            email: "a@example.com", browser: .chrome, routeURLString: "https://antigravity.google.com/u/0/"))
    let accountA = AntigravityAccount(source: bindingA)

    var savedPreferences: [AntigravityPreferences] = []
    let recorder = RefreshRecorder()
    let modeBox = SendableBox<Int>(0)

    let model = AntigravityModel(
        preview: false,
        preferences: AntigravityPreferences(accounts: [accountA]),
        persistPreferences: { prefs in
            savedPreferences.append(prefs)
        },
        refreshWebAccount: { binding in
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
    #expect(model.addAccount(email: "invalid") != nil)
    #expect(model.addAccount(email: " B@EXAMPLE.COM ") == nil)
    #expect(model.addAccount(email: "b@example.com") != nil)
    let saved = try #require(savedPreferences.last)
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
        refreshWebAccount: { account in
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
        refreshWebAccount: { binding in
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
        refreshWebAccount: { binding in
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
        refreshWebAccount: { binding in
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
        refreshWebAccount: { _ in
            .init(email: a.email, source: .cli, groups: groups, readAt: date, freshness: .live)
        })
    first.activate()
    first.refreshWebAccount(email: a.email)
    await waitUntil { first.webAccounts.first?.freshness == .live }
    // 身份不符的实时结果不能进入 B 的记录。
    first.refreshWebAccount(email: b.email)
    await waitUntil { first.webAccounts.last?.error != nil }
    first.deactivate()
    history.save(.init(email: a.email, source: .cli, groups: [groups[0]], readAt: .now, freshness: .live))
    let next = AntigravityModel(
        preview: false, preferences: prefs, history: history,
        refreshWebAccount: { _ in
            throw AntigravityWebQuotaError.noWebQuota
        })
    let row = try #require(next.webAccounts.first)
    #expect(row.readAt == date && row.freshness == .recorded && row.readingSource == .cli)
    #expect(row.groups.flatMap(\.windows).map(\.remainingFraction) == [0, 1, 0, 1])
    #expect(row.groups.flatMap(\.windows).allSatisfy { $0.resetHint == nil })
    #expect(next.webAccounts.last?.groups.isEmpty == true)
    next.activate()
    next.refreshWebAccount(email: a.email)
    await waitUntil { next.webAccounts[0].error != nil }
    #expect(next.webAccounts[0].readAt == date && next.webAccounts[0].freshness == .recorded)
    next.removeWebAccount(email: a.email)
    #expect(history.restore(a).readAt == nil)
}
