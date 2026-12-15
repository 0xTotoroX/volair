// [INPUT]: TasksHubClientProtocol、ProjectTasksProjection、VorsmatePlugin 生命周期与独立连接器启动入口。
// [OUTPUT]: 面板可见时轮询、全部群组与未分组清单、完成记录和可选图片、原生父子层级和位置的独立读写，含 Volair 示例清单。
// [POS]: AppModel 装配的可选工具模块；默认关闭，停用时立即取消全部轮询与在途请求。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import Foundation
import VorsmateCore
import VorsmateSystem

@MainActor
final class TasksModel: ObservableObject, VorsmatePlugin {
    let id = PluginID.tasks

    @Published private(set) var active = false
    @Published private(set) var connectionState: TasksConnectionState = .disabled
    @Published private(set) var projection = ProjectTasksProjection()
    @Published private(set) var tree = ReminderTree(schemaVersion: 2)
    var outline: TaskOutline { TaskOutline(tree: tree, layouts: nativeLists) }
    var supportsCatalog: Bool { (serviceBuild ?? 0) >= 11 }
    var supportsGroupRename: Bool { (serviceBuild ?? 0) >= 12 }
    @Published private(set) var nativeLists: [String: ReminderExtras] = [:]

    @Published private(set) var loading = false
    @Published private(set) var mutating = false
    @Published private(set) var actionError: String?
    @Published private(set) var openingConnector = false
    @Published private(set) var connectorNeedsUpgrade = false

    var summaryStatus: String {
        TasksSummaryFormatter.statusText(state: connectionState)
    }

    var summaryValue: String? {
        TasksSummaryFormatter.valueText(state: connectionState, incompleteCount: projection.totalIncompleteCount)
    }

    var isPollingActive: Bool { pollTask != nil }

    private let client: any TasksHubClientProtocol
    private let connectorSetup: TasksConnectorSetup?
    private var serviceBuild: Int?
    private let pollInterval: Duration
    private var panelVisible = false
    private var lifecycleGeneration: UInt64 = 0
    private var fetchGeneration: UInt64 = 0
    private var fetchTask: Task<Void, Never>?
    private var mutationTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var pendingCreations: [NewReminder: UUID] = [:]
    private var pendingCatalog: [String: UUID] = [:]
    private var completedTogether: [String: [String]] = [:]
    private let rememberFamilies: Bool
    private let familiesKey = "volair.reminders.completionFamilies"
    private var undoSteps: [TaskChange] = []
    private var redoSteps: [TaskChange] = []
    var canUndo: Bool { !undoSteps.isEmpty && !mutating }
    var canRedo: Bool { !redoSteps.isEmpty && !mutating }
    var undoRequiresDeletion: Bool {
        if case .erase = undoSteps.last { return true }
        return false
    }

    init(
        preview: Bool = false,
        offlinePreview: Bool = false,
        client: (any TasksHubClientProtocol)? = nil,
        pollInterval: Duration = .seconds(15)
    ) {
        self.rememberFamilies = !preview && client == nil
        if rememberFamilies {
            completedTogether = UserDefaults.standard.dictionary(forKey: familiesKey) as? [String: [String]] ?? [:]
        }
        if let client {
            self.client = client
        } else if preview {
            self.client = PreviewTasksHubClient(offline: offlinePreview)
        } else {
            self.client = TasksHubClient()
        }
        self.pollInterval = pollInterval
        self.connectorSetup =
            preview || client != nil
            ? nil
            : TasksConnectorSetup(
                hostBundleURL: Bundle.main.bundleURL,
                homeDirectory: FileManager.default.homeDirectoryForCurrentUser
            )
    }

    func activate() {
        guard !active else { return }
        active = true
        lifecycleGeneration &+= 1
        actionError = nil
        connectionState = .connecting
        updateConnectorStatus()
        startFetch(showLoading: true)
        syncPolling()
    }

