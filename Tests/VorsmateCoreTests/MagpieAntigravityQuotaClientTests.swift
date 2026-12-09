// [INPUT]: 虚构的 Magpie `quota agy-cli --json` 与 `quota refresh agy-cli <user> --json` 载荷、冷却 stderr 与假进程执行器。
// [OUTPUT]: 双账号解析、严格 provider/user 归属核对、notReadSince 占位过滤、缓存/冷却降级、防选项注入与受信路径定位的离线回归验证。
// [POS]: 不访问真实账号、本机 Magpie 或网络的只读适配器测试。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing

@testable import VorsmateSystem

@Test("Magpie 账号列表仅保留 agy-cli、规范化去重、过滤 notReadSince 占位且绝不标为实时")
func magpieAccountListDecoding() throws {
    let payload = """
        [
          {
            "provider": "agy-cli",
            "user": "A@Example.com",
            "alias": "work",
            "plan": "Pro",
            "readAt": "2026-12-09T03:00:00.123456Z",
            "windows": [
              {
                "name": "Gemini 5h",
                "pool": "gemini",
                "used": 30,
                "remaining": 70,
                "resetsAt": "2026-12-09T08:00:00Z"
              },
              {
                "name": "Claude 5h",
                "pool": "claude",
                "used": 0,
                "remaining": 100,
                "notReadSince": "2026-12-09T02:00:00Z"
              }
            ]
          },
          {
            "provider": "agy-cli",
            "user": "a@example.com",
            "windows": []
          },
          {
            "provider": "antigravity",
            "user": "other@example.com",
            "windows": []
          },
          {
            "provider": "agy-cli",
            "user": "b@example.com",
            "asOf": "2026-12-09T02:30:00Z",
            "windows": [
              {
                "name": "Gemini 5h",
                "used": 60,
                "resetsAt": "2026-12-09T07:30:00Z"
              }
            ]
          }
        ]
        """

    let accounts = try MagpieAntigravityQuotaClient.decodeAccountList(payload)
    #expect(accounts.count == 2)

    let first = accounts[0]
    #expect(first.provider == "agy-cli")
    #expect(first.user == "A@Example.com")
    #expect(first.normalizedUser == "a@example.com")
    #expect(first.plan == "Pro")
    #expect(first.freshness == .recorded)
    #expect(first.windows.count == 2)
    #expect(first.windows[0].remainingFraction == 0.7)
    #expect(first.windows[0].isPlaceholder == false)
    #expect(first.windows[1].isPlaceholder == true)
    #expect(first.windows[1].remainingFraction == nil)
    #expect(first.windows[1].isExhausted == false)

    let second = accounts[1]
    #expect(second.user == "b@example.com")
    #expect(second.freshness == .cached)
    #expect(second.asOf != nil)
    #expect(second.windows.count == 1)
    #expect(second.windows[0].remainingFraction == 0.4)
}

@Test("Magpie 逐账号刷新按 provider 与规范化 user 严格核对，拒绝别名冒名与错误 provider")
func magpieRefreshStrictIdentityVerification() throws {
    let previous = Date(timeIntervalSince1970: 1_796_780_000)

    let matchedPayload = """
        [
          {
            "provider": "agy-cli",
            "user": "B@Example.com",
            "alias": "beta",
            "readAt": "2026-12-09T04:00:00.250Z",
            "windows": [
              {"name": "Gemini 5h", "remaining": 55, "resetsAt": "2026-12-09T09:00:00Z"}
            ]
          }
        ]
        """
    let refreshTime = try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse("2026-12-09T04:00:00.250Z")
    let requestWindow = refreshTime.addingTimeInterval(-1)...refreshTime.addingTimeInterval(1)
    let live = try MagpieAntigravityQuotaClient.decodeRefreshResult(
        matchedPayload,
        expectedUser: "b@example.com",
        previousReadAt: previous,
        requestWindow: requestWindow)
    #expect(live.freshness == .live)
    #expect(live.normalizedUser == "b@example.com")
    #expect(live.windows.first?.remainingFraction == 0.55)

    // readAt 不在本次请求时间窗内时，不得标为实时。
    let outsideWindow = try MagpieAntigravityQuotaClient.decodeRefreshResult(
        matchedPayload,
        expectedUser: "b@example.com",
        previousReadAt: previous,
        requestWindow: refreshTime.addingTimeInterval(60)...refreshTime.addingTimeInterval(65))
    #expect(outsideWindow.freshness == .cached)

    // 仅 alias 匹配但 user 属于 A，必须判定归属不符。
    let aliasSpoofPayload = """
        [
          {
            "provider": "agy-cli",
            "user": "a@example.com",
            "alias": "b@example.com",
            "readAt": "2026-12-09T04:00:00Z",
            "windows": [{"name": "Gemini 5h", "remaining": 90}]
          }
        ]
        """
    #expect(throws: MagpieAntigravityQuotaError.identityMismatch) {
        try MagpieAntigravityQuotaClient.decodeRefreshResult(
            aliasSpoofPayload, expectedUser: "b@example.com", previousReadAt: previous)
    }

    // provider 不是 agy-cli，必须判定归属不符。
    let wrongProviderPayload = """
        [
          {
            "provider": "antigravity",
            "user": "b@example.com",
            "readAt": "2026-12-09T04:00:00Z",
            "windows": [{"name": "Gemini 5h", "remaining": 55}]
          }
        ]
        """
    #expect(throws: MagpieAntigravityQuotaError.identityMismatch) {
        try MagpieAntigravityQuotaClient.decodeRefreshResult(
            wrongProviderPayload, expectedUser: "b@example.com", previousReadAt: previous)
    }

    // 返回空数组或重复条目，必须判定归属不符。
    #expect(throws: MagpieAntigravityQuotaError.identityMismatch) {
        try MagpieAntigravityQuotaClient.decodeRefreshResult("[]", expectedUser: "b@example.com")
    }
}

