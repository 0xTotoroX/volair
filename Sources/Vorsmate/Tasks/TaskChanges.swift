// [INPUT]: 当前目录、原始事项快照、已有连接器与用户的一个明确动作。
// [OUTPUT]: 已回读动作的逆操作，完成联动仅记录本次变更的子项编号。
// [POS]: 由 TasksModel 的串行写锁调用。见 Vorsmate/AGENTS.md。
import Foundation
import VorsmateCore
import VorsmateSystem

struct NewReminder: Hashable {
    var title: String
    var notes: String
    var place: TaskPlace
}

struct CompletionGroup {
    let root: String
    let children: Set<String>
    let parent: String?
    let previous: [String]
    let next: [String]
    let rows: [ReminderItem]

    func reversed() -> Self {
        Self(
            root: root, children: children, parent: parent, previous: next, next: previous,
            rows: rows.reversed().map { item in
                var updated = item
                updated.completed.toggle()
                return updated
            })
    }
}

enum TaskChange {
    case edit(ReminderItem, String, String)
    case complete(CompletionGroup)
    case move(ReminderItem, TaskPlace, TaskPlace, String?)
    case order(ReminderItem, ReminderItem, Bool, String)
    case create(NewReminder)
    case erase(ReminderItem, NewReminder)
    case catalog(TaskCatalogEdit)
}

enum TaskEditError: LocalizedError {
    case changed, check, incomplete
    var errorDescription: String? {
        switch self {
        case .changed: "待办或列表已变化，请刷新后核对。"
        case .check: "没有收到完整回执，请刷新后核对 Apple 提醒事项。"
        case .incomplete: "部分修改已写入，请在 Apple 提醒事项中核对，勿重复添加。"
        }
    }
}

struct TaskWriter {
    let client: any TasksHubClientProtocol
    let outline: TaskOutline

    func require(_ item: ReminderItem) throws {
        guard outline.item(item.id) == item, let list = item.listID, outline.writable(list) else {
            throw TaskEditError.changed
        }
    }

    func read(_ list: String) async throws -> ReminderExtras {
        var op = ReminderOperation("read")
        op.listIds = [list]
        guard let result = try await client.native(op).lists?[list.lowercased()] else { throw TaskEditError.check }
        return result
    }

    private func assign(_ item: ReminderItem, parent: String?, layout: ReminderExtras) async throws -> ReminderExtras {
        let id = item.id.lowercased()
        let pid = parent?.lowercased() ?? ""
        guard layout.canParent, let parents = layout.parents, let prior = parents[id], let version = layout.version,
            pid.isEmpty || (parents[pid] == "" && !parents.values.contains(id) && id != pid)
        else { throw TaskEditError.changed }
        if prior == pid { return layout }
        var op = ReminderOperation("parent", item: item)
        op.expectedVersion = version
        op.parentId = pid
        try Task.checkCancellation()
        let result = try await client.native(op)
        guard result.verified == true, let fresh = result.list, fresh.parents?[id] == pid else {
            throw TaskEditError.check
        }
        return fresh
    }

    private func put(_ row: ReminderItem, at target: TaskPlace, from old: TaskPlace?, title: String?) async throws
        -> ReminderItem
    {
        var item = row
        let source = old?.list ?? target.list
        var layout = try await read(source)
        if old != nil {
            guard let version = outline.layout(source)?.version, layout.version == version else {
                throw TaskEditError.changed
            }
        }
        var written = false
        do {
            if source != target.list {
                let destination = try await read(target.list)
                guard let version = outline.layout(target.list)?.version, version == destination.version,
                    layout.parents?.values.contains(item.id.lowercased()) == false
                else { throw TaskEditError.changed }
                if old?.parent != nil {
                    _ = try await assign(item, parent: nil, layout: layout)
                    written = true
                }
                try Task.checkCancellation()
                guard let moved = try await client.change(.transfer(item, target.list)), moved.listID == target.list,
                    moved.title == item.title, moved.notes == item.notes
                else { throw TaskEditError.check }
                written = true
                item = moved
                layout = try await read(target.list)
            }
            try Task.checkCancellation()
            if target.parent != nil || old?.parent != nil {
                _ = try await assign(item, parent: target.parent, layout: layout)
                written = true
            }
            if target.parent == nil && (target.section != old?.section || old?.parent != nil || source != target.list) {
                if target.section != nil || (source == target.list && old?.section != nil) {
                    try Task.checkCancellation()
                    try await client.setSection(item.id, section: target.section)
                    written = true
                }
            }
            if let title, title != item.title {
                try Task.checkCancellation()
                guard let updated = try await client.change(.edit(item, title, item.notes ?? "")) else {
                    throw TaskEditError.check
                }
                written = true
                item = updated
            }
            let tree = try await client.fetchTree(includeCompleted: true)
            let confirmed = try await read(target.list)
            let pid = target.parent?.lowercased() ?? ""
            guard let actual = tree.items.first(where: { $0.id == item.id && $0.listID == target.list }),
                actual.title == item.title, actual.completed == item.completed,
                confirmed.parents?[actual.id.lowercased()] == pid,
                target.parent != nil || actual.sectionID == target.section
            else { throw TaskEditError.check }
            return actual
        } catch {
            if written { throw TaskEditError.incomplete }
            throw error
        }
    }

