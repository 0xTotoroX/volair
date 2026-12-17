// [INPUT] 已限定来源的 HTTPS 请求和可选的已归档上传原件。
// [OUTPUT] 有大小及时间上限的响应，永不跟随重定向。
// [POS] 抓取、R2 与公开回读共用一条网络路径。
// [PROTOCOL] 只连接已验证的公网 IPv4。仅为本机指定的图床虚拟地址复查 DNS，始终验证原域名 TLS。
import Darwin
import Foundation

enum ImageNetwork {
    static func validDomain(_ name: String) -> Bool {
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard name.utf8.count <= 253, labels.count >= 2, let last = labels.last,
            last.wholeMatch(of: /[a-z]{2,63}/) != nil,
            !["local", "lan", "internal", "localhost", "home", "arpa", "onion"].contains(last)
        else { return false }
        return labels.allSatisfy { $0.wholeMatch(of: /[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?/) != nil }
    }

    static func host(_ value: String) throws -> String {
        guard value.utf8.count <= 4096, value.utf8.allSatisfy({ (33...126).contains($0) }),
            !value.contains(where: { "\\\"#<>".contains($0) }),
            let parts = URLComponents(string: value), let host = parts.host, validDomain(host),
            value.hasPrefix("https://" + host + "/"), parts.user == nil, parts.password == nil, parts.port == nil
        else { throw ImageFailure.network }
        return host
    }

    static func isPublic(_ value: UInt32) -> Bool {
        let a = value >> 24
        let b = value >> 16 & 255
        let c = value >> 8 & 255
        if [0, 10, 127].contains(a) || a >= 224 { return false }
        switch (a, b, c) {
        case (100, 64...127, _), (169, 254, _), (172, 16...31, _), (192, 0, _), (192, 88, 99),
            (192, 168, _), (198, 18...19, _), (198, 51, 100), (203, 0, 113):
            return false
        default: return true
        }
    }

    private static func resolve(_ name: String) throws -> [UInt32] {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var head: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name + ".", nil, &hints, &head) == 0, let head else { throw ImageFailure.network }
        defer { freeaddrinfo(head) }
        var next: UnsafeMutablePointer<addrinfo>? = head
        var addresses: [UInt32] = []
        while let node = next {
            guard node.pointee.ai_family == AF_INET, let address = node.pointee.ai_addr else {
                throw ImageFailure.network
            }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                $0.pointee.sin_addr.s_addr.bigEndian
            }
            addresses.append(ip)
            next = node.pointee.ai_next
        }
        return addresses
    }

    // 代理可能只返回 198.18.0.0/15 虚拟地址。不给这些地址发送请求，也不转交笔记中的任意域名。
    static func address(for request: ImageRequest, addresses: [UInt32], query: (String) throws -> Data) throws -> String
    {
        let name = try host(request.url)
        var candidates = addresses
        if name == request.configuredHost, !addresses.isEmpty,
            addresses.allSatisfy({ ($0 & 0xfffe_0000) == 0xc612_0000 })
        {
            candidates = try answers(query(name), name: name)
        }
        guard let first = candidates.first, candidates.allSatisfy(isPublic) else { throw ImageFailure.network }
        return [24, 16, 8, 0].map { String((first >> $0) & 255) }.joined(separator: ".")
    }

    private static func answers(_ data: Data, name: String) throws -> [UInt32] {
        struct Reply: Decodable {
            struct Record: Decodable {
                let name: String
                let type: Int
                var data: String?
            }
            enum CodingKeys: String, CodingKey {
                case status = "Status"
                case truncated = "TC"
                case question = "Question"
                case answer = "Answer"
            }
            let status: Int
            let truncated: Bool
            let question: [Record]
            let answer: [Record]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
            reply.status == 0, !reply.truncated, reply.question.count == 1, reply.question[0].type == 1,
            reply.question[0].name == name || reply.question[0].name == name + "."
        else { throw ImageFailure.network }
        return try reply.answer.filter { $0.type == 1 }.map { record in
            var ip = in_addr()
            guard record.name == name || record.name == name + ".", let value = record.data,
                !value.utf8.contains(0), inet_pton(AF_INET, value, &ip) == 1
            else { throw ImageFailure.network }
            return ip.s_addr.bigEndian
        }
    }

    private static func queryDNS(_ name: String) throws -> Data {
        let lookup = ImageRequest(
            url: "https://cloudflare-dns.com/dns-query?name=\(name)&type=A", headers: ["Accept": "application/dns-json"]
        )
        let response = try transfer(lookup, ip: "1.1.1.1", limit: 65536, timeout: 5)
        guard response.status == 200 else { throw ImageFailure.network }
        return response.data
    }

    static func configuration(_ request: ImageRequest, ip: String) throws -> Data {
        let name = try host(request.url)
        var lines = ["resolve = \"\(name):443:\(ip)\"", "url = \"\(request.url)\""]
        for (key, value) in request.headers {
            guard !(key + value).contains(where: { "\"\\\r\n".contains($0) }) else { throw ImageFailure.network }
            lines.append("header = \"\(key): \(value)\"")
        }
        if let file = request.file {
            guard file.lastPathComponent.wholeMatch(of: /[a-f0-9]{64}\.(png|jpg|gif|webp|svg)/) != nil else {
                throw ImageFailure.storage
            }
            lines.append("upload-file = \"\(file.lastPathComponent)\"")
        }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    static func send(_ request: ImageRequest) throws -> ImageResponse {
        let ip = try address(for: request, addresses: resolve(host(request.url)), query: queryDNS)
        return try transfer(request, ip: ip, limit: HostImage.limit, timeout: 18)
    }

    private static func transfer(_ request: ImageRequest, ip: String, limit: Int, timeout: Int) throws -> ImageResponse
    {
        let input = try configuration(request, ip: ip)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.arguments = [
            "-q", "--silent", "--globoff", "--proto", "=https", "--noproxy", "*", "--ipv4",
            "--connect-timeout", "6", "--max-time", String(timeout), "--max-filesize", String(limit),
            "--write-out", "%{http_code}", "--config", "-",
        ]
        process.environment = [:]
        if let file = request.file { process.currentDirectoryURL = file.deletingLastPathComponent() }
        let source = Pipe()
        let output = Pipe()
        process.standardInput = source
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            defer { if process.isRunning { process.terminate() } }
            try source.fileHandleForWriting.write(contentsOf: input)
            try source.fileHandleForWriting.close()
            var result = Data()
            while let chunk = try output.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
                guard result.count + chunk.count <= limit + 3 else { throw ImageFailure.network }
                result.append(chunk)
            }
            process.waitUntilExit()
            guard process.terminationStatus == 0, result.count >= 3,
                let status = Int(String(decoding: result.suffix(3), as: UTF8.self))
            else { throw ImageFailure.network }
            return ImageResponse(status: status, data: result.dropLast(3))
        } catch { throw ImageFailure.network }
    }
}
