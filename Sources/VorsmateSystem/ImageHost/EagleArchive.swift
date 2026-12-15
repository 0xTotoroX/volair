// [INPUT] 用户在本机确认的 Eagle 图库与目录 ID、临时原件、可选公开地址。
// [OUTPUT] 校验过的素材 ID。已有归档不因重试或网址变化新增副本。
// [POS] Volair 本机适配器。只访问经签名核对的回环服务，不向 Eagle 发送云端凭据或笔记。
// [PROTOCOL] 先确认图库与目标目录，再写入，最后核对原始字节。拒绝重定向和重绑定。
import CryptoKit
import Foundation

protocol PhotoArchive {
    func keep(_ job: PhotoJob, original: URL, binding: EagleBinding, known: String?) throws -> String
}

struct EagleArchive: PhotoArchive {
    private func run(_ file: String, _ args: [String], input: Data? = nil) throws -> Data {
        let p = Process()
        let out = Pipe()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: file)
        p.arguments = args
        p.environment = [:]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = pipe
        try p.run()
        defer { if p.isRunning { p.terminate() } }
        if let input { try pipe.fileHandleForWriting.write(contentsOf: input) }
        try pipe.fileHandleForWriting.close()
        let data = try out.fileHandleForReading.readToEnd() ?? Data()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw ImageFailure.eagle }
        return data
    }
    private func listener() throws {
        let id = String(
            decoding: try run("/usr/sbin/lsof", ["-nP", "-iTCP:41595", "-sTCP:LISTEN", "-t"]), as: UTF8.self
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
        guard Int32(id).map({ $0 > 0 }) == true else { throw ImageFailure.eagle }
        let path = String(decoding: try run("/bin/ps", ["-p", id, "-o", "comm="]), as: UTF8.self).trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard path.hasPrefix("/Applications/Eagle.app/Contents/") else { throw ImageFailure.eagle }
        _ = try run(
            "/usr/bin/codesign",
            ["--verify", "--strict", "-R=anchor apple generic and certificate leaf[subject.OU] = \"H9GFJ9CQWY\"", path])
    }
    typealias Object = [String: Any]
    private func call(_ path: String, _ payload: Object? = nil) throws -> Any {
        if payload != nil || path == "library/info" { try listener() }
        var args = [
            "-q", "--silent", "--fail", "--max-time", "8", "--max-filesize", "16777216", "--noproxy", "*", "--proto",
            "=http", "--header", "Content-Type: application/json",
        ]
        if payload != nil { args += ["--data-binary", "@-"] }
        args.append("http://127.0.0.1:41595/api/" + path)
        let data = try run(
            "/usr/bin/curl", args, input: try payload.map { try JSONSerialization.data(withJSONObject: $0) })
        guard let response = try JSONSerialization.jsonObject(with: data) as? Object,
            response["status"] as? String == "success"
        else { throw ImageFailure.eagle }
        return response["data"] ?? NSNull()
    }
    private func select(_ name: String, in rows: Any) throws -> Object? {
        guard let rows = rows as? [Object] else { throw ImageFailure.eagle }
        let matches = rows.filter { $0["name"] as? String == name }
        guard matches.count <= 1 else { throw ImageFailure.eagle }
        return matches.first
    }
    private func identifier(_ value: Any?) throws -> String {
        guard let s = value as? String, s.wholeMatch(of: /[a-zA-Z0-9_-]{1,80}/) != nil else { throw ImageFailure.eagle }
        return s
    }
    private func active(_ expected: EagleBinding? = nil) throws -> (EagleBinding, Object) {
        guard let info = try call("library/info") as? Object, let library = info["library"] as? Object,
            let path = library["path"] as? String, path.hasPrefix("/"), path.hasSuffix(".library"),
            URL(fileURLWithPath: path).resolvingSymlinksInPath().path == path,
            let root = try select("资源库", in: call("folder/list")), let children = root["children"],
            let album = try select("图床", in: children)
        else { throw ImageFailure.eagle }
        let binding = EagleBinding(path: path, folder: try identifier(album["id"]))
        guard expected == nil || expected == binding else { throw ImageFailure.eagle }
        return (binding, album)
    }
    func current() throws -> EagleBinding { try active().0 }
    private func yearFolder(_ year: String, _ binding: EagleBinding) throws -> String {
        func find() throws -> String? {
            let parent = try active(binding).1
            guard let year = try select(year, in: parent["children"] ?? []) else { return nil }
            return try identifier(year["id"])
        }
        if let id = try find() { return id }
        _ = try call("folder/create", ["folderName": year, "parent": binding.folder])
        guard let id = try find() else { throw ImageFailure.eagle }
        return id
    }
    private func bytes(_ item: Object, _ sha: String, _ binding: EagleBinding) throws -> String {
        let id = try identifier(item["id"])
        guard item["isDeleted"] as? Bool != true, let name = item["name"] as? String, !name.contains("/"),
            let ext = item["ext"] as? String, ext.wholeMatch(of: /[a-zA-Z0-9]+/) != nil
        else { throw ImageFailure.eagle }
        let file = URL(fileURLWithPath: binding.path).appendingPathComponent("images/\(id).info/\(name).\(ext)")
        guard file.resolvingSymlinksInPath().path == file.path,
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= HostImage.limit,
            try SHA256.hash(data: Data(contentsOf: file)).imageHex == sha
        else { throw ImageFailure.eagle }
        return id
    }
    func keep(_ job: PhotoJob, original: URL, binding: EagleBinding, known: String?) throws -> String {
        _ = try active(binding)
        let prior = job.item ?? known
        func lookup() throws -> Object? {
            if let prior {
                guard let item = try call("item/info?id=" + identifier(prior)) as? Object,
                    try bytes(item, job.sha, binding) == prior
                else { throw ImageFailure.eagle }
                return item
            }
            guard let rows = try call("item/list?limit=100&keyword=" + job.sha) as? [Object], rows.count < 100 else {
                throw ImageFailure.eagle
            }
            let found = rows.filter { $0["name"] as? String == job.sha || $0["annotation"] as? String == job.sha }
            guard found.count <= 1 else { throw ImageFailure.eagle }
            return found.first
        }
        var item = try lookup()
        let folder = try yearFolder(String(job.year), binding)
        if item == nil {
            _ = try active(binding)
            _ = try call(
                "item/addFromPath",
                [
                    "name": job.sha, "path": original.path, "website": job.url ?? "",
                    "folderId": folder, "tags": ["图床"], "annotation": job.sha,
                ])
            for _ in 0..<12 where item == nil {
                Thread.sleep(forTimeInterval: 0.25)
                item = try lookup()
            }
        }
        guard let row = item else { throw ImageFailure.eagle }
        let id = try bytes(row, job.sha, binding)
        if prior == nil && !(row["folders"] as? [String] ?? []).contains(folder) { throw ImageFailure.eagle }
        if let url = job.url, (row["url"] as? String ?? "").isEmpty {
            _ = try active(binding)
            _ = try call("item/update", ["id": id, "url": url])
            guard let saved = try call("item/info?id=" + id) as? Object, saved["url"] as? String == url,
                try bytes(saved, job.sha, binding) == id
            else { throw ImageFailure.eagle }
        }
        _ = try active(binding)
        return id
    }
}
