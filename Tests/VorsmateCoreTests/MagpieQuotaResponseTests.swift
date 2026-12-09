// [INPUT]: 虚构的异常/边界 Magpie `quota agy-cli` 与 `quota refresh agy-cli` 输出载荷和固定刷新时间窗。
// [OUTPUT]: 顶层 JSON 严格解析、未来/过旧时间窗与无效窗口降级，以及上游未知错误脱敏的离线回归验证。
// [POS]: VorsmateCoreTests 中面向 Magpie 响应边界与安全约束的独立只读测试，不触碰真实账号或外部命令。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing

@testable import VorsmateSystem

@Test("混入未知文本、对象包裹数组或截断嵌套数组的输出被拒绝")
func magpieMalformedOutputsAreRejected() {
    let validUser = "member@example.test"
    let badOutputs = [
        """
        WARNING: unexpected diagnostic noise
        [{"provider":"agy-cli","user":"\(validUser)","windows":[]}]
        """,
        """
        {"items":[{"provider":"agy-cli","user":"\(validUser)","windows":[]}]}
        """,
        """
        [{"provider":"agy-cli","user":"\(validUser)","windows":[{"name":"Gemini 5h","remaining":80}]
        """,
    ]

    for output in badOutputs {
        #expect(throws: MagpieAntigravityQuotaError.unavailable) {
            _ = try MagpieAntigravityQuotaClient.decodeAccountList(output)
        }
        #expect(throws: MagpieAntigravityQuotaError.unavailable) {
            _ = try MagpieAntigravityQuotaClient.decodeRefreshResult(output, expectedUser: validUser)
        }
    }
}

@Test("未来 readAt、跨天旧 readAt、空窗口或仅未知占位余额不得冒充实时")
func magpieUnverifiedOrEmptyReadingsStayCached() throws {
    let user = "member@example.test"
    let start = try Date.ISO8601FormatStyle().parse("2026-12-09T04:00:00Z")
    let end = try Date.ISO8601FormatStyle().parse("2026-12-09T04:00:05Z")
    let window = start...end

    func cardJSON(readAt: String, windows: String) -> String {
        """
        [{"provider":"agy-cli","user":"\(user)","readAt":"\(readAt)","windows":\(windows)}]
        """
    }

    let measuredWindow = #"[{"name":"Gemini 5h","remaining":50}]"#
    let futureResult = try MagpieAntigravityQuotaClient.decodeRefreshResult(
        cardJSON(readAt: "2026-12-09T04:02:00Z", windows: measuredWindow),
        expectedUser: user,
        requestWindow: window)
    #expect(futureResult.freshness == .cached)

    let twoDaysAgo = try Date.ISO8601FormatStyle().parse("2026-12-07T04:00:00Z")
    let yesterdayResult = try MagpieAntigravityQuotaClient.decodeRefreshResult(
        cardJSON(readAt: "2026-12-08T04:00:00Z", windows: measuredWindow),
        expectedUser: user,
        previousReadAt: twoDaysAgo,
        requestWindow: window)
    #expect(yesterdayResult.freshness == .cached)

    let emptyWindowsResult = try MagpieAntigravityQuotaClient.decodeRefreshResult(
        cardJSON(readAt: "2026-12-09T04:00:02Z", windows: "[]"),
        expectedUser: user,
        requestWindow: window)
    #expect(emptyWindowsResult.freshness == .cached)

    let unknownAndPlaceholderWindows = """
        [
          {"name":"Gemini 5h","display":"Limits not available"},
          {"name":"Claude 5h","used":0,"text":true},
          {"name":"GPT 7d","remaining":100,"notReadSince":"2026-12-09T01:00:00Z"}
        ]
        """
    let unusableResult = try MagpieAntigravityQuotaClient.decodeRefreshResult(
        cardJSON(readAt: "2026-12-09T04:00:03Z", windows: unknownAndPlaceholderWindows),
        expectedUser: user,
        requestWindow: window)
    #expect(unusableResult.freshness == .cached)

    let validLiveResult = try MagpieAntigravityQuotaClient.decodeRefreshResult(
        cardJSON(readAt: "2026-12-09T04:00:04Z", windows: measuredWindow),
        expectedUser: user,
        requestWindow: window)
    #expect(validLiveResult.freshness == .live)
}

@Test("未知上游 error 与 readError 中的独特模拟文本不会透传给界面")
func magpieUnknownUpstreamErrorsAreLocalized() throws {
    let user = "member@example.test"
    let sentinel = "MOCK_UPSTREAM_INTERNAL_MARKER_7F3A9C"

    let refreshPayload = """
        [{"provider":"agy-cli","user":"\(user)","readError":"\(sentinel)","windows":[]}]
        """
    do {
        _ = try MagpieAntigravityQuotaClient.decodeRefreshResult(refreshPayload, expectedUser: user)
        Issue.record("预期抛出本地化刷新失败错误")
    } catch let error as MagpieAntigravityQuotaError {
        #expect(error == .accountRefreshFailed("账号额度刷新失败"))
        #expect(!(error.errorDescription ?? "").contains(sentinel))
    }

    let listPayload = """
        [{"provider":"agy-cli","user":"\(user)","error":"\(sentinel)","windows":[]}]
        """
    let accounts = try MagpieAntigravityQuotaClient.decodeAccountList(listPayload)
    #expect(accounts.count == 1)
    #expect(accounts[0].error == "账号额度读取失败")
    #expect(!(accounts[0].error ?? "").contains(sentinel))
}
