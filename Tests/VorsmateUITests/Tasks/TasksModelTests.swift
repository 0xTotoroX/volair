// [INPUT]: TasksModel、PluginHost 与内存 Mock TasksHubClientProtocol。
// [OUTPUT]: 待办启停、离线与升级回退、速记回执、勾选和只读列表回归。
// [POS]: UI 层待办状态机测试，不连接真实本地 Hub 或真实 Apple Reminders。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Combine
import Foundation
import SwiftUI
import Testing
import VorsmateCore
import VorsmateSystem

@testable import Vorsmate

@Suite("待办插件状态机与生命周期")
@MainActor
struct TasksModelTests {
    @Test("原生附件故障不影响标题和完成，旧版不触发额外请求")
    func isolatedNativeOperations() async throws {
        let mock = MockTasksHubClient()
        await mock.setConnectorBuild(17)
        let model = TasksModel(client: mock)
        model.activate()
        model.panelDidChangeVisibility(true)
        defer { model.deactivate() }
        await waitUntil { model.connectionState == .connected }
        #expect(await mock.nativeRequests == 0)
        await mock.setConnectorBuild(18)
        model.refresh()
        await waitUntil { model.nativeLists["list-palboo"] != nil }
        let item = try #require(model.projection.buckets.first?.items.first?.item)
        #expect(await model.preview(item, imageID: "photo") == nil)
        #expect(model.connectionState == .connected)
        #expect(model.projection.totalIncompleteCount == 1)
        let host = NSHostingView(rootView: TasksPageView(model: model).frame(width: 386))
        #expect(host.fittingSize.width <= 386.5)
        #expect(host.fittingSize.height > 0)
        var change = ReminderOperation("removeImage", item: item)
        change.imageId = "photo"
        change.expectedImages = ["photo"]
        model.changeNative(change)
        await waitUntil { !model.mutating }
        #expect(model.actionError != nil)
        #expect(model.connectionState == .connected)
        model.completeItem(item)
        await waitUntil { model.projection.totalIncompleteCount == 0 }
        #expect(await mock.completedIDs == ["item-1"])
    }

    @Test("默认关闭不发起请求，启用后按面板显隐启停轮询，停用立即取消并忽略迟到响应")
    func pluginHostLifecycleAndZeroOverhead() async throws {
        let mock = MockTasksHubClient()
        let model = TasksModel(client: mock, pollInterval: .milliseconds(40))
        var disabled: Set<PluginID> = Preferences().disabledAtRuntime
        let host = PluginHost(plugins: [model], disabled: disabled) { disabled = $0 }

        host.start()
        #expect(!model.active)
        #expect(model.connectionState == .disabled)
        #expect(!model.isPollingActive)
        #expect(await mock.fetchCount == 0)

        try host.setEnabled(true, for: .tasks)
        await waitUntil { model.connectionState == .connected }
        #expect(model.active)
        #expect(model.projection.totalIncompleteCount == 1)
        #expect(model.summaryValue == "1 项未完成")
        #expect(!model.isPollingActive)

        host.panelDidChangeVisibility(true)
        #expect(model.isPollingActive)
        var refreshNotifications = 0
        let subscription = model.objectWillChange.sink { refreshNotifications += 1 }
        let fetchesAfterVisible = await mock.fetchCount
        try await Task.sleep(for: .milliseconds(120))
        #expect(await mock.fetchCount > fetchesAfterVisible)
        subscription.cancel()
        #expect(refreshNotifications == 0)

        host.panelDidChangeVisibility(false)
        #expect(!model.isPollingActive)

        await mock.setDelay(.milliseconds(120))
        model.refresh()
        try host.setEnabled(false, for: .tasks)
        #expect(!model.active)
        #expect(model.connectionState == .disabled)
        #expect(!model.isPollingActive)
        #expect(model.projection.buckets.isEmpty)

        try await Task.sleep(for: .milliseconds(180))
        #expect(!model.active)
        #expect(model.connectionState == .disabled)
        #expect(model.projection.buckets.isEmpty)
        host.stop()
    }

    @Test("可见面板的定时刷新不会中断仍在读取的共享连接器")
    func pollingWaitsForAnInFlightRead() async throws {
        let mock = MockTasksHubClient()
        let model = TasksModel(client: mock, pollInterval: .milliseconds(35))
        model.activate()
        defer { model.deactivate() }
        await waitUntil { model.connectionState == .connected }

        await mock.setDelay(.seconds(3))
        let initialCount = await mock.fetchCount
        model.panelDidChangeVisibility(true)
        await waitUntil { await mock.fetchCount > initialCount }
        try await Task.sleep(for: .milliseconds(130))
        #expect(await mock.fetchCount == initialCount + 1)
        #expect(model.connectionState == .connected)
    }

