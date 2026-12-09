// [INPUT]: 内存预览选项、模块生命周期与完全离线的双账号 A/B 替身执行器。
// [OUTPUT]: 预览隔离、当前 agy 查询保留、账号绑定持久化、单行刷新隔离、错误回退保留原读数与乱序响应丢弃的回归验证。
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
        preloadPreviewSnapshot: false,
        read: {
            Issue.record("预览调用了真实当前额度入口")
            return .init(groups: [])
        },
        detectInstalledBrowsers: {
            Issue.record("预览探测了本机浏览器")
            return []
        },
        openOfficialPortal: { _ in
            Issue.record("预览打开了真实浏览器")
        },
        bindCurrentWebPage: { _ in
            Issue.record("预览绑定了真实浏览器标签页")
            throw AntigravityWebQuotaError.unavailable
        },
        refreshWebAccount: { _ in
            Issue.record("预览刷新了真实浏览器账号")
            throw AntigravityWebQuotaError.unavailable
        })

    model.refresh()
    #expect(model.snapshot == nil)

    model.activate()
    model.refresh()
    #expect(model.snapshot?.groups.count == 2)
    #expect(model.readAt == nil)
    #expect(model.webAccounts.count == 2)

    model.refreshWebAccount(email: "beta@example.com")
    #expect(model.webAccounts[1].freshness == .live)
    #expect(model.webAccounts[1].groups.count == 2)

    model.openOfficialWebPortal()
    model.openAntigravity()
    model.deactivate()
    #expect(model.snapshot == nil)
    #expect(model.webAccounts[1].groups.isEmpty)
    #expect(!model.refreshing)
}

