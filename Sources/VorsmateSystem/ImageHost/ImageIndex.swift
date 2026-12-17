// [INPUT] 已校验的原图摘要、目标、两端回执及本机偏好。
// [OUTPUT] 仅本机 SQLite 任务和原图到 Eagle 项目的对应关系。
// [POS] CLI 与原生面板共用，事务只覆盖本机读写，不跨网络。
// [PROTOCOL] 同一任务用独立文件锁串行，崩溃后由系统释放。索引不含密钥、笔记路径或图片字节。
import Darwin
import Foundation
import SQLite3

public struct PhotoJob: Codable, Sendable, Identifiable {
    public let id: String
    public let sha: String
    public let ext: String
    public let target: String
    public let year: Int
    public var created: Date
    public var url: String?
    public var publishedSHA: String?
    public var item: String?
    public var archived: Bool = false
    public var cleaned: Bool = false
    public var cancelled: Bool = false
    public var failure: String?
    public var attempts: Int = 0
    public var next: Date?
}

public struct EagleBinding: Codable, Equatable, Sendable {
    public let path: String
    public let folder: String
    public init(path: String, folder: String) {
        self.path = path
        self.folder = folder
    }
}

public struct PhotoPolicy: Codable, Sendable {
    public var eagle: EagleBinding?
    public var paused = false
    public var archive = true
    public var paste = "confirm"
    public var target: String?
    public init() {}
}

final class ImageIndex {
    private var db: OpaquePointer?
    private let locks: URL
    init(_ store: ImageStore) throws {
        locks = try store.directory("locks")
        let path = store.root.standardizedFileURL.appendingPathComponent("index.sqlite")
        guard path.resolvingSymlinksInPath().path == path.path,
            sqlite3_open_v2(path.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW, nil)
                == SQLITE_OK
        else {
            sqlite3_close(db)
            throw ImageFailure.storage
        }
        sqlite3_busy_timeout(db, 4000)
        guard chmod(path.path, 0o600) == 0,
            sqlite3_exec(
                db, "CREATE TABLE IF NOT EXISTS entries (key TEXT PRIMARY KEY, data BLOB NOT NULL)", nil, nil, nil)
                == SQLITE_OK
        else { throw ImageFailure.storage }
    }
    deinit { sqlite3_close(db) }
    func locked<T>(_ id: String, _ fn: () throws -> T) throws -> T {
        guard id == "config" || id.wholeMatch(of: /[0-9a-f]{64}/) != nil else { throw ImageFailure.configuration }
        let fd = open(locks.appendingPathComponent(id).path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ImageFailure.storage }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw ImageFailure.busy }
        return try fn()
    }
    private func statement(_ sql: String, key: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw ImageFailure.storage
        }
        guard sqlite3_bind_text(statement, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
        else {
            sqlite3_finalize(statement)
            throw ImageFailure.storage
        }
        return statement
    }
    func put<T: Encodable>(_ key: String, _ value: T) throws {
        let bytes = try JSONEncoder().encode(value)
        let stmt = try statement("INSERT OR REPLACE INTO entries(key,data) VALUES(?,?)", key: key)
        defer { sqlite3_finalize(stmt) }
        let rc = bytes.withUnsafeBytes {
            sqlite3_bind_blob(
                stmt, 2, $0.baseAddress, Int32(bytes.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        guard rc == SQLITE_OK, sqlite3_step(stmt) == SQLITE_DONE else { throw ImageFailure.storage }
    }
    func get<T: Decodable>(_ key: String, _ type: T.Type) throws -> T? {
        try rows("SELECT data FROM entries WHERE key=?", key, type).first
    }
    private func rows<T: Decodable>(_ sql: String, _ key: String, _ type: T.Type) throws -> [T] {
        let stmt = try statement(sql, key: key)
        defer { sqlite3_finalize(stmt) }
        var result: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return result }
            guard rc == SQLITE_ROW, let pointer = sqlite3_column_blob(stmt, 0) else { throw ImageFailure.storage }
            result.append(
                try JSONDecoder().decode(type, from: Data(bytes: pointer, count: Int(sqlite3_column_bytes(stmt, 0)))))
        }
    }
    func jobs() throws -> [PhotoJob] { try rows("SELECT data FROM entries WHERE key GLOB ?", "job:*", PhotoJob.self) }
    func policy() throws -> PhotoPolicy { try get("policy", PhotoPolicy.self) ?? PhotoPolicy() }
    func save(_ job: PhotoJob) throws { try put("job:" + job.id, job) }
    func job(_ id: String) throws -> PhotoJob {
        guard let job = try get("job:" + id, PhotoJob.self), job.id == id,
            job.sha.wholeMatch(of: /[0-9a-f]{64}/) != nil,
            job.target.wholeMatch(of: /[0-9a-f]{64}/) != nil, ["png", "jpg", "gif", "webp", "svg"].contains(job.ext)
        else { throw ImageFailure.configuration }
        return job
    }
}
