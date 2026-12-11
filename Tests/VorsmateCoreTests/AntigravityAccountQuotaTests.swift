// [INPUT]: 官方 usage 与状态栏的合成载荷，或显式指定的本机验收账号。
// [OUTPUT]: 核对邮箱、四项额度、读数冲突和其它账号回退行为。
// [POS]: Volair 逐账号额度回归；真机查询需显式启用。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateCore

@testable import VorsmateSystem

private func sampleQuota() -> AntigravityQuotaSnapshot {
    let groups = [("Gemini Models", "gemini"), ("Claude and GPT models", "3p")].map { name, prefix in
        AntigravityQuotaGroup(
            name: name,
            buckets: [
                .init(id: "\(prefix)-weekly", name: "Weekly Limit Remaining", remainingFraction: 0, resetTime: nil),
                .init(id: "\(prefix)-5h", name: "Five Hour Limit Remaining", remainingFraction: 1, resetTime: nil),
            ])
    }
    return .init(groups: groups)
}

private func sampleStatus() throws -> AntigravityStatusLinePayload {
    let json = """
        {"product":"antigravity","email":"current@example.com","quota":{
          "gemini-weekly":{"remaining_fraction":0}, "gemini-5h":{"remaining_fraction":1},
          "3p-weekly":{"remaining_fraction":0},"3p-5h":{"remaining_fraction":1}
        }}
        """
    return try #require(AntigravityCLIIdentityClient.parseStatusLinePayload(Data(json.utf8)))
}

@Test("原生额度使用同一状态栏消息里的邮箱和四项读数，拒绝缺项、禁用、变更和重置时间不符")
func nativeQuotaRequiresAgreement() throws {
    let quota = sampleQuota()
    let status = try sampleStatus()
    let reading = try AntigravityAccountQuotaClient.verifiedReading(usage: quota, status: status)
    #expect(reading.source == .cli && reading.email == "current@example.com")
    #expect(reading.groups.flatMap(\.windows).map(\.remainingFraction) == [0, 1, 0, 1])
    let overrides: [AntigravityStatusLinePayload.Bucket?] = [
        nil, .init(remainingFraction: 0.5, resetTime: nil, disabled: false),
        .init(remainingFraction: 1, resetTime: nil, disabled: true),
        .init(remainingFraction: 1, resetTime: "2026-12-13T00:00:00Z", disabled: nil),
    ]
    for override in overrides {
        var changed = status
        changed.quota["gemini-5h"] = override
        #expect(throws: AntigravityQuotaError.unavailable) {
            try AntigravityAccountQuotaClient.verifiedReading(usage: quota, status: changed)
        }
    }
}

@Test("五小时重置时间随请求滚动时仍采用同账号读数，过大偏差仍拒绝")
func nativeQuotaAcceptsRollingFiveHourReset() throws {
    let expected = Date(timeIntervalSince1970: 1_800_000_000)
    let formatter = ISO8601DateFormatter()
    let quota = AntigravityQuotaSnapshot(groups: [
        AntigravityQuotaGroup(
            name: "Gemini Models",
            buckets: [
                .init(id: "gemini-weekly", name: "Weekly Limit Remaining", remainingFraction: 0, resetTime: nil),
                .init(
                    id: "gemini-5h", name: "Five Hour Limit Remaining", remainingFraction: 1, resetTime: expected),
            ]),
        AntigravityQuotaGroup(
            name: "Claude and GPT models",
            buckets: [
                .init(id: "3p-weekly", name: "Weekly Limit Remaining", remainingFraction: 0, resetTime: nil),
                .init(id: "3p-5h", name: "Five Hour Limit Remaining", remainingFraction: 1, resetTime: nil),
            ]),
    ])
    var status = try sampleStatus()
    status.quota["gemini-5h"] = .init(
        remainingFraction: 1, resetTime: formatter.string(from: expected.addingTimeInterval(60)), disabled: false)
    _ = try AntigravityAccountQuotaClient.verifiedReading(usage: quota, status: status)
    status.quota["gemini-5h"] = .init(
        remainingFraction: 1, resetTime: formatter.string(from: expected.addingTimeInterval(600)), disabled: false)
    #expect(throws: AntigravityQuotaError.unavailable) {
        try AntigravityAccountQuotaClient.verifiedReading(usage: quota, status: status)
    }
}