    func deactivate() {
        guard active || fetchTask != nil || mutationTask != nil || pollTask != nil else { return }
        active = false
        nativeLists = [:]
        panelVisible = false
        lifecycleGeneration &+= 1
        fetchGeneration &+= 1
        fetchTask?.cancel()
        fetchTask = nil
        mutationTask?.cancel()
        mutationTask = nil
        pollTask?.cancel()
        pollTask = nil
        loading = false
        mutating = false
        actionError = nil
        projection = ProjectTasksProjection()
        tree = ReminderTree(schemaVersion: 2)
        pendingCatalog = [:]
        pendingCreations = [:]
        undoSteps = []
        redoSteps = []
        connectionState = .disabled
        serviceBuild = nil
        connectorNeedsUpgrade = false
        openingConnector = false
    }

    func refresh() {
        guard active, !mutating else { return }
        actionError = nil
        startFetch(showLoading: connectionState != .connected)
    }

    func openConnector() async {
        guard active, !openingConnector, let connectorSetup else { return }
        openingConnector = true
        actionError = nil
        let generation = lifecycleGeneration
        let currentBuild = serviceBuild
        defer {
            if lifecycleGeneration == generation { openingConnector = false }
        }
        let app = await Task.detached { connectorSetup.applicationURL(serviceBuild: currentBuild) }.value
        guard active, lifecycleGeneration == generation, !Task.isCancelled else { return }
        guard connectionState != .connected || connectorNeedsUpgrade else { return }
        if let app {
            do {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
                return
            } catch {
                guard active, lifecycleGeneration == generation else { return }
                actionError = "无法打开提醒事项连接器。"
            }
        } else {
            actionError = "找不到可用的提醒事项连接器。请使用内置连接器的 Volair 安装包。"
        }
    }

    func panelDidChangeVisibility(_ visible: Bool) {
        panelVisible = visible
        if !visible, connectionState == .connected {
            fetchGeneration &+= 1
            fetchTask?.cancel()
            fetchTask = nil
        }
        guard active else { return }
        if visible {
            startFetch(showLoading: connectionState != .connected)
        }
        syncPolling()
    }

    func completeItem(
        _ item: ReminderItem, beforeRemoving: @escaping @MainActor () async -> Void = {},
        onFinished: @escaping @MainActor () -> Void = {}
    ) {
        let current = outline
        guard active, !mutating, let row = current.item(item.id), row.listID == item.listID,
            row.completed == item.completed, current.writable(row.listID ?? "")
        else {
            onFinished()
            return
        }
        let list = row.listID ?? ""
        if (serviceBuild ?? 0) >= 18
            && (current.layout(list)?.parents?[row.id.lowercased()] == nil || current.layout(list)?.isStale == true)
        {
            actionError = "尚未读到父子关系，请刷新后再试。"
            onFinished()
            return
        }
        var root = row
        var rows = [row]
        if row.completed, let pid = current.place(row).parent, let parent = current.item(pid), parent.completed {
            root = parent
            rows = [parent, row]
        } else if current.place(row).parent == nil {
            let children = current.childItems(row)
            if row.completed {
                let ids = Set(completedTogether[row.id] ?? [])
                rows += children.filter { $0.completed && ids.contains($0.id) }
            } else {
                rows = children.filter { !$0.completed } + [row]
            }
        }
        let batch = CompletionGroup(
            root: root.id, children: Set(current.childItems(root).map(\.id)), parent: current.place(root).parent,
            previous: completedTogether[root.id] ?? [],
            next: row.completed ? [] : rows.filter { $0.id != row.id }.map(\.id), rows: rows)
        execute(.complete(batch), beforeRemoving: beforeRemoving, onFinished: onFinished)
    }

    func addItem(title: String, listID: String, onSaved: @escaping @MainActor () -> Void = {}) {
        add(title: title, notes: "", to: TaskPlace(list: listID), onSaved: onSaved)
    }

