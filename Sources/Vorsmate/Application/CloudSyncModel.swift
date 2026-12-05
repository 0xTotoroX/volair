// [INPUT]: 本机配置读写、软件随包文档与 iCloud Drive 目录。
// [OUTPUT]: 定时同步、独立配置历史、冲突处理状态与 Finder 入口。
// [POS]: 主进程管理 iCloud 同步，不要求登录项、密钥或额外助手。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import Combine
import CryptoKit
import VorsmateCore

enum CloudUploadStatus {
    case uploaded, pending, failed

    var message: String? {
        switch self {
        case .uploaded: nil
        case .pending: "等待 iCloud 上传"
        case .failed: "iCloud 上传暂不可用"
        }
    }

    static func check(_ urls: [URL]) -> Self {
        var pending = false
        for url in urls {
            let status = try? url.resourceValues(forKeys: [
                .ubiquitousItemIsUploadedKey, .ubiquitousItemUploadingErrorKey,
            ])
            if status?.ubiquitousItemUploadingError != nil { return .failed }
            if status?.ubiquitousItemIsUploaded != true { pending = true }
        }
        return pending ? .pending : .uploaded
    }
}

@MainActor
final class CloudSyncLane<Value: Codable & Equatable & Sendable>: ObservableObject {
    typealias Journal = ConfigurationJournal<Value>

    @Published private(set) var result: Journal.Result?
    @Published private(set) var error: String?
    @Published private var upload: CloudUploadStatus?
    private let name: String
    private let key: String
    private let read: () throws -> Value
    private let apply: (Value, Value) throws -> Void
    private let validate: @Sendable (Value) throws -> Void

    init(
        name: String, key: String, read: @escaping () throws -> Value,
        apply: @escaping (Value, Value) throws -> Void,
        validate: @escaping @Sendable (Value) throws -> Void = { _ in }
    ) {
        self.name = name
        self.key = key
        self.read = read
        self.apply = apply
        self.validate = validate
    }

    func synchronize(in root: URL, choice: Journal.Choice? = nil) async {
        do {
            let local = try read()
            let journal = Journal(directory: root.appending(path: name, directoryHint: .isDirectory))
            let base = UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:))
            let heads = result?.heads ?? []
            let validate = self.validate
            let (next, upload) = try await Task.detached(priority: .utility) {
                let next = try journal.synchronize(
                    local: local, base: base, choice: choice, expectedHeads: heads, validate: validate)
                let uploads = next.heads.map { journal.directory.appending(path: $0.uuidString + ".json") }
                return (next, CloudUploadStatus.check(uploads))
            }.value
            try Task.checkCancellation()
            if let revision = next.current {
                if revision.value != local { try apply(revision.value, local) }
                // Anchor the value accepted by this pass even if local edits made during upload are already newer.
                UserDefaults.standard.set(revision.id.uuidString, forKey: key)
            }
            result = next
            self.upload = upload
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    var summary: String {
        if let error { return error }
        if result?.needsChoice == true { return "有不同版本，选择要保留的设置" }
        if let message = upload?.message { return message }
        if let date = result?.current?.date {
            return "已上传 · " + date.formatted(date: .abbreviated, time: .shortened)
        }
        return "等待备份"
    }
}

@MainActor
final class CloudSyncModel: ObservableObject {
    private static let enabledKey = "volair.icloud.enabled"
    private static let bookmarkKey = "volair.icloud.directory"
    nonisolated private static var drive: URL {
        URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
    }

    let preferences: CloudSyncLane<PortablePreferences>
    let remote: CloudSyncLane<RemoteProfile>
    @Published private(set) var enabled: Bool
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var documentsUpload: CloudUploadStatus?
    let preview: Bool
    private var loop: Task<Void, Never>?

    init(
        preview: Bool, readPreferences: @escaping () throws -> PortablePreferences,
        applyPreferences: @escaping (PortablePreferences, PortablePreferences) throws -> Void,
        canApplyRemote: @escaping () -> Bool, remoteDidChange: @escaping () -> Void
    ) {
        self.preview = preview
        enabled = !preview && UserDefaults.standard.bool(forKey: Self.enabledKey)
        preferences = CloudSyncLane(
            name: "应用设置", key: "volair.icloud.preferences.base", read: readPreferences, apply: applyPreferences)
        remote = CloudSyncLane(
            name: "遥控器", key: "volair.icloud.remote.base", read: { try RemoteProfile.read().portable },
            apply: { portable, expected in
                guard canApplyRemote() else { throw PreferenceError.changedOnDisk }
                let current = try RemoteProfile.read()
                guard current.portable == expected else { throw PreferenceError.changedOnDisk }
                let next = portable.restoringPaths(from: current)
                try next.save(replacing: current)
                remoteDidChange()
            },
            validate: {
                try $0.validate()
                guard $0 == $0.portable else { throw CloudConfigurationError.invalidVersion }
            })
    }