@Test("Magpie 冷却 stderr、asOf、readDeferred、未更新 readAt 与占位窗均降级为缓存且不得标为实时")
func magpieRefreshCachedAndFailureClassification() throws {
    let cooldownCombined = """
        read 8s ago: not asked again before 30s have passed, shown as it was read
        [
          {
            "provider": "agy-cli",
            "user": "b@example.com",
            "readAt": "2026-12-09T04:05:00Z",
            "windows": [{"name": "Gemini 5h", "remaining": 55}]
          }
        ]
        """
    let cooldownResult = try MagpieAntigravityQuotaClient.decodeRefreshResult(
        cooldownCombined, expectedUser: "b@example.com", previousReadAt: nil)
    #expect(cooldownResult.freshness == .cached)
    #expect(cooldownResult.cachedReason != nil)

    let asOfPayload = """
        [
          {
            "provider": "agy-cli",
            "user": "b@example.com",
            "asOf": "2026-12-09T04:00:00Z",
            "readAt": "2026-12-09T04:05:00Z",
            "windows": [{"name": "Gemini 5h", "remaining": 55}]
          }
        ]
        """
    let asOfResult = try MagpieAntigravityQuotaClient.decodeRefreshResult(
        asOfPayload, expectedUser: "b@example.com", previousReadAt: nil)
    #expect(asOfResult.freshness == .cached)

    let deferredPayload = """
        [
          {
            "provider": "agy-cli",
            "user": "b@example.com",
            "readDeferred": true,
            "readAt": "2026-12-09T04:05:00Z",
            "windows": [{"name": "Gemini 5h", "remaining": 55}]
          }
        ]
        """
    let deferredResult = try MagpieAntigravityQuotaClient.decodeRefreshResult(
        deferredPayload, expectedUser: "b@example.com", previousReadAt: nil)
    #expect(deferredResult.freshness == .cached)

    let sameTimestamp = try Date.ISO8601FormatStyle().parse("2026-12-09T04:05:00Z")
    let unchangedPayload = """
        [
          {
            "provider": "agy-cli",
            "user": "b@example.com",
            "readAt": "2026-12-09T04:05:00Z",
            "windows": [{"name": "Gemini 5h", "remaining": 55}]
          }
        ]
        """
    let unchangedResult = try MagpieAntigravityQuotaClient.decodeRefreshResult(
        unchangedPayload, expectedUser: "b@example.com", previousReadAt: sameTimestamp)
    #expect(unchangedResult.freshness == .cached)

    let placeholderOnlyPayload = """
        [
          {
            "provider": "agy-cli",
            "user": "b@example.com",
            "readAt": "2026-12-09T04:06:00Z",
            "windows": [{"name": "Gemini 5h", "remaining": 100, "notReadSince": "2026-12-09T04:00:00Z"}]
          }
        ]
        """
    let placeholderResult = try MagpieAntigravityQuotaClient.decodeRefreshResult(
        placeholderOnlyPayload, expectedUser: "b@example.com", previousReadAt: sameTimestamp)
    #expect(placeholderResult.freshness == .cached)
    #expect(placeholderResult.windows.first?.isPlaceholder == true)
    #expect(placeholderResult.windows.first?.remainingFraction == nil)

    let errorPayload = """
        [
          {
            "provider": "agy-cli",
            "user": "b@example.com",
            "readError": "upstream timeout",
            "windows": [{"name": "Gemini 5h", "remaining": 55}]
          }
        ]
        """
    #expect(throws: MagpieAntigravityQuotaError.accountRefreshFailed("账号额度刷新超时，请稍后重试")) {
        try MagpieAntigravityQuotaClient.decodeRefreshResult(
            errorPayload, expectedUser: "b@example.com", previousReadAt: sameTimestamp)
    }
}

