// [INPUT] 原始字节、公开目标指纹、SQLite 任务与已绑定 Eagle。
// [OUTPUT] 验证过的远端 URL、可恢复待办和本机归档状态。
// [POS] Air 与原生插件共用的图片服务。公开与归档独立交付。
// [PROTOCOL] 不自动公开未确认任务，不覆盖历史原件。仅双端核验后删除本服务临时原件。
import CryptoKit
import Foundation

public struct ImageService {
    let host: ImageHost
    let index: ImageIndex
    let eagle: any PhotoArchive
    public init() throws { try self.init(host: ImageHost(), eagle: EagleArchive()) }
    init(host: ImageHost, eagle: any PhotoArchive) throws {
        self.host = host
        self.eagle = eagle
        self.index = try ImageIndex(host.store)
    }
    public func policy() throws -> PhotoPolicy { try index.policy() }
    public func setPolicy(_ change: (inout PhotoPolicy) throws -> Void) throws {
        try index.locked("config") {
            var policy = try index.policy()
            try change(&policy)
            guard ["auto", "confirm", "local"].contains(policy.paste) else { throw ImageFailure.configuration }
            try index.put("policy", policy)
        }
    }
    public func setPaste(_ mode: String) throws {
        let target = try host.status().target
        try setPolicy {
            $0.paste = mode
            $0.target = target
        }
    }
    public func bindEagle(expected: EagleBinding? = nil) throws -> EagleBinding {
        let binding = try EagleArchive().current()
        guard expected == nil || expected == binding else { throw ImageFailure.eagle }
        try setPolicy {
            guard $0.eagle == nil || $0.eagle == binding else { throw ImageFailure.eagle }
            $0.eagle = binding
            $0.archive = true
        }
        return binding
    }
    public func importArchive(_ rows: [String: String], excluded: [String], binding: EagleBinding) throws {
        guard try policy().eagle == binding else { throw ImageFailure.eagle }
        for (sha, id) in rows {
            guard sha.wholeMatch(of: /[0-9a-f]{64}/) != nil, id.wholeMatch(of: /[a-zA-Z0-9_-]{1,80}/) != nil else {
                throw ImageFailure.storage
            }
            try index.put("item:" + sha, id)
        }
        for sha in excluded where sha.wholeMatch(of: /[0-9a-f]{64}/) != nil { try index.put("exclude:" + sha, true) }
    }
    public func tasks() throws -> [PhotoJob] { try index.jobs().sorted { $0.created > $1.created } }
    public func job(_ id: String) throws -> PhotoJob { try index.job(id) }
    private func original(_ job: PhotoJob) throws -> URL {
        let path = try host.store.directory("pending/" + job.id).appendingPathComponent(job.sha + "." + job.ext)
        guard path.resolvingSymlinksInPath().path == path.path else { throw ImageFailure.storage }
        return path
    }
    public func data(_ id: String) throws -> Data {
        let row = try job(id)
        let data = try Data(contentsOf: original(row))
        guard SHA256.hash(data: data).imageHex == row.sha else { throw ImageFailure.storage }
        return data
    }
    public func stage(_ data: Data, target: String) throws -> PhotoJob {
        guard try host.status().target == target else { throw ImageFailure.configuration }
        let image = try HostImage(data)
        let id = SHA256.hash(data: Data((target + image.sha).utf8)).imageHex
        return try index.locked(id) {
            let now = host.now()
            var row =
                try index.get("job:" + id, PhotoJob.self)
                ?? PhotoJob(
                    id: id, sha: image.sha, ext: image.ext, target: target,
                    year: Calendar(identifier: .gregorian).component(.year, from: now), created: now)
            guard row.sha == image.sha && row.target == target && row.ext == image.ext && row.id == id else {
                throw ImageFailure.storage
            }
            _ = try host.store.archive(image, in: "pending/" + id)
            // 上一轮的回执不能替代本轮实际公开回读。
            row.url = nil
            row.publishedSHA = nil
            row.failure = nil
            row.cleaned = false
            row.cancelled = false
            row.created = now
            row.next = nil
            try index.save(row)
            return row
        }
    }
    public func publish(_ id: String, target: String, automatic: Bool = false) throws -> String {
        try index.locked(id) {
            var row = try index.job(id)
            let policy = try index.policy()
            guard !policy.paused, !row.cancelled, policy.paste != "local" else { throw ImageFailure.paused }
            guard row.target == target, try host.status().target == target,
                !automatic || (policy.target == target && policy.paste == "auto")
            else { throw ImageFailure.configuration }
            if row.cleaned, let url = row.url { return url }
            do {
                let picture = try HostImage(data(id)).publicCopy()
                let url = try host.upload(picture.data, target: target, temporary: true)
                row.url = url
                row.publishedSHA = picture.sha
                row.failure = nil
                row.next = nil
                try index.save(row)
                return url
            } catch {
                row.failure = (error as? ImageFailure)?.rawValue ?? "storage"
                try index.save(row)
                throw error
            }
        }
    }
    public func cancel(_ id: String) throws {
        try index.locked(id) {
            var row = try index.job(id)
            row.cancelled = true
            try index.save(row)
        }
    }
    public func retry(_ id: String, expected: String) throws -> String {
        let row = try index.job(id)
        guard row.target == expected else { throw ImageFailure.configuration }
        try index.locked(id) {
            var current = try index.job(id)
            current.cancelled = false
            current.next = nil
            try index.save(current)
        }
        return try publish(id, target: expected)
    }
    public func archive(_ id: String) throws {
        try index.locked(id) {
            var row = try index.job(id)
            let policy = try index.policy()
            guard !row.cleaned, !row.cancelled, !policy.paused, policy.archive, let binding = policy.eagle,
                try index.get("exclude:" + row.sha, Bool.self) != true
            else { return }
            let file = try original(row)
            if row.archived, row.publishedSHA != nil, row.url != nil,
                !FileManager.default.fileExists(atPath: file.path)
            {
                // 双端回执已经落库，清理之后、状态写回之前进程退出。
                row.cleaned = true
                try index.save(row)
                return
            }
            _ = try data(id)
            do {
                let known = try index.get("item:" + row.sha, String.self)
                let item = try index.locked("config") {
                    try eagle.keep(row, original: file, binding: binding, known: known)
                }
                try index.put("item:" + row.sha, item)
                row.item = item
                row.archived = true
                row.next = nil
                row.attempts = 0
                try index.save(row)
                if row.url != nil && row.publishedSHA != nil {
                    _ = try data(id)
                    try FileManager.default.removeItem(at: file)
                    row.cleaned = true
                    try index.save(row)
                    // 只清理已经空掉的本次目录。
                    _ = rmdir(file.deletingLastPathComponent().path)
                }
            } catch {
                row.attempts = min(row.attempts + 1, 6)
                row.next = Date().addingTimeInterval(TimeInterval(min(900, 15 << row.attempts)))
                try index.save(row)
                throw ImageFailure.eagle
            }
        }
    }
    public func drain(limit: Int = 3) throws {
        let policy = try index.policy()
        guard policy.archive, !policy.paused, policy.eagle != nil else { return }
        let waiting = try tasks().reversed().filter {
            !$0.cleaned && !$0.cancelled && (!$0.archived || $0.url != nil) && ($0.next ?? .distantPast) <= Date()
        }
        for row in waiting.prefix(limit) {
            if Task.isCancelled { return }
            try? archive(row.id)
        }
    }
}