    func start() {
        guard !preview, enabled, loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.synchronize()
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    func setEnabled(_ value: Bool) {
        guard !preview, !busy else { return }
        enabled = value
        UserDefaults.standard.set(value, forKey: Self.enabledKey)
        if value { start() } else { stop() }
    }

    func authorizeFolder(_ url: URL) {
        do {
            let root = url.standardizedFileURL
            guard [Self.drive.path, Self.drive.appending(path: "Volair").path].contains(root.path) else {
                throw CloudConfigurationError.missingDrive
            }
            let opened = url.startAccessingSecurityScopedResource()
            defer { if opened { url.stopAccessingSecurityScopedResource() } }
            let data = try url.bookmarkData(
                options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
            Task { await synchronize() }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func authorizedRoot() throws -> (folder: URL, scope: URL?) {
        let scoped: URL?
        if let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) {
            var stale = false
            scoped = try URL(
                resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], relativeTo: nil,
                bookmarkDataIsStale: &stale)
        } else {
            scoped = nil
        }
        let opened = scoped?.startAccessingSecurityScopedResource() == true ? scoped : nil
        let folder: URL
        if let scoped, scoped.lastPathComponent == "Volair" {
            folder = scoped
        } else {
            folder = (scoped ?? Self.drive).appending(path: "Volair", directoryHint: .isDirectory)
        }
        return (folder, opened)
    }

    func synchronize(
        preferencesChoice: CloudSyncLane<PortablePreferences>.Journal.Choice? = nil,
        remoteChoice: CloudSyncLane<RemoteProfile>.Journal.Choice? = nil
    ) async {
        guard enabled, !preview, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let root = try authorizedRoot()
            defer { root.scope?.stopAccessingSecurityScopedResource() }
            let folder = root.folder
            try await Task.detached(priority: .utility) {
                guard FileManager.default.fileExists(atPath: Self.drive.path) else {
                    throw CloudConfigurationError.missingDrive
                }
                try CloudConfigurationFiles.ensureDirectory(folder)
            }.value

            if remoteChoice == nil { await preferences.synchronize(in: folder, choice: preferencesChoice) }
            if preferencesChoice == nil { await remote.synchronize(in: folder, choice: remoteChoice) }
            if preferencesChoice == nil, remoteChoice == nil {
                documentsUpload = try await Task.detached(priority: .utility) {
                    try Self.backUpDocuments(to: folder)
                }.value
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func showFolder() {
        do {
            let root = try authorizedRoot()
            defer { root.scope?.stopAccessingSecurityScopedResource() }
            NSWorkspace.shared.open(root.folder)
        } catch {
            self.error = error.localizedDescription
        }
    }

    nonisolated private static func backUpDocuments(to root: URL) throws -> CloudUploadStatus {
        guard let base = Bundle.main.resourceURL?.appending(path: "Help", directoryHint: .isDirectory) else {
            throw CocoaError(.fileNoSuchFile)
        }
        guard let files = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey])
        else {
            throw CocoaError(.fileNoSuchFile)
        }
        let paths = try files.compactMap { item -> String? in
            guard let url = item as? URL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            else { return nil }
            return String(url.path.dropFirst(base.path.count + 1))
        }.sorted()
        let documents = try paths.map { ($0, try Data(contentsOf: base.appending(path: $0))) }
        guard !documents.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        var hash = SHA256()
        for (name, data) in documents {
            hash.update(data: Data("\(name):\(data.count)\n".utf8))
            hash.update(data: data)
        }
        let digest = hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Volair"
        let docs = root.appending(path: "文档", directoryHint: .isDirectory)
        try CloudConfigurationFiles.ensureDirectory(docs)
        let edition = docs.appending(path: version + "-" + digest, directoryHint: .isDirectory)
        try CloudConfigurationFiles.ensureDirectory(edition)
        var destinations: [URL] = []
        for (name, data) in documents {
            let destination = edition.appending(path: name)
            let parent = destination.deletingLastPathComponent()
            try CloudConfigurationFiles.ensureDirectory(parent)
            let placeholder = parent.appending(path: "." + destination.lastPathComponent + ".icloud")
            let fm = FileManager.default
            if !fm.fileExists(atPath: destination.path), !fm.fileExists(atPath: placeholder.path) {
                try CloudConfigurationFiles.writeNew(data, to: destination)
            }
            destinations.append(destination)
        }
        return CloudUploadStatus.check(destinations)
    }
}
