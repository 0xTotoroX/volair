// [INPUT]: 测试模式的固定示例和待办操作。
// [OUTPUT]: 可读写的内存清单、层级和回执，全程不接触连接器。
// [POS]: TasksModel 的测试模式客户端，见 Vorsmate/AGENTS.md。
import Foundation
import VorsmateCore
import VorsmateSystem

actor PreviewTasksHubClient: TasksHubClientProtocol {
    private let offline: Bool
    private var items: [ReminderItem]
    private var nextIndex = 100
    private var parents = ["item-child": "item-2", "item-done": "item-2"]
    private var requests: [UUID: String] = [:]

    private var groups = [
        ReminderGroup(id: "grp-project", title: "Project"),
        ReminderGroup(id: "grp-daily", title: "日常"),
    ]

    private var lists = [
        ReminderList(id: "list-palboo", title: "Palboo", groupID: "grp-project"),
        ReminderList(id: "list-vorsmate", title: "Volair", groupID: "grp-project"),
        ReminderList(id: "list-chibi", title: "Chibi", groupID: "grp-project"),
        ReminderList(id: "list-daily", title: "提醒", groupID: "grp-daily"),
        ReminderList(id: "list-inbox", title: "收件箱"),
        ReminderList(id: "list-readonly", title: "共享清单", writable: false),
    ]

    private var sections = [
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
                listID: "list-chibi"
            ),
            ReminderItem(
                id: "item-daily",
                title: "日常采购牛奶",
                completed: false,
                listID: "list-daily"
            ),
            ReminderItem(id: "item-child", title: "检查缩进和顺序", listID: "list-vorsmate"),
            ReminderItem(id: "item-done", title: "已单独完成", completed: true, listID: "list-vorsmate"),
            ReminderItem(id: "item-next", title: "核对未完成数", listID: "list-vorsmate"),
            ReminderItem(id: "item-inbox", title: "明天取书", listID: "list-inbox"),
        ]
    }

    func fetchSnapshot(includeCompleted: Bool) async throws -> TasksHubSnapshot {
        try await TasksHubSnapshot(tree: fetchTree(includeCompleted: includeCompleted), connectorBuild: 18)
    }
    func fetchTree(includeCompleted: Bool) async throws -> ReminderTree {
        if offline { throw TasksHubError.unconfigured }
        let filtered = includeCompleted ? items : items.filter { !$0.completed }
        var tree = ReminderTree(schemaVersion: 2, groups: groups, lists: lists, sections: sections, items: filtered)
        tree.accounts = [.init(name: "预览", lists: lists.map(\.id), groups: groups.map(\.id))]
        tree.sectionsFresh = true
        return tree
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
        _ = try await change(.add(title, "", listID, requestID))
    }

    private func index(_ id: String) throws -> Int {
        guard !offline, let index = items.firstIndex(where: { $0.id == id }) else { throw TasksHubError.httpError(404) }
        return index
    }
    func change(_ edit: TaskWrite) async throws -> ReminderItem? {
        guard !offline else { throw TasksHubError.unconfigured }
        switch edit {
        case .add(let title, let notes, let list, let key):
            if let id = requests[key] { return items[try index(id)] }
            nextIndex += 1
            let item = ReminderItem(id: "preview-\(nextIndex)", title: title, notes: notes, listID: list)
            requests[key] = item.id
            items.append(item)
            return item
        case .edit(let row, _, _), .transfer(let row, _), .complete(let row, _):
            let i = try index(row.id)
            guard items[i] == row else { throw TasksHubError.httpError(409) }
            switch edit {
            case .edit(_, let title, let notes):
                items[i].title = title
                items[i].notes = notes
            case .complete(_, let flag): items[i].completed = flag
            case .transfer(_, let target):
                items[i].listID = target
                items[i].sectionID = nil
                parents[row.id] = nil
            case .add: break
            }
            return items[i]
        }
    }

    func catalog(_ edit: TaskCatalogEdit) async throws -> String {
        guard !offline else { throw TasksHubError.unconfigured }
        let id = edit.requestID.uuidString.lowercased()
        switch edit.action {
        case .createList: lists.append(ReminderList(id: id, title: edit.title, groupID: edit.group))
        case .createSection: sections.append(ReminderSection(id: id, title: edit.title, listID: edit.listID))
        case .renameList:
            guard let i = lists.firstIndex(where: { $0.id == edit.listID && $0.title == edit.original }) else {
                throw TasksHubError.httpError(409)
            }
            lists[i].title = edit.title
            return lists[i].id
        case .renameSection:
            guard let i = sections.firstIndex(where: { $0.id == edit.section && $0.title == edit.original }) else {
                throw TasksHubError.httpError(409)
            }
            sections[i].title = edit.title
            return sections[i].id
        case .renameGroup:
            guard let i = groups.firstIndex(where: { $0.id == edit.group && $0.title == edit.original }) else {
                throw TasksHubError.httpError(409)
            }
            groups[i].title = edit.title
            return groups[i].id
        }
        return id
    }

    func deleteCreated(_ item: ReminderItem) async throws {
        let i = try index(item.id)
        guard requests.values.contains(item.id), items[i] == item else { throw TasksHubError.httpError(409) }
        items.remove(at: i)
        parents[item.id] = nil
    }

    func setSection(_ id: String, section: String?) async throws {
        let i = try index(id)
        items[i].sectionID = section
    }

    private func layout(_ list: String) -> [String: Any] {
        let ids = items.filter { $0.listID == list }.map(\.id)
        let links = Dictionary(uniqueKeysWithValues: ids.map { ($0, parents[$0] ?? "") })
        let empty = Dictionary(uniqueKeysWithValues: ids.map { ($0, [String]()) })
        let version = ids.map { $0 + "=" + (links[$0] ?? "") }.joined(separator: ",")
        return [
            "parents": links, "order": ids, "images": empty, "version": version, "canParent": true, "canMove": true,
        ]
    }

    func native(_ op: ReminderOperation) async throws -> ReminderOperationResult {
        guard !offline else { throw TasksHubError.unconfigured }
        var response: [String: Any]
        if op.action == "read" {
            response = ["lists": Dictionary(uniqueKeysWithValues: (op.listIds ?? []).map { ($0, layout($0)) })]
        } else {
            guard let list = op.listId, let id = op.id, layout(list)["version"] as? String == op.expectedVersion else {
                throw TasksHubError.httpError(409)
            }
            let i = try index(id)
            guard items[i].listID == list else { throw TasksHubError.httpError(409) }
            if op.action == "parent" {
                parents[id] = op.parentId == "" ? nil : op.parentId
            } else if op.action == "move", let anchor = op.anchorId, id != anchor {
                let next = try index(anchor)
                guard items[next].listID == list, parents[id] == parents[anchor] else {
                    throw TasksHubError.httpError(409)
                }
                let row = items.remove(at: i)
                items.insert(row, at: next - (i < next ? 1 : 0) + (op.after == true ? 1 : 0))
            } else {
                throw TasksHubError.httpError(400)
            }
            response = ["list": layout(list), "verified": true]
        }
        return try JSONDecoder().decode(
            ReminderOperationResult.self, from: JSONSerialization.data(withJSONObject: response))
    }
}
