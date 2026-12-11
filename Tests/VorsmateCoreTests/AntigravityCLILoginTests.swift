import Foundation
import Testing

@testable import VorsmateSystem

@Test("仅接受官方 CLI 成功返回的 Google OAuth 邮箱")
func verifiedOfficialCLIAccount() {
    func email(_ output: String, status: Int32 = 0) -> String? {
        AntigravityCLILogin.verifiedAccount(from: .init(status: status, output: output))?.email
    }
    let receipt = "Signed in as First+dev@example.com (Google OAuth).\n"
    #expect(email(receipt) == "first+dev@example.com")
    #expect(email(receipt, status: 1) == nil)
    #expect(email("Signed out. Last user: first@example.com") == nil)
    #expect(email("Signed in as first@example.com (API key).") == nil)
    #expect(email("Signed in as not-an-email (Google OAuth).") == nil)
}

@Test("取消登录只结束本次创建的 CLI，回调等待不会遗留")
func cancelsOfficialLoginProcess() async throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "fake-agy")
    let stamp = file.deletingLastPathComponent().appending(path: "started")
    try Data(
        """
        #!/bin/sh
        test "$1" = login || exit 2
        printf '%s' "$$" > "$(dirname "$0")/started"
        exec /bin/sleep 20
        """.utf8
    ).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    let task = Task { try await AntigravityCLILogin.waitForBrowserLogin(using: file) }
    defer { task.cancel() }
    let deadline = ContinuousClock.now + .seconds(3)
    while !FileManager.default.fileExists(atPath: stamp.path), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    let pid = try #require(Int32(String(contentsOf: stamp, encoding: .utf8)))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    while kill(pid, 0) == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    #expect(kill(pid, 0) == -1 && errno == ESRCH)
}
