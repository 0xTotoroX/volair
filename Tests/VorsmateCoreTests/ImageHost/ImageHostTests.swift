// [INPUT] 合成图片、虚构密钥、临时目录及内存对象服务。
// [OUTPUT] 受限下载、签名、失败恢复和不覆写回归。
// [POS] 图床定向测试，无真实钥匙串、外网、用户配置或笔记依赖。
// [PROTOCOL] 仅在本树 artifacts 内创建本轮测试目录。
import Foundation
import Security
import Testing

@testable import VorsmateSystem

@Suite("Volair 原生图床")
struct ImageHostTests {
    private final class Keys: ImageCredentials {
        var saved: [String: ImageKeys] = [:]
        var reads = 0
        func load(_ id: String) throws -> ImageKeys {
            reads += 1
            guard let result = saved[id] else { throw ImageFailure.credentials }
            return result
        }
        func save(_ keys: ImageKeys, for id: String) throws { saved[id] = keys }
    }

    private let png = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
    private let target = ImageTarget(
        account: String(repeating: "a", count: 32), bucket: "assets", domain: "img.example.com")
    private let credentials = ImageKeys(
        access: String(repeating: "k", count: 32), secret: String(repeating: "s", count: 64))
    private let date = Date(timeIntervalSince1970: 1_767_312_000)
    private func fixture(_ test: (ImageStore, Keys) throws -> Void) throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        root.appendPathComponent("artifacts/image-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = Keys()
        let store = ImageStore(root: root, credentials: keys)
        try store.configure(target, keys: credentials)
        try test(store, keys)
    }

    @Test("拒绝危险来源，固定域名、地址与协议，禁止注入传输选项")
    func network() throws {
        for bad in [
            "http://example.com/x", "file:///x", "https://127.0.0.1/x", "https://[::1]/x", "https://user@img.test/x",
            "https://local.lan/x", "https://example.com:444/x", "https://example.com/foo\nurl=bar",
            "https://img.example.com/\"", "https://img.example.com\\@evil.test/x", "https://example.com/#x",
        ] {
            #expect(throws: ImageFailure.network) { try ImageNetwork.host(bad) }
        }
        for value: UInt32 in [
            0, 0x7f00_0001, 0x0a00_0001, 0xa9fe_a9fe, 0xac10_0001, 0xc0a8_0101, 0x6440_0001, 0xc612_0001, 0xe000_0001,
        ] {
            #expect(!ImageNetwork.isPublic(value))
        }
        #expect(ImageNetwork.isPublic(0x0808_0808))
        let request = ImageRequest(url: "https://img.example.com/a?sig=h")
        let input = try ImageNetwork.configuration(request, ip: "8.8.8.8")
        #expect(String(decoding: input, as: UTF8.self).contains("img.example.com:443:8.8.8.8"))
    }