@Test("刷新当前账号直接用 CLI，其他账号只能使用自己的网页读数")
func nativeQuotaRoutesByEmail() async throws {
    let current = try #require(AntigravityAccount(email: "current@example.com"))
    let other = try #require(AntigravityAccount(email: "other@example.com"))
    let localReading = try AntigravityAccountQuotaClient.verifiedReading(usage: sampleQuota(), status: sampleStatus())
    let client = AntigravityAccountQuotaClient(
        local: { localReading },
        web: { account in
            #expect(account == other)
            throw AntigravityWebQuotaError.noWebQuota
        })
    let native = try await client.refresh(for: current)
    #expect(native == localReading)
    let nativeOnly = try await client.refresh(for: current, mode: .nativeOnly)
    #expect(nativeOnly == localReading)
    await #expect(throws: AntigravityQuotaError.unavailable) {
        try await client.refresh(for: other, mode: .nativeOnly)
    }
    await #expect(throws: AntigravityWebQuotaError.noWebQuota) { try await client.refresh(for: other) }
}

@Test(
    "实机核对当前账号及其预期的原生额度窗口", .enabled(if: ProcessInfo.processInfo.environment["VOLAIR_VERIFY_NATIVE_QUOTA_EMAIL"] != nil)
)
func verifyAntigravityNativeQuotaLive() async throws {
    let email = try #require(ProcessInfo.processInfo.environment["VOLAIR_VERIFY_NATIVE_QUOTA_EMAIL"])
    let account = try #require(AntigravityAccount(email: email))
    let client = AntigravityAccountQuotaClient(
        local: AntigravityAccountQuotaClient.readCurrentCLI,
        web: { _ in
            throw AntigravityQuotaError.unavailable
        })
    let reading = try await client.refresh(for: account)
    #expect(reading.source == .cli && reading.email == account.email)
    if ProcessInfo.processInfo.environment["VOLAIR_VERIFY_WEEKLY_ONLY"] == "1" {
        #expect(reading.groups.map(\.name) == ["Gemini Models"])
        #expect(reading.groups.flatMap(\.windows).map(\.name) == ["Weekly Limit Remaining"])
    } else {
        #expect(reading.groups.flatMap(\.windows).count == 4)
    }
}

@Test("CLI 额度验证失败归属已核实的当前账号，其他账号独立查询")
func nativeVerificationErrorKeepsItsAccount() async throws {
    let current = try #require(AntigravityAccount(email: "current@example.com"))
    let other = try #require(AntigravityAccount(email: "other@example.com"))
    let usage = AntigravityQuotaClient(
        timeout: 1, locateExecutable: { URL(fileURLWithPath: "/test/agy") },
        run: { _, _, _, _ in
            .init(
                status: 1,
                output:
                    "Error: Eligibility check failed: Your current account is not eligible for Antigravity. Verify your account to continue."
            )
        })
    let client = AntigravityAccountQuotaClient(
        local: {
            _ = try await usage.read()
            throw AntigravityQuotaError.unavailable
        },
        currentEmail: { current.email },
        web: { account in
            #expect(account == other)
            throw AntigravityWebQuotaError.noWebQuota
        })
    await #expect(throws: AntigravityQuotaError.accountVerificationRequired) { try await client.refresh(for: current) }
    await #expect(throws: AntigravityWebQuotaError.noWebQuota) { try await client.refresh(for: other) }
}

@Test("原生 CLI 只返回每周 Gemini 时保留真实零值，仍拒绝未经身份复核的窗口")
func verifiesWeeklyOnlyCLIQuota() throws {
    let only = AntigravityQuotaGroup(
        name: "Gemini Models",
        buckets: [
            .init(id: "gemini-weekly", name: "Weekly Limit Remaining", remainingFraction: 0, resetTime: nil)
        ])
    var status = try sampleStatus()
    status.quota = ["gemini-weekly": .init(remainingFraction: 0, resetTime: nil, disabled: false)]
    let reading = try AntigravityAccountQuotaClient.verifiedReading(usage: .init(groups: [only]), status: status)
    #expect(reading.groups.map(\.name) == ["Gemini Models"])
    #expect(reading.groups.flatMap(\.windows).map(\.name) == ["Weekly Limit Remaining"])
    #expect(reading.groups.flatMap(\.windows).map(\.remainingFraction) == [0])
    status.quota.removeAll()
    #expect(throws: AntigravityQuotaError.unavailable) {
        try AntigravityAccountQuotaClient.verifiedReading(usage: .init(groups: [only]), status: status)
    }
}
