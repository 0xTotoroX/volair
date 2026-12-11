@preconcurrency import AppAuth
// [INPUT]: Volair 自己的 Google 桌面客户端配置、系统默认浏览器与回环回调。
// [OUTPUT]: Google 核实的登录身份与签发给 Volair 的本机授权。
// [POS]: Volair 账号登录；不读取其他应用的数据。
import AppKit
import Foundation
import VorsmateCore

private func decodeGoogle<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try decoder.decode(type, from: data)
}

public enum VolairLoginError: LocalizedError {
    case configuration, authorization, identity, expired, unavailable

    public var errorDescription: String? {
        switch self {
        case .configuration: "尚未配置 Volair 的 Google 桌面登录客户端"
        case .authorization: "Google 登录未完成，请重新点「添加账号」"
        case .identity: "Google 返回的身份与保存的账号不一致，请重新添加账号"
        case .expired: "Volair 的登录已失效，请重新添加这个账号"
        case .unavailable: "暂时无法连接 Google，请稍后重试"
        }
    }
}

struct VolairGoogleClient: Decodable {
    let clientId: String
    let clientSecret: String?
    let projectId: String

    static var file: URL { URL.applicationSupportDirectory.appending(path: "Vorsmate/volair-google-client.json") }

    static func configured() throws -> Self {
        struct Download: Decodable { let installed: VolairGoogleClient }
        guard let data = try? Data(contentsOf: file),
            let value = try? decodeGoogle(Download.self, from: data).installed,
            value.projectId == "volair-desktop-8b897514", value.clientId.hasSuffix(".apps.googleusercontent.com")
        else { throw VolairLoginError.configuration }
        return value
    }
}

public struct VolairGoogleSession: Codable, Equatable, Sendable {
    public let email: String
    let subject: String
    let clientID: String
    let refreshToken: String
}

private final class DefaultGoogleBrowser: NSObject, OIDExternalUserAgent {
    let open: (URL) -> Bool

    init(open: @escaping (URL) -> Bool) { self.open = open }

    func present(_ request: OIDExternalUserAgentRequest, session: OIDExternalUserAgentSession) -> Bool {
        guard let url = request.externalUserAgentRequestURL() else { return false }
        return open(url)
    }

    func dismiss(animated: Bool, completion: @escaping () -> Void) { completion() }
}

@MainActor
public struct VolairGoogleLogin {
    static let authorization = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    static let token = URL(string: "https://oauth2.googleapis.com/token")!
    static let userInfo = URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!

    private static let network = URLSession(configuration: .ephemeral)

    public init() {}

    public static var isConfigured: Bool {
        FileManager.default.fileExists(
            atPath: VolairGoogleClient.file.path)
    }

    public func signIn() async throws -> VolairGoogleSession {
        let client = try VolairGoogleClient.configured()
        return try await signIn(client: client, open: NSWorkspace.shared.open(_:))
    }

    func signIn(client: VolairGoogleClient, open: @escaping (URL) -> Bool) async throws -> VolairGoogleSession {
        let handler = OIDRedirectHTTPHandler(successURL: nil)
        var listenerError: NSError?
        let redirect: URL? = handler.startHTTPListener(&listenerError)
        guard let redirect else { throw listenerError ?? URLError(.cannotConnectToHost) }
        defer { handler.cancelHTTPListener() }
        let configuration = OIDServiceConfiguration(
            authorizationEndpoint: Self.authorization, tokenEndpoint: Self.token,
            issuer: URL(string: "https://accounts.google.com"))
        let request = OIDAuthorizationRequest(
            configuration: configuration, clientId: client.clientId,
            clientSecret: client.clientSecret, scopes: ["openid", "email"], redirectURL: redirect,
            responseType: "code", additionalParameters: ["access_type": "offline", "prompt": "select_account consent"])
        let (access, refresh): (String, String) = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                handler.currentAuthorizationFlow = OIDAuthState.authState(
                    byPresenting: request, externalUserAgent: DefaultGoogleBrowser(open: open)
                ) { state, _ in
                    guard let token = state?.lastTokenResponse, let access = token.accessToken,
                        let refresh = token.refreshToken, !refresh.isEmpty
                    else {
                        continuation.resume(throwing: VolairLoginError.authorization)
                        return
                    }
                    continuation.resume(returning: (access, refresh))
                }
            }
        } onCancel: {
            Task { @MainActor in handler.cancelHTTPListener() }
        }
        try Task.checkCancellation()
        return try await Self.verified(
            access: access, refresh: refresh, clientID: client.clientId, network: Self.network)
    }

    public func restore(_ saved: VolairGoogleSession) async throws -> VolairGoogleSession {
        try await restore(saved, client: VolairGoogleClient.configured(), network: Self.network)
    }

    func restore(_ saved: VolairGoogleSession, client: VolairGoogleClient, network: URLSession) async throws
        -> VolairGoogleSession
    {
        guard client.clientId == saved.clientID else { throw VolairLoginError.identity }
        let configuration = OIDServiceConfiguration(
            authorizationEndpoint: Self.authorization, tokenEndpoint: Self.token,
            issuer: URL(string: "https://accounts.google.com"))
        let request = OIDTokenRequest(
            configuration: configuration, grantType: "refresh_token", authorizationCode: nil,
            redirectURL: nil, clientID: saved.clientID, clientSecret: client.clientSecret, scopes: nil,
            refreshToken: saved.refreshToken, codeVerifier: nil, additionalParameters: nil)
        let (data, response) = try await network.data(for: request.urlRequest())
        struct Tokens: Decodable {
            let accessToken: String?
            let refreshToken: String?
            let error: String?
        }
        let tokens = try? decodeGoogle(Tokens.self, from: data)
        if tokens?.error == "invalid_grant" { throw VolairLoginError.expired }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let access = tokens?.accessToken, !access.isEmpty
        else { throw VolairLoginError.unavailable }
        let current = try await Self.verified(
            access: access, refresh: tokens?.refreshToken ?? saved.refreshToken,
            clientID: client.clientId, network: network)
        guard current.email == saved.email, current.subject == saved.subject else { throw VolairLoginError.identity }
        return current
    }

    private static func verified(access: String, refresh: String, clientID: String, network: URLSession) async throws
        -> VolairGoogleSession
    {
        struct Identity: Decodable {
            let sub: String
            let email: String
            let emailVerified: Bool
        }
        var request = URLRequest(url: userInfo, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
        let (data, response) = try await network.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw VolairLoginError.unavailable }
        guard let identity = try? decodeGoogle(Identity.self, from: data), identity.emailVerified,
            !identity.sub.isEmpty, let account = AntigravityAccount(email: identity.email)
        else { throw VolairLoginError.identity }
        return VolairGoogleSession(
            email: account.email, subject: identity.sub, clientID: clientID, refreshToken: refresh)
    }
}
