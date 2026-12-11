// [INPUT]: 虚构的官方来源 URL、Google Account aria-label、[role=dialog] 文本行与版本兼容偏好 JSON。
// [OUTPUT]: 精确来源校验、完整邮箱提取、归属/0%/100%/重置提示行/空壳标题拒收与配置兼容的纯逻辑验证。
// [POS]: VorsmateCoreTests 的离线单元测试，不访问真实浏览器、网络或用户账号。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateCore

@testable import VorsmateSystem

@Test("官方来源校验严格限定 https://antigravity.google.com 并规范化 /u/N/ 槽位路由")
func officialOriginAndSlotCanonicalization() throws {
    #expect(AntigravityOfficialOrigin.isAllowed(urlString: "https://antigravity.google.com"))
    #expect(AntigravityOfficialOrigin.isAllowed(urlString: "https://antigravity.google.com/"))
    #expect(AntigravityOfficialOrigin.isAllowed(urlString: "https://antigravity.google.com:443/u/1/remote"))
    #expect(
        AntigravityOfficialOrigin.canonicalAccountURL(
            from: "https://antigravity.google.com/u/1/remote?settingsOpen=true&settingsScreen=General")?.absoluteString
            == "https://antigravity.google.com/u/1/")
    #expect(
        AntigravityOfficialOrigin.canonicalAccountURL(from: "https://antigravity.google.com/remote")?.absoluteString
            == "https://antigravity.google.com/")

    // 拒绝非 HTTPS、伪造前缀域名、自定义端口、userinfo 与其他 Google 域名。
    #expect(!AntigravityOfficialOrigin.isAllowed(urlString: "http://antigravity.google.com/"))
    #expect(!AntigravityOfficialOrigin.isAllowed(urlString: "https://antigravity.google.com.evil.com/u/0/"))
    #expect(!AntigravityOfficialOrigin.isAllowed(urlString: "https://antigravity.google.com:8443/"))
    #expect(!AntigravityOfficialOrigin.isAllowed(urlString: "https://user@antigravity.google.com/"))
    #expect(!AntigravityOfficialOrigin.isAllowed(urlString: "https://accounts.google.com/signin"))
    #expect(AntigravityOfficialOrigin.isGoogleSignInURL(urlString: "https://accounts.google.com/v3/signin"))
}

@Test("Google Account aria-label 仅提取唯一完整邮箱并拒绝缺失前缀、片段或冲突多邮箱")
func googleAccountAriaLabelEmailExtraction() {
    #expect(
        AntigravityOfficialOrigin.extractVerifiedEmail(
            fromGoogleAccountAriaLabel: "Google Account: Alice Doe\n(Alice.Doe@Gmail.com)") == "alice.doe@gmail.com")
    #expect(
        AntigravityOfficialOrigin.extractVerifiedEmail(
            fromGoogleAccountAriaLabel: "Google Account: bob+work@example.com") == "bob+work@example.com")

    // 无前缀、空值、仅别名、非法片段、多邮箱冲突均拒绝。
    #expect(AntigravityOfficialOrigin.extractVerifiedEmail(fromGoogleAccountAriaLabel: nil) == nil)
    #expect(AntigravityOfficialOrigin.extractVerifiedEmail(fromGoogleAccountAriaLabel: "alice@gmail.com") == nil)
    #expect(AntigravityOfficialOrigin.extractVerifiedEmail(fromGoogleAccountAriaLabel: "Google Account: Alice") == nil)
    #expect(
        AntigravityOfficialOrigin.extractVerifiedEmail(fromGoogleAccountAriaLabel: "Google Account: bad@localhost")
            == nil)
    #expect(
        AntigravityOfficialOrigin.extractVerifiedEmail(
            fromGoogleAccountAriaLabel: "Google Account: a@example.com (b@example.com)") == nil)
}

@Test("网页额度解析正确归属两组四项窗口、0%、100%、小数与插在中间的重置提示行")
func webQuotaParserHandlesGroupsResetHintsAndExtremes() {
    let dialogLines = [
        "Models & Usage",
        "Model Quota",
        "Gemini Models",
        "Weekly Limit Remaining",
        "Resets in 4 days",
        "100%",
        "Five Hour Limit Remaining",
        "Resets in 2 hours 15 minutes",
        "42.5%",
        "Claude and GPT models",
        "Weekly Limit Remaining",
        "Resets Dec 15, 08:00",
        "0%",
        "Five Hour Limit Remaining",
        "64%",
    ]

    let result = AntigravityWebQuotaParser.parseQuotaGroups(from: dialogLines)
    #expect(result.hasValidReadings)
    #expect(result.matchedWindowCount == 4)
    #expect(result.unresolvedWindowCount == 0)
    #expect(result.groups.count == 2)

    let gemini = result.groups[0]
    #expect(gemini.name == "Gemini Models")
    #expect(gemini.windows.count == 2)
    #expect(gemini.windows[0].name == "Weekly Limit Remaining")
    #expect(gemini.windows[0].remainingFraction == 1.0)
    #expect(!gemini.windows[0].isExhausted)
    #expect(gemini.windows[0].resetHint == "Resets in 4 days")
    #expect(gemini.windows[1].name == "Five Hour Limit Remaining")
    #expect(gemini.windows[1].remainingFraction == 0.425)
    #expect(gemini.windows[1].resetHint == "Resets in 2 hours 15 minutes")

    let claudeGPT = result.groups[1]
    #expect(claudeGPT.name == "Claude and GPT models")
    #expect(claudeGPT.windows.count == 2)
    #expect(claudeGPT.windows[0].name == "Weekly Limit Remaining")
    #expect(claudeGPT.windows[0].remainingFraction == 0.0)
    #expect(claudeGPT.windows[0].isExhausted)
    #expect(claudeGPT.windows[0].resetHint == "Resets Dec 15, 08:00")
    #expect(claudeGPT.windows[1].name == "Five Hour Limit Remaining")
    #expect(claudeGPT.windows[1].remainingFraction == 0.64)
    #expect(claudeGPT.windows[1].resetHint == nil)
}