    func add(title: String, notes: String = "", to place: TaskPlace, onSaved: @escaping @MainActor () -> Void = {}) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, isWritable(listID: place.list) else { return }
        execute(.create(NewReminder(title: title, notes: notes, place: place)), onSaved: onSaved)
    }

    func renameItem(_ item: ReminderItem, to title: String, onSaved: @escaping @MainActor () -> Void) {
        editItem(item, title: title, notes: item.notes ?? "", onSaved: onSaved)
    }
    func editItem(_ item: ReminderItem, title: String, notes: String, onSaved: @escaping @MainActor () -> Void = {}) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, isWritable(listID: item.listID) else { return }
        execute(.edit(item, item.replacingDisplayTitle(with: title), notes), onSaved: onSaved)
    }

    func place(
        _ item: ReminderItem, at target: TaskPlace, title: String? = nil, onSaved: @escaping @MainActor () -> Void = {}
    ) {
        let current = outline
        guard current.canPlace(item, at: target) else {
            actionError = "请检查列表权限、父项和当前层级。"
            return
        }
        execute(
            .move(item, current.place(item), target, title.map { item.replacingDisplayTitle(with: $0) }),
            onSaved: onSaved)
    }

    func order(_ item: ReminderItem, beside anchor: ReminderItem, after: Bool) {
        guard let version = outline.layout(item.listID ?? "")?.version else { return }
        execute(.order(item, anchor, after, version))
    }

    func catalog(_ edit: TaskCatalogEdit, onSaved: @escaping @MainActor () -> Void) {
        let key = [
            edit.action.rawValue, edit.listID, edit.group ?? "", edit.section ?? "", edit.original ?? "", edit.title,
        ].joined(separator: "\u{0}")
        let request = pendingCatalog[key] ?? edit.requestID
        pendingCatalog[key] = request
        let guarded = TaskCatalogEdit(
            edit.action, list: edit.listID, group: edit.group, section: edit.section, original: edit.original,
            title: edit.title, requestID: request)
        execute(
            .catalog(guarded),
            onSaved: { [weak self] in
                self?.pendingCatalog[key] = nil
                onSaved()
            })
    }

    func undo(confirmRemoval: Bool = false) {
        guard let step = undoSteps.last, !undoRequiresDeletion || confirmRemoval else { return }
        execute(step, replay: .undo)
    }
    func redo() { if let step = redoSteps.last { execute(step, replay: .redo) } }
    private enum Replay { case undo, redo }
    private func execute(
        _ change: TaskChange, replay: Replay? = nil, beforeRemoving: @escaping @MainActor () async -> Void = {},
        onFinished: @escaping @MainActor () -> Void = {}, onSaved: @escaping @MainActor () -> Void = {}
    ) {
        guard active, !mutating else {
            onFinished()
            return
        }
        let writer = TaskWriter(client: client, outline: outline)
        let request: UUID
        if case .create(let value) = change {
            request = pendingCreations[value] ?? UUID()
            pendingCreations[value] = request
        } else {
            request = UUID()
        }
        mutate(
            onSaved: { [weak self] in
                if case .complete(let batch) = change {
                    await beforeRemoving()
                    guard !Task.isCancelled, let self else { return }
                    var snapshot = self.tree
                    for item in batch.rows {
                        if let i = snapshot.items.firstIndex(where: { $0.id == item.id }) {
                            snapshot.items[i].completed = !item.completed
                        }
                    }
                    self.apply(tree: snapshot)
                }
                onSaved()
            }, onFinished: onFinished,
            write: { [weak self] in
                let inverse = try await writer.apply(change, requestID: request)
                guard let self, !Task.isCancelled, self.active else { return }
                if case .create(let value) = change { self.pendingCreations[value] = nil }
                if case .complete(let batch) = change {
                    self.completedTogether[batch.root] = batch.next.isEmpty ? nil : batch.next
                    if self.rememberFamilies {
                        UserDefaults.standard.set(self.completedTogether, forKey: self.familiesKey)
                    }
                }
                switch replay {
                case .undo:
                    _ = self.undoSteps.popLast()
                    if let inverse { self.redoSteps.append(inverse) }
                case .redo:
                    _ = self.redoSteps.popLast()
                    if let inverse { self.undoSteps.append(inverse) }
                case nil:
                    self.redoSteps.removeAll()
                    if let inverse { self.undoSteps.append(inverse) } else { self.undoSteps.removeAll() }
                }
                if self.undoSteps.count > 30 { self.undoSteps.removeFirst() }
            })
    }

    private func isWritable(listID: String?) -> Bool {
        projection.projectLists.contains { $0.id == listID && $0.writable }
    }

    private func mutate(
        onSaved: @escaping @MainActor () async -> Void = {},
        onFinished: @escaping @MainActor () -> Void = {},
        write: @escaping @MainActor () async throws -> Void
    ) {
        guard active, !mutating else { return }
        beginMutation()
        let generation = lifecycleGeneration
        mutationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.lifecycleGeneration == generation { onFinished() }
            }
            do {
                try await write()
                guard !Task.isCancelled, self.active, self.lifecycleGeneration == generation else { return }
                await onSaved()
                guard !Task.isCancelled, self.active, self.lifecycleGeneration == generation else { return }
                let tree = try await client.fetchTree(includeCompleted: true)
                guard !Task.isCancelled, self.active, self.lifecycleGeneration == generation else { return }
                let layouts = await self.readNativeLists(tree)
                guard !Task.isCancelled, self.active, self.lifecycleGeneration == generation else { return }
                self.apply(tree: tree, layouts: layouts)
            } catch {
                guard !Task.isCancelled, self.active, self.lifecycleGeneration == generation else { return }
                self.mutating = false
                self.mutationTask = nil
                if error is CancellationError { return }
                self.handleFailure(error)
                if (error as? TasksHubError) == .httpError(409) || error is TaskEditError {
                    self.startFetch(showLoading: false, preserveError: true)
                }
                return
            }
            self.mutating = false
            self.mutationTask = nil
        }
    }

    private func beginMutation() {
        fetchTask?.cancel()
        fetchTask = nil
        fetchGeneration &+= 1
        loading = false
        actionError = nil
        mutating = true
    }

    private func startFetch(showLoading: Bool, preserveError: Bool = false) {
        guard active, !mutating else { return }
        fetchGeneration &+= 1
        let generation = lifecycleGeneration
        let requestID = fetchGeneration
        if showLoading || connectionState != .connected {
            loading = true
            if showLoading && connectionState != .connected {
                connectionState = .connecting
            }
        }
        fetchTask?.cancel()
        fetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let snapshot = try await client.fetchSnapshot(includeCompleted: true)
                guard !Task.isCancelled,
                    self.active,
                    self.lifecycleGeneration == generation,
                    self.fetchGeneration == requestID
                else { return }
                if let build = snapshot.connectorBuild { self.serviceBuild = build }
                self.updateConnectorStatus()
                let layouts = await self.readNativeLists(snapshot.tree)
                guard !Task.isCancelled, self.active, self.lifecycleGeneration == generation,
                    self.fetchGeneration == requestID
                else { return }
                let previous = self.actionError
                self.apply(tree: snapshot.tree, layouts: layouts)
                if preserveError { self.actionError = previous }
                if self.loading { self.loading = false }
                self.fetchTask = nil
            } catch {
                guard self.active,
                    self.lifecycleGeneration == generation,
                    self.fetchGeneration == requestID
                else { return }
                self.loading = false
                self.fetchTask = nil
                if !Task.isCancelled, !(error is CancellationError) {
                    self.handleFailure(error)
                }
            }
        }
    }

    private func updateConnectorStatus() {
        let build = serviceBuild ?? connectorSetup?.installedBuild
        let needsUpgrade = build.map { $0 < RemindersConnectorContract.minimumSetupBuild } ?? false
        if connectorNeedsUpgrade != needsUpgrade { connectorNeedsUpgrade = needsUpgrade }
    }

    private func syncPolling() {
        pollTask?.cancel()
        pollTask = nil
        guard active, panelVisible else { return }
        let generation = lifecycleGeneration
        let interval = pollInterval
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self, self.active, self.panelVisible,
                    self.lifecycleGeneration == generation
                else { return }
                if self.fetchTask == nil && !self.mutating {
                    self.startFetch(showLoading: false)
                }
            }
        }
    }

    private func apply(tree: ReminderTree, layouts: [String: ReminderExtras]? = nil) {
        if let layouts, layouts != nativeLists { nativeLists = layouts }
        if self.tree != tree { self.tree = tree }
        var visible = tree
        if !nativeLists.isEmpty {
            let index = outline
            visible.items.removeAll { row in
                guard !row.completed, let parent = index.place(row).parent else { return false }
                return index.item(parent)?.completed == true
            }
        }
        let next = ProjectTasksProjection.project(from: visible, groupName: nil)
        if next != projection { projection = next }
        if connectionState != .connected { connectionState = .connected }
        if actionError != nil { actionError = nil }
    }

    private func handleFailure(_ error: Error) {
        if let hubError = error as? TasksHubError, hubError.isOfflineLike || hubError == .unauthorized {
            projection = ProjectTasksProjection()
            nativeLists = [:]
            connectionState = hubError.isOfflineLike ? .offline : .readFailed
            actionError = hubError.isOfflineLike ? nil : hubError.localizedDescription
        } else {
            if connectionState != .connected {
                connectionState = .readFailed
            }
            actionError = error.localizedDescription
        }
    }

    // 目录和层级一起发布。连接器暂时读不到层级时仅保留已知父子关系，禁止按旧版本写入。
    private func readNativeLists(_ tree: ReminderTree) async -> [String: ReminderExtras] {
        guard (serviceBuild ?? 0) >= 18 else { return [:] }
        guard panelVisible else { return nativeLists }
        let ids = tree.lists.map(\.id)
        var data: [String: ReminderExtras] = [:]
        for start in stride(from: 0, to: ids.count, by: 256) {
            var read = ReminderOperation("read")
            read.listIds = Array(ids[start..<min(start + 256, ids.count)])
            let result = try? await client.native(read)
            guard !Task.isCancelled, active, panelVisible else { return nativeLists }
            for id in read.listIds ?? [] {
                let key = id.lowercased()
                if let fresh = result?.lists?[key], fresh.parents != nil || nativeLists[key]?.parents == nil {
                    data[key] = fresh
                } else {
                    data[key] = nativeLists[key]?.displayOnly
                }
            }
        }
        return data
    }

    func preview(_ item: ReminderItem, imageID: String) async -> NSImage? {
        let generation = lifecycleGeneration
        guard active, panelVisible, let list = item.listID?.lowercased(),
            nativeLists[list]?.images?[item.id.lowercased()]?.contains(imageID) == true
        else { return nil }
        var read = ReminderOperation("image", item: item)
        read.imageId = imageID
        guard let response = try? await client.native(read),
            !Task.isCancelled, active, panelVisible, generation == lifecycleGeneration,
            response.imageId == imageID, response.mime == "image/png", let data = response.data
        else { return nil }
        return NSImage(data: data)
    }

    func changeNative(_ operation: ReminderOperation) {
        guard active, !mutating, isWritable(listID: operation.listId),
            let lid = operation.listId?.lowercased(), let list = nativeLists[lid], let id = operation.id,
            projection.buckets.contains(where: {
                $0.list.id.lowercased() == lid && $0.items.contains(where: { $0.id == id })
            })
        else { return }
        if operation.action == "move" || operation.action == "parent" {
            guard operation.expectedVersion != nil, operation.expectedVersion == list.version else {
                actionError = "待办顺序已变化，请重新选择。"
                return
            }
        } else if operation.expectedImages == nil || operation.expectedImages != list.images?[id.lowercased()] {
            actionError = "附件已变化，请重新选择。"
            return
        }
        beginMutation()
        let generation = lifecycleGeneration
        mutationTask = Task { [weak self, client] in
            let response = try? await client.native(operation)
            guard let self, self.active, generation == self.lifecycleGeneration, !Task.isCancelled else { return }
            self.mutating = false
            self.mutationTask = nil
            if response?.verified == true, let fresh = response?.list {
                self.nativeLists[lid] = fresh
            } else {
                self.actionError = "未确认图片或层级修改，已重新读取，请核对。"
                self.startFetch(showLoading: false, preserveError: true)
            }
        }
    }

    func pasteImage(to item: ReminderItem, expected: [String]) {
        let board = NSPasteboard.general
        let png =
            board.data(forType: .png)
            ?? board.data(forType: .tiff).flatMap {
                NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:])
            }
        guard let png, !png.isEmpty, png.count <= 8 * 1024 * 1024 else {
            actionError = "请先复制一张不超过 8 MB 的图片。"
            return
        }
        var op = ReminderOperation("addImage", item: item)
        op.data = png
        op.expectedImages = expected
        changeNative(op)
    }

}
