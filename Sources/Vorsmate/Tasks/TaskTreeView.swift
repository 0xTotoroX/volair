// [INPUT]: 当前目录和手动操作，来自面板的编辑保护。
// [OUTPUT]: 带首行工具、逐层路径、搜索和原生行操作的连续待办树。
// [POS]: 直接复用菜单栏卡片的滚动和布局，不另外建立窗口。见 Vorsmate/AGENTS.md。
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct TaskTreeView: View {
    typealias Group = TaskOutline.Group
    typealias Branch = TaskOutline.Branch
    enum DraftKind {
        case item(ReminderItem)
        case new(TaskPlace)
        case catalog(TaskCatalogEdit)
    }
    struct Draft: Identifiable {
        let id = UUID()
        var node: TaskNode
        var text: String
        var kind: DraftKind
        var notice: String?
    }
    @ObservedObject var model: TasksModel
    let outline: TaskOutline
    let protectInteraction: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @StateObject var drag = TaskDragSession()
    @State var route: TaskNode?
    @State var closed: Set<TaskNode> = []
    @State var draft: Draft?
    @State var hovered: TaskNode?
    @State var history = false
    @State var savedClosed: Set<TaskNode> = []
    @State var query = ""
    @State var searching = false
    @State var finishing: String?
    @State var fading = false
    @State var cut: (item: ReminderItem, count: Int, place: TaskPlace)?
    @State var confirmRemoval = false
    @State var message: String?
    @State private var detailDirty = false
    @State private var confirmDiscard = false
    @State private var destination: TaskNode?
    @FocusState var searchFocus: Bool
    @FocusState var keyTarget: TaskNode?
    @FocusState var addFocus: TaskNode?
    @State var pendingFocus: TaskNode?

    var canEdit: Bool { !history && !model.mutating && finishing == nil && draft == nil }
    var filtering: Bool { !query.isEmpty }
    var hasInteraction: Bool { draft != nil || searchFocus || drag.active || confirmRemoval || detail != nil }
    var detail: ReminderItem? {
        if case .item(let id) = route { return outline.item(id) }
        return nil
    }

    var path: [(TaskNode, String)] {
        guard let route else { return [] }
        var result: [(TaskNode, String)] = []
        var listID: String?
        var sectionID: String?
        switch route {
        case .group(let id): return outline.groups.filter { $0.id == id }.map { (route, $0.name) }
        case .list(let list): listID = list
        case .section(let list, let section):
            listID = list
            sectionID = section
        case .item(let id):
            guard let item = outline.item(id) else { return [] }
            let place = outline.place(item)
            listID = place.list
            sectionID = place.section
        }
        guard let listID, let list = outline.tree.lists.first(where: { $0.id == listID }) else { return [] }
        if let group = outline.groups.first(where: { $0.source != nil && $0.lists.contains(list) }) {
            result.append((.group(group.id), group.name))
        }
        result.append((.list(list.id), list.title))
        if let sid = sectionID,
            let section = outline.tree.sections.first(where: { $0.id == sid && $0.listID == listID })
        {
            result.append((.section(listID, sid), section.title))
        }
        return result
    }

    private var selection: TaskNode? { path.isEmpty ? nil : route }
    private var branches: Set<TaskNode> {
        var nodes = Set(outline.groups.map { TaskNode.group($0.id) })
        for list in outline.tree.lists {
            nodes.insert(.list(list.id))
            for section in outline.sections(list.id, completed: history) {
                if let sec = section.section { nodes.insert(.section(list.id, sec.id)) }
                for branch in section.items where !branch.children.isEmpty { nodes.insert(.item(branch.id)) }
            }
        }
        return nodes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if searching || detail != nil { toolbar }
            if let message { PanelInlineNotice(text: message, symbol: "exclamationmark.triangle", isError: true) }
            if let detail {
                TaskDetailCard(
                    model: model, item: detail, readonly: !outline.writable(detail.listID ?? "") || history,
                    dirty: $detailDirty,
                    back: {
                        detailDirty = false
                        back()
                    }
                )
                .id(detail.id)
                if !detail.completed, outline.place(detail).parent == nil {
                    ForEach(children(of: detail)) { taskRow($0, child: true) }
                    inputRow(.item(detail.id))
                }
            } else {
                contents
            }
        }
        .taskGuides()
        .animation(reduceMotion ? nil : PanelMotion.disclosure, value: closed)
        .onKeyPress(phases: .down) { key in
            guard draft == nil, detail == nil, !searchFocus, key.modifiers.contains(.command),
                key.characters.lowercased() == "z"
            else { return .ignored }
            if key.modifiers.contains(.shift) { model.redo() } else { undo() }
            return .handled
        }
        .onChange(of: model.mutating) { _, busy in
            if !busy, let pendingFocus {
                if draft == nil && model.actionError == nil { keyTarget = pendingFocus }
                self.pendingFocus = nil
            }
        }
        .onChange(of: draft?.id) { _, new in
            if new == nil { hovered = nil }
        }
        .onChange(of: hasInteraction, initial: true) { _, new in protectInteraction(new) }
        .onDisappear {
            drag.finish()
            protectInteraction(false)
        }
        .onKeyPress(.escape) {
            if model.mutating {
                return .handled
            } else if draft != nil {
                draft = nil
            } else if searching {
                searching = false
                query = ""
            } else if selection != nil {
                back()
            } else if history {
                switchHistory()
            } else {
                return .ignored
            }
            return .handled
        }
        .confirmationDialog("放弃对这条待办的修改？", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("放弃修改", role: .destructive) {
                detailDirty = false
                navigate(destination)
            }
            Button("继续编辑", role: .cancel) {}
        }
        .confirmationDialog("撤销新增会从 Apple 提醒事项删除这条待办。", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("撤销新增", role: .destructive) { model.undo(confirmRemoval: true) }
            Button("取消", role: .cancel) {}
        }
    }

    private func switchHistory() {
        let previous = closed
        closed = savedClosed
        savedClosed = previous
        history.toggle()
    }

    // 总览只在第一个可见群组旁放工具，聚焦后跟随路径末项。搜索时让输入框独占一行。
    func showsTools(on node: TaskNode) -> Bool {
        guard !searching, detail == nil else { return false }
        if let selection { return node == selection }
        guard case .group(let id) = node else { return false }
        return outline.groups.first { group in
            !history || group.lists.contains(where: hasItems)
        }?.id == id
    }

    var tools: some View {
        HStack(spacing: 4) {
            icon("magnifyingglass", "搜索待办") {
                searching = true
                searchFocus = true
            }
            let collapsed = !closed.isEmpty
            icon(
                collapsed ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                collapsed ? "全部展开" : "全部收起"
            ) {
                closed = collapsed ? [] : branches
            }
            icon(history ? "arrow.uturn.backward" : "checklist.checked", history ? "返回待办" : "已完成") {
                switchHistory()
            }
        }
        .fixedSize()
        .disabled(draft != nil || model.mutating)
        .contextMenu { historyMenu }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            if searching {
                TextField("搜索待办和备注", text: $query).textFieldStyle(.plain).focused($searchFocus).onExitCommand {
                    query = ""
                    searching = false
                }
                icon("xmark", "关闭搜索") {
                    query = ""
                    searching = false
                }
            } else {
                breadcrumb
                Spacer(minLength: 0)
                icon("arrow.uturn.backward", "返回") { back() }
            }
        }
        .disabled(draft != nil || model.mutating)
        .contextMenu { historyMenu }
    }

    private var emptyScope: some View {
        HStack {
            if !searching && selection != nil { icon("arrow.backward", "返回上一级") { back() } }
            empty
            Spacer(minLength: 0)
            if !searching { tools }
        }
    }

    @ViewBuilder var breadcrumb: some View {
        let trail = detail == nil ? Array(path.dropLast()) : path
        HStack(spacing: 0) {
            Button("./") { navigate(nil) }.buttonStyle(.plain).help("返回总览").accessibilityLabel("返回总览")
            if !trail.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        ForEach(trail.indices, id: \.self) { i in
                            Button(trail[i].1) { navigate(trail[i].0) }.buttonStyle(.plain)
                            if detail == nil || i + 1 < trail.count { Text("/") }
                        }
                    }.fixedSize(horizontal: true, vertical: false)
                    HStack(spacing: 0) {
                        Menu {
                            ForEach(trail.indices, id: \.self) { i in Button(trail[i].1) { navigate(trail[i].0) } }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        if detail == nil { Text("/") }
                    }
                }
            }
        }.foregroundStyle(.secondary).lineLimit(1)
    }

    func icon(_ symbol: String, _ label: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Image(systemName: symbol) }
            .buttonStyle(PanelBorderlessButtonStyle(iconOnly: true)).accessibilityLabel(label).help(label)
    }

    @ViewBuilder private var contents: some View {
        switch selection {
        case .section(let list, let sid):
            if let source = outline.tree.lists.first(where: { $0.id == list }),
                let section = outline.sections(list, completed: history, query: query).first(where: {
                    $0.section?.id == sid
                })
            {
                sectionBlock(source, section)
            } else {
                emptyScope
            }
        case .list(let id):
            if let list = outline.tree.lists.first(where: { $0.id == id }) { listBlock(list) }
        case .group(let id):
            if let group = outline.groups.first(where: { $0.id == id }) { groupBlock(group) }
        default:
            ForEach(outline.groups) { group in groupBlock(group) }
            if (history || filtering) && !outline.tree.lists.contains(where: { hasItems($0) }) { emptyScope }
        }
    }

    private var empty: some View {
        Text(filtering ? "没有匹配的待办" : history ? "暂无已完成待办" : "暂无待办").font(.callout).foregroundStyle(.secondary)
    }

    private func hasItems(_ list: ReminderList) -> Bool {
        outline.sections(list.id, completed: history, query: query).contains { !$0.items.isEmpty }
    }
    func isOpen(_ node: TaskNode) -> Bool { filtering || !closed.contains(node) }
    func toggle(_ node: TaskNode) {
        guard draft == nil else { return }
        if closed.contains(node) { closed.remove(node) } else { closed.insert(node) }
    }
    func navigate(_ node: TaskNode?) {
        guard draft == nil else { return }
        if detailDirty, detail != nil {
            destination = node
            confirmDiscard = true
            return
        }
        detailDirty = false
        if let node { closed.remove(node) }
        route = node
        message = nil
        searching = false
        query = ""
    }
    func back() { navigate(detail != nil ? path.last?.0 : path.dropLast().last?.0) }

    @ViewBuilder private func groupBlock(_ group: Group) -> some View {
        let node = TaskNode.group(group.id)
        let lists = group.lists.filter { !history && !filtering || hasItems($0) }
        if !lists.isEmpty || !history && !filtering || route == node {
            VStack(alignment: .leading, spacing: 3) {
                let reference = group.reference
                let rename = group.source.flatMap { g in
                    reference.map { TaskCatalogEdit(.renameGroup, list: $0, group: g.id, original: g.title, title: "") }
                }
                let insert = reference.map {
                    TaskCatalogEdit(.createList, list: $0, group: group.source?.id, title: "")
                }
                heading(
                    node, group.name, icon: isOpen(node) ? "folder.fill" : "folder", count: nil,
                    rename: model.supportsGroupRename ? rename : nil,
                    add: model.supportsCatalog ? insert.map { .catalog($0) } : nil
                )
                .contextMenu {
                    if canEdit && model.supportsCatalog, let insert { Button("新建列表") { begin(.catalog(insert), node) } }
                    if canEdit && model.supportsGroupRename, let rename {
                        Button("重新命名") { begin(.catalog(rename), node) }
                    }
                    historyMenu
                }
                if isOpen(node) {
                    VStack(alignment: .leading, spacing: 6) {
                        inputRow(node)
                        ForEach(lists) { list in listBlock(list) }
                        if lists.isEmpty && route == node && draft == nil { empty }
                    }.taskChildren(of: node)
                }
            }
        }
    }

    private func listBlock(_ list: ReminderList) -> some View {
        let node = TaskNode.list(list.id)
        let sections = outline.sections(list.id, completed: history, query: query)
        let count = sections.reduce(0) { total, section in
            total + section.items.reduce(0) { $0 + 1 + $1.children.count }
        }
        let rename = TaskCatalogEdit(.renameList, list: list.id, original: list.title, title: "")
        let target = TaskPlace(list: list.id)
        return VStack(alignment: .leading, spacing: 1) {
            heading(
                node, list.title, icon: "list.bullet", count: count,
                rename: list.writable && model.supportsCatalog ? rename : nil, add: list.writable ? .new(target) : nil
            )
            .contextMenu {
                if canEdit && list.writable {
                    Button("添加待办") { begin(.new(target), node) }
                    if model.supportsCatalog {
                        Button("新建分区") {
                            begin(.catalog(TaskCatalogEdit(.createSection, list: list.id, title: "")), node)
                        }
                        Button("重新命名") { begin(.catalog(rename), node) }
                    }
                    pasteButton(target)
                }
                historyMenu
            }
            .onDrop(of: [TaskDragSession.typeID], delegate: dropZone(node, place: target))
            if isOpen(node) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(sections) { section in sectionBlock(list, section) }
                    if sectionDraft(list.id) { inputRow(node) }
                    if (history || filtering) && !hasItems(list) { empty }
                }.taskChildren(of: node)
            }
        }.taskDropFill(drag.mark, node)
    }

    private func sectionDraft(_ id: String) -> Bool {
        if case .catalog(let edit) = draft?.kind { return edit.action == .createSection && edit.listID == id }
        return false
    }
    @ViewBuilder private func sectionBlock(_ list: ReminderList, _ block: TaskOutline.Section) -> some View {
        let node = block.section.map { TaskNode.section(list.id, $0.id) } ?? .list(list.id)
        let place = TaskPlace(list: list.id, section: block.section?.id)
        if !block.items.isEmpty || block.section != nil || draft?.node == node {
            VStack(alignment: .leading, spacing: 2) {
                if let section = block.section {
                    let rename = TaskCatalogEdit(
                        .renameSection, list: list.id, section: section.id, original: section.title, title: "")
                    heading(
                        node, section.title, icon: "rectangle.split.1x2", count: nil,
                        rename: list.writable && model.supportsCatalog ? rename : nil,
                        add: list.writable && outline.tree.sectionsFresh ? .new(place) : nil
                    )
                    .onDrop(of: [TaskDragSession.typeID], delegate: dropZone(node, place: place))
                    .contextMenu {
                        if canEdit && list.writable && model.supportsCatalog {
                            Button("重新命名") { begin(.catalog(rename), node) }
                        }
                        if list.writable && outline.tree.sectionsFresh { pasteButton(place) }
                        historyMenu
                    }
                }
                if isOpen(node) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(block.items) { branch in taskBranch(branch) }
                        if !sectionDraft(list.id) { inputRow(node) }
                    }.taskChildren(of: block.section == nil ? nil : node)
                }
            }
            .taskDropFill(block.section == nil ? nil : drag.mark, node)
        }
    }
}
