// [INPUT]: 独立的测试钥匙串服务、本机回环与离线 Google 身份响应。
// [OUTPUT]: 验证两账号互不覆盖、撤销和身份不一致、浏览器回调和取消。
// [POS]: Volair 登录回归测试。
import Foundation
import Testing

@testable import VorsmateSystem

private let client = VolairGoogleClient(
    clientId: "test.apps.googleusercontent.com", clientSecret: nil, projectId: "test")
private let first = VolairGoogleSession(
    email: "one@example.com", subject: "1", clientID: client.clientId, refreshToken: "test-one")
private let second = VolairGoogleSession(
    email: "two@example.com", subject: "2", clientID: client.clientId, refreshToken: "test-two")

@Test func volairRestoresTwoLocalSessionsIndependently() throws {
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

private final class GoogleAnswer: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let body: String
        let status: Int
        if url.host == "oauth2.googleapis.com" {
            let revoked = request.value(forHTTPHeaderField: "X-Test-Reply") == "revoked"
            status = revoked ? 400 : 200
            body =
                revoked ? #"{"error":"invalid_grant"}"# : #"{"access_token":"test-access","refresh_token":"rotated"}"#
        } else if url.host == "openidconnect.googleapis.com",
            request.value(forHTTPHeaderField: "Authorization") == "Bearer test-access"
        {
            status = 200
            body = #"{"sub":"1","email":"one@example.com","email_verified":true}"#
        } else {
            status = 404
            body = "{}"
        }
        client?.urlProtocol(
            self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!,
            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
@Test func volairRefreshValidatesIdentityAndRotatesSession() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [GoogleAnswer.self]
    let network = URLSession(configuration: config)
    let login = VolairGoogleLogin()
    let current = try await login.restore(first, client: client, network: network)
    #expect(current.refreshToken == "rotated" && current.email == first.email)
    await #expect(throws: VolairLoginError.identity) {
        try await login.restore(second, client: client, network: network)
    }
    config.httpAdditionalHeaders = ["X-Test-Reply": "revoked"]
    let revoked = URLSession(configuration: config)
    await #expect(throws: VolairLoginError.expired) { try await login.restore(first, client: client, network: revoked) }
}

@MainActor
@Test func volairBindsLoopbackBeforeLaunchingBrowser() async throws {
    var response: Task<Int?, Error>?
    let login = VolairGoogleLogin()
    await #expect(throws: VolairLoginError.authorization) {
        try await login.signIn(client: client) { url in
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func parameter(_ key: String) -> String? { query.first { $0.name == key }?.value }
            guard let string = parameter("redirect_uri"), var callback = URLComponents(string: string),
                let state = parameter("state"), ["127.0.0.1", "[::1]"].contains(callback.host)
            else { return false }
            #expect(parameter("code_challenge_method") == "S256")
            #expect(parameter("scope")?.split(separator: " ").sorted() == ["email", "openid"])
            callback.queryItems = [.init(name: "state", value: state), .init(name: "error", value: "access_denied")]
            guard let reply = callback.url else { return false }
            response = Task {
                let (_, answer) = try await URLSession.shared.data(from: reply)
                return (answer as? HTTPURLResponse)?.statusCode
            }
            return true
        }
    }
    #expect(try await response?.value == 200)
}
