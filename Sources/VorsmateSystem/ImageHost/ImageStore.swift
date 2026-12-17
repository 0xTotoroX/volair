// [INPUT] 本机目标、独立 R2 凭据和已验证图片。
// [OUTPUT] 仅本机配置、按内容归档的原图和已核对对象的历史。
// [POS] Volair 图床持久化，独立于笔记库、PicGo 及同步偏好。
// [PROTOCOL] 不接收外部路径，密钥只进非同步钥匙串，旧原件不可覆盖。
import CryptoKit
import Foundation
import Security

public enum ImageFailure: String, Error {
    case configuration, credentials, storage, format, svg, conflict, network, busy, paused, eagle
}

extension Sequence where Element == UInt8 {
    var imageHex: String { map { String(format: "%02x", $0) }.joined() }
}

struct ImageTarget: Codable, Equatable {
    let account: String
    let bucket: String
    let domain: String

    var id: String { SHA256.hash(data: Data("\(account)/\(bucket)/\(domain)".utf8)).imageHex }
    var endpoint: String { "\(account).r2.cloudflarestorage.com" }

    func checked() throws -> Self {
        guard account.wholeMatch(of: /[a-f0-9]{32}/) != nil,
            bucket.wholeMatch(of: /[a-z0-9][a-z0-9-]{1,61}[a-z0-9]/) != nil,
            ImageNetwork.validDomain(domain)
        else { throw ImageFailure.configuration }
        return self
    }
}

struct ImageKeys: Codable, Equatable {
    let access: String
    let secret: String

    func checked() throws -> Self {
        guard access.wholeMatch(of: /[a-zA-Z0-9]{16,64}/) != nil,
            secret.wholeMatch(of: /[A-Za-z0-9+\/=_-]{32,128}/) != nil
        else { throw ImageFailure.credentials }
        return self
    }
}

protocol ImageCredentials {
    func load(_ id: String) throws -> ImageKeys
    func save(_ keys: ImageKeys, for id: String) throws
}

struct ImageKeychain: ImageCredentials {
    func query(_ id: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.vorsmate.mac.image-host.r2",
            kSecAttrAccount as String: id,
            kSecAttrSynchronizable as String: false,
        ]
    }

    func load(_ id: String) throws -> ImageKeys {
        var request = query(id)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data, let keys = try? JSONDecoder().decode(ImageKeys.self, from: data)
        else { throw ImageFailure.credentials }
        return try keys.checked()
    }

    func save(_ keys: ImageKeys, for id: String) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(keys.checked()),
            kSecAttrLabel as String: "Volair 图床 · R2",
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var request = query(id)
        var status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            request.merge(attributes) { _, new in new }
            status = SecItemAdd(request as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ImageFailure.credentials }
    }
}

struct ImageStore {
    let root: URL
    let credentials: any ImageCredentials

    private var config: URL { root.appendingPathComponent("target.json") }

    func directory(_ name: String) throws -> URL {
        let folder = name.isEmpty ? root : root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard folder.resolvingSymlinksInPath().path == folder.standardizedFileURL.path,
            chmod(folder.path, 0o700) == 0
        else { throw ImageFailure.storage }
        return folder
    }

    func configure(_ target: ImageTarget, keys: ImageKeys) throws {
        let saved = try target.checked()
        let pair = try keys.checked()
        _ = try directory("")
        try credentials.save(pair, for: saved.id)
        guard try credentials.load(saved.id) == pair else { throw ImageFailure.credentials }
        try JSONEncoder().encode(saved).write(to: config, options: .atomic)
        guard try read() == saved else { throw ImageFailure.configuration }
    }

    func read() throws -> ImageTarget {
        guard let data = try? Data(contentsOf: config),
            let target = try? JSONDecoder().decode(ImageTarget.self, from: data)
        else { throw ImageFailure.configuration }
        return try target.checked()
    }

    func archive(_ image: HostImage, in name: String = "originals") throws -> URL {
        let folder = try directory(name)
        let file = folder.appendingPathComponent(image.sha + "." + image.ext)
        // 临时文件完全写入后才创建目标硬链接，并发进程不能替换已有内容。
        if !FileManager.default.fileExists(atPath: file.path) {
            let pending = folder.appendingPathComponent(UUID().uuidString)
            try image.data.write(to: pending, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: pending) }
            guard chmod(pending.path, 0o600) == 0, link(pending.path, file.path) == 0 || errno == EEXIST
            else { throw ImageFailure.storage }
        }
        guard file.resolvingSymlinksInPath().path == file.path, try Data(contentsOf: file) == image.data else {
            throw ImageFailure.storage
        }
        return file
    }

    struct Record: Codable {
        let key: String
        let sha: String
        let domain: String
        let verified: Date
    }

    private func history(_ target: ImageTarget, _ image: HostImage) throws -> URL {
        try directory("history/" + target.id).appendingPathComponent(image.sha + ".json")
    }

    func previous(_ target: ImageTarget, _ image: HostImage) throws -> String? {
        let file = try history(target, image)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let saved = try JSONDecoder().decode(Record.self, from: Data(contentsOf: file))
        guard saved.domain == target.domain, saved.sha == image.sha,
            saved.key.wholeMatch(of: /(?:PicGo\/)?[0-9]{4}\/[0-9a-f]{32}\.(png|jpg|gif|webp|svg)/) != nil,
            saved.key.hasSuffix("/" + image.filename)
        else { throw ImageFailure.storage }
        return saved.key
    }

    func record(_ target: ImageTarget, _ image: HostImage, key: String, date: Date) throws {
        let record = Record(key: key, sha: image.sha, domain: target.domain, verified: date)
        try JSONEncoder().encode(record).write(to: history(target, image), options: .atomic)
    }
}
