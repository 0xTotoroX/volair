// [INPUT]: 本机安装的 agy、用户在默认浏览器中完成的官方授权。
// [OUTPUT]: 从 agy login --status 复核的个人账号邮箱。
// [POS]: Volair 的 Antigravity 登录入口；回调监听和授权由同一个官方 CLI 进程处理。
import Foundation
import VorsmateCore

package enum AntigravityCLILoginError: LocalizedError {
    case missingCLI, loginFailed, unverified

    package var errorDescription: String? {
        switch self {
        case .missingCLI: "未安装 Antigravity CLI（agy）"
        case .loginFailed: "Antigravity CLI 登录未完成，请重试"
        case .unverified: "无法从 Antigravity CLI 核实登录邮箱"
        }
    }
}

package struct AntigravityCLILogin: Sendable {
    package init() {}

    package func signIn() async throws -> AntigravityAccount {
        guard let executable = AntigravityQuotaClient.resolveTrustedExecutable() else {
            throw AntigravityCLILoginError.missingCLI
        }
        try await Self.waitForBrowserLogin(using: executable)
        return try await Self.currentAccount(using: executable)
    }

    package func currentAccount() async throws -> AntigravityAccount {
        guard let executable = AntigravityQuotaClient.resolveTrustedExecutable() else {
            throw AntigravityCLILoginError.missingCLI
        }
        return try await Self.currentAccount(using: executable)
    }

    static func waitForBrowserLogin(using executable: URL) async throws {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executable
        process.arguments = ["login"]
        process.standardInput = FileHandle.nullDevice
        // 登录地址由 CLI 自己在浏览器中打开。输出可能包含单次授权链接。
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        while process.isRunning { try await Task.sleep(for: .milliseconds(150)) }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else { throw AntigravityCLILoginError.loginFailed }
    }

    private static func currentAccount(using executable: URL) async throws -> AntigravityAccount {
        try Task.checkCancellation()
        var env = ProcessInfo.processInfo.environment
        env["NO_COLOR"] = "1"
        env["LANG"] = "C"
        let result = try await LocalToolProcess.runCancellable(
            executable, ["login", "--status"], environment: env, timeout: 10)
        try Task.checkCancellation()
        guard let account = verifiedAccount(from: result) else { throw AntigravityCLILoginError.unverified }
        return account
    }

    static func verifiedAccount(from result: LocalToolResult) -> AntigravityAccount? {
        guard result.status == 0 else { return nil }
        let line = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "Signed in as "
        let suffix = " (Google OAuth)."
        guard line.hasPrefix(prefix), line.hasSuffix(suffix) else { return nil }
        return AntigravityAccount(email: String(line.dropFirst(prefix.count).dropLast(suffix.count)))
    }
}
