// [INPUT]: 浏览器 bundle ID、专用窗口及标签 ID、限域脚本。
// [OUTPUT]: macOS 浏览器发现、专用标签页生命周期、官网脚本执行及错误映射。
// [POS]: Antigravity 网页额度客户端的 Apple Events 通道。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import Foundation
import VorsmateCore

struct AppleEventsAntigravityBrowserTransport: AntigravityBrowserTransport {
    typealias RunProcess = @Sendable (URL, [String], [String: String]?, TimeInterval?) async throws -> LocalToolResult
    typealias ResolveAppURL = @Sendable (String) -> URL?
    typealias CheckRunning = @Sendable (String) async -> Bool

    private static let osascriptURL = URL(fileURLWithPath: "/usr/bin/osascript")
    private static let lsappinfoURL = URL(fileURLWithPath: "/usr/bin/lsappinfo")
    private static let defaultCommandTimeout: TimeInterval = 10
    private static let runningProbeTimeout: TimeInterval = 2

    private let runProcess: RunProcess
    private let resolveAppURL: ResolveAppURL
    private let checkRunning: CheckRunning

    init(
        runProcess: @escaping RunProcess = LocalToolProcess.run,
        resolveAppURL: @escaping ResolveAppURL = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
        checkRunning: @escaping CheckRunning = { await Self.defaultIsBrowserRunning(bundleIdentifier: $0) }
    ) {
        self.runProcess = runProcess
        self.resolveAppURL = resolveAppURL
        self.checkRunning = checkRunning
    }

    static func defaultIsBrowserRunning(
        bundleIdentifier: String,
        nsRunningCheck: @Sendable (String) -> Bool = {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        },
        runProcess: RunProcess = LocalToolProcess.run
    ) async -> Bool {
        if nsRunningCheck(bundleIdentifier) {
            return true
        }
        // NSRunningApplication 在部分 Chromium 变体（如 ego lite）下偶发返回空；
        // 用不主动启动应用的 AppleScript "application id ... is running" 与 lsappinfo 做有界只读回退。
        if let appleScriptResult = try? await runProcess(
            osascriptURL,
            ["-e", Self.isRunningScript, "--", bundleIdentifier],
            nil,
            runningProbeTimeout
        ), appleScriptResult.status == 0,
            appleScriptResult.output.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true"
        {
            return true
        }
        if let lsappResult = try? await runProcess(
            lsappinfoURL,
            ["find", "bundleid=\(bundleIdentifier)"],
            nil,
            runningProbeTimeout
        ), lsappResult.status == 0, lsappResult.output.contains("ASN:") {
            return true
        }
        return false
    }

    func isInstalled(_ browser: AntigravityBrowser) -> Bool {
        resolveAppURL(browser.bundleIdentifier) != nil
    }

    func isRunning(_ browser: AntigravityBrowser) async -> Bool {
        await checkRunning(browser.bundleIdentifier)
    }

