// [INPUT]: 共享钥匙串编码、桌面状态文件、重启日志与可替换的切换依赖。
// [OUTPUT]: 免重登切换的编码、状态文件合并、冷却判定、原子写入与失败回滚回归测试。
// [POS]: VorsmateCoreTests 的 Antigravity 双端切号规则测试；不访问真实钥匙串或桌面进程。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateCore

@testable import VorsmateSystem

private func sampleLogin(_ email: String, refresh: String? = "refresh-token") -> AntigravitySharedLogin {
    var token: [String: Any] = [
        "access_token": "access-token",
        "token_type": "Bearer",
        "expiry": "2026-12-12T00:00:00Z",
        "expires_in": 3599,
    ]
    if let refresh { token["refresh_token"] = refresh }
    let object: [String: Any] = [
        "token": token,
        "auth_method": "consumer",
        "id_token_email": email,
    ]
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    return AntigravitySharedLogin(email: email, rawJSON: data)
}

private final class FakeSharedLoginAccess: AntigravitySharedLoginAccess, @unchecked Sendable {
    var login: AntigravitySharedLogin?
    var writeError: Error?
    var writes: [AntigravitySharedLogin] = []
    var removed = false

    func read() async throws -> AntigravitySharedLogin? { login }

    func write(_ login: AntigravitySharedLogin) async throws {
        if let writeError { throw writeError }
        self.login = login
        writes.append(login)
    }

    func remove() async throws {
        login = nil
        removed = true
    }
}

private final class FakeLoginVault: AntigravityLoginVault, @unchecked Sendable {
    var logins: [String: AntigravitySharedLogin]
    var saves: [String] = []
    var removes: [String] = []

    init(logins: [String: AntigravitySharedLogin] = [:]) {
        self.logins = logins
    }

    func read(email: String) async throws -> AntigravitySharedLogin? {
        logins[AntigravityOfficialOrigin.normalizeEmail(email)]
    }

    func save(_ login: AntigravitySharedLogin) async throws {
        logins[login.email] = login
        saves.append(login.email)
    }

    func remove(email: String) async throws {
        let key = AntigravityOfficialOrigin.normalizeEmail(email)
        logins.removeValue(forKey: key)
        removes.append(key)
    }
}

private final class FakeReloader: AntigravityDesktopReloading, @unchecked Sendable {
    var preflightResult = true
    var preflightError: Error?
    var reloadError: Error?
    var reloadOutcome = AntigravityDesktopReloadOutcome(
        desktopRunning: true, reloaded: true, reason: "桌面端已重载")
    var events: [String] = []

    func preflight() async throws -> Bool {
        events.append("preflight")
        if let preflightError { throw preflightError }
        return preflightResult
    }

    func reload() async throws -> AntigravityDesktopReloadOutcome {
        events.append("reload")
        if let reloadError { throw reloadError }
        return reloadOutcome
    }
}

private func temporaryDirectory() throws -> URL {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
}

@Test("共享钥匙串编码保留原始载荷并复核邮箱与刷新凭据")
func sharedLoginCodecRoundTripsRawPayload() throws {
    let login = sampleLogin("first@example.com")
    let decoded = try #require(try AntigravitySharedLoginCodec.decode(AntigravitySharedLoginCodec.encode(login)))
    #expect(decoded.email == "first@example.com")
    #expect(decoded.rawJSON == login.rawJSON)
    #expect(try AntigravitySharedLoginCodec.decode("") == nil)

    let raw = String(decoding: login.rawJSON, as: UTF8.self)
    #expect(try AntigravitySharedLoginCodec.decode(raw)?.email == "first@example.com")
}

@Test("共享钥匙串固定使用官方 gemini/antigravity 条目")
func sharedKeychainIdentityMatchesOfficialStore() {
    #expect(AntigravitySharedLoginCodec.keychainService == "gemini")
    #expect(AntigravitySharedLoginCodec.keychainAccount == "anti" + "gravity")
}

@Test("共享钥匙串通过标准输入传给 security 写入凭据")
func sharedKeychainPasswordIsAbsentFromProcessArguments() async throws {
    let login = sampleLogin("first@example.com")
    let value = login.encodedKeychainValue
    try await confirmation("凭据经标准输入写入一次") { wrote in
        let client = AntigravitySharedLoginClient(
            run: { executable, arguments, _, input in
                #expect(executable.path == "/usr/bin/security")
                if arguments.first == "find-generic-password" {
                    #expect(input == nil)
                    return LocalToolResult(status: 0, output: value)
                }
                #expect(arguments == ["-q", "-i"])
                let input = try #require(input)
                #expect(String(decoding: input, as: UTF8.self).hasSuffix("-w \(value)\n"))
                wrote()
                return LocalToolResult(status: 0, output: "")
            },
            writeLargeItem: { _ in Issue.record("普通凭据应由 security 写入") })
        try await client.write(login)
    }
}

