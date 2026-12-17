// [INPUT] image-host 子命令或一条版本化 stdin 请求。
// [OUTPUT] 单个 JSON 回执及进程退出码，本机终端可交互配置。
// [POS] 应用启动前分流，不使用运行实例、端口或同步配置。
// [PROTOCOL] capabilities 不读配置或凭据。配置只允许本人从终端输入，错误只返回固定代码。
import Darwin
import Foundation
import VorsmateSystem

enum ImageHostCLI {
    static let actions = [
        "status", "fetch", "upload", "stage", "publish", "inspect", "cancel", "original", "archive", "check",
        "validate-svg",
    ]
    struct Request: Decodable {
        let version: Int
        let action: String
        var source: String?
        var data: Data?
        var target: String?
        var id: String?
        var automatic: Bool?
    }

    static func run(_ arguments: [String]) -> Int32 {
        if arguments == ["configure"] { return configure() }
        if arguments.count == 3, arguments[0] == "paste-mode" {
            do {
                let service = try ImageService()
                guard try ImageHost().status().domain == arguments[2] else { return 1 }
                try service.setPaste(arguments[1])
                print(try service.policy().paste)
                return 0
            } catch { return 1 }
        }
        if arguments == ["adopt-eagle"] {
            struct Import: Decodable {
                let binding: EagleBinding
                let done: [String: String]
                let excluded: [String]
            }
            do {
                var input = Data()
                while let bytes = try FileHandle.standardInput.read(upToCount: 65536), !bytes.isEmpty {
                    guard input.count + bytes.count <= 2_000_000 else { return 1 }
                    input.append(bytes)
                }
                let old = try JSONDecoder().decode(Import.self, from: input)
                let service = try ImageService()
                guard try service.bindEagle(expected: old.binding) == old.binding else { return 1 }
                try service.importArchive(old.done, excluded: old.excluded, binding: old.binding)
                print("已接续本机图库记录。")
                return 0
            } catch { return 1 }
        }
        let input = FileHandle.standardInput
        var action = "invalid"
        func reply(_ values: [String: Any], error: String? = nil) -> Int32 {
            var result = values
            result["version"] = 1
            result["action"] = action
            result["ok"] = error == nil
            result["error"] = error
            guard let data = try? JSONSerialization.data(withJSONObject: result) else { return 1 }
            FileHandle.standardOutput.write(data)
            return error == nil ? 0 : 1
        }
        do {
            if arguments == ["capabilities"] {
                action = "capabilities"
                return reply(["actions": actions])
            }
            guard arguments.isEmpty, isatty(STDIN_FILENO) == 0 else { return reply([:], error: "protocol") }
            var raw = Data()
            while let chunk = try input.read(upToCount: 65536), !chunk.isEmpty {
                guard raw.count + chunk.count <= 16 * 1024 * 1024 + 2048 else { return reply([:], error: "protocol") }
                raw.append(chunk)
            }
            guard let request = try? JSONDecoder().decode(Request.self, from: raw), request.version == 1 else {
                return reply([:], error: "protocol")
            }
            action = request.action
            switch action {
            case "capabilities": return reply(["actions": actions])
            case "status":
                let value = try ImageHost().status()
                let policy = try ImageService().policy()
                return reply([
                    "target": value.target, "domain": value.domain, "paused": policy.paused,
                    "paste": policy.target == value.target ? policy.paste : "confirm",
                ])
            case "validate-svg":
                guard let data = request.data else { return reply([:], error: "protocol") }
                try StaticSVG.validate(data)
                return reply([:])
            case "fetch":
                guard let source = request.source else { return reply([:], error: "protocol") }
                let value = try ImageHost().fetch(source)
                return reply(["data": value.data.base64EncodedString(), "ext": value.ext])
            case "check":
                guard let target = request.target, let data = request.data else { return reply([:], error: "protocol") }
                return reply(["url": try ImageHost().checkPublished(data, target: target)])
            case "stage", "upload":
                guard let target = request.target, let data = request.data else { return reply([:], error: "protocol") }
                let service = try ImageService()
                let row = try service.stage(data, target: target)
                if action == "stage" { return reply(["id": row.id]) }
                return reply(["url": try service.publish(row.id, target: target), "id": row.id])
            case "publish", "inspect", "cancel", "original", "archive":
                guard let id = request.id else { return reply([:], error: "protocol") }
                let service = try ImageService()
                let row = try service.job(id)
                guard row.target == request.target else { throw ImageFailure.configuration }
                switch action {
                case "publish":
                    return reply([
                        "url": try service.publish(id, target: row.target, automatic: request.automatic == true)
                    ])
                case "cancel":
                    try service.cancel(id)
                    return reply([:])
                case "archive":
                    try service.archive(id)
                    return reply([:])
                case "original": return reply(["data": try service.data(id).base64EncodedString(), "ext": row.ext])
                default:
                    return reply([
                        "url": row.url ?? "", "cancelled": row.cancelled, "archived": row.archived,
                        "failure": row.failure ?? "",
                    ])
                }
            default:
                action = "invalid"
                return reply([:], error: "protocol")
            }
        } catch let failure as ImageFailure {
            return reply([:], error: failure.rawValue)
        } catch { return reply([:], error: "storage") }
    }

    private static func configure() -> Int32 {
        guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else { return 64 }
        func field(_ prompt: String, secret: Bool = false) -> String? {
            var bytes = [CChar](repeating: 0, count: 512)
            defer { bytes.withUnsafeMutableBytes { _ = memset_s($0.baseAddress!, $0.count, 0, $0.count) } }
            guard
                readpassphrase(prompt, &bytes, bytes.count, RPP_REQUIRE_TTY | (secret ? RPP_ECHO_OFF : RPP_ECHO_ON))
                    != nil
            else { return nil }
            return String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        guard let account = field("Cloudflare 账户 ID > "), let bucket = field("R2 存储桶 > "),
            let domain = field("公开域名（不含协议或路径） > "),
            let access = field("Access Key ID > ", secret: true),
            let secret = field("Secret Access Key > ", secret: true),
            field("保存为本机图床？输入 YES 确认 > ") == "YES"
        else { return 1 }
        do {
            try ImageHost().configure(
                account: account, bucket: bucket, domain: domain.lowercased(), access: access, secret: secret)
            print("本机配置已保存。尚未验证远端。")
            return 0
        } catch {
            print("配置未确认，请核对账户、存储桶、域名和钥匙串。")
            return 1
        }
    }
}
