// [INPUT]: 普通 agy 的 usage 读数、官方状态栏的账号与额度，以及已保存的官网位置。
// [OUTPUT]: 账号行与信息页共享同一套 CLI 身份和额度校验，保留核验过的原始窗口和重置时刻。官网读取仅供主动刷新。
// [POS]: Volair 账号行刷新入口；打开面板或切号后并行核验本机用量和状态栏，手动刷新可共用在途查询。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import VorsmateCore
import os

package enum AntigravityQuotaRefreshMode: Equatable, Sendable {
    case nativeOnly
    case nativeOrWeb
}

package actor AntigravityAccountQuotaClient {
    typealias NativeRead = @Sendable () async throws -> AntigravityAccountQuotaReading
    typealias WebRead = @Sendable (AntigravityAccount) async throws -> AntigravityAccountQuotaReading
    private let local: NativeRead
    private let web: WebRead
    private let currentEmail: @Sendable () async -> String?
    private enum NativeResult {
        case reading(AntigravityAccountQuotaReading)
        case failure(email: String?, reason: AntigravityQuotaError)
    }
    private var flight: Task<NativeResult, Never>?
    private var waiters: Set<UUID> = []

    package init() {
        currentEmail = { try? await AntigravityCLILogin().currentAccount().email }
        local = Self.readCurrentCLI
        web = AntigravityWebQuotaClient().refreshQuota(for:)
    }

    init(
        local: @escaping NativeRead, currentEmail: @escaping @Sendable () async -> String? = { nil },
        web: @escaping WebRead
    ) {
        self.currentEmail = currentEmail
        self.local = local
        self.web = web
    }

    package func refresh(
        for account: AntigravityAccount, mode: AntigravityQuotaRefreshMode = .nativeOrWeb
    ) async throws -> AntigravityAccountQuotaReading {
        try Task.checkCancellation()
        if mode == .nativeOnly {
            // 面板打开及切号已有目标邮箱，直接以状态栏里的实际邮箱和额度核验。
            let reading = try await local()
            try Task.checkCancellation()
            guard reading.normalizedEmail == account.email else { throw AntigravityQuotaError.unavailable }
            return reading
        }
        let current = await sharedNativeResult()
        try Task.checkCancellation()
        switch current {
        case .reading(let reading) where reading.normalizedEmail == account.email: return reading
        case .failure(let email, let reason) where email == account.email: throw reason
        default:
            return try await web(account)
        }
    }

    private func sharedNativeResult() async -> NativeResult {
        let waiter = UUID()
        waiters.insert(waiter)
        let query =
            flight
            ?? Task { [local, currentEmail] in
                await Self.queryNative(local: local, currentEmail: currentEmail)
            }
        flight = query
        let current = await withTaskCancellationHandler {
            await query.value
        } onCancel: {
            Task { await self.release(waiter) }
        }
        release(waiter)
        return current
    }

    private static func queryNative(
        local: NativeRead, currentEmail: @Sendable () async -> String?
    ) async -> NativeResult {
        let before = await currentEmail()
        do { return .reading(try await local()) } catch {
            let reason = (error as? AntigravityQuotaError) ?? .unavailable
            guard !Task.isCancelled, let before, await currentEmail() == before
            else { return .failure(email: nil, reason: reason) }
            return .failure(email: before, reason: reason)
        }
    }

    private func release(_ waiter: UUID) {
        guard waiters.remove(waiter) != nil, waiters.isEmpty else { return }
        flight?.cancel()
        flight = nil
    }

    static func readCurrentCLI() async throws -> AntigravityAccountQuotaReading {
        try await readVerifiedCLI().reading
    }

    static func readVerifiedCLI() async throws -> (
        usage: AntigravityQuotaSnapshot, reading: AntigravityAccountQuotaReading
    ) {
        // 两个进程同时启动。usage 确定窗口集合后，状态栏才可交回包含全部窗口的一帧。
        let required = OSAllocatedUnfairLock(initialState: Set<String>?.none)
        async let status = AntigravityCLIIdentityClient().readStatus {
            required.withLock { $0 }
        }
        let usage = try await AntigravityQuotaClient().read()
        let ids = Set(
            usage.groups.filter { AntigravityWebQuotaParser.requiredGroupNames.contains($0.name) }
                .flatMap(\.buckets).filter {
                    !$0.isDisabled && AntigravityWebQuotaParser.requiredWindowNames.contains($0.name)
                }
                .compactMap(\.id))
        guard !ids.isEmpty else { throw AntigravityQuotaError.unavailable }
        required.withLock { $0 = ids }
        return (usage, try await verifiedReading(usage: usage, status: status))
    }

    static func verifiedReading(usage: AntigravityQuotaSnapshot, status: AntigravityStatusLinePayload) throws
        -> AntigravityAccountQuotaReading
    {
        guard let email = status.verifiedEmail,
            !["error", "authenticating"].contains(status.agentState?.lowercased() ?? "")
        else { throw AntigravityCLIIdentityError.notAuthenticated }
        var seenIDs: Set<String> = []
        let groups = try AntigravityWebQuotaParser.requiredGroupNames.compactMap {
            name -> AntigravityQuotaGroupReading? in
            let groups = usage.groups.filter { $0.name == name }
            guard !groups.isEmpty else { return nil }
            guard groups.count == 1, let group = groups.first else { throw AntigravityQuotaError.unavailable }
            let windows = try AntigravityWebQuotaParser.requiredWindowNames.compactMap {
                windowName -> AntigravityQuotaWindowReading? in
                let matches = group.buckets.filter { $0.name == windowName }
                guard !matches.isEmpty else { return nil }
                guard matches.count == 1, let bucket = matches.first, !bucket.isDisabled,
                    let id = bucket.id, seenIDs.insert(id).inserted, let current = status.quota[id],
                    current.disabled != true, let value = current.remainingFraction, (0...1).contains(value),
                    let refreshed = bucket.remainingFraction, abs(value - refreshed) < 0.000001
                else { throw AntigravityQuotaError.unavailable }
                // 邮箱和显示的数值来自同一条状态栏消息。usage 提供本次刷新的分组和窗口名称。
                let reset: Date?
                if let stamp = current.resetTime {
                    guard let parsed = AntigravityQuotaClient.parseISO8601Date(stamp),
                        let expected = bucket.resetTime,
                        // 五小时窗口会在每次官方请求时向前滚动，usage 与状态栏两次请求可差数十秒。
                        abs(parsed.timeIntervalSince(expected)) <= 300
                    else { throw AntigravityQuotaError.unavailable }
                    reset = parsed
                } else {
                    guard bucket.resetTime == nil else { throw AntigravityQuotaError.unavailable }
                    reset = nil
                }
                let hint = reset.map { "重置时间 \($0.formatted(date: .abbreviated, time: .shortened))" }
                return AntigravityQuotaWindowReading(
                    name: windowName, remainingFraction: value, resetHint: hint, resetAt: reset)
            }
            guard !windows.isEmpty else { return nil }
            return AntigravityQuotaGroupReading(name: name, windows: windows)
        }
        guard !groups.isEmpty else { throw AntigravityQuotaError.unavailable }
        return AntigravityAccountQuotaReading(
            email: email, source: .cli, groups: groups, readAt: .now, freshness: .live)
    }
}

