// [INPUT]: Apple 目录、事项和可选的原生父项与顺序。
// [OUTPUT]: 可显示的群组、分区和父子行，统一拖放、键盘与剪切目标的有效性判断。
// [POS]: 纯规则，不读取系统或保存内容。参见 VorsmateCore/AGENTS.md。
import Foundation

public struct TaskPlace: Equatable, Hashable, Sendable {
    public var list: String
    public var section: String?
    public var parent: String?
    public init(list: String, section: String? = nil, parent: String? = nil) {
        self.list = list
        self.section = section
        self.parent = parent
    }
}

public struct TaskOutline: Sendable {
    public struct Group: Identifiable, Sendable {
        public let source: ReminderGroup?
        public let name: String
        public let lists: [ReminderList]
        public let reference: String?
        public var id: String { source?.id ?? "volair:ungrouped" }
    }
    public struct Branch: Identifiable, Sendable {
        public let item: ReminderItem
        public var children: [ReminderItem]
        public var id: String { item.id }
    }
    public struct Section: Identifiable, Sendable {
        public let section: ReminderSection?
        public let items: [Branch]
        public var id: String { section?.id ?? "volair:unsectioned" }
    }

    public let tree: ReminderTree
    public let groups: [Group]
    public let layouts: [String: ReminderExtras]
    public let entries: [String: ReminderItem]
    private let byList: [String: [ReminderItem]]
    private let children: [String: [ReminderItem]]

    public init(tree: ReminderTree, layouts: [String: ReminderExtras]) {
        self.tree = tree
        self.layouts = layouts
        let index = Dictionary(tree.items.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        entries = index
        let lists = Dictionary(grouping: tree.items, by: { $0.listID ?? "" })
        byList = lists
        var links: [String: [ReminderItem]] = [:]
        for row in tree.items {
            if let list = row.listID, let pid = layouts[list.lowercased()]?.parents?[row.id.lowercased()],
                !pid.isEmpty, let root = index[pid], root.listID == list, root.id != row.id
            {
                links[root.id, default: []].append(row)
            }
        }
        children = links
        var seen = Set<String>()
        var result: [Group] = []
        for group in tree.groups where seen.insert(group.id).inserted {
            let members = tree.lists.filter { $0.groupID == group.id }
            let account = tree.accounts.first { $0.groups.contains(group.id) }
            let reference =
                members.first(where: \.writable)?.id
                ?? tree.lists.first { $0.writable && account?.lists.contains($0.id) == true }?.id
            var name = group.title
            if tree.groups.contains(where: { $0.id != group.id && $0.title == group.title }) || group.title == "未分组" {
                name += " · " + (account?.name ?? "Apple") + " · " + String(group.id.prefix(6))
            }
            result.append(Group(source: group, name: name, lists: members, reference: reference))
        }
        let loose = tree.lists.filter { !seen.contains($0.groupID ?? "") }
        if !loose.isEmpty {
            let writable = loose.filter(\.writable)
            let accounts = tree.accounts.filter { account in writable.contains { account.lists.contains($0.id) } }
            result.append(
                Group(source: nil, name: "未分组", lists: loose, reference: accounts.count == 1 ? writable.first?.id : nil)
            )
        }
        groups = result
    }

    public func item(_ id: String) -> ReminderItem? { entries[id.lowercased()] }
    public func layout(_ list: String) -> ReminderExtras? { layouts[list.lowercased()] }
    public func writable(_ list: String) -> Bool { tree.lists.contains { $0.id == list && $0.writable } }
    public func childItems(_ item: ReminderItem) -> [ReminderItem] { children[item.id] ?? [] }
    public func place(_ row: ReminderItem) -> TaskPlace {
        let list = row.listID ?? ""
        let key = layout(list)?.parents?[row.id.lowercased()] ?? ""
        let parent = key.isEmpty ? nil : item(key)
        if let parent, parent.listID == list && parent.id != row.id {
            return TaskPlace(list: list, section: parent.sectionID, parent: parent.id)
        }
        return TaskPlace(list: list, section: row.sectionID)
    }

    public func sections(_ list: String, completed: Bool = false, query: String = "") -> [Section] {
        let source = byList[list] ?? []
        let raw = source.map { ProjectReminderEntry(item: $0) }
        let ordered = (layout(list)?.arranged(raw) ?? raw).map(\.item)
        let available = tree.sections.filter { $0.listID == list }
        let names = Set(available.map(\.id))
        var buckets: [String: [Branch]] = [:]
        func matches(_ row: ReminderItem) -> Bool {
            query.isEmpty || row.displayTitle.localizedCaseInsensitiveContains(query)
                || (row.notes ?? "").localizedCaseInsensitiveContains(query)
        }
        let pending = Dictionary(grouping: ordered.filter { !$0.completed }, by: { place($0).parent ?? "" })
        for row in ordered where row.completed == completed {
            let location = place(row)
            if !completed && location.parent != nil { continue }
            let section = location.section.flatMap { names.contains($0) ? $0 : nil } ?? ""
            let kids = completed ? [] : (pending[row.id] ?? [])
            let found = matches(row)
            let visible = found ? kids : kids.filter(matches)
            if found || !visible.isEmpty {
                buckets[section, default: []].append(Branch(item: row, children: visible))
            }
        }
        var result = [Section(section: nil, items: buckets[""] ?? [])]
        for section in available {
            let rows = buckets[section.id] ?? []
            if !rows.isEmpty || (!completed && query.isEmpty) { result.append(Section(section: section, items: rows)) }
        }
        return result
    }

    public func siblings(_ row: ReminderItem) -> [ReminderItem] {
        let position = place(row)
        let rows = sections(position.list).first { $0.section?.id == position.section }?.items ?? []
        if let parent = position.parent { return rows.first { $0.id == parent }?.children ?? [] }
        return rows.map(\.item)
    }
    public func indentTarget(_ row: ReminderItem) -> ReminderItem? {
        guard childItems(row).isEmpty, place(row).parent == nil else { return nil }
        let peers = siblings(row)
        guard let index = peers.firstIndex(of: row), index > 0 else { return nil }
        return peers[index - 1]
    }

    public func canPlace(_ row: ReminderItem, at target: TaskPlace) -> Bool {
        let old = place(row)
        guard old != target, !row.completed, item(row.id) == row, writable(old.list), writable(target.list),
            let source = layout(old.list), let destination = layout(target.list),
            source.parents?[row.id.lowercased()] != nil, source.version != nil, destination.version != nil
        else { return false }
        if old.list != target.list {
            guard childItems(row).isEmpty,
                tree.accounts.contains(where: { $0.lists.contains(old.list) && $0.lists.contains(target.list) })
            else { return false }
        }
        if let section = target.section,
            !tree.sections.contains(where: { $0.id == section && $0.listID == target.list })
        {
            return false
        }
        if !tree.sectionsFresh && tree.sections.contains(where: { $0.listID == old.list || $0.listID == target.list }) {
            return false
        }
        if old.parent != nil && !source.canParent { return false }
        if let pid = target.parent {
            guard let parent = item(pid), parent.listID == target.list, !parent.completed, parent.id != row.id,
                destination.canParent, destination.parents?[pid.lowercased()] == "", childItems(row).isEmpty,
                parent.sectionID == target.section
            else { return false }
        } else if (target.section != nil || old.section != nil) && !tree.sectionsFresh {
            return false
        }
        return true
    }
}
