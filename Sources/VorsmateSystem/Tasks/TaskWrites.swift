// [INPUT]: 持有原始 Apple 身份的事项、显式目录动作和共享连接器。
// [OUTPUT]: 核对写前状态、同账户限制和写入回执，不依赖名称查找或直接访问系统数据库。
// [POS]: TasksHubClient 的编辑接口，见 VorsmateSystem/AGENTS.md。
import Foundation
import VorsmateCore

public enum TaskWrite: Sendable {
    case add(String, String, String, UUID)
    case edit(ReminderItem, String, String)
    case complete(ReminderItem, Bool)
    case transfer(ReminderItem, String)
}

public struct TaskCatalogEdit: Sendable, Equatable {
    public enum Action: String, Sendable { case createList, createSection, renameGroup, renameList, renameSection }
    public let action: Action
    public let listID: String
    public let group: String?
    public let section: String?
    public let original: String?
    public let title: String
    public let requestID: UUID
    public init(
        _ action: Action, list: String, group: String? = nil, section: String? = nil, original: String? = nil,
        title: String, requestID: UUID = UUID()
    ) {
        self.action = action
        self.listID = list
        self.group = group
        self.section = section
        self.original = original
        self.title = title
        self.requestID = requestID
    }
}

extension TasksHubClient {
    private func requireID(_ id: String) throws {
        guard !id.isEmpty, id != ".", id != "..", id.utf8.count < 512,
            id.allSatisfy({ $0.isLetter || $0.isNumber || "-_.".contains($0) })
        else { throw TasksHubError.invalidResponse }
    }
    private func current(_ item: ReminderItem) async throws -> [String: Any] {
        guard let list = item.listID else { throw TasksHubError.invalidResponse }
        let snapshot = try await sendJSON(
            "api/reminders/sync", payload: ["op": "snapshot", "bindings": ["calendarId": list]])
        guard let rows = snapshot["reminders"] as? [[String: Any]],
            let row = rows.first(where: { $0["id"] as? String == item.id }),
            row["calendarId"] as? String == list, row["readOnly"] as? Bool == false, row["recurring"] as? Bool == false,
            let fields = row["fields"] as? [String: Any], fields["title"] as? String == item.title,
            fields["notes"] as? String == (item.notes ?? ""), fields["completed"] as? Bool == item.completed
        else { throw TasksHubError.httpError(409) }
        return row
    }

    public func change(_ edit: TaskWrite) async throws -> ReminderItem? {
        var path = "api/reminders/items"
        var body: [String: Any] = [:]
        let before: ReminderItem?
        switch edit {
        case .add(let title, let notes, let list, let key):
            body = ["list_id": list, "title": title, "notes": notes, "request_id": key.uuidString.lowercased()]
            before = nil
        case .edit(let item, let title, let notes):
            before = item
            body = ["title": title, "notes": notes]
        case .complete(let item, let flag):
            before = item
            body = ["completed": flag]
        case .transfer(let item, let target):
            before = item
            let data = try await sendJSON("api/reminders/sync", payload: ["op": "calendars"])
            let lists = data["calendars"] as? [[String: Any]] ?? []
            func source(_ id: String?) -> String? {
                lists.first { $0["id"] as? String == id && $0["writable"] as? Bool == true }?["source"] as? String
            }
            guard let account = source(item.listID), !account.isEmpty, account == source(target) else {
                throw TasksHubError.httpError(409)
            }
            body = ["list_id": target]
        }
        if let before {
            try requireID(before.id)
            if case .transfer = edit { _ = try await current(before) }
            body["expected"] =
                ["title": before.title, "notes": before.notes ?? "", "completed": before.completed] as [String: Any]
            path += "/" + before.id
        }
        try Task.checkCancellation()
        let result = try await sendJSON(path, method: before == nil ? "POST" : "PATCH", payload: body)
        let item = try JSONDecoder().decode(ReminderItem.self, from: JSONSerialization.data(withJSONObject: result))
        guard !item.id.isEmpty, item.listID == (body["list_id"] as? String ?? before?.listID),
            body["list_id"] != nil || before?.id == item.id,
            item.title == (body["title"] as? String ?? before?.title),
            (item.notes ?? "") == (body["notes"] as? String ?? before?.notes ?? ""),
            item.completed == (body["completed"] as? Bool ?? before?.completed ?? false)
        else { throw TasksHubError.invalidResponse }
        return item
    }

    public func catalog(_ edit: TaskCatalogEdit) async throws -> String {
        var payload: [String: Any] = [
            "op": "editHierarchy", "action": edit.action.rawValue, "listId": edit.listID, "title": edit.title,
        ]
        if let original = edit.original {
            payload["expectedTitle"] = original
        } else {
            payload["requestId"] = edit.requestID.uuidString
        }
        if edit.action == .createList { payload["targetGroupId"] = edit.group as Any? ?? NSNull() }
        if edit.action == .renameGroup { payload["groupId"] = edit.group }
        if edit.action == .renameSection { payload["sectionId"] = edit.section }
        let result = try await sendJSON("api/reminders/sync", payload: payload)
        guard let id = result["id"] as? String, !id.isEmpty else { throw TasksHubError.invalidResponse }
        if edit.original != nil {
            let expected = edit.group ?? edit.section ?? edit.listID
            guard expected.caseInsensitiveCompare(id) == .orderedSame else { throw TasksHubError.invalidResponse }
        }
        return id
    }

    public func setSection(_ id: String, section: String?) async throws {
        let arguments = [id] + (section.map { ["--section", $0] } ?? ["--unsection"])
        let result = try await sendJSON(
            "api/reminders/organize", payload: ["operation": "item-section", "arguments": arguments])
        guard result["verified"] as? Bool == true, let object = result["object"] as? [String: Any],
            (object["id"] as? String)?.lowercased() == id.lowercased(), object.keys.contains("section_id"),
            (object["section_id"] as? String)?.lowercased() == section?.lowercased()
        else { throw TasksHubError.invalidResponse }
    }

    public func deleteCreated(_ item: ReminderItem) async throws {
        guard let list = item.listID else { throw TasksHubError.invalidResponse }
        let baseline = try await current(item)
        let payload: [String: Any] = [
            "op": "write", "bindings": ["calendarId": list],
            "intent": ["action": "deleteBoth", "expected": baseline, "desired": [:]] as [String: Any],
        ]
        try Task.checkCancellation()
        let result = try await sendJSON("api/reminders/sync", payload: payload)
        guard result["deleted"] as? Bool == true, result["id"] as? String == item.id else {
            throw TasksHubError.invalidResponse
        }
    }
}