package enum AntigravityQuotaFreshness: Equatable, Sendable {
    /// 本次已核验账号和额度，网页已完成刷新，或 CLI 的 usage 与含邮箱的状态栏读数一致。
    case live
    /// 上次保留读数或非本次实时刷新确认的读数。
    case recorded
}

package struct AntigravityQuotaWindowReading: Codable, Equatable, Sendable {
    package let name: String
    package let remainingFraction: Double
    package let resetHint: String?
    package let resetAt: Date?

    package var isExhausted: Bool {
        remainingFraction == 0
    }

    package init(name: String, remainingFraction: Double, resetHint: String? = nil, resetAt: Date? = nil) {
        self.name = name
        self.remainingFraction = min(max(remainingFraction, 0), 1)
        let hint = resetHint?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.resetHint = hint?.isEmpty == false ? hint : nil
        self.resetAt = resetAt
    }
}

package struct AntigravityQuotaGroupReading: Codable, Equatable, Sendable {
    package let name: String
    package let windows: [AntigravityQuotaWindowReading]

    package init(name: String, windows: [AntigravityQuotaWindowReading]) {
        self.name = name
        self.windows = windows
    }
}

package struct AntigravityAccountQuotaReading: Equatable, Sendable {
    package let email: String
    package enum Source: Equatable, Sendable {
        case cli
        case web(browser: AntigravityBrowser, route: String)
    }

    package let source: Source
    package let groups: [AntigravityQuotaGroupReading]
    package let readAt: Date
    package let freshness: AntigravityQuotaFreshness

    package var normalizedEmail: String {
        AntigravityOfficialOrigin.normalizeEmail(email)
    }

    package init(
        email: String,
        source: Source,
        groups: [AntigravityQuotaGroupReading],
        readAt: Date,
        freshness: AntigravityQuotaFreshness
    ) {
        self.email = AntigravityOfficialOrigin.normalizeEmail(email)
        self.source = source
        self.groups = groups
        self.readAt = readAt
        self.freshness = freshness
    }
}
