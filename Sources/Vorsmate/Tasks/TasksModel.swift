// [INPUT]: TasksHubClientProtocol、ProjectTasksProjection、VorsmatePlugin 生命周期与独立连接器启动入口。
// [OUTPUT]: 面板可见时轮询、Project 待办投影、按清单写入权限更新事项，以及速记保存回执。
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
    private struct PendingCreation: Hashable {
        let listID: String
        let title: String
    }

    private var pendingCreations: [PendingCreation: UUID] = [:]

    init(
        preview: Bool = false,
        offlinePreview: Bool = false,
        client: (any TasksHubClientProtocol)? = nil,
        pollInterval: Duration = .seconds(15)
    ) {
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
        guard active else { return }
        if visible {
            startFetch(showLoading: connectionState != .connected)
        }
        syncPolling()
    }

    func completeItem(
        _ item: ReminderItem,
        beforeRemoving: @escaping @MainActor () async -> Void = {},
        onFinished: @escaping @MainActor () -> Void = {}
    ) {
        guard isWritable(listID: item.listID) else {
            onFinished()
            return
        }
        mutate(
            onSaved: { [weak self] in
                await beforeRemoving()
                guard !Task.isCancelled else { return }
                self?.removeCompletedItem(item.id)
            },
            onFinished: onFinished,
            write: { [client] in try await client.setCompleted(itemID: item.id, completed: true) })
    }

    func addItem(title: String, listID: String, onSaved: @escaping @MainActor () -> Void = {}) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isWritable(listID: listID) else { return }
        guard active, !mutating else { return }
        let creation = PendingCreation(listID: listID, title: trimmed)
        let requestID = pendingCreations[creation] ?? UUID()
        pendingCreations[creation] = requestID
        mutate(
            onSaved: { [weak self] in
                self?.pendingCreations[creation] = nil
                onSaved()
            },
            write: { [client] in
                try await client.createItem(title: trimmed, listID: listID, requestID: requestID)
            })
    }

    func renameItem(_ item: ReminderItem, to title: String, onSaved: @escaping @MainActor () -> Void) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isWritable(listID: item.listID) else { return }
        let edited = item.replacingDisplayTitle(with: trimmed)
        mutate(onSaved: onSaved) { [client] in
            try await client.renameItem(itemID: item.id, title: edited, expectedTitle: item.title)
        }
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
                let tree = try await client.fetchTree(includeCompleted: false)
                guard !Task.isCancelled, self.active, self.lifecycleGeneration == generation else { return }
                self.apply(tree: tree)
            } catch {
                guard !Task.isCancelled, self.active, self.lifecycleGeneration == generation else { return }
                self.mutating = false
                self.mutationTask = nil
                if error is CancellationError { return }
                self.handleFailure(error)
                if (error as? TasksHubError) == .httpError(409) { self.startFetch(showLoading: false) }
                return
            }
            self.mutating = false
            self.mutationTask = nil
        }
    }

    private func removeCompletedItem(_ id: String) {
        let buckets = projection.buckets.compactMap { bucket -> ProjectReminderBucket? in
            let items = bucket.items.filter { $0.id != id }
            return items.isEmpty ? nil : ProjectReminderBucket(list: bucket.list, items: items)
        }
        projection = ProjectTasksProjection(
            projectLists: projection.projectLists, buckets: buckets,
            totalIncompleteCount: buckets.reduce(0) { $0 + $1.items.count })
    }

    private func beginMutation() {
        fetchTask?.cancel()
        fetchTask = nil
        fetchGeneration &+= 1
        loading = false
        actionError = nil
        mutating = true
    }

    private func startFetch(showLoading: Bool) {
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
                let snapshot = try await client.fetchSnapshot(includeCompleted: false)
                guard !Task.isCancelled,
                    self.active,
                    self.lifecycleGeneration == generation,
                    self.fetchGeneration == requestID
                else { return }
                if let build = snapshot.connectorBuild { self.serviceBuild = build }
                self.updateConnectorStatus()
                self.apply(tree: snapshot.tree)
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

    private func apply(tree: ReminderTree) {
        let next = ProjectTasksProjection.project(from: tree)
        if next != projection { projection = next }
        if connectionState != .connected { connectionState = .connected }
        if actionError != nil { actionError = nil }
    }

    private func handleFailure(_ error: Error) {
        if let hubError = error as? TasksHubError, hubError.isOfflineLike || hubError == .unauthorized {
            projection = ProjectTasksProjection()
            connectionState = hubError.isOfflineLike ? .offline : .readFailed
            actionError = hubError.isOfflineLike ? nil : hubError.localizedDescription
        } else {
            if connectionState != .connected {
                connectionState = .readFailed
            }
            actionError = error.localizedDescription
        }
    }

}

actor PreviewTasksHubClient: TasksHubClientProtocol {
    private let offline: Bool
    private var items: [ReminderItem]
    private var nextIndex = 100

    private let groups = [
        ReminderGroup(id: "grp-project", title: "Project"),
        ReminderGroup(id: "grp-daily", title: "日常"),
    ]

    private let lists = [
        ReminderList(id: "list-palboo", title: "Palboo", groupID: "grp-project"),
        ReminderList(id: "list-vorsmate", title: "Vorsmate", groupID: "grp-project"),
        ReminderList(id: "list-0xtotoro", title: "Chibi", groupID: "grp-project"),
        ReminderList(id: "list-daily", title: "提醒", groupID: "grp-daily"),
    ]

    private let sections = [
        ReminderSection(id: "sec-test", title: "测试分区", listID: "list-palboo")
    ]

    init(offline: Bool = false) {
        self.offline = offline
        self.items = [
            ReminderItem(
                id: "item-1",
                title: "验收开发版后决定是否恢复发布",
                url: "codex://threads/019d3e8f-1234-7000-8000-000000000001",
                completed: false,
                listID: "list-palboo",
                sectionID: "sec-test"
            ),
            ReminderItem(
                id: "item-2",
                title: "试用菜单栏里的速记",
                url: "codex://threads/019d3e8f-1234-7000-8000-000000000002",
                completed: false,
                listID: "list-vorsmate"
            ),
            ReminderItem(
                id: "item-3",
                title: "整理新标签页收藏",
                completed: false,
                listID: "list-0xtotoro"
            ),
            ReminderItem(
                id: "item-daily",
                title: "日常采购牛奶",
                completed: false,
                listID: "list-daily"
            ),
        ]
    }

    func fetchTree(includeCompleted: Bool) async throws -> ReminderTree {
        if offline { throw TasksHubError.unconfigured }
        let filtered = includeCompleted ? items : items.filter { !$0.completed }
        return ReminderTree(schemaVersion: 2, groups: groups, lists: lists, sections: sections, items: filtered)
    }

    func setCompleted(itemID: String, completed: Bool) async throws {
        if offline { throw TasksHubError.unconfigured }
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[index].completed = completed
    }

    func renameItem(itemID: String, title: String, expectedTitle: String) async throws {
        if offline { throw TasksHubError.unconfigured }
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { throw TasksHubError.httpError(404) }
        guard items[index].title == expectedTitle else { throw TasksHubError.httpError(409) }
        items[index].title = title
    }

    func createItem(title: String, listID: String, requestID: UUID) async throws {
        if offline { throw TasksHubError.unconfigured }
        nextIndex += 1
        items.insert(
            ReminderItem(id: "preview-\(nextIndex)", title: title, completed: false, listID: listID),
            at: 0
        )
    }
}
