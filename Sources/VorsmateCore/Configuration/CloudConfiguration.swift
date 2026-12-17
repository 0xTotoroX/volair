// [INPUT]: 本机偏好、遥控器方案与已选用的 iCloud Drive 目录。
// [OUTPUT]: 可跨 Mac 使用的设置、互不覆盖的版本和冲突选择。
// [POS]: 配置备份与同步的数据规则。应用层负责授权、运行状态和应用回读。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation

package struct PortablePreferences: Codable, Equatable, Sendable {
    private static let portableSwitches: Set<PluginID> = [
        .time, .weather, .markets, .githubContributions, .translate, .windowDrag,
    ]

    private let disabledModules: [PluginID]
    private let moduleOrder: [PluginID]
    private let windowDragModifier: WindowDragModifier
    private let weatherCity: WeatherCity?
    private let screenshotShortcut: TranslationShortcut
    private let targetLanguage: TranslationTargetLanguage
    private let mergeOCRLineBreaks: Bool

    package init(_ preferences: Preferences) {
        disabledModules = preferences.disabledAtRuntime.intersection(Self.portableSwitches)
            .sorted { $0.rawValue < $1.rawValue }
        moduleOrder = preferences.pluginOrder.filter { $0 != .widgets }
        windowDragModifier = preferences.windowDragModifier
        weatherCity = preferences.weatherCity
        screenshotShortcut = preferences.translation.screenshotShortcut
        targetLanguage = preferences.translation.targetLanguage
        mergeOCRLineBreaks = preferences.translation.mergeOCRLineBreaks
    }

    package func apply(to preferences: inout Preferences) {
        preferences.disabledAtRuntime =
            preferences.disabledAtRuntime.subtracting(Self.portableSwitches)
            .union(Set(disabledModules).intersection(Self.portableSwitches))
        var order = moduleOrder.filter { $0 != .widgets }
        if let index = preferences.pluginOrder.firstIndex(of: .widgets) {
            order.insert(.widgets, at: min(index, order.count))
        }
        preferences.pluginOrder = order
        preferences.windowDragModifier = windowDragModifier
        preferences.weatherCity = weatherCity
        preferences.translation.screenshotShortcut = screenshotShortcut
        preferences.translation.targetLanguage = targetLanguage
        preferences.translation.mergeOCRLineBreaks = mergeOCRLineBreaks
    }
}

extension RemoteProfile {
    // 只在云端省略绝对路径，按原格式占位。客户端可借助 Bundle ID 在本机找回应用。
    package var portable: Self { mappingPaths { _ in "/" } }

    package func restoringPaths(from local: Self) -> Self {
        var paths: [String: String] = [:]
        _ = local.mappingPaths { action in
            if let id = action.bundleID, let path = action.path, path != "/" { paths[id] = path }
            return action.path ?? "/"
        }
        return mappingPaths { action in action.bundleID.flatMap { paths[$0] } ?? "/" }
    }

    private func mappingPaths(_ path: (RemoteAction) -> String) -> Self {
        func mapped(_ action: RemoteAction) -> RemoteAction {
            var action = action
            action.path = action.kind == .openApplication ? path(action) : nil
            return action
        }
        var result = self
        result.buttons = buttons.mapValues { binding in
            var binding = binding
            for gesture in RemoteGesture.allCases { binding[gesture] = mapped(binding[gesture]) }
            return binding
        }
        result.applications = applications?.mapValues { app in
            var app = app
            app.buttons = app.buttons.mapValues { override in
                var override = override
                override.actions = override.actions.mapValues(mapped)
                return override
            }
            return app
        }
        return result
    }
}

