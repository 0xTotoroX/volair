// [INPUT]: 虚构的 `agy usage --json` 载荷、异常输出与假进程执行器。
// [OUTPUT]: 额度解析分支、未知比率/日期处理、失败分类与受信 CLI 定位的隔离验证。
// [POS]: 不访问真实账号、网络或本机 `agy` 可执行文件的适配器回归测试。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing

@testable import VorsmateSystem

@Test("Antigravity 额度解析支持 camelCase、snake_case、remaining 嵌套、oneof 形态、0 耗尽与未知保留")
func antigravityQuotaDecodingBranches() throws {
    let payload = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "displayName": "Gemini Models",
                  "buckets": [
                    {
                      "bucketId": "gemini-5h",
                      "displayName": "5-Hour Window",
                      "remainingFraction": 0,
                      "resetTime": "2026-12-10T08:30:00Z"
                    },
                    {
                      "bucket_id": "gemini-weekly",
                      "display_name": "Weekly Window",
                      "remaining": {
                        "case": "remainingFraction",
                        "value": 0.42
                      },
                      "reset_time": "2026-12-15T00:00:00.123456789Z",
                      "disabled": true
                    }
                  ]
                },
                {
                  "name": "Third Party",
                  "buckets": [
                    {
                      "id": "tp-nested",
                      "name": "Nested Fraction",
                      "remaining": {
                        "remaining_fraction": 1
                      },
                      "resetTime": "not-a-date"
                    },
                    {
                      "id": "tp-count-only",
                      "name": "Count Only",
                      "remaining": {
                        "case": "remainingCount",
                        "value": 12
                      },
                      "reset_time": 1796891400000
                    },
                    {
                      "id": "tp-out-of-range",
                      "name": "Out Of Range",
                      "remaining_fraction": 1.25
                    },
                    {
                      "id": "tp-negative",
                      "name": "Negative",
                      "remainingFraction": -0.01
                    },
                    {
                      "id": "tp-bool",
                      "name": "Bool Not Fraction",
                      "remainingFraction": true
                    }
                  ]
                }
              ]
            }
          }
        }
        """

    let snapshot = try AntigravityQuotaClient.decode(payload)
    #expect(snapshot.scope == .currentLogin)
    #expect(snapshot.groups.count == 2)

    let gemini = snapshot.groups[0]
    #expect(gemini.name == "Gemini Models")
    #expect(gemini.buckets.count == 2)

    let fiveHour = gemini.buckets[0]
    #expect(fiveHour.id == "gemini-5h")
    #expect(fiveHour.name == "5-Hour Window")
    #expect(fiveHour.remainingFraction == 0)
    #expect(fiveHour.isExhausted)
    #expect(fiveHour.isDisabled == false)
    #expect(fiveHour.resetTime == Date(timeIntervalSince1970: 1_796_891_400))

    let weekly = gemini.buckets[1]
    #expect(weekly.id == "gemini-weekly")
    #expect(weekly.name == "Weekly Window")
    #expect(weekly.remainingFraction == 0.42)
    #expect(weekly.isExhausted == false)
    #expect(weekly.isDisabled == true)
    #expect(weekly.resetTime != nil)

    let thirdParty = snapshot.groups[1]
    #expect(thirdParty.name == "Third Party")
    #expect(thirdParty.buckets.count == 5)
    #expect(thirdParty.buckets[0].remainingFraction == 1)
    #expect(thirdParty.buckets[0].resetTime == nil)
    #expect(thirdParty.buckets[1].remainingFraction == nil)
    #expect(thirdParty.buckets[1].remainingCount == 12)
    #expect(thirdParty.buckets[1].resetTime == fiveHour.resetTime)
    #expect(thirdParty.buckets[1].isExhausted == false)
    #expect(thirdParty.buckets[2].remainingFraction == nil)
    #expect(thirdParty.buckets[3].remainingFraction == nil)
    #expect(thirdParty.buckets[4].remainingFraction == nil)
}

@Test("Antigravity 额度拒绝非 SUCCESS 状态、错误命令名与损坏结构")
func antigravityQuotaInvalidEnvelopes() {
    let wrongCommand = """
        {"status":"SUCCESS","command":{"name":"models","data":{"groups":[]}}}
        """
    #expect(throws: AntigravityQuotaError.unavailable) {
        try AntigravityQuotaClient.decode(wrongCommand)
    }

    let missingGroups = """
        {"status":"SUCCESS","command":{"name":"usage","data":{}}}
        """
    #expect(throws: AntigravityQuotaError.unavailable) {
        try AntigravityQuotaClient.decode(missingGroups)
    }

    let authErrorEnvelope = """
        {"status":"ERROR","error":"Authentication required. Run agy acp --login."}
        """
    #expect(throws: AntigravityQuotaError.authenticationRequired) {
        try AntigravityQuotaClient.decode(authErrorEnvelope)
    }

    let genericErrorEnvelope = """
        {"status":"ERROR","error":"upstream timeout"}
        """
    #expect(throws: AntigravityQuotaError.unavailable) {
        try AntigravityQuotaClient.decode(genericErrorEnvelope)
    }
}

@Test("Antigravity 额度客户端通过假执行器传递固定参数、限时与失败分类")
func antigravityQuotaClientFakeRunner() async throws {
    let missingClient = AntigravityQuotaClient(
        locateExecutable: { nil },
        run: { _, _, _, _ in
            Issue.record("缺失 CLI 时不应调用执行器")
            return LocalToolResult(status: 0, output: "")
        })
    await #expect(throws: AntigravityQuotaError.missingCLI) {
        try await missingClient.read()
    }

    let fakeCLI = URL(fileURLWithPath: "/fake/trusted/agy")
    let successClient = AntigravityQuotaClient(
        timeout: 9,
        locateExecutable: { fakeCLI },
        run: { executable, arguments, environment, timeout in
            #expect(executable == fakeCLI)
            #expect(arguments == ["usage", "--json"])
            #expect(environment?["NO_COLOR"] == "1")
            #expect(timeout == 9)
            return LocalToolResult(
                status: 0,
                output: """
                    {
                      "status":"SUCCESS",
                      "command":{"name":"usage","data":{"groups":[
                        {"display_name":"Gemini","buckets":[{"id":"5h","remaining_fraction":0.75}]}
                      ]}}
                    }
                    """)
        })
    let snapshot = try await successClient.read()
    #expect(snapshot.scope == .currentLogin)
    #expect(snapshot.groups.count == 1)
    #expect(snapshot.groups[0].buckets.first?.remainingFraction == 0.75)

    let signedOutClient = AntigravityQuotaClient(
        locateExecutable: { fakeCLI },
        run: { _, _, _, _ in
            LocalToolResult(status: 1, output: "Error: not logged in; please sign in first")
        })
    await #expect(throws: AntigravityQuotaError.authenticationRequired) {
        try await signedOutClient.read()
    }

    let apiKeyClient = AntigravityQuotaClient(
        locateExecutable: { fakeCLI },
        run: { _, _, _, _ in
            LocalToolResult(status: 1, output: "agy usage is not available with a Gemini API key")
        })
    await #expect(throws: AntigravityQuotaError.apiKeyMode) {
        try await apiKeyClient.read()
    }

    let oldClient = AntigravityQuotaClient(
        locateExecutable: { fakeCLI },
        run: { _, _, _, _ in
            LocalToolResult(status: 1, output: "unknown subcommand: usage")
        })
    await #expect(throws: AntigravityQuotaError.unsupportedCLI) {
        try await oldClient.read()
    }

    let timeoutOrCrashClient = AntigravityQuotaClient(
        locateExecutable: { fakeCLI },
        run: { _, _, _, _ in
            LocalToolResult(status: 15, output: "")
        })
    await #expect(throws: AntigravityQuotaError.unavailable) {
        try await timeoutOrCrashClient.read()
    }

    struct StubError: Error {}
    let spawnFailureClient = AntigravityQuotaClient(
        locateExecutable: { fakeCLI },
        run: { _, _, _, _ in throw StubError() })
    await #expect(throws: AntigravityQuotaError.unavailable) {
        try await spawnFailureClient.read()
    }
}

@Test("Antigravity 受信 CLI 定位仅接受普通可执行文件并忽略目录与不可执行项")
func antigravityTrustedExecutableResolution() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(
        path: "volair-agy-locate-\(UUID().uuidString)", directoryHint: .isDirectory)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    let dirCandidate = root.appending(path: "dir-agy", directoryHint: .isDirectory)
    try fm.createDirectory(at: dirCandidate, withIntermediateDirectories: true)

    let nonExecCandidate = root.appending(path: "non-exec-agy")
    try Data("#!/bin/sh\n".utf8).write(to: nonExecCandidate)
    try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nonExecCandidate.path)

    let execTarget = root.appending(path: "real-agy")
    try Data("#!/bin/sh\n".utf8).write(to: execTarget)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execTarget.path)

    let symlinkCandidate = root.appending(path: "link-agy")
    try fm.createSymbolicLink(at: symlinkCandidate, withDestinationURL: execTarget)

    let resolved = AntigravityQuotaClient.resolveTrustedExecutable(
        candidates: [dirCandidate, nonExecCandidate, symlinkCandidate],
        fileManager: fm)
    #expect(resolved == symlinkCandidate)

    let noneFound = AntigravityQuotaClient.resolveTrustedExecutable(
        candidates: [dirCandidate, nonExecCandidate],
        fileManager: fm)
    #expect(noneFound == nil)
}

@Test("Antigravity 分段输出的有效结果无需等待进程退出")
func antigravityQuotaBeforeExit() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let executable = root.appending(path: "fixture")
    let script = """
        #!/bin/sh
        printf '%s' '{"status":"SUCCESS","command":{"name":"usage",'
        /bin/sleep 0.1
        echo '"data":{"groups":[{"name":"Gemini Models","buckets":[]}]}}}'
        exec /bin/sleep 2
        """
    try Data(script.utf8).write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let snapshot = try await AntigravityQuotaClient.readUsage(executable, environment: [:], timeout: 1)
    #expect(snapshot.groups.map(\.name) == ["Gemini Models"])
}
