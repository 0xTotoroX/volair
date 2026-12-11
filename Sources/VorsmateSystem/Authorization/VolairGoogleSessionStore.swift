// [INPUT]: 旧版 Volair 保存的 Google 会话和账号邮箱。
// [OUTPUT]: 按邮箱读取、移除和恢复旧钥匙串记录。
// [POS]: 兼容已有账号数据，新增登录由官方 Antigravity CLI 处理。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Security

public struct VolairGoogleSession: Codable, Equatable, Sendable {
    public let email: String
    let subject: String
    let clientID: String
    let refreshToken: String
}

public struct VolairGoogleSessionStore: Sendable {
    let service: String

    public init() { service = "app.volair.google-login" }
    init(service: String) { self.service = service }

    private func query(_ email: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: email,
        ]
    }

    public func read(_ email: String) throws -> VolairGoogleSession? {
        var query = query(email)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = item as? Data else { throw CocoaError(.fileReadCorruptFile) }
        let session = try JSONDecoder().decode(VolairGoogleSession.self, from: data)
        guard session.email == email else { throw CocoaError(.fileReadCorruptFile) }
        return session
    }

    public func save(_ session: VolairGoogleSession) throws {
        let query = query(session.email)
        let data = try JSONEncoder().encode(session)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            item[kSecAttrLabel as String] = "Volair · " + session.email
            try check(SecItemAdd(item as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    public func remove(_ email: String) throws {
        let status = SecItemDelete(query(email) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