    @Test("仅本机图床全部解析到虚拟地址时才复查，不发送路径、凭据或普通来源")
    func syntheticDNS() throws {
        let url = "https://img.example.com/a?sig=private"
        let trusted = ImageRequest(url: url, headers: ["authorization": "private"], configuredHost: target.domain)
        let fake: [UInt32] = [0xc612_0001, 0xc613_abcd]
        let text = """
            {"Status":0,"TC":false,"Question":[{"type":1,"name":"img.example.com."}],
            "Answer":[{"name":"img.example.com","type":1,"data":"8.8.8.8"},
            {"name":"img.example.com.","type":1,"data":"1.1.1.1"}]}
            """
        var queries: [String] = []
        func resolve(_ request: ImageRequest, _ ips: [UInt32]) throws -> String {
            try ImageNetwork.address(for: request, addresses: ips) {
                queries.append($0)
                return Data(text.utf8)
            }
        }
        #expect(try resolve(trusted, [0x0101_0101]) == "1.1.1.1")
        for ips: [UInt32] in [[], [0x7f00_0001], [0xc612_0001, 0x0808_0808], [0xc612_0001, 0xc0a8_0001]] {
            #expect(throws: ImageFailure.network) { try resolve(trusted, ips) }
        }
        #expect(throws: ImageFailure.network) { try resolve(ImageRequest(url: url), fake) }
        #expect(throws: ImageFailure.network) {
            try resolve(ImageRequest(url: url, configuredHost: "other.example.com"), fake)
        }
        #expect(queries.isEmpty)
        #expect(try resolve(trusted, fake) == "8.8.8.8")
        #expect(queries == [target.domain])
        for bad in [
            "{}", text.replacingOccurrences(of: "false", with: "true"),
            text.replacingOccurrences(of: "img.example.com", with: "other.example.com"),
            text.replacingOccurrences(of: "1.1.1.1", with: "127.0.0.1"),
            text.replacingOccurrences(of: "1.1.1.1", with: "198.18.0.1"),
            text.replacingOccurrences(of: "1.1.1.1", with: "not-an-ip"),
        ] {
            #expect(throws: ImageFailure.network) {
                try ImageNetwork.address(for: trusted, addresses: fake) { _ in Data(bad.utf8) }
            }
        }
    }

    @Test("无网络配置时仍可验证图片，拒绝重定向、非图片和超限输入")
    func fetch() throws {
        try fixture { store, keys in
            let reads = keys.reads
            var reply = ImageResponse(status: 302, data: png)
            let service = ImageHost(store: store, send: { _ in reply }, now: { date })
            let source = "https://img.example.com/asset"
            #expect(throws: ImageFailure.network) { try service.fetch(source) }
            reply = ImageResponse(status: 200, data: Data("<svg/>".utf8))
            #expect(throws: ImageFailure.format) { try service.fetch(source) }
            reply = ImageResponse(status: 200, data: png)
            let fetched = try service.fetch(source)
            #expect(fetched.ext == "png")
            #expect(throws: ImageFailure.format) { try HostImage(Data(repeating: 0, count: HostImage.limit + 1)) }
            #expect(keys.reads == reads)
        }
    }

    @Test("凭据不落文件，状态不读密码，拒绝替换公开目标和错误密钥")
    func isolation() throws {
        try fixture { store, keys in
            let query = ImageKeychain().query(target.id)
            #expect(query[kSecAttrSynchronizable as String] as? Bool == false)
            let raw = try String(contentsOf: store.root.appendingPathComponent("target.json"), encoding: .utf8)
            #expect(!raw.contains(credentials.access))
            #expect(!raw.contains(credentials.secret))
            let reads = keys.reads
            let host = ImageHost(
                store: store,
                send: { _ in
                    Issue.record("不应访问网络")
                    throw ImageFailure.network
                }, now: { date })
            #expect(try host.status().target == target.id)
            #expect(throws: ImageFailure.configuration) { try host.upload(png, target: "other") }
            #expect(keys.reads == reads)
            keys.saved.removeAll()
            #expect(throws: ImageFailure.credentials) { try host.upload(png, target: target.id) }
            #expect(throws: ImageFailure.configuration) {
                try host.configure(
                    account: target.account, bucket: "../other", domain: target.domain, access: credentials.access,
                    secret: credentials.secret)
            }
            #expect(throws: ImageFailure.credentials) {
                try host.configure(
                    account: target.account, bucket: target.bucket, domain: target.domain, access: "", secret: "")
            }
        }
    }

    @Test("签名与 Python 独立计算值相符，路径沿用内容 MD5，存在则复用")
    func signing() throws {
        try fixture { store, _ in
            var object: Data?
            var puts = 0
            var now = date
            let host = ImageHost(
                store: store,
                send: { request in
                    if request.url.hasPrefix("https://img.example.com/") {
                        #expect(request.headers.isEmpty)
                        return ImageResponse(status: 200, data: object ?? Data())
                    }
                    if let file = request.file {
                        #expect(request.headers["if-none-match"] == "*")
                        #expect(
                            request.headers["authorization"]?.hasSuffix(
                                "Signature=055b03d5d6785d6243e5c6eb6a1310d2f63ecffb290e5d1be35bd5c4ff0254ff") == true)
                        object = try Data(contentsOf: file)
                        #expect(object == png)
                        puts += 1
                        return ImageResponse(status: 200, data: Data())
                    }
                    return ImageResponse(status: object == nil ? 404 : 200, data: object ?? Data())
                }, now: { now })
            let link = try host.upload(png, target: target.id)
            #expect(link == "https://img.example.com/2026/e44e7ecfec99356632c13cd3eaa3e250.png")
            now = date.addingTimeInterval(400 * 86400)
            #expect(try host.upload(png, target: target.id) == link)
            #expect(puts == 1)
        }
    }

    @Test("保留上次已验证的旧 PicGo 地址，拒绝路径穿越和其他前缀")
    func previousKey() throws {
        try fixture { store, _ in
            let image = try HostImage(png)
            let key = "PicGo/2025/" + image.filename
            try store.record(target, image, key: key, date: date)
            let host = ImageHost(
                store: store,
                send: { request in
                    #expect(request.url.hasSuffix("/" + key))
                    #expect(request.file == nil)
                    return ImageResponse(status: 200, data: png)
                }, now: { self.date })
            #expect(try host.upload(png, target: target.id) == "https://img.example.com/" + key)
            for prefix in ["../", "other/", "PicGo/../"] {
                try store.record(target, image, key: prefix + "2025/" + image.filename, date: date)
                #expect(throws: ImageFailure.storage) { try store.previous(target, image) }
            }
        }
    }

    @Test("冲突、网络错误及公开域名错配不产生成功历史，重试保留原件")
    func recovery() throws {
        try fixture { store, _ in
            let image = try HostImage(png)
            var attempts = 0
            var existing: Data?
            let host = ImageHost(
                store: store,
                send: { request in
                    if request.url.hasPrefix("https://img.example.com/") {
                        return ImageResponse(status: 200, data: Data())
                    }
                    if request.file != nil {
                        attempts += 1
                        if attempts == 1 { throw ImageFailure.network }
                        existing = Data([0])
                        return ImageResponse(status: 412, data: Data())
                    }
                    return ImageResponse(status: existing == nil ? 404 : 200, data: existing ?? Data())
                }, now: { date })
            #expect(throws: ImageFailure.network) { try host.upload(png, target: target.id) }
            let file = store.root.appendingPathComponent("originals/" + image.sha + ".png")
            #expect(try Data(contentsOf: file) == png)
            #expect(throws: ImageFailure.conflict) { try host.upload(png, target: target.id) }
            existing = png
            #expect(throws: ImageFailure.conflict) { try host.upload(png, target: target.id) }
            #expect(attempts == 2)
            #expect(try store.previous(target, image) == nil)
            try Data([9]).write(to: file)
            #expect(throws: ImageFailure.storage) { try host.upload(png, target: target.id) }
            #expect(try Data(contentsOf: file) == Data([9]))
        }
    }
}
