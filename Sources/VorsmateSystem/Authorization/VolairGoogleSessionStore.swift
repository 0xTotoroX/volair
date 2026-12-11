// [INPUT]: 本应用经 Google 核验的账号与授权。
// [OUTPUT]: 按账号保存、读取和移除 Volair 在本机的登录。
// [POS]: macOS 钥匙串的 Volair 专用服务。
import Foundation
import Security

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
        guard session.email == email else { throw VolairLoginError.identity }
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
