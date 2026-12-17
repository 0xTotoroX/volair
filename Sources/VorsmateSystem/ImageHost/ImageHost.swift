// [INPUT] 版本化请求、图床配置及受限网络传输。
// [OUTPUT] 能力、公开目标、已验证的图片字节或公开链接。
// [POS] 独立子命令的业务层，可替换网络、时间、存储与凭据。
// [PROTOCOL] 先归档再上传，缺失时才条件创建，对象及公开地址回读一致后记历史。
import CryptoKit
import Foundation
import ImageIO

struct HostImage {
    static let limit = 12 * 1024 * 1024
    let data: Data
    let ext: String
    let mime: String
    let sha: String
    let filename: String

    init(_ data: Data) throws {
        guard !data.isEmpty, data.count <= Self.limit else { throw ImageFailure.format }
        let prefix = data.starts(with: [0xef, 0xbb, 0xbf]) ? data.dropFirst(3) : data[...]
        if prefix.first(where: { ![9, 10, 13, 32].contains($0) }) == 60 {
            try StaticSVG.validate(data)
            self.data = data
            ext = "svg"
            mime = "image/svg+xml"
            sha = SHA256.hash(data: data).imageHex
            filename = Insecure.MD5.hash(data: data).imageHex + ".svg"
            return
        }
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let type = CGImageSourceGetType(source) as String?,
            CGImageSourceGetStatus(source) == .statusComplete,
            (1...300).contains(CGImageSourceGetCount(source))
        else { throw ImageFailure.format }
        switch type {
        case "public.png": (ext, mime) = ("png", "image/png")
        case "public.jpeg": (ext, mime) = ("jpg", "image/jpeg")
        case "com.compuserve.gif": (ext, mime) = ("gif", "image/gif")
        case "org.webmproject.webp": (ext, mime) = ("webp", "image/webp")
        default: throw ImageFailure.format
        }
        var remaining = 80_000_000
        for index in 0..<CGImageSourceGetCount(source) {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Int,
                let height = properties[kCGImagePropertyPixelHeight] as? Int,
                (1...16384).contains(width), (1...16384).contains(height), width * height <= min(40_000_000, remaining)
            else { throw ImageFailure.format }
            remaining -= width * height
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 64,
        ]
        guard CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil else {
            throw ImageFailure.format
        }
        self.data = data
        sha = SHA256.hash(data: data).imageHex
        filename = Insecure.MD5.hash(data: data).imageHex + "." + ext
    }
}

struct ImageRequest {
    let url: String
    var headers: [String: String] = [:]
    var file: URL?
    var configuredHost: String?
}

struct ImageResponse {
    let status: Int
    let data: Data
}

public struct ImageHost {
    // 在界面生成预览之前与实际上传执行同一份内容校验。
    public static func validatedExtension(_ data: Data) throws -> String {
        try HostImage(data).ext
    }

    let store: ImageStore
    let send: (ImageRequest) throws -> ImageResponse
    let now: () -> Date