    func activeTabURL(in browser: AntigravityBrowser) async throws -> String? {
        let termsBrowser = try resolveTermsBrowser(preferred: browser)
        let script = Self.activeTabURLScript(termsBrowser: termsBrowser)
        let output = try await executeAppleScript(script, arguments: [browser.bundleIdentifier], browser: browser)
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func createDedicatedTab(url: URL, in browser: AntigravityBrowser) async throws -> AntigravityDedicatedTab {
        let signingIn = url == AntigravityOfficialOrigin.signInURL
        guard signingIn || AntigravityOfficialOrigin.isAllowed(url) else {
            throw AntigravityWebQuotaError.notOfficialPage
        }
        let termsBrowser = try resolveTermsBrowser(preferred: browser)
        let script = Self.createDedicatedTabScript(termsBrowser: termsBrowser)
        let output = try await executeAppleScript(
            script, arguments: [browser.bundleIdentifier, url.absoluteString, signingIn ? "login" : "quota"],
            browser: browser)
        guard let tab = Self.parseDedicatedTabOutput(output) else {
            throw AntigravityWebQuotaError.unavailable
        }
        return tab
    }

    func closeDedicatedTab(_ tab: AntigravityDedicatedTab, in browser: AntigravityBrowser, onlyIfOfficial: Bool) async {
        guard let termsBrowser = try? resolveTermsBrowser(preferred: browser) else { return }
        let script = Self.closeDedicatedTabScript(termsBrowser: termsBrowser)
        _ = try? await executeAppleScript(
            script,
            arguments: [browser.bundleIdentifier, tab.windowID, tab.tabID, onlyIfOfficial ? "official" : "any"],
            browser: browser)
    }

    func tabURL(for tab: AntigravityDedicatedTab, in browser: AntigravityBrowser) async throws -> String? {
        let termsBrowser = try resolveTermsBrowser(preferred: browser)
        let script = Self.dedicatedTabURLScript(termsBrowser: termsBrowser)
        let output = try await executeAppleScript(
            script,
            arguments: [browser.bundleIdentifier, tab.windowID, tab.tabID],
            browser: browser)
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func runBoundedDOMScript(
        _ script: String, tab: AntigravityDedicatedTab, in browser: AntigravityBrowser
    ) async throws -> String {
        let termsBrowser = try resolveTermsBrowser(preferred: browser)
        let appleScript = Self.runJSScript(termsBrowser: termsBrowser)
        return try await executeAppleScript(
            appleScript,
            arguments: [browser.bundleIdentifier, tab.windowID, tab.tabID, script],
            browser: browser)
    }

    private func resolveTermsBrowser(preferred: AntigravityBrowser) throws -> AntigravityBrowser {
        if isInstalled(preferred) { return preferred }
        if let fallback = AntigravityBrowser.allCases.first(where: { isInstalled($0) }) {
            return fallback
        }
        throw AntigravityWebQuotaError.browserNotInstalled(preferred)
    }

    static func parseDedicatedTabOutput(_ output: String) -> AntigravityDedicatedTab? {
        let parts = output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard parts.count == 2 else { return nil }
        return AntigravityDedicatedTab(windowID: parts[0], tabID: parts[1])
    }

    private func executeAppleScript(
        _ script: String,
        arguments: [String],
        browser: AntigravityBrowser
    ) async throws -> String {
        try Task.checkCancellation()
        var args = ["-e", script, "--"]
        args.append(contentsOf: arguments)
        let result: LocalToolResult
        do {
            result = try await runProcess(Self.osascriptURL, args, nil, Self.defaultCommandTimeout)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AntigravityWebQuotaError.unavailable
        }
        try Task.checkCancellation()
        guard result.status == 0 else {
            throw Self.classifyAppleScriptError(output: result.output, browser: browser)
        }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func classifyAppleScriptError(output: String, browser: AntigravityBrowser) -> AntigravityWebQuotaError {
        let lowered = output.lowercased()
        if lowered.contains("volair_signin_redirect") {
            return .signedOut
        }
        if lowered.contains("volair_wrong_origin") {
            return .notOfficialPage
        }
        if lowered.contains("volair_no_window") || lowered.contains("volair_tab_closed") {
            return .notOfficialPage
        }
        if lowered.contains("-1743")
            || lowered.contains("not authorized to send apple events")
            || lowered.contains("not permitted to send apple events")
            || lowered.contains("not authorised to send apple events")
        {
            return .automationPermissionDenied(browser)
        }
        if lowered.contains("allow javascript from apple events")
            || lowered.contains("javascript through applescript is turned off")
            || lowered.contains("executing javascript through applescript is turned off")
            || lowered.contains("apple 事件中的 javascript")
            || lowered.contains("apple 事件的 javascript")
        {
            return .appleEventsJavaScriptDisabled(browser)
        }
        if lowered.contains("application isn’t running")
            || lowered.contains("application isn't running")
            || lowered.contains("-600")
        {
            return .browserNotRunning(browser)
        }
        if lowered.contains("can’t get application id") || lowered.contains("can't get application id")
            || lowered.contains("-10814")
        {
            return .browserNotInstalled(browser)
        }
        return .unavailable
    }

    // MARK: - 使用 using terms from 的 Chromium AppleScript 模板（window id / tab id 均为 text，绝不误关其他 tab）

    static func allScriptTemplates(termsBrowser: AntigravityBrowser) -> [String] {
        [
            isRunningScript,
            activeTabURLScript(termsBrowser: termsBrowser),
            createDedicatedTabScript(termsBrowser: termsBrowser),
            closeDedicatedTabScript(termsBrowser: termsBrowser),
            dedicatedTabURLScript(termsBrowser: termsBrowser),
            runJSScript(termsBrowser: termsBrowser),
        ]
    }

    static let isRunningScript = """
        on run argv
            set bid to item 1 of argv
            return (application id bid is running) as text
        end run
        """

    static func activeTabURLScript(termsBrowser: AntigravityBrowser) -> String {
        let termsID = termsBrowser.bundleIdentifier
        return """
            on run argv
                set bid to item 1 of argv
                using terms from application id "\(termsID)"
                    tell application id bid
                        if (count of windows) is 0 then return ""
                        set address to URL of active tab of front window
                        if address does not start with "https://antigravity.google.com/u/" then return ""
                        repeat with marker in {"?", "#"}
                            set boundary to offset of (contents of marker) in address
                            if boundary > 0 then set address to text 1 thru (boundary - 1) of address
                        end repeat
                        return address
                    end tell
                end using terms from
            end run
            """
    }

    static func createDedicatedTabScript(termsBrowser: AntigravityBrowser) -> String {
        let termsID = termsBrowser.bundleIdentifier
        return """
            on run argv
                set bid to item 1 of argv
                set targetURL to item 2 of argv
                using terms from application id "\(termsID)"
                    tell application id bid
                        if (item 3 of argv) is "login" then activate
                        set w to make new window
                        set t to active tab of w
                        set URL of t to targetURL
                        return ((id of w) as text) & linefeed & ((id of t) as text)
                    end tell
                end using terms from
            end run
            """
    }

    static func closeDedicatedTabScript(termsBrowser: AntigravityBrowser) -> String {
        let termsID = termsBrowser.bundleIdentifier
        return """
            on run argv
                set bid to item 1 of argv
                set wid to item 2 of argv
                set tid to item 3 of argv
                using terms from application id "\(termsID)"
                    tell application id bid
                        repeat with w in windows
                            if ((id of w) as text) is wid then
                                repeat with t in tabs of w
                                    if ((id of t) as text) is tid then
                                        if (item 4 of argv) is "official" then
                                            set addressText to URL of t
                                            if addressText does not start with "https://antigravity.google.com/" and addressText does not start with "https://antigravity.google.com:443/" then return ""
                                        end if
                                        close t
                                        return "CLOSED"
                                    end if
                                end repeat
                                exit repeat
                            end if
                        end repeat
                        return ""
                    end tell
                end using terms from
            end run
            """
    }

    static func dedicatedTabURLScript(termsBrowser: AntigravityBrowser) -> String {
        let termsID = termsBrowser.bundleIdentifier
        return """
            on run argv
                set bid to item 1 of argv
                set wid to item 2 of argv
                set tid to item 3 of argv
                using terms from application id "\(termsID)"
                    tell application id bid
                        repeat with w in windows
                            if ((id of w) as text) is wid then
                                repeat with t in tabs of w
                                    if ((id of t) as text) is tid then
                                        set addressText to URL of t
                                        if addressText starts with "https://accounts.google.com/" then return "https://accounts.google.com/"
                                        if addressText starts with "https://accounts.youtube.com/" then return "https://accounts.youtube.com/"
                                        if addressText starts with "https://antigravity.google.com/" or addressText starts with "https://antigravity.google.com:443/" then return addressText
                                        if addressText is "about:blank" or addressText starts with "chrome://newtab" or addressText starts with "chrome-extension://" then return "about:blank"
                                        return "external"
                                    end if
                                end repeat
                                exit repeat
                            end if
                        end repeat
                        return ""
                    end tell
                end using terms from
            end run
            """
    }

    static func runJSScript(termsBrowser: AntigravityBrowser) -> String {
        let termsID = termsBrowser.bundleIdentifier
        return """
            on run argv
                set bid to item 1 of argv
                set wid to item 2 of argv
                set tid to item 3 of argv
                set jsCode to item 4 of argv
                using terms from application id "\(termsID)"
                    tell application id bid
                        set targetTab to missing value
                        repeat with w in windows
                            if ((id of w) as text) is wid then
                                repeat with t in tabs of w
                                    if ((id of t) as text) is tid then
                                        set targetTab to t
                                        exit repeat
                                    end if
                                end repeat
                                exit repeat
                            end if
                        end repeat
                        if targetTab is missing value then error "VOLAIR_TAB_CLOSED"
                        set currentURL to URL of targetTab
                        if currentURL starts with "https://accounts.google.com" or currentURL starts with "https://accounts.youtube.com" then
                            error "VOLAIR_SIGNIN_REDIRECT"
                        end if
                        if currentURL is not "https://antigravity.google.com" and currentURL does not start with "https://antigravity.google.com/" and currentURL does not start with "https://antigravity.google.com?" and currentURL does not start with "https://antigravity.google.com#" then
                            error "VOLAIR_WRONG_ORIGIN"
                        end if
                        return execute targetTab javascript jsCode
                    end tell
                end using terms from
            end run
            """
    }
}
