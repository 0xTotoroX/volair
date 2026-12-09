// [INPUT]: 内存预览选项、模块生命周期与完全离线的双账号 A/B 替身执行器。
// [OUTPUT]: 默认浏览器登录与返回确认、预览隔离、邮箱管理与官网来源缓存持久化、单行刷新隔离、错误回退保留原读数与乱序响应丢弃的回归验证。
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
        openLogin: { _ in
            Issue.record("预览打开了浏览器")
            return .failed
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
@Test("添加打开 Google 账号选择器，回到面板后才建议官网邮箱，确认后才保存")
func defaultBrowserLoginAndConfirmation() async throws {
    let source = try #require(
        AntigravityWebAccountBinding(
            email: "chosen@example.com", browser: .egoLite, routeURLString: "https://antigravity.google.com/u/2/"))
    var opened: [URL] = []
    var saved: [AntigravityPreferences] = []
    let model = AntigravityModel(
        preview: false, persistPreferences: { saved.append($0) },
        openLogin: {
            opened.append($0)
            return .opened(.egoLite)
        },
        readLoginPage: { browser in
            #expect(browser == .egoLite)
            return source
        })
    model.activate()
    model.beginLogin()
    let url = try #require(opened.first)
    #expect(opened.count == 1)
    #expect(url.scheme == "https" && url.host == "accounts.google.com" && url.path == "/AccountChooser")
    #expect(
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [
            URLQueryItem(name: "continue", value: "https://antigravity.google.com/")
        ])
    model.panelDidChangeVisibility(false)
    #expect(model.pendingEmail == "")
    model.panelDidChangeVisibility(true)
    await waitUntil { model.pendingEmail == source.email }
    #expect(model.webAccounts.isEmpty && saved.isEmpty)
    let email = try #require(model.pendingEmail)
    #expect(model.addAccount(email: email) == nil)
    #expect(saved.last?.accounts == [AntigravityAccount(source: source)])
    #expect(model.pendingEmail == nil)
}

@MainActor
@Test("其他默认浏览器、打开失败与主动取消均保留手工邮箱入口或安全退出")
func loginWithOtherDefaultBrowserOrLaunchFailure() {
    for outcome in [AntigravityModel.LoginLaunch.opened(nil), .failed] {
        var openCount = 0
        let model = AntigravityModel(
            preview: false,
            openLogin: { _ in
                openCount += 1
                return outcome
            },
            readLoginPage: { _ in
                Issue.record("不应读取其他浏览器")
                throw AntigravityWebQuotaError.unavailable
            })
        model.activate()
        model.beginLogin()
        model.panelDidChangeVisibility(true)
        #expect(openCount == 1 && model.pendingEmail == "")
        if case .failed = outcome { #expect(model.webError != nil) }
        model.cancelLogin()
        #expect(model.pendingEmail == nil && model.webError == nil && model.webAccounts.isEmpty)
        model.beginLogin()
        model.editPendingEmail("manual@example.com")
        #expect(model.addAccount(email: model.pendingEmail ?? "") == nil)
        #expect(model.webAccounts.first?.email == "manual@example.com")
        #expect(model.webAccounts.first?.account.quotaSource == nil)
    }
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
            return AntigravityWebAccountReading(
                email: binding.email,
                browser: chromeBinding.browser,
                routeURLString: chromeBinding.routeURLString,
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
            return AntigravityWebAccountReading(
                email: binding.email,
                browser: chromeBinding.browser,
                routeURLString: chromeBinding.routeURLString,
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