@Test("超过工具行长的凭据交给钥匙串接口，仍核对完整载荷")
func oversizedSharedKeychainPasswordUsesNativeWriter() async throws {
    let login = sampleLogin("first@example.com", refresh: String(repeating: "x", count: 4_096))
    let value = login.encodedKeychainValue
    try await confirmation("完整凭据交给钥匙串接口一次") { wrote in
        let client = AntigravitySharedLoginClient(
            run: { _, arguments, _, input in
                #expect(arguments.first == "find-generic-password")
                #expect(input == nil)
                return LocalToolResult(status: 0, output: value)
            },
            writeLargeItem: { bytes in
                #expect(bytes == Data(value.utf8))
                wrote()
            })
        try await client.write(login)
    }
}

@Test("共享钥匙串拒绝缺少刷新凭据或损坏的载荷")
func sharedLoginCodecRejectsIncompleteAndMalformedPayloads() {
    let incomplete = sampleLogin("first@example.com", refresh: nil)
    #expect(throws: AntigravityAccountSwitchError.incompleteSharedLogin) {
        _ = try AntigravitySharedLoginCodec.decode(
            AntigravitySharedLoginCodec.keychainPrefix + incomplete.rawJSON.base64EncodedString())
    }
    #expect(throws: AntigravityAccountSwitchError.malformedSharedLogin) {
        _ = try AntigravitySharedLoginCodec.decode(AntigravitySharedLoginCodec.keychainPrefix + "!!!")
    }
}

@Test("桌面上次登录邮箱同时更新 agy 与已有的 jetski 键并保留其他状态")
func appStorageUpdatePreservesOtherKeys() throws {
    let input = Data(
        """
        {"agy.onboarding.lastLoginUsername":"old@example.com","jetski.onboarding.lastLoginUsername":"old@example.com","keep":1}
        """.utf8)
    let output = try AntigravitySwitchFiles.updatingLastLogin(input, email: "new@example.com")
    let object = try #require(try JSONSerialization.jsonObject(with: output) as? [String: Any])
    #expect(object["agy.onboarding.lastLoginUsername"] as? String == "new@example.com")
    #expect(object["jetski.onboarding.lastLoginUsername"] as? String == "new@example.com")
    #expect(object["keep"] as? Int == 1)

    let withoutJetski = try AntigravitySwitchFiles.updatingLastLogin(
        Data(#"{"agy.onboarding.lastLoginUsername":"old@example.com"}"#.utf8), email: "new@example.com")
    let objectWithoutJetski = try #require(try JSONSerialization.jsonObject(with: withoutJetski) as? [String: Any])
    #expect(objectWithoutJetski["jetski.onboarding.lastLoginUsername"] == nil)
}

@Test("桌面状态文件损坏时停止改写")
func appStorageRejectsInvalidJSON() {
    #expect(throws: AntigravityAccountSwitchError.appStorageUnreadable) {
        _ = try AntigravitySwitchFiles.updatingLastLogin(Data("not-json".utf8), email: "new@example.com")
    }
}

@Test("语言服务连续重启达到上限时给出剩余冷却秒数")
func restartLogReportsCoolingDown() {
    let now = Date()
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    let stamp = formatter.string(from: now.addingTimeInterval(-10))
    let state = AntigravityDesktopRestartLog.parse(
        "[\(stamp)] [info]  Attempting restart 2/3 in 2s...\n", now: now)
    let seconds = AntigravityDesktopRestartLog.cooldownSeconds(state, now: now)
    #expect(seconds != nil)
    #expect((seconds ?? 0) >= 50 && (seconds ?? 0) <= 55)
}

@Test("超过重启窗口或重新启动应用后冷却归零")
func restartLogResetsOutsideWindow() {
    let now = Date()
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    let old = formatter.string(from: now.addingTimeInterval(-70))
    let oldState = AntigravityDesktopRestartLog.parse(
        "[\(old)] [info]  Attempting restart 2/3 in 2s...\n", now: now)
    #expect(oldState.restartCount == 0)
    #expect(AntigravityDesktopRestartLog.cooldownSeconds(oldState, now: now) == nil)

    let recent = formatter.string(from: now.addingTimeInterval(-5))
    let reset = AntigravityDesktopRestartLog.parse(
        """
        [\(recent)] [info]  Attempting restart 2/3 in 2s...
        [\(recent)] [info]  Starting app (v2.39.0) with dynamic port…
        """, now: now)
    #expect(reset.restartCount == 0)
    #expect(AntigravityDesktopRestartLog.cooldownSeconds(reset, now: now) == nil)
}

@Test("切换同时写入共享登录、CLI 缓存与桌面上次登录，并核对两端")
func switchWritesBothClientsAndVerifiesIdentity() async throws {
    let dir = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let appStorage = dir.appending(path: "app_storage.json")
    let token = dir.appending(path: "antigravity-oauth-token")
    try Data(#"{"agy.onboarding.lastLoginUsername":"old@example.com","keep":true}"#.utf8).write(to: appStorage)
    try Data("previous-token".utf8).write(to: token)

    let shared = FakeSharedLoginAccess()
    shared.login = sampleLogin("old@example.com")
    let target = sampleLogin("target@example.com")
    let vault = FakeLoginVault(logins: [target.email: target])
    let reloader = FakeReloader()
    let switcher = AntigravityAccountSwitcher(
        shared: shared, vault: vault, reloader: reloader,
        desktopRead: { "target@example.com" },
        cliRead: { "target@example.com" },
        appStorageURL: appStorage,
        cliTokenURL: token)

    let outcome = try await switcher.switchAccount(to: target.email)
    #expect(outcome.email == "target@example.com")
    #expect(outcome.cliEmail == "target@example.com")
    #expect(outcome.desktop == .verified(email: "target@example.com"))
    #expect(shared.login?.email == "target@example.com")
    #expect(reloader.events == ["preflight", "reload"])

    let tokenData = try Data(contentsOf: token)
    #expect(tokenData == AntigravitySwitchFiles.tokenFileData(from: target))
    let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: appStorage)) as? [String: Any])
    #expect(object["agy.onboarding.lastLoginUsername"] as? String == "target@example.com")
    #expect(object["keep"] as? Bool == true)
    #expect(vault.saves.contains("target@example.com"))
}