    @Test("Hub 缺失或不可达时干净进入未连接状态，不抛出界面错误")
    func offlineFallbackWithoutErrors() async {
        let mock = MockTasksHubClient(failure: .unconfigured)
        let model = TasksModel(client: mock)
        model.activate()

        await waitUntil { model.connectionState == .offline }
        #expect(model.summaryStatus == "未连接")
        #expect(model.summaryValue == nil)
        #expect(model.actionError == nil)
        #expect(model.projection.buckets.isEmpty)

        model.deactivate()
    }

    @Test("待办服务返回 500 时显示读取失败，重试成功后恢复实际列表")
    func serverErrorCanRecover() async {
        let mock = MockTasksHubClient(failure: .httpError(500))
        let model = TasksModel(client: mock)
        model.activate()
        await waitUntil { !model.loading }
        #expect(model.connectionState == .readFailed)
        #expect(model.actionError?.contains("500") == true)
        await mock.setFailure(nil)
        model.refresh()
        await waitUntil { !model.loading }
        #expect(model.connectionState == .connected)
        #expect(model.projection.totalIncompleteCount == 1)
        #expect(model.actionError == nil)
        await mock.setFailure(.unauthorized)
        model.refresh()
        await waitUntil { model.connectionState == .readFailed }
        #expect(model.projection.projectLists.isEmpty)
        #expect(model.actionError == TasksHubError.unauthorized.localizedDescription)
        model.deactivate()
    }

    @Test("速记只在写入成功后确认，一键完成使用原事项")
    func quickAddAndComplete() async throws {
        let mock = MockTasksHubClient()
        let model = TasksModel(client: mock)
        model.activate()
        await waitUntil { model.connectionState == .connected }

        let initialItem = try #require(model.projection.buckets.first?.items.first?.item)
        var saved = 0
        await mock.setFailure(.httpError(500))
        model.addItem(title: "编写单元测试", listID: "list-vorsmate") { saved += 1 }
        await waitUntil { !model.mutating }
        #expect(saved == 0)
        model.addItem(title: "另一条待办", listID: "list-vorsmate")
        await waitUntil { !model.mutating }
        await mock.setFailure(nil)
        model.addItem(title: "  编写单元测试  ", listID: "list-vorsmate") { saved += 1 }
        await waitUntil { model.projection.totalIncompleteCount == 2 }
        #expect(saved == 1)
        let created = await mock.createdItems
        #expect(created.count == 1)
        #expect(created.first?.title == "编写单元测试")
        #expect(created.first?.listID == "list-vorsmate")
        let creationRequests = await mock.creationRequests
        try #require(creationRequests.count == 3)
        #expect(creationRequests[0] == creationRequests[2])
        #expect(creationRequests[0] != creationRequests[1])

        model.renameItem(initialItem, to: "新标题") { saved += 1 }
        await waitUntil { !model.mutating }
        #expect(saved == 2)
        let renamed = try #require(model.projection.buckets.first?.items.first?.item)
        #expect(renamed.title == "新标题")
        #expect(renamed.url == initialItem.url)
        model.renameItem(initialItem, to: "旧视图改名") { saved += 1 }
        await waitUntil { !model.mutating }
        #expect(saved == 2)

        var completionFeedback = 0
        var completionsSettled = 0
        await mock.setFailure(.httpError(500))
        model.completeItem(
            initialItem, beforeRemoving: { completionFeedback += 1 }, onFinished: { completionsSettled += 1 })
        await waitUntil { completionsSettled == 1 }
        #expect(completionFeedback == 0)
        #expect(model.projection.totalIncompleteCount == 2)

        await mock.setFailure(nil)
        model.completeItem(
            initialItem,
            beforeRemoving: {
                #expect(await mock.completedIDs == [initialItem.id])
                #expect(model.projection.totalIncompleteCount == 2)
                completionFeedback += 1
                await mock.setFailure(.httpError(500))
            },
            onFinished: { completionsSettled += 1 })
        await waitUntil { completionsSettled == 2 }
        await waitUntil { model.projection.totalIncompleteCount == 1 }
        #expect(completionFeedback == 1)
        #expect(await mock.completedIDs == [initialItem.id])
        #expect(model.projection.buckets.map(\.list.title) == ["Vorsmate"])

        model.deactivate()
    }

    @Test("旧服务仍可写入可编辑清单，升级后移除升级入口")
    func upgradeStatusPreservesWorkingTasks() async throws {
        let build = RemindersConnectorContract.minimumSetupBuild
        let mock = MockTasksHubClient()
        await mock.setConnectorBuild(build - 1)
        let model = TasksModel(client: mock)
        model.activate()
        defer { model.deactivate() }
        await waitUntil { model.connectionState == .connected }
        #expect(model.connectorNeedsUpgrade)
        let list = try #require(model.projection.projectLists.first)
        model.addItem(title: "旧服务仍可写入", listID: list.id)
        await waitUntil { !model.mutating }
        #expect(await mock.createdItems.map(\.title) == ["旧服务仍可写入"])
        #expect(model.connectorNeedsUpgrade)

        await mock.setConnectorBuild(build)
        model.refresh()
        await waitUntil { !model.connectorNeedsUpgrade }
        #expect(!model.connectorNeedsUpgrade)
        #expect(model.connectionState == .connected)
    }