@MainActor
@Test("绑定当前页、切换浏览器与移除账号持久化，双账号单独刷新 B 不影响 A 和当前 agy 读数")
func bindPersistAndDualAccountRefreshIsolation() async throws {
    let t1 = Date(timeIntervalSince1970: 1_796_780_000)
    let t2 = Date(timeIntervalSince1970: 1_796_783_600)
    let t3 = Date(timeIntervalSince1970: 1_796_787_200)

    let bindingA = try #require(
        AntigravityWebAccountBinding(
            email: "a@example.com", browser: .chrome, routeURLString: "https://antigravity.google.com/u/0/"))
    let bindingB = try #require(
        AntigravityWebAccountBinding(
            email: "b@example.com", browser: .egoLite, routeURLString: "https://antigravity.google.com/u/1/"))

    var savedPreferences: [AntigravityPreferences] = []
    let recorder = RefreshRecorder()
    let modeBox = SendableBox<Int>(0)

    let model = AntigravityModel(
        preview: false,
        preloadPreviewSnapshot: false,
        preferences: AntigravityPreferences(preferredBrowser: .chrome, accounts: [bindingA]),
        persistPreferences: { prefs in
            savedPreferences.append(prefs)
        },
        read: {
            .init(groups: [
                .init(name: "Gemini", buckets: [.init(name: "5 小时", remainingFraction: 0.9, resetTime: nil)])
            ])
        },
        detectInstalledBrowsers: { [.chrome, .egoLite] },
        bindCurrentWebPage: { browser in
            #expect(browser == .egoLite)
            return bindingB
        },
        refreshWebAccount: { binding in
            await recorder.record(binding.email)
            switch modeBox.get() {
            case 0:
                return AntigravityWebAccountReading(
                    email: "b@example.com",
                    browser: .egoLite,
                    routeURLString: "https://antigravity.google.com/u/1/",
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
                return AntigravityWebAccountReading(
                    email: "a@example.com",
                    browser: .egoLite,
                    routeURLString: "https://antigravity.google.com/u/0/",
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
    // 1. 保留当前 agy 登录额度刷新
    model.refresh()
    await waitUntil { !model.refreshing && model.snapshot != nil }
    #expect(model.snapshot?.groups.first?.buckets.first?.remainingFraction == 0.9)

    // 2. 切换首选浏览器并绑定第二个账号 B，确认持久化
    model.selectBrowser(.egoLite)
    model.bindCurrentWebAccount()
    await waitUntil { !model.bindingWebAccount && model.webAccounts.count == 2 }
    #expect(savedPreferences.last?.preferredBrowser == .egoLite)
    #expect(savedPreferences.last?.accounts == [bindingA, bindingB])

    let originalA = model.webAccounts[0]

    // 3. 单独刷新 B：B 更新为实时 55%@t1，A 和顶部 agy 读数完全不变
    model.refreshWebAccount(email: "b@example.com")
    await waitUntil { !model.webAccounts[1].refreshing && model.webAccounts[1].readAt == t1 }
    #expect(await recorder.requestedEmails == ["b@example.com"])
    #expect(model.webAccounts[0] == originalA)
    #expect(model.webAccounts[1].freshness == .live)
    #expect(model.webAccounts[1].groups.first?.windows.first?.remainingFraction == 0.55)
    #expect(model.snapshot?.groups.first?.buckets.first?.remainingFraction == 0.9)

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
    #expect(savedPreferences.last?.accounts == [bindingA])
    _ = t3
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
        preloadPreviewSnapshot: false,
        preferences: AntigravityPreferences(preferredBrowser: .chrome, accounts: [bindingA, bindingB]),
        read: { .init(groups: []) },
        detectInstalledBrowsers: { [.chrome] },
        refreshWebAccount: { binding in
            if binding.email == "a@example.com" {
                return AntigravityWebAccountReading(
                    email: "a@example.com",
                    browser: .chrome,
                    routeURLString: "https://antigravity.google.com/u/0/",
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
                return AntigravityWebAccountReading(
                    email: "b@example.com",
                    browser: .chrome,
                    routeURLString: "https://antigravity.google.com/u/1/",
                    groups: [
                        .init(
                            name: "Gemini Models",
                            windows: [.init(name: "Five Hour Limit Remaining", remainingFraction: 0.10)])
                    ],
                    readAt: t2,
                    freshness: .live)
            }
            return AntigravityWebAccountReading(
                email: "b@example.com",
                browser: .chrome,
                routeURLString: "https://antigravity.google.com/u/1/",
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
@Test("移除账号持久化失败时不取消在途刷新，同邮箱更换浏览器先保存再作废旧请求")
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
        preloadPreviewSnapshot: false,
        preferences: AntigravityPreferences(preferredBrowser: .chrome, accounts: [chromeBinding]),
        persistPreferences: { _ in
            if shouldFailSave.get() {
                throw SaveFailure()
            }
        },
        read: { .init(groups: []) },
        detectInstalledBrowsers: { [.chrome, .egoLite] },
        bindCurrentWebPage: { _ in egoBinding },
        refreshWebAccount: { binding in
            await startedRefresh.open()
            await releaseRefresh.wait()
            return AntigravityWebAccountReading(
                email: binding.email,
                browser: binding.browser,
                routeURLString: binding.routeURLString,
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

    // 2. 启动旧 Chrome 绑定的慢刷新，中途改绑为 ego lite（先保存失败不改状态，后保存成功取消旧请求）
    let startedOldBrowser = AsyncGate()
    let releaseOldBrowser = AsyncGate()
    let rebindFailSave = SendableBox<Bool>(true)
    var persistedSnapshots: [AntigravityPreferences] = []

    let model2 = AntigravityModel(
        preview: false,
        preloadPreviewSnapshot: false,
        preferences: AntigravityPreferences(preferredBrowser: .chrome, accounts: [chromeBinding]),
        persistPreferences: { prefs in
            if rebindFailSave.get() { throw SaveFailure() }
            persistedSnapshots.append(prefs)
        },
        read: { .init(groups: []) },
        detectInstalledBrowsers: { [.chrome, .egoLite] },
        bindCurrentWebPage: { _ in egoBinding },
        refreshWebAccount: { binding in
            await startedOldBrowser.open()
            await releaseOldBrowser.wait()
            return AntigravityWebAccountReading(
                email: binding.email,
                browser: binding.browser,
                routeURLString: binding.routeURLString,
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

    // 改绑保存失败：原 Chrome 绑定与在途刷新保持完整
    model2.bindCurrentWebAccount()
    await waitUntil { !model2.bindingWebAccount && model2.webError != nil }
    #expect(model2.webAccounts[0].binding == chromeBinding)
    #expect(model2.webAccounts[0].refreshing)

    // 改绑保存成功：立即切换为 ego lite 绑定并作废旧 Chrome 刷新
    rebindFailSave.set(false)
    model2.bindCurrentWebAccount()
    await waitUntil { !model2.bindingWebAccount && model2.webAccounts[0].binding == egoBinding }
    #expect(!model2.webAccounts[0].refreshing)
    #expect(persistedSnapshots.last?.accounts == [egoBinding])

    // 释放旧 Chrome 绑定的迟到响应，确认不会覆盖新绑定结果
    await releaseOldBrowser.open()
    try? await Task.sleep(nanoseconds: 50_000_000)
    #expect(model2.webAccounts[0].binding == egoBinding)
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
