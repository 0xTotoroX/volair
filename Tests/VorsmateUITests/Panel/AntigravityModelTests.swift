// [INPUT]: 内存预览选项、模块生命周期与完全离线的双账号 A/B 替身执行器。
// [OUTPUT]: 预览隔离、B 刷新不改 A、归属不符/缓存/失败保留原读数、未安装 Magpie 降级与并发过期响应的回归验证。
// [POS]: 测试 Volair AntigravityModel，不启动 CLI、Magpie 或桌面应用。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateSystem

@testable import Vorsmate

private actor RefreshRecorder {
    private(set) var requestedUsers: [String] = []

    func record(_ user: String) {
        requestedUsers.append(user)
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
@Test("Antigravity 预览刷新只用样例，停用清除读数与 Magpie 列表")
func antigravityPreviewDoesNotRunCLI() {
    let model = AntigravityModel(
        preview: true,
        preloadPreviewSnapshot: false,
        read: {
            Issue.record("预览调用了真实当前额度入口")
            return .init(groups: [])
        },
        listMagpieAccounts: {
            Issue.record("预览调用了真实 Magpie 账号列表入口")
            return []
        },
        refreshMagpieAccount: { _, _, _ in
            Issue.record("预览调用了真实 Magpie 逐账号刷新入口")
            return .init(user: "a@example.com", windows: [], freshness: .recorded)
        })
    model.refresh()
    model.loadMagpieAccounts()
    #expect(model.snapshot == nil)
    #expect(model.magpieAccounts.isEmpty)

    model.activate()
    model.refresh()
    let sample = model.snapshot
    #expect(sample?.groups.count == 2)
    #expect(model.readAt == nil)

    model.loadMagpieAccounts()
    #expect(model.magpieAccountsLoaded)
    #expect(model.magpieAccounts.count == 2)
    model.refreshMagpieAccount(user: "beta@example.com")
    #expect(model.magpieAccounts[1].freshness == .recorded)

    model.openAntigravity()
    #expect(model.snapshot == sample)
    model.deactivate()
    model.refresh()
    #expect(model.snapshot == nil)
    #expect(model.magpieAccounts.isEmpty)
    #expect(!model.refreshing)
}

@MainActor
@Test("双账号 A/B 单独刷新 B 只请求 B 且 A 保持不变，归属不符/缓存/失败保留上次读数与时间")
func dualAccountRefreshIsolationMismatchCacheAndFailure() async {
    let t1 = Date(timeIntervalSince1970: 1_796_780_000)
    let t2 = Date(timeIntervalSince1970: 1_796_783_600)
    let t3 = Date(timeIntervalSince1970: 1_796_787_200)

    let accountA = MagpieAntigravityAccountQuota(
        user: "a@example.com",
        plan: "Pro",
        windows: [.init(name: "Gemini 5h", remainingFraction: 0.70, resetTime: t2)],
        readAt: t1,
        freshness: .recorded)
    let accountB = MagpieAntigravityAccountQuota(
        user: "b@example.com",
        plan: "Ultra",
        windows: [.init(name: "Gemini 5h", remainingFraction: 0.40, resetTime: t2)],
        readAt: t1,
        freshness: .recorded)

    let recorder = RefreshRecorder()
    let modeBox = SendableBox<Int>(0)

    let model = AntigravityModel(
        preview: false,
        preloadPreviewSnapshot: false,
        read: {
            .init(groups: [.init(name: "Gemini", buckets: [.init(name: "5h", remainingFraction: 0.9, resetTime: nil)])])
        },
        listMagpieAccounts: { [accountA, accountB] },
        refreshMagpieAccount: { user, allowedUsers, _ in
            await recorder.record(user)
            #expect(allowedUsers == Set(["a@example.com", "b@example.com"]))
            switch modeBox.get() {
            case 0:
                // 正常刷新 B，返回新 readAt -> .live
                return MagpieAntigravityAccountQuota(
                    user: "b@example.com",
                    plan: "Ultra",
                    windows: [.init(name: "Gemini 5h", remainingFraction: 0.55, resetTime: t3)],
                    readAt: t2,
                    freshness: .live)
            case 1:
                // 归属不符：请求 B 却返回 A
                return MagpieAntigravityAccountQuota(
                    user: "a@example.com",
                    windows: [.init(name: "Gemini 5h", remainingFraction: 0.99, resetTime: t3)],
                    readAt: t3,
                    freshness: .live)
            case 2:
                // 冷却缓存：不得标为实时，且保留上次读数 55% 与 t2
                return MagpieAntigravityAccountQuota(
                    user: "b@example.com",
                    windows: [.init(name: "Gemini 5h", remainingFraction: 0.12, resetTime: t3)],
                    readAt: t2,
                    freshness: .cached,
                    cachedReason: "30 秒冷却内返回缓存")
            default:
                // 刷新失败：保留上次读数 55% 与 t2
                throw MagpieAntigravityQuotaError.accountRefreshFailed("上游查询超时")
            }
        })

    model.activate()
    model.loadMagpieAccounts()
    await waitUntil { model.magpieAccountsLoaded && !model.loadingMagpieAccounts }
    #expect(model.magpieAccounts.count == 2)
    let originalA = model.magpieAccounts[0]

    // 1. 仅刷新 B：B 变为实时 55%@t2，A 完全不变
    model.refreshMagpieAccount(user: "b@example.com")
    await waitUntil { !model.magpieAccounts[1].refreshing && model.magpieAccounts[1].readAt == t2 }
    #expect(await recorder.requestedUsers == ["b@example.com"])
    #expect(model.magpieAccounts[0] == originalA)
    #expect(model.magpieAccounts[1].freshness == .live)
    #expect(model.magpieAccounts[1].windows.first?.remainingFraction == 0.55)
    #expect(model.magpieAccounts[1].readAt == t2)

    // 2. 归属不符：保留 B 原读数 55%@t2，降级为非实时，报错且不改动 A
    modeBox.set(1)
    model.refreshMagpieAccount(user: "b@example.com")
    await waitUntil { !model.magpieAccounts[1].refreshing && model.magpieAccounts[1].error != nil }
    #expect(model.magpieAccounts[0] == originalA)
    #expect(model.magpieAccounts[1].freshness != .live)
    #expect(model.magpieAccounts[1].windows.first?.remainingFraction == 0.55)
    #expect(model.magpieAccounts[1].readAt == t2)
    #expect(model.magpieAccounts[1].error == MagpieAntigravityQuotaError.identityMismatch.errorDescription)

    // 3. 缓存响应：保留 B 原读数 55%@t2，标为缓存而非实时
    modeBox.set(2)
    model.refreshMagpieAccount(user: "b@example.com")
    await waitUntil { !model.magpieAccounts[1].refreshing && model.magpieAccounts[1].freshness == .cached }
    #expect(model.magpieAccounts[0] == originalA)
    #expect(model.magpieAccounts[1].freshness == .cached)
    #expect(model.magpieAccounts[1].cachedReason == "30 秒冷却内返回缓存")
    #expect(model.magpieAccounts[1].windows.first?.remainingFraction == 0.55)
    #expect(model.magpieAccounts[1].readAt == t2)

    // 4. 失败响应：保留 B 原读数 55%@t2，显示失败信息且不为实时
    modeBox.set(3)
    model.refreshMagpieAccount(user: "b@example.com")
    await waitUntil { !model.magpieAccounts[1].refreshing && model.magpieAccounts[1].error == "上游查询超时" }
    #expect(model.magpieAccounts[0] == originalA)
    #expect(model.magpieAccounts[1].freshness != .live)
    #expect(model.magpieAccounts[1].windows.first?.remainingFraction == 0.55)
    #expect(model.magpieAccounts[1].readAt == t2)

    // 5. 未列出账号与选项注入在调用执行器前被拦截
    model.refreshMagpieAccount(user: "--json")
    model.refreshMagpieAccount(user: "unlisted@example.com")
    #expect(await recorder.requestedUsers.count == 4)
    #expect(model.magpieError == MagpieAntigravityQuotaError.invalidAccount.errorDescription)
}

@MainActor
@Test("未安装 Magpie 时保留原当前登录额度功能并显示合理错误")
func missingMagpiePreservesCurrentLoginQuota() async {
    let model = AntigravityModel(
        preview: false,
        preloadPreviewSnapshot: false,
        read: {
            AntigravityQuotaSnapshot(groups: [
                .init(name: "Gemini", buckets: [.init(name: "5 小时", remainingFraction: 0.80, resetTime: nil)])
            ])
        },
        listMagpieAccounts: {
            throw MagpieAntigravityQuotaError.missingMagpie
        },
        refreshMagpieAccount: { _, _, _ in
            Issue.record("未安装 Magpie 且列表为空时不应触发逐账号刷新")
            throw MagpieAntigravityQuotaError.missingMagpie
        })

    model.activate()
    model.refresh()
    await waitUntil { !model.refreshing && model.snapshot != nil }
    #expect(model.snapshot?.groups.first?.buckets.first?.remainingFraction == 0.80)
    #expect(model.error == nil)

    model.loadMagpieAccounts()
    await waitUntil { !model.loadingMagpieAccounts && model.magpieError != nil }
    #expect(model.magpieError == MagpieAntigravityQuotaError.missingMagpie.errorDescription)
    #expect(model.snapshot?.groups.first?.buckets.first?.remainingFraction == 0.80)
    #expect(model.error == nil)
}

@MainActor
@Test("并发刷新与乱序过期响应不会覆盖较新读数，也不会串写其他账号")
func concurrentAndStaleResponsesAreHandledSafely() async {
    let t1 = Date(timeIntervalSince1970: 1_796_780_000)
    let t2 = Date(timeIntervalSince1970: 1_796_783_600)
    let t3 = Date(timeIntervalSince1970: 1_796_787_200)

    let accountA = MagpieAntigravityAccountQuota(
        user: "a@example.com",
        windows: [.init(name: "Gemini 5h", remainingFraction: 0.70, resetTime: nil)],
        readAt: t1,
        freshness: .recorded)
    let accountB = MagpieAntigravityAccountQuota(
        user: "b@example.com",
        windows: [.init(name: "Gemini 5h", remainingFraction: 0.40, resetTime: nil)],
        readAt: t1,
        freshness: .recorded)

    let staleGateB = AsyncGate()
    let startedFirstB = AsyncGate()
    let bCallCount = SendableBox<Int>(0)

    let model = AntigravityModel(
        preview: false,
        preloadPreviewSnapshot: false,
        read: { .init(groups: []) },
        listMagpieAccounts: { [accountA, accountB] },
        refreshMagpieAccount: { user, _, _ in
            if user == "a@example.com" {
                return MagpieAntigravityAccountQuota(
                    user: "a@example.com",
                    windows: [.init(name: "Gemini 5h", remainingFraction: 0.65, resetTime: nil)],
                    readAt: t2,
                    freshness: .live)
            }
            let call = bCallCount.incrementAndGet()
            if call == 1 {
                await startedFirstB.open()
                // 即使忽略取消并晚到，也必须被请求代际丢弃。
                await staleGateB.wait()
                return MagpieAntigravityAccountQuota(
                    user: "b@example.com",
                    windows: [.init(name: "Gemini 5h", remainingFraction: 0.10, resetTime: nil)],
                    readAt: t2,
                    freshness: .live)
            }
            return MagpieAntigravityAccountQuota(
                user: "b@example.com",
                windows: [.init(name: "Gemini 5h", remainingFraction: 0.85, resetTime: nil)],
                readAt: t3,
                freshness: .live)
        })

    model.activate()
    model.loadMagpieAccounts()
    await waitUntil { model.magpieAccountsLoaded && !model.loadingMagpieAccounts }

    // 并发启动 B 的第一次慢请求与 A 的请求
    model.refreshMagpieAccount(user: "b@example.com")
    model.refreshMagpieAccount(user: "a@example.com")
    await startedFirstB.wait()
    await waitUntil { !model.magpieAccounts[0].refreshing && model.magpieAccounts[0].readAt == t2 }
    #expect(model.magpieAccounts[0].windows.first?.remainingFraction == 0.65)
    #expect(model.magpieAccounts[0].freshness == .live)

    // 在 B 第一次慢请求尚未结束时发起第二次请求并立即完成（85%@t3）
    model.refreshMagpieAccount(user: "b@example.com")
    await waitUntil { !model.magpieAccounts[1].refreshing && model.magpieAccounts[1].readAt == t3 }
    #expect(model.magpieAccounts[1].windows.first?.remainingFraction == 0.85)
    #expect(model.magpieAccounts[1].freshness == .live)

    // 释放第一次慢请求（10%@t2），确认其过期响应被丢弃，不覆盖 85%@t3
    await staleGateB.open()
    try? await Task.sleep(nanoseconds: 50_000_000)
    #expect(model.magpieAccounts[1].windows.first?.remainingFraction == 0.85)
    #expect(model.magpieAccounts[1].readAt == t3)
    #expect(model.magpieAccounts[1].freshness == .live)
    #expect(model.magpieAccounts[0].windows.first?.remainingFraction == 0.65)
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