    public init() {
        store = ImageStore(
            root: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                "Library/Application Support/Volair/ImageHost"),
            credentials: ImageKeychain())
        send = ImageNetwork.send
        now = Date.init
    }

    init(store: ImageStore, send: @escaping (ImageRequest) throws -> ImageResponse, now: @escaping () -> Date) {
        self.store = store
        self.send = send
        self.now = now
    }

    public func configure(account: String, bucket: String, domain: String, access: String, secret: String) throws {
        try store.configure(
            ImageTarget(account: account, bucket: bucket, domain: domain),
            keys: ImageKeys(access: access, secret: secret))
    }

    public func status() throws -> (domain: String, target: String) {
        let target = try store.read()
        return (target.domain, target.id)
    }

    public func fetch(_ source: String) throws -> (data: Data, ext: String) {
        _ = try ImageNetwork.host(source)
        let response = try send(ImageRequest(url: source, configuredHost: try? store.read().domain))
        guard response.status == 200 else { throw ImageFailure.network }
        let image = try HostImage(response.data)
        return (image.data, image.ext)
    }

    // 只核对已经存在的公开回执。没有回执、凭据失效或对象缺失时绝不写入。
    public func checkPublished(_ data: Data, target id: String) throws -> String {
        let target = try store.read()
        let image = try HostImage(data).publicCopy()
        guard target.id == id, let key = try store.previous(target, image) else {
            throw ImageFailure.configuration
        }
        let headers = try R2Signature.headers(
            target: target, keys: store.credentials.load(id).checked(), key: key, image: nil, date: now())
        let response = try send(
            ImageRequest(
                url: "https://\(target.endpoint)/\(target.bucket)/\(key)", headers: headers,
                configuredHost: target.endpoint))
        let url = "https://\(target.domain)/\(key)"
        guard response.status == 200, response.data == image.data, try fetch(url).data == image.data else {
            throw ImageFailure.conflict
        }
        return url
    }

    func upload(_ data: Data, target id: String, temporary: Bool = false) throws -> String {
        let target = try store.read()
        guard target.id == id else { throw ImageFailure.configuration }
        let image = try HostImage(data)
        let scratch = temporary ? "sending/" + UUID().uuidString : "originals"
        let file = try store.archive(image, in: scratch)
        defer {
            if temporary { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        }
        let keys = try store.credentials.load(id).checked()
        let date = now()
        let year = Calendar(identifier: .gregorian).component(.year, from: date)
        let key = try store.previous(target, image) ?? "\(year)/" + image.filename
        let url = "https://\(target.domain)/\(key)"
        func object(create: Bool = false) throws -> ImageResponse {
            guard try store.read() == target else { throw ImageFailure.configuration }
            let headers = R2Signature.headers(
                target: target, keys: keys, key: key, image: create ? image : nil, date: now())
            return try send(
                ImageRequest(
                    url: "https://\(target.endpoint)/\(target.bucket)/\(key)", headers: headers,
                    file: create ? file : nil, configuredHost: target.endpoint))
        }
        var response = try object()
        if response.status == 404 {
            let put = try object(create: true)
            guard [200, 201, 204, 412].contains(put.status) else { throw ImageFailure.network }
            response = try object()
        }
        guard response.status == 200 else { throw ImageFailure.network }
        guard response.data == data else { throw ImageFailure.conflict }
        let published = try send(ImageRequest(url: url, configuredHost: target.domain))
        guard published.status == 200, published.data == data else { throw ImageFailure.conflict }
        try store.record(target, image, key: key, date: date)
        return url
    }
}

enum R2Signature {
    static func headers(target: ImageTarget, keys: ImageKeys, key: String, image: HostImage?, date: Date) -> [String:
        String]
    {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let timestamp = formatter.string(from: date)
        let day = String(timestamp.prefix(8))
        let payload = image?.sha ?? SHA256.hash(data: Data()).imageHex
        var headers = ["host": target.endpoint, "x-amz-content-sha256": payload, "x-amz-date": timestamp]
        if let image {
            headers["content-type"] = image.mime
            headers["if-none-match"] = "*"
        }
        let names = headers.keys.sorted()
        let signed = names.joined(separator: ";")
        let lines = names.map { "\($0):\(headers[$0]!)\n" }.joined()
        let method = image == nil ? "GET" : "PUT"
        let request = "\(method)\n/\(target.bucket)/\(key)\n\n\(lines)\n\(signed)\n\(payload)"
        let scope = "\(day)/auto/s3/aws4_request"
        let hash = SHA256.hash(data: Data(request.utf8)).imageHex
        let string = "AWS4-HMAC-SHA256\n\(timestamp)\n\(scope)\n\(hash)"
        let signature = [day, "auto", "s3", "aws4_request", string].reduce(Data(("AWS4" + keys.secret).utf8)) {
            Data(HMAC<SHA256>.authenticationCode(for: Data($1.utf8), using: SymmetricKey(data: $0)))
        }
        headers["authorization"] =
            "AWS4-HMAC-SHA256 Credential=\(keys.access)/\(scope), SignedHeaders=\(signed), Signature=\(signature.imageHex)"
        return headers
    }
}
