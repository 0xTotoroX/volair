// [INPUT]: 独立的测试钥匙串服务和两份旧版 Volair Google 会话。
// [OUTPUT]: 验证旧会话按邮箱隔离、单独移除及回读。
// [POS]: 旧版 Volair 账号数据兼容测试。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing

@testable import VorsmateSystem

@Test func volairRestoresTwoLocalSessionsIndependently() throws {
    let first = VolairGoogleSession(
        email: "one@example.com", subject: "1", clientID: "test.apps.googleusercontent.com", refreshToken: "test-one")
    let second = VolairGoogleSession(
        email: "two@example.com", subject: "2", clientID: "test.apps.googleusercontent.com", refreshToken: "test-two")
    let service = "app.volair.tests." + UUID().uuidString
    let store = VolairGoogleSessionStore(service: service)
    defer {
        try? store.remove(first.email)
        try? store.remove(second.email)
    }
    try store.save(first)
    try store.save(second)
    let reopened = VolairGoogleSessionStore(service: service)
    #expect(try reopened.read(first.email) == first)
    #expect(try reopened.read(second.email) == second)
    try reopened.remove(first.email)
    #expect(try reopened.read(first.email) == nil)
    #expect(try reopened.read(second.email) == second)
}