@Test("Magpie 客户端仅允许白名单内合法账号、防止选项注入并传递精确只读参数")
func magpieClientValidationAndFakeRunner() async throws {
    let missingClient = MagpieAntigravityQuotaClient(
        locateExecutable: { nil },
        run: { _, _, _, _ in
            Issue.record("未安装 Magpie 时不应调用进程执行器")
            return LocalToolResult(status: 0, output: "[]")
        })
    await #expect(throws: MagpieAntigravityQuotaError.missingMagpie) {
        try await missingClient.listAccounts()
    }

    let fakeMagpie = URL(fileURLWithPath: "/fake/trusted/magpie")
    let guardedClient = MagpieAntigravityQuotaClient(
        locateExecutable: { fakeMagpie },
        run: { _, _, _, _ in
            Issue.record("非法或未列出的账号不应调用进程执行器")
            return LocalToolResult(status: 0, output: "[]")
        })
    let allowed: Set<String> = ["a@example.com", "b@example.com"]
    for rejected in ["--json", "-j", "help", "agy-cli/b@example.com", "b@example.com --yes", "c@example.com", ""] {
        await #expect(throws: MagpieAntigravityQuotaError.invalidAccount) {
            try await guardedClient.refreshAccount(user: rejected, allowedUsers: allowed)
        }
    }

    let fixedNow = try Date.ISO8601FormatStyle().parse("2026-12-09T04:10:00Z")
    let refreshClient = MagpieAntigravityQuotaClient(
        timeout: 12,
        locateExecutable: { fakeMagpie },
        run: { executable, arguments, environment, timeout in
            #expect(executable == fakeMagpie)
            #expect(arguments == ["quota", "refresh", "agy-cli", "b@example.com", "--json"])
            #expect(environment?["NO_COLOR"] == "1")
            #expect(timeout == 12)
            return LocalToolResult(
                status: 0,
                output: """
                    [
                      {
                        "provider": "agy-cli",
                        "user": "b@example.com",
                        "readAt": "2026-12-09T04:10:00Z",
                        "windows": [{"name": "Gemini 5h", "remaining": 62}]
                      }
                    ]
                    """)
        },
        now: { fixedNow })
    let refreshed = try await refreshClient.refreshAccount(user: "b@example.com", allowedUsers: allowed)
    #expect(refreshed.freshness == .live)
    #expect(refreshed.user == "b@example.com")
    #expect(refreshed.windows.first?.remainingFraction == 0.62)
}

@Test("Magpie 受信可执行文件定位仅接受普通可执行文件")
func magpieTrustedExecutableResolution() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(
        path: "volair-magpie-locate-\(UUID().uuidString)", directoryHint: .isDirectory)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    let dirCandidate = root.appending(path: "dir-magpie", directoryHint: .isDirectory)
    try fm.createDirectory(at: dirCandidate, withIntermediateDirectories: true)

    let nonExec = root.appending(path: "non-exec-magpie")
    try Data("#!/bin/sh\n".utf8).write(to: nonExec)
    try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nonExec.path)

    let execTarget = root.appending(path: "real-magpie")
    try Data("#!/bin/sh\n".utf8).write(to: execTarget)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execTarget.path)

    let linkCandidate = root.appending(path: "link-magpie")
    try fm.createSymbolicLink(at: linkCandidate, withDestinationURL: execTarget)

    let resolved = MagpieAntigravityQuotaClient.resolveTrustedExecutable(
        candidates: [dirCandidate, nonExec, linkCandidate],
        fileManager: fm)
    #expect(resolved == linkCandidate)
}
