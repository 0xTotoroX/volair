// [INPUT]: 四种本机 Agent 的合成用量响应、Grok 省略用量的有效周周期和显式启用的只读实机验收。
// [OUTPUT]: 剩余量转换、重置时刻、周期、零值、缺项、无效结果和来源独立性。
// [POS]: 信息页 Agent 额度的解析和实机测试入口。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing

@testable import VorsmateSystem

@Suite("Agent 额度")
struct AgentQuotaTests {
    @Test("未勾选的来源不参加查询，全部隐藏时允许空列表")
    func visibility() {
        #expect(AgentQuotaSource.selected(excluding: ["copilot"], preview: true) == [.codex, .grok, .antigravity])
        let keys = Set(AgentQuotaSource.allCases.map(\.preferenceKey))
        #expect(keys.count == AgentQuotaSource.allCases.count)
        #expect(AgentQuotaSource.selected(excluding: keys, preview: true).isEmpty)
    }

    @Test("Codex 依据时长显示主窗口，不补不存在的五小时额度")
    func codex() throws {
        let data = Data(
            #"{"result":{"rateLimits":{"primary":{"usedPercent":1,"windowDurationMins":10080,"resetsAt":1800000000},"secondary":null}}}"#
                .utf8)
        let reading = try AgentQuotaSource.codexLimits(data)
        #expect(reading.map(\.label) == ["7d"])
        #expect(reading.first?.remaining == 99 && reading.first?.reset != nil)
        #expect(reading.first?.resetAt == Date(timeIntervalSince1970: 1_800_000_000))
        let two = Data(
            #"{"result":{"rateLimits":{"primary":{"usedPercent":100,"windowDurationMins":300},"secondary":{"usedPercent":10,"windowDurationMins":10080}}}}"#
                .utf8)
        #expect(try AgentQuotaSource.codexLimits(two).map(\.remaining) == [0, 90])
        #expect(try AgentQuotaSource.codexLimits(two).allSatisfy { $0.resetAt == nil })
        #expect(throws: (any Error).self) { try AgentQuotaSource.codexLimits(Data("{}".utf8)) }
    }

    @Test("Copilot 排除无权益和不限量，保留耗尽的真实零值")
    func copilot() throws {
        let data = Data(
            """
            {"quota_snapshots":{
             "chat":{"percent_remaining":0,"has_quota":true,"unlimited":false},
             "completions":{"percent_remaining":100,"unlimited":true,"entitlement":500},
             "premium_interactions":{"has_quota":false,"entitlement":0,"percent_remaining":0}}}
            """.utf8)
        let reading = try AgentQuotaSource.copilotLimits(data)
        #expect(reading.map(\.label) == ["聊天"])
        #expect(reading.first?.remaining == 0)
    }

    @Test("Grok 使用当前额度周期，丢弃超出范围的读数")
    func grok() throws {
        let data = Data(
            #"{"config":{"creditUsagePercent":8,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","end":"2026-12-14T01:39:23.318+00:00"}}}"#
                .utf8)
        let reading = try AgentQuotaSource.grokLimits(data)
        #expect(reading.first?.label == "7d" && reading.first?.remaining == 92)
        #expect(reading.first?.resetAt != nil)
        #expect(try AgentQuotaSource.grokLimits(Data(#"{"config":{"creditUsagePercent":123}}"#.utf8)).isEmpty)
    }

    @Test("Grok 仅在有效统一周周期省略用量时估算，下次真实返回即覆盖")
    func grokReset() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func read(_ fields: String = "", period: String = "WEEKLY", unified: Bool = true, at: Date? = nil) throws
            -> [AgentQuotaLimit]
        {
            let data = Data(
                """
                {"config":{"isUnifiedBillingUser":\(unified),"currentPeriod":{"type":"USAGE_PERIOD_TYPE_\(period)",
                "start":"2027-01-11T00:00:00Z","end":"2027-01-18T00:00:00Z"}\(fields)}}
                """.utf8)
            return try AgentQuotaSource.grokLimits(data, now: at ?? now)
        }
        let approx = try #require(read().first)
        #expect(approx.label == "7d" && approx.isEstimated && approx.remaining == 100 && approx.resetAt != nil)
        let actual = try #require(read(",\"creditUsagePercent\":18").first)
        #expect(!actual.isEstimated && actual.remaining == 82)
        let zero = try #require(read(",\"creditUsagePercent\":0").first)
        #expect(!zero.isEstimated && zero.remaining == 100)
        #expect(try read(",\"creditUsagePercent\":null").isEmpty)
        #expect(try read(",\"creditUsagePercent\":101").isEmpty)
        #expect(try read(",\"productUsage\":[{}]").isEmpty)
        #expect(try read(",\"used\":{\"val\":1}").isEmpty)
        #expect(try read(period: "MONTHLY").isEmpty)
        #expect(try read(unified: false).isEmpty)
        #expect(try read(at: now.addingTimeInterval(-86400 * 8)).isEmpty)
        #expect(try read(at: now.addingTimeInterval(86400 * 8)).isEmpty)
        #expect(try AgentQuotaSource.grokLimits(Data(#"{"config":{}}"#.utf8)).isEmpty)
    }

    @Test("Antigravity 忽略禁用和缺失窗口，剩余比例不反转")
    func antigravity() {
        let snapshot = AntigravityQuotaSnapshot(groups: [
            .init(
                name: "Gemini Models",
                buckets: [
                    .init(id: "w", name: "Weekly Limit Remaining", remainingFraction: 0.25, resetTime: nil),
                    .init(
                        id: "h", name: "Five Hour Limit Remaining", remainingFraction: 0, resetTime: nil,
                        isDisabled: true),
                ])
        ])
        let reading = AgentQuotaSource.antigravityLimits(snapshot)
        #expect(reading.map(\.label) == ["Gemini · 7d"])
        #expect(reading.first?.remaining == 25)
    }

    @Test(
        "显式实机核对已安装来源，结果只报告窗口数量",
        .enabled(if: ProcessInfo.processInfo.environment["VOLAIR_VERIFY_AGENT_QUOTA"] == "1"),
        arguments: AgentQuotaSource.allCases)
    func live(_ source: AgentQuotaSource) async throws {
        guard source.available else { return }
        let limits = try await source.read()
        #expect(!limits.isEmpty)
        print("\(source.rawValue) · \(limits.count) 项")
    }
}