@Test("缺少目标账号的已保存登录时不写任何客户端")
func switchWithoutStoredLoginWritesNothing() async throws {
    let dir = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let appStorage = dir.appending(path: "app_storage.json")
    let token = dir.appending(path: "antigravity-oauth-token")
    let originalApp = Data(#"{"agy.onboarding.lastLoginUsername":"old@example.com"}"#.utf8)
    try originalApp.write(to: appStorage)
    try Data("previous-token".utf8).write(to: token)

    let shared = FakeSharedLoginAccess()
    shared.login = sampleLogin("old@example.com")
    let switcher = AntigravityAccountSwitcher(
        shared: shared, vault: FakeLoginVault(), reloader: FakeReloader(),
        desktopRead: { "target@example.com" },
        cliRead: { "target@example.com" },
        appStorageURL: appStorage,
        cliTokenURL: token)

    await #expect(throws: AntigravityAccountSwitchError.missingStoredLogin("target@example.com")) {
        try await switcher.switchAccount(to: "target@example.com")
    }
    #expect(shared.writes.isEmpty)
    #expect(try Data(contentsOf: token) == Data("previous-token".utf8))
    #expect(try Data(contentsOf: appStorage) == originalApp)
}

@Test("共享钥匙串写入失败或重载前遇到冷却时恢复原登录", arguments: [false, true])
func switchRollsBackOnWriteFailureOrLateCooldown(_ lateCooldown: Bool) async throws {
    let dir = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let appStorage = dir.appending(path: "app_storage.json")
    let token = dir.appending(path: "antigravity-oauth-token")
    let originalApp = Data(#"{"agy.onboarding.lastLoginUsername":"old@example.com","keep":true}"#.utf8)
    let originalToken = Data("previous-token".utf8)
    try originalApp.write(to: appStorage)
    try originalToken.write(to: token)

    let shared = FakeSharedLoginAccess()
    let originalLogin = sampleLogin("old@example.com")
    shared.login = originalLogin
    let reloader = FakeReloader()
    let error: AntigravityAccountSwitchError =
        lateCooldown ? .desktopReloadCoolingDown(seconds: 38) : .keychainWriteFailed
    if lateCooldown {
        reloader.reloadError = error
    } else {
        shared.writeError = error
    }
    let target = sampleLogin("target@example.com")
    let vault = FakeLoginVault(logins: [target.email: target])
    let switcher = AntigravityAccountSwitcher(
        shared: shared, vault: vault, reloader: reloader,
        desktopRead: { "target@example.com" },
        cliRead: { "target@example.com" },
        appStorageURL: appStorage,
        cliTokenURL: token)

    await #expect(throws: error) {
        try await switcher.switchAccount(to: target.email)
    }
    #expect(shared.login == originalLogin)
    #expect(try Data(contentsOf: token) == originalToken)
    #expect(try Data(contentsOf: appStorage) == originalApp)
}

@Test("只保存已在账号列表中的当前共享登录")
func captureCurrentRequiresKnownEmail() async {
    let shared = FakeSharedLoginAccess()
    shared.login = sampleLogin("known@example.com")
    let vault = FakeLoginVault()
    let switcher = AntigravityAccountSwitcher(
        shared: shared, vault: vault, reloader: FakeReloader(),
        desktopRead: { "known@example.com" },
        cliRead: { "known@example.com" },
        appStorageURL: URL(fileURLWithPath: "/tmp/volair-none-app-storage"),
        cliTokenURL: URL(fileURLWithPath: "/tmp/volair-none-token"))
    #expect(await switcher.captureCurrent(knownEmails: ["other@example.com"]) == nil)
    #expect(vault.saves.isEmpty)
    #expect(await switcher.captureCurrent(knownEmails: ["known@example.com"]) == "known@example.com")
    #expect(vault.saves == ["known@example.com"])
}