    func apply(_ change: TaskChange, requestID: UUID) async throws -> TaskChange? {
        try Task.checkCancellation()
        switch change {
        case .edit(let item, let title, let notes):
            try require(item)
            var expected = item
            expected.title = title
            expected.notes = notes.isEmpty && item.notes == nil ? nil : notes
            if let saved = try await client.change(.edit(item, title, notes)) {
                guard saved.id == item.id, saved.listID == item.listID else { throw TaskEditError.check }
                expected.notes = saved.notes
            }
            return .edit(expected, item.title, item.notes ?? "")
        case .complete(let batch):
            for row in batch.rows { try require(row) }
            guard let root = outline.item(batch.root), outline.place(root).parent == batch.parent,
                outline.layout(root.listID ?? "")?.isStale != true,
                Set(outline.childItems(root).map(\.id)) == batch.children
            else { throw TaskEditError.changed }
            if !root.completed {
                let changed = Set(batch.rows.map(\.id))
                guard outline.childItems(root).allSatisfy({ $0.completed || changed.contains($0.id) }) else {
                    throw TaskEditError.changed
                }
            }
            if let list = batch.rows.first?.listID, let version = outline.layout(list)?.version {
                guard try await read(list).version == version else { throw TaskEditError.changed }
            }
            var count = 0
            do {
                for row in batch.rows {
                    try Task.checkCancellation()
                    _ = try await client.change(.complete(row, !row.completed))
                    count += 1
                }
            } catch {
                if count > 0 { throw TaskEditError.incomplete }
                throw error
            }
            return .complete(batch.reversed())
        case .order(let row, let peer, let after, let version):
            try require(row)
            try require(peer)
            guard let list = row.listID, outline.layout(list)?.version == version,
                outline.place(row) == outline.place(peer), row.id != peer.id
            else { throw TaskEditError.changed }
            let siblings = outline.siblings(row)
            guard let index = siblings.firstIndex(of: row), siblings.count > 1 else { throw TaskEditError.changed }
            let anchor = siblings[index > 0 ? index - 1 : 1]
            var op = ReminderOperation("move", item: row)
            op.expectedVersion = version
            op.anchorId = peer.id
            op.after = after
            let response = try await client.native(op)
            guard response.verified == true, let next = response.list?.version else { throw TaskEditError.check }
            return .order(row, anchor, index > 0, next)
        case .move(let row, let origin, let goal, let title):
            // Apple 可在提升后保留子项的原始分区。嵌套时只有父项的实际分区决定归属。
            guard let live = outline.item(row.id), outline.place(live) == origin,
                outline.canPlace(live, at: goal)
            else { throw TaskEditError.changed }
            var expected = row
            if origin.parent != nil { expected.sectionID = live.sectionID }
            guard expected == live else { throw TaskEditError.changed }
            let moved = try await put(live, at: goal, from: origin, title: title)
            return .move(moved, goal, origin, title == nil ? nil : row.title)
        case .create(let value):
            let place = value.place
            guard outline.writable(place.list) else { throw TaskEditError.changed }
            if let parent = place.parent {
                guard let row = outline.item(parent), row.listID == place.list, !row.completed,
                    outline.layout(place.list)?.canParent == true, outline.place(row).parent == nil,
                    row.sectionID == place.section
                else { throw TaskEditError.changed }
            } else if let section = place.section {
                guard outline.tree.sectionsFresh,
                    outline.tree.sections.contains(where: { $0.id == section && $0.listID == place.list })
                else { throw TaskEditError.changed }
            }
            if place.parent != nil {
                guard let version = outline.layout(place.list)?.version, try await read(place.list).version == version
                else { throw TaskEditError.changed }
            }
            let created = try await client.change(.add(value.title, value.notes, place.list, requestID))
            guard var item = created else {
                if place.section != nil || place.parent != nil { throw TaskEditError.incomplete }
                return nil
            }
            guard item.listID == place.list else { throw TaskEditError.check }
            if place.parent != nil || place.section != nil {
                do { item = try await put(item, at: place, from: nil, title: nil) } catch {
                    throw TaskEditError.incomplete
                }
            }
            return .erase(item, value)
        case .erase(let row, let original):
            try require(row)
            guard let list = row.listID, outline.place(row) == original.place else { throw TaskEditError.changed }
            let latest = try await client.fetchTree(includeCompleted: true)
            guard latest.items.first(where: { $0.id == row.id }) == row else { throw TaskEditError.changed }
            let actual = try await read(list)
            guard actual.images?[row.id.lowercased()] == [], let parents = actual.parents,
                !parents.values.contains(row.id.lowercased()),
                parents[row.id.lowercased()] == (original.place.parent?.lowercased() ?? "")
            else { throw TaskEditError.changed }
            try Task.checkCancellation()
            try await client.deleteCreated(row)
            return .create(original)
        case .catalog(let edit):
            guard outline.writable(edit.listID) else { throw TaskEditError.changed }
            _ = try await client.catalog(edit)
            guard let original = edit.original else { return nil }
            return .catalog(
                TaskCatalogEdit(
                    edit.action, list: edit.listID, group: edit.group, section: edit.section, original: edit.title,
                    title: original))
        }
    }
}