package struct ConfigurationJournal<Value: Codable & Equatable & Sendable>: Sendable {
    package struct Revision: Codable, Sendable {
        fileprivate var format = 1
        package let id: UUID
        fileprivate let parents: [UUID]
        package let date: Date
        package let value: Value
    }

    package enum Choice: Sendable {
        case useLocal
        case restore(UUID)
    }

    package struct Result: Sendable {
        package let current: Revision?
        package let history: [Revision]
        package let heads: Set<UUID>
        package let needsChoice: Bool
    }

    package let directory: URL
    private let files: CloudConfigurationFiles

    package init(directory: URL) {
        self.directory = directory
        files = .coordinated
    }

    package init(localDirectory: URL) {
        directory = localDirectory
        files = .local
    }

    package func synchronize(
        local: Value, base: UUID?, choice: Choice? = nil, expectedHeads: Set<UUID> = [],
        validate: (Value) throws -> Void = { _ in }
    ) throws -> Result {
        let revisions = try readRevisions(validate: validate)
        let parents = Set(revisions.values.flatMap(\.parents))
        let heads = Set(revisions.keys).subtracting(parents)
        let history = revisions.values.sorted {
            if $0.date == $1.date { return $0.id.uuidString > $1.id.uuidString }
            return $0.date > $1.date
        }
        guard parents.isSubset(of: Set(revisions.keys)), !heads.isEmpty || revisions.isEmpty,
            base.map({ revisions[$0] != nil }) ?? true
        else { throw CloudConfigurationError.incompleteHistory }

        func publish(_ value: Value, after parents: Set<UUID>) throws -> Result {
            let revision = try write(value, parents: parents)
            return Result(current: revision, history: [revision] + history, heads: [revision.id], needsChoice: false)
        }

        if let choice {
            guard heads == expectedHeads else { throw CloudConfigurationError.historyChanged }
            switch choice {
            case .useLocal:
                return try publish(local, after: heads)
            case .restore(let id):
                guard let selected = revisions[id] else { throw CloudConfigurationError.historyChanged }
                var mergeParents = heads
                var history = history
                if !heads.contains(where: { revisions[$0]?.value == local })
                    && base.flatMap({ revisions[$0]?.value }) != local
                {
                    let saved = try write(local, parents: base.map { [$0] } ?? [])
                    mergeParents.insert(saved.id)
                    history.insert(saved, at: 0)
                }
                let merged = try write(selected.value, parents: mergeParents)
                return Result(current: merged, history: [merged] + history, heads: [merged.id], needsChoice: false)
            }
        }
        guard !heads.isEmpty else { return try publish(local, after: []) }
        if heads.count == 1, let head = history.first(where: { heads.contains($0.id) }) {
            if head.value == local || base.flatMap({ revisions[$0]?.value }) == local {
                return Result(current: head, history: history, heads: heads, needsChoice: false)
            }
            if head.id == base { return try publish(local, after: heads) }
        }
        // A known client can save its own side of an offline divergence once without closing the conflict.
        if let base, revisions[base]?.value != local, !heads.contains(where: { revisions[$0]?.value == local }) {
            let saved = try write(local, parents: [base])
            return Result(
                current: nil, history: [saved] + history,
                heads: heads.subtracting([base]).union([saved.id]), needsChoice: true)
        }
        return Result(current: nil, history: history, heads: heads, needsChoice: true)
    }

    private func readRevisions(validate: (Value) throws -> Void) throws -> [UUID: Revision] {
        try CloudConfigurationFiles.ensureDirectory(directory)
        let candidates = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)
        var revisions: [UUID: Revision] = [:]
        for candidate in candidates {
            let name = candidate.lastPathComponent
            let url =
                if name.hasPrefix("."), name.hasSuffix(".json.icloud") {
                    directory.appending(path: String(name.dropFirst().dropLast(".icloud".count)))
                } else { candidate }
            guard url.pathExtension == "json", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                revisions[id] == nil
            else { continue }
            if candidate != url && !FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                throw CloudConfigurationError.downloading
            }
            let decoder = JSONDecoder()
            let revision = try decoder.decode(Revision.self, from: files.read(url))
            guard revision.id == id, revision.format == 1, !revision.parents.contains(id) else {
                throw CloudConfigurationError.invalidVersion
            }
            try validate(revision.value)
            revisions[id] = revision
        }
        return revisions
    }

    private func write(_ value: Value, parents: Set<UUID>) throws -> Revision {
        let revision = Revision(
            id: UUID(), parents: parents.sorted { $0.uuidString < $1.uuidString }, date: Date(), value: value)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try files.writeNew(
            encoder.encode(revision), to: directory.appending(path: revision.id.uuidString + ".json"))
        return revision
    }
}

package enum CloudConfigurationError: LocalizedError {
    case downloading, incompleteHistory, invalidVersion, historyChanged, missingDrive

    package var errorDescription: String? {
        switch self {
        case .downloading: "正在等待 iCloud 下载备份。"
        case .incompleteHistory: "部分备份尚未到达或已被移走。本机设置已保留。"
        case .invalidVersion: "备份格式无效或需要新版 Volair。"
        case .historyChanged: "备份列表有变化，请重新选择。"
        case .missingDrive: "请先在系统设置中启用 iCloud Drive。"
        }
    }
}

package enum CloudConfigurationFiles: Sendable {
    case coordinated
    case local

    package static func ensureDirectory(_ url: URL) throws {
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        if !manager.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            try manager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
    }

    fileprivate func read(_ url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [
            .ubiquitousItemDownloadingStatusKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey,
        ])
        if let status = values.ubiquitousItemDownloadingStatus, status != .current {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
            throw CloudConfigurationError.downloading
        }
        guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 0) <= 2_000_000 else {
            throw CloudConfigurationError.invalidVersion
        }
        return try access(url, writing: false) { try Data(contentsOf: $0) }
    }

    @discardableResult
    fileprivate func writeNew(_ data: Data, to url: URL) throws -> Bool {
        try access(url, writing: true) { item in
            let placeholder = item.deletingLastPathComponent().appending(
                path: "." + item.lastPathComponent + ".icloud")
            let manager = FileManager.default
            guard !manager.fileExists(atPath: item.path), !manager.fileExists(atPath: placeholder.path) else {
                return false
            }
            try data.write(to: item, options: .atomic)
            return true
        }
    }

    private func access<Value>(
        _ url: URL, writing: Bool, _ operation: (URL) throws -> Value
    ) throws -> Value {
        if self == .local { return try operation(url) }
        var error: NSError?
        var result: Result<Value, Error>?
        let coordinator = NSFileCoordinator()
        let perform: (URL) -> Void = { item in result = Result { try operation(item) } }
        if writing {
            coordinator.coordinate(writingItemAt: url, options: [], error: &error, byAccessor: perform)
        } else {
            coordinator.coordinate(readingItemAt: url, options: [], error: &error, byAccessor: perform)
        }
        if let error { throw error }
        guard let result else { throw CocoaError(writing ? .fileWriteUnknown : .fileReadUnknown) }
        return try result.get()
    }
}