    @Test("只读清单保留事项并拦截新增、改名和完成")
    func readOnlyListBlocksWrites() async throws {
        let mock = MockTasksHubClient(palbooWritable: false)
        let model = TasksModel(client: mock)
        model.activate()
        await waitUntil { model.connectionState == .connected }

        let list = try #require(model.projection.projectLists.first)
        let item = try #require(model.projection.buckets.first?.items.first?.item)
        #expect(!list.writable)
        #expect(item.listID == list.id)

        var didSave = false
        var didFinish = false
        model.addItem(title: "新事项", listID: list.id) { didSave = true }
        model.renameItem(item, to: "新标题") { didSave = true }
        model.completeItem(item, beforeRemoving: { didSave = true }, onFinished: { didFinish = true })

        #expect(!model.mutating)
        #expect(!didSave)
        #expect(didFinish)
        #expect(await mock.creationRequests.isEmpty)
        #expect(await mock.completedIDs.isEmpty)
        #expect(model.projection.buckets.first?.items.first?.item == item)
        model.deactivate()
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @MainActor () async -> Bool
    ) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

private actor MockTasksHubClient: TasksHubClientProtocol {
    private(set) var nativeRequests = 0
    func native(_ operation: ReminderOperation) async throws -> ReminderOperationResult {
        nativeRequests += 1
        guard operation.action == "read" else { throw TasksHubError.httpError(409) }
        return try JSONDecoder().decode(
            ReminderOperationResult.self,
            from: Data(
                #"{"lists":{"list-palboo":{"images":{"item-1":["photo"]},"canRemove":true,"canAdd":true,"parents":{"item-1":""},"order":["item-1"]}}}"#
                    .utf8))
    }
    struct CreatedItem: Equatable {
        let title: String
        let listID: String
    }
    var fetchCount = 0
    var createdItems: [CreatedItem] = []
    var creationRequests: [UUID] = []
    var completedIDs: [String] = []
    private var delay: Duration = .zero
    private var failure: TasksHubError?
    private var connectorBuild: Int?

    private let groups = [
        ReminderGroup(id: "grp-project", title: "Project")
    ]
    private let lists: [ReminderList]
    private let sections = [
        ReminderSection(id: "sec-test", title: "测试分区", listID: "list-palboo")
    ]
    private var items = [
        ReminderItem(
            id: "item-1",
            title: "验收开发版",
            url: "codex://threads/019d3e8f",
            completed: false,
            listID: "list-palboo",
            sectionID: "sec-test"
        )
    ]

    init(failure: TasksHubError? = nil, palbooWritable: Bool = true) {
        self.failure = failure
        lists = [
            ReminderList(id: "list-palboo", title: "Palboo", groupID: "grp-project", writable: palbooWritable),
            ReminderList(id: "list-vorsmate", title: "Vorsmate", groupID: "grp-project"),
        ]
    }

    func setDelay(_ delay: Duration) {
        self.delay = delay
    }

    func setFailure(_ failure: TasksHubError?) {
        self.failure = failure
    }

    func setConnectorBuild(_ build: Int) {
        connectorBuild = build
    }

    func fetchSnapshot(includeCompleted: Bool) async throws -> TasksHubSnapshot {
        try await TasksHubSnapshot(tree: fetchTree(includeCompleted: includeCompleted), connectorBuild: connectorBuild)
    }

    func fetchTree(includeCompleted: Bool) async throws -> ReminderTree {
        fetchCount += 1
        if delay > .zero {
            try await Task.sleep(for: delay)
        }
        if let failure { throw failure }
        let visible = includeCompleted ? items : items.filter { !$0.completed }
        return ReminderTree(schemaVersion: 2, groups: groups, lists: lists, sections: sections, items: visible)
    }

    func setCompleted(itemID: String, completed: Bool) async throws {
        if let failure { throw failure }
        completedIDs.append(itemID)
        if let index = items.firstIndex(where: { $0.id == itemID }) {
            items[index].completed = completed
        }
    }

    func renameItem(itemID: String, title: String, expectedTitle: String) async throws {
        if let failure { throw failure }
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { throw TasksHubError.httpError(404) }
        guard items[index].title == expectedTitle else { throw TasksHubError.httpError(409) }
        items[index].title = title
    }

    func createItem(title: String, listID: String, requestID: UUID) async throws {
        creationRequests.append(requestID)
        if let failure { throw failure }
        createdItems.append(CreatedItem(title: title, listID: listID))
        items.append(ReminderItem(id: "new-\(createdItems.count)", title: title, completed: false, listID: listID))
    }
}
