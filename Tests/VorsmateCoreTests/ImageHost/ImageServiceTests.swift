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
        var objects: [String: Data] = [:]
        var lastHeaders: [String: String] = [:]
        var puts = 0
        func send(_ r: ImageRequest) throws -> ImageResponse {
            guard online else { throw ImageFailure.network }
            let key = URL(string: r.url)!.lastPathComponent
            if let file = r.file {
                lastHeaders = r.headers
                guard objects[key] == nil else { return ImageResponse(status: 412, data: Data()) }
                object = try Data(contentsOf: file)
                objects[key] = object
                puts += 1
            }
            return ImageResponse(status: objects[key] == nil ? 404 : 200, data: objects[key] ?? Data())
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
    @Test("SVG 改版使用新网址，旧版保持可读，Eagle 离线后按原始字节补收")
    func svgVersions() throws {
        try fixture { s, a, n, _, t in
            let text = """
                <?xml version="1.0" encoding="UTF-8"?>
                <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 500 300">
                  <style>:root { --ink: #222; } @media (prefers-color-scheme: dark) { :root { --ink: #eee; } }
                  text { fill: var(--ink); }</style>
                  <defs><marker id="arrow"><path d="M0 0L4 2L0 4Z" /></marker></defs>
                  <path d="M20 10L40 10" marker-end="url(#arrow)"/>
                  <text x="20" y="30">版本 &amp; V1</text>
                </svg>
                """
            let first = Data(text.utf8)
            let second = Data(text.replacingOccurrences(of: "V1", with: "V2").utf8)
            let job = try s.stage(first, target: t)
            let old = try s.publish(job.id, target: t)
            #expect(old.hasSuffix(".svg"))
            #expect(n.lastHeaders["content-type"] == "image/svg+xml")
            #expect(n.lastHeaders["if-none-match"] == "*")
            #expect(try s.host.checkPublished(first, target: t) == old)
            try s.drain()
            #expect(try s.data(job.id) == first)
            a.online = true
            try s.archive(job.id)
            #expect(a.data == first)
            let next = try s.stage(second, target: t)
            let url = try s.publish(next.id, target: t)
            #expect(old != url)
            try s.archive(next.id)
            #expect(a.data == second && a.count == 2)
            #expect(try s.host.fetch(old).data == first)
            #expect(try s.host.fetch(url).data == second)
            let repeatItem = try s.stage(second, target: t)
            #expect(try s.publish(repeatItem.id, target: t) == url)
            try s.archive(repeatItem.id)
            #expect(n.puts == 2 && a.count == 2)
        }
    }

    @Test("主动内容、外部资源、失控的尺寸和非法 XML 不进入暂存或归档")
    func svgRejected() throws {
        try fixture { s, a, n, _, t in
            let start = #"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20">"#
            for body in [
                "<script>alert(1)</script>", "<foreignObject/>", "<g onload='run()'/>", "<animate/>",
                "<image href='https://invalid.example/img'/>", "<use href='#a'/>", "<metadata>private</metadata>",
                "<path fill='url(https://invalid.example/a)'/>", "<path fill='u&#114;l(//invalid.example/a)'/>",
                "<g style='fill:u\\72l(//invalid.example/a)'/>", "<g xmlns='http://www.w3.org/1999/xhtml'/>",
                "<style>@import 'x';</style>", "<style>g { fill:url(//invalid.example/a) }</style>",
                "<style><![CDATA[@import 'a';]]></style>", "<g>", "</svg><svg>", "<!--hidden-->",
                String(repeating: "<g>", count: 70) + String(repeating: "</g>", count: 70),
            ] {
                let xml = Data((start + body + "</svg>").utf8)
                #expect(throws: ImageFailure.svg) { try s.stage(xml, target: t) }
            }
            for invalid in [
                "<!DOCTYPE svg>" + start, "<?xml-stylesheet href='a'?>" + start,
                start.replacingOccurrences(of: "40", with: "999999"),
                start + String(repeating: "x", count: 2 * 1024 * 1024),
            ] {
                #expect(throws: ImageFailure.svg) { try HostImage(Data((invalid + "</svg>").utf8)) }
            }
            let tasks = try s.tasks()
            #expect(tasks.isEmpty)
            #expect(n.puts == 0 && a.count == 0)
        }
    }
}