@Test("网页额度解析拒绝仅有标题、半残读数或越界百分比")
func webQuotaParserRejectsHeadingsOnlyPartialAndOutOfRange() {
    let headingsOnly = [
        "Models & Usage",
        "Model Quota",
        "Gemini Models",
        "Weekly Limit Remaining",
        "Five Hour Limit Remaining",
        "Claude and GPT models",
        "Weekly Limit Remaining",
        "Five Hour Limit Remaining",
    ]
    let headingsResult = AntigravityWebQuotaParser.parseQuotaGroups(from: headingsOnly)
    #expect(!headingsResult.hasValidReadings)
    #expect(headingsResult.matchedWindowCount == 0)
    #expect(headingsResult.unresolvedWindowCount == 4)

    let partial = [
        "Gemini Models",
        "Weekly Limit Remaining",
        "80%",
        "Five Hour Limit Remaining",
        "Claude and GPT models",
        "Weekly Limit Remaining",
        "50%",
    ]
    let partialResult = AntigravityWebQuotaParser.parseQuotaGroups(from: partial)
    #expect(!partialResult.hasValidReadings)
    #expect(partialResult.matchedWindowCount == 2)
    #expect(partialResult.unresolvedWindowCount == 1)

    let outOfRange = [
        "Gemini Models",
        "Weekly Limit Remaining",
        "105%",
        "Five Hour Limit Remaining",
        "-5%",
    ]
    let outOfRangeResult = AntigravityWebQuotaParser.parseQuotaGroups(from: outOfRange)
    #expect(!outOfRangeResult.hasValidReadings)
    #expect(outOfRangeResult.matchedWindowCount == 0)
}

@Test("Preferences version 1 兼容缺省 antigravity 字段并过滤非法绑定")
func antigravityPreferencesBackwardCompatibilityAndFiltering() throws {
    let legacyJSON = #"{"version":1,"antigravityEnabled":true}"#
    let legacy = try JSONDecoder().decode(Preferences.self, from: Data(legacyJSON.utf8))
    #expect(legacy.antigravityEnabled)
    #expect(legacy.antigravity == AntigravityPreferences())

    let mixedJSON = """
        {
          "version": 1,
          "antigravity": {
            "preferredBrowser": "com.citrolabs.ego.lite",
            "accounts": [
              {"email":"UserA@Example.com","browser":"uninstalled.browser"},
              {"email":"UserA@Example.com","browser":"com.citrolabs.ego.lite","routeURLString":"https://antigravity.google.com/u/1/remote?settingsOpen=true"},
              {"email":"usera@example.com","browser":"com.google.Chrome","routeURLString":"https://antigravity.google.com/u/2/"},
              {"email":"moved@example.com","browser":"com.google.Chrome","routeURLString":"https://evil.example.com/u/0/"},
              {"email":"not-an-email","browser":"com.google.Chrome","routeURLString":"https://antigravity.google.com/"}
            ]
          }
        }
        """
    let decoded = try JSONDecoder().decode(Preferences.self, from: Data(mixedJSON.utf8))
    #expect(decoded.antigravity.accounts[0].quotaSource?.browser == .egoLite)
    #expect(decoded.antigravity.accounts.map(\.email) == ["usera@example.com", "moved@example.com"])
    #expect(decoded.antigravity.accounts[1].quotaSource == nil)
    #expect(decoded.antigravity.accounts[0].email == "usera@example.com")
    #expect(decoded.antigravity.accounts[0].quotaSource?.routeURLString == "https://antigravity.google.com/u/1/")
    #expect(decoded.antigravity.accounts[0].quotaSource?.slotIndex == 1)

    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "settings.json")
    try PreferencesStore(url: file).save(decoded)
    let reopened = try PreferencesStore(url: file).loadForManagement()
    #expect(reopened.antigravity == decoded.antigravity)
    let persisted = try String(contentsOf: file, encoding: .utf8)
    #expect(!persisted.contains("evil.example.com"))
}
