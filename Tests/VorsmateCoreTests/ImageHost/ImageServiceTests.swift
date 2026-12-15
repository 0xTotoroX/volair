import CryptoKit
// [INPUT] 独立 SQLite 文件、合成原图、内存图床和可离线的 Eagle 替身。
// [OUTPUT] 元数据隔离、恢复、归档回读与唯一清理边界的回归。
// [POS] 不连接真实服务，不访问用户的图库或钥匙串。
// [PROTOCOL] 删除仅限本次临时目录。
import Foundation
import ImageIO
import Testing

@testable import VorsmateSystem

@Suite("图床任务与隐私")
struct ImageServiceTests {
    final class Keys: ImageCredentials {
        func load(_ id: String) throws -> ImageKeys {
            ImageKeys(access: String(repeating: "A", count: 20), secret: String(repeating: "s", count: 42))
        }
        func save(_ keys: ImageKeys, for id: String) throws {}
    }
    final class Archive: PhotoArchive {
        var online = false
        var data = Data()
        var count = 0
        func keep(_ job: PhotoJob, original: URL, binding: EagleBinding, known: String?) throws -> String {
            guard online else { throw ImageFailure.eagle }
            data = try Data(contentsOf: original)
            if known == nil { count += 1 }
            return known ?? "item"
        }
    }
    final class Network {
        var online = true
        var object: Data?
        var puts = 0
        func send(_ r: ImageRequest) throws -> ImageResponse {
            guard online else { throw ImageFailure.network }
            if let file = r.file {
                object = try Data(contentsOf: file)
                puts += 1
            }
            return ImageResponse(status: object == nil ? 404 : 200, data: object ?? Data())
        }
    }
    func fixture(_ body: (ImageService, Archive, Network, Data, String) throws -> Void) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("artifacts")
            .appendingPathComponent(
                UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImageStore(root: root, credentials: Keys())
        let n = Network()
        let a = Archive()
        let target = ImageTarget(
            account: String(repeating: "a", count: 32), bucket: "images", domain: "img.example.com")
        try store.configure(target, keys: Keys().load(""))
        let host = ImageHost(store: store, send: n.send, now: Date.init)
        let s = try ImageService(host: host, eagle: a)
        try s.setPolicy { $0.eagle = EagleBinding(path: "fixture", folder: "root") }
        let base = Data(
            base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        let src = try #require(CGImageSourceCreateWithData(base as CFData, nil))
        let buffer = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(buffer, "public.jpeg" as CFString, 1, nil))
        let props =
            [
                kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.3, kCGImagePropertyGPSLongitude: 45.6],
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "SecretCamera"],
            ] as CFDictionary
        CGImageDestinationAddImageFromSource(dest, src, 0, props)
        try #require(CGImageDestinationFinalize(dest))
        try body(s, a, n, buffer as Data, target.id)
    }
    @Test("公开移除 GPS 和相机信息，断开图库后仍能返回链接，重开补收后才删除临时文件")
    func recovery() throws {
        try fixture { s, a, n, original, t in
            #expect(throws: ImageFailure.configuration) { try s.host.checkPublished(original, target: t) }
            let j = try s.stage(original, target: t)
            #expect(throws: ImageFailure.configuration) { try s.publish(j.id, target: t, automatic: true) }
            #expect(n.puts == 0)
            try s.setPaste("auto")
            let u = try s.publish(j.id, target: t, automatic: true)
            #expect(u.hasPrefix("https://img.example.com/"))
            #expect(try s.host.checkPublished(original, target: t) == u)
            #expect(n.puts == 1)
            let pub = try #require(n.object)
            #expect(pub != original)
            #expect(original.range(of: Data("SecretCamera".utf8)) != nil)
            #expect(pub.range(of: Data("SecretCamera".utf8)) == nil)
            let image = try #require(CGImageSourceCreateWithData(pub as CFData, nil))
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any])
            #expect(properties[kCGImagePropertyGPSDictionary] == nil)
            #expect(throws: ImageFailure.eagle) { try s.archive(j.id) }
            #expect(try s.data(j.id) == original)
            let reopened = ImageStore(
                root: URL(fileURLWithPath: s.host.store.root.path, isDirectory: true), credentials: Keys())
            let again = try ImageService(host: ImageHost(store: reopened, send: n.send, now: Date.init), eagle: a)
            #expect(try again.job(j.id).url == u)
            a.online = true
            try again.archive(j.id)
            #expect(a.data == original && a.count == 1)
            #expect(try again.job(j.id).cleaned)
            #expect(throws: (any Error).self) { try again.data(j.id) }
            let repeatItem = try again.stage(original, target: t)
            #expect(try again.publish(repeatItem.id, target: t) == u)
            try again.archive(repeatItem.id)
            #expect(a.count == 1 && n.puts == 1)
        }
    }
    @Test("云端离线时独立归档，暂停、取消、换目标和冲突不会误传")
    func offline() throws {
        try fixture { s, a, n, original, t in
            n.online = false
            a.online = true
            let j = try s.stage(original, target: t)
            #expect(throws: ImageFailure.network) { try s.publish(j.id, target: t) }
            try s.drain()
            #expect(try s.job(j.id).archived)
            #expect(try s.data(j.id) == original)
            try s.setPolicy { $0.paused = true }
            n.online = true
            #expect(throws: ImageFailure.paused) { try s.publish(j.id, target: t) }
            try s.setPolicy { $0.paused = false }
            try s.cancel(j.id)
            #expect(throws: ImageFailure.paused) { try s.publish(j.id, target: t) }
            #expect(throws: ImageFailure.configuration) { try s.retry(j.id, expected: "wrong") }
            #expect(n.puts == 0)
            _ = try s.retry(j.id, expected: t)
            try s.drain()
            #expect(try s.job(j.id).cleaned)
            #expect(n.puts == 1 && a.count == 1)
        }
    }
}
