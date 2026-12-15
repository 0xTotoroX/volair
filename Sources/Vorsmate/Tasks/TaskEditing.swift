// [INPUT]: 当前原生清单节点、编辑快照、Apple 清单能力和显式剪贴板操作。
// [OUTPUT]: 行内编辑、连续录入、光标层级、剪切粘贴及原生快捷菜单。
// [POS]: TaskTreeView 编辑入口，输入框内的系统文字快捷键不被清单拦截。见 Vorsmate/AGENTS.md。
import SwiftUI
import VorsmateCore
import VorsmateSystem

extension TaskTreeView {
    func begin(_ kind: DraftKind, _ node: TaskNode) {
        guard draft == nil, canEdit else { return }
        var text = ""
        switch kind {
        case .item(let item): text = item.displayTitle
        case .catalog(let edit): text = edit.original ?? ""
        case .new: break
        }
        closed.remove(node)
        message = nil
        draft = Draft(node: node, text: text, kind: kind)
    }
    func renaming(_ node: TaskNode) -> Bool {
        guard let draft, draft.node == node else { return false }
        switch draft.kind {
        case .item: return true
        case .catalog(let action): return action.original != nil
        case .new: return false
        }
    }
    @ViewBuilder func inputRow(_ node: TaskNode) -> some View {
        if draft?.node == node && !renaming(node) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "plus").font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 26).taskMarker(nil).accessibilityHidden(true)
                editor
            }
        }
    }
    func addChild(_ parent: ReminderItem) {
        var target = outline.place(parent)
        target.parent = parent.id
        begin(.new(target), .item(parent.id))
    }
    @ViewBuilder var editor: some View {
        if let current = draft {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 3) {
                    TaskInput(
                        text: Binding(get: { draft?.text ?? "" }, set: { draft?.text = $0 }), label: prompt(current),
                        busy: model.mutating, selectTitle: renaming(current.node), adjust: adjust,
                        save: { submit(finish: $0) }, cancel: { draft = nil }
                    )
                    .frame(minHeight: 26)
                    .id(current.id)
                    icon("checkmark", "保存") { submit(finish: true) }.accessibilityIdentifier("tasks.save").disabled(
                        model.mutating || current.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    icon("xmark", "取消") { draft = nil }.accessibilityIdentifier("tasks.cancel").disabled(model.mutating)
                }
                if let notice = current.notice {
                    Text(notice).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
    private func prompt(_ draft: Draft) -> String {
        switch draft.kind {
        case .catalog(let edit):
            if edit.original != nil { return "重新命名" }
            return edit.action == .createList ? "新列表" : "新分区"
        case .new(let location): return location.parent == nil ? "记一条待办…" : "添加子任务…"
        case .item: return "待办标题"
        }
    }
    private func submit(finish: Bool) {
        guard let current = draft, !model.mutating else { return }
        let text = current.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            if case .new = current.kind { draft = nil }
            return
        }
        let close: @MainActor () -> Void = { if draft?.id == current.id && draft?.text == current.text { draft = nil } }
        switch current.kind {
        case .new(let place):
            if text.hasPrefix("## "), place.parent == nil, place.section == nil, model.supportsCatalog {
                let value = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                guard !value.isEmpty else { return }
                model.catalog(TaskCatalogEdit(.createSection, list: place.list, title: value), onSaved: close)
            } else {
                model.add(title: text, to: place) {
                    close()
                    if !finish && draft == nil { draft = Draft(node: current.node, text: "", kind: .new(place)) }
                }
            }
        case .item(let original):
            guard let live = model.outline.item(original.id), live.listID == original.listID else {
                draft?.notice = "待办已移走，请核对。"
                return
            }
            if text == original.displayTitle || text == live.displayTitle {
                close()
                return
            }
            if live != original {
                draft?.kind = .item(live)
                draft?.notice = "待办已变化。最新标题为「\(live.displayTitle)」，再次保存将采用你的修改。"
                return
            }
            model.renameItem(original, to: text, onSaved: close)
        case .catalog(let edit):
            if text == edit.original {
                close()
                return
            }
            model.catalog(
                TaskCatalogEdit(
                    edit.action, list: edit.listID, group: edit.group, section: edit.section, original: edit.original,
                    title: text), onSaved: close)
        }
    }
    private func adjust(out: Bool) -> Bool {
        guard var current = draft, !filtering, !model.mutating else { return false }
        switch current.kind {
        case .catalog: return false
        case .item(let original):
            guard model.outline.item(original.id) == original else {
                draft?.notice = "待办已变化，请核对后再调整。"
                return true
            }
            let title = current.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return true }
            return changeLevel(original, out: out, title: title) {
                if draft?.id == current.id { draft = nil }
            }
        case .new(var place):
            guard detail == nil, outline.layout(place.list)?.canParent == true else { return false }
            if out {
                guard place.parent != nil else { return false }
                place.parent = nil
                current.node = place.section.map { .section(place.list, $0) } ?? .list(place.list)
            } else {
                guard place.parent == nil,
                    let previous = outline.sections(place.list).first(where: { $0.section?.id == place.section })?.items
                        .last
                else { return false }
                place.parent = previous.id
                current.node = .item(previous.id)
            }
            closed.remove(current.node)
            current.kind = .new(place)
            draft = current
            return true
        }
    }

    @discardableResult
    func changeLevel(_ row: ReminderItem, out: Bool, title: String? = nil, done: @escaping @MainActor () -> Void = {})
        -> Bool
    {
        var target = outline.place(row)
        if out {
            guard target.parent != nil else { return false }
            target.parent = nil
        } else {
            guard let previous = outline.indentTarget(row) else { return false }
            target.parent = previous.id
        }
        guard outline.canPlace(row, at: target) else { return false }
        let place = target
        model.place(row, at: place, title: title) {
            if let parent = place.parent { closed.remove(.item(parent)) }
            pendingFocus = .item(row.id)
            done()
        }
        return true
    }

    private func copy(_ item: ReminderItem, move: Bool) {
        let board = NSPasteboard.general
        board.clearContents()
        let text = [item.displayTitle, item.notes ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
        guard board.setString(text, forType: .string) else {
            cut = nil
            message = "未能写入剪贴板。"
            return
        }
        cut = move ? (item, board.changeCount, outline.place(item)) : nil
    }

    func paste(_ target: TaskPlace) {
        guard canEdit, !filtering, draft == nil else { return }
        let board = NSPasteboard.general
        if let pending = cut, pending.count == board.changeCount {
            guard outline.item(pending.item.id) == pending.item, outline.place(pending.item) == pending.place else {
                message = "待办已变化，请重新剪切。"
                cut = nil
                return
            }
            model.place(pending.item, at: target) {
                cut = nil
                if let pid = target.parent { closed.remove(.item(pid)) }
            }
            return
        }
        cut = nil
        guard let text = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else {
            message = "请先复制待办或文字。"
            return
        }
        let parts = text.split(maxSplits: 1, whereSeparator: \.isNewline)
        guard let title = parts.first else { return }
        model.add(title: String(title), notes: parts.count == 2 ? String(parts[1]) : "", to: target) {
            if let pid = target.parent { closed.remove(.item(pid)) }
        }
    }
    @ViewBuilder func pasteButton(_ target: TaskPlace) -> some View {
        if canEdit && !filtering {
            Button("粘贴") { paste(target) }
        }
    }

    func undo() {
        if model.undoRequiresDeletion { confirmRemoval = true } else { model.undo() }
    }

    @ViewBuilder var historyMenu: some View {
        Divider()
        Button("撤销") { undo() }.disabled(!model.canUndo || draft != nil)
        Button("重做") { model.redo() }.disabled(!model.canRedo || draft != nil)
    }

    @ViewBuilder func taskMenu(_ item: ReminderItem) -> some View {
        let place = outline.place(item)
        let layout = outline.layout(place.list)
        let writable = outline.writable(place.list)
        Button("查看详情") { navigate(.item(item.id)) }
        if writable && canEdit { Button("编辑标题") { begin(.item(item), .item(item.id)) } }
        Button("复制") { copy(item, move: false) }
        if writable && canEdit {
            if !filtering {
                Button("剪切") { copy(item, move: true) }
                pasteButton(place)
                if place.parent == nil && layout?.canParent == true {
                    Button("粘贴为子任务") {
                        var target = place
                        target.parent = item.id
                        paste(target)
                    }
                    Button("添加子任务") { addChild(item) }
                }
                Button("复制为新待办") { model.add(title: item.displayTitle, notes: item.notes ?? "", to: place) }
            }
            if let metadata = layout, metadata.canAdd, let images = metadata.images?[item.id.lowercased()] {
                Button("粘贴图片") { model.pasteImage(to: item, expected: images) }
            }
            if !filtering && (layout?.canMove == true || layout?.canParent == true) {
                let peers = outline.siblings(item)
                if let index = peers.firstIndex(of: item) {
                    if layout?.canMove == true {
                        if index > 0 { Button("上移待办") { model.order(item, beside: peers[index - 1], after: false) } }
                        if index + 1 < peers.count {
                            Button("下移待办") { model.order(item, beside: peers[index + 1], after: true) }
                        }
                    }
                    if layout?.canParent == true {
                        if place.parent != nil {
                            Button("提升一级") { changeLevel(item, out: true) }
                        } else if outline.indentTarget(item) != nil {
                            Button("缩进为子任务") { changeLevel(item, out: false) }
                        }
                    }
                }
            }
        }
        if writable && draft == nil && !model.mutating { Button(item.completed ? "恢复待办" : "完成待办") { complete(item) } }
        historyMenu
    }

    func taskKey(_ key: KeyPress, _ item: ReminderItem) -> KeyPress.Result {
        if draft != nil || model.mutating || searchFocus { return .ignored }
        let place = outline.place(item)
        let editable = canEdit && outline.writable(place.list)
        let cmd = key.modifiers.contains(.command)
        if key.key == .return {
            if cmd || !editable { navigate(.item(item.id)) } else { begin(.item(item), .item(item.id)) }
        } else if cmd && key.characters.lowercased() == "z" {
            if key.modifiers.contains(.shift) { model.redo() } else { undo() }
        } else if cmd && key.characters == "c" {
            copy(item, move: false)
        } else if cmd && key.characters == "x" && editable && !filtering {
            copy(item, move: true)
        } else if cmd && key.characters == "v" && editable && !filtering {
            let board = NSPasteboard.general
            if board.availableType(from: [.png, .tiff]) != nil, board.string(forType: .string) == nil,
                let metadata = outline.layout(place.list), metadata.canAdd,
                let images = metadata.images?[item.id.lowercased()]
            {
                model.pasteImage(to: item, expected: images)
            } else {
                paste(place)
            }
        } else if key.key == .tab && editable && !filtering {
            if !changeLevel(item, out: key.modifiers.contains(.shift)) { return .ignored }
        } else if key.modifiers.contains(.option) && (key.key == .upArrow || key.key == .downArrow) && editable
            && !filtering && outline.layout(place.list)?.canMove == true
        {
            let peers = outline.siblings(item)
            guard let i = peers.firstIndex(of: item) else { return .ignored }
            let down = key.key == .downArrow
            let next = i + (down ? 1 : -1)
            guard peers.indices.contains(next) else { return .ignored }
            model.order(item, beside: peers[next], after: down)
        } else {
            return .ignored
        }
        return .handled
    }
}

struct TaskDetailCard: View {
    @ObservedObject var model: TasksModel
    let item: ReminderItem
    let readonly: Bool
    @Binding var dirty: Bool
    let back: @MainActor () -> Void
    @State private var original: ReminderItem
    @State private var title: String
    @State private var notes: String

    init(
        model: TasksModel, item: ReminderItem, readonly: Bool, dirty: Binding<Bool>,
        back: @escaping @MainActor () -> Void
    ) {
        self.model = model
        self.item = item
        self.readonly = readonly
        self.back = back
        _dirty = dirty
        _original = State(initialValue: item)
        _title = State(initialValue: item.displayTitle)
        _notes = State(initialValue: item.notes ?? "")
    }
    var body: some View {
        PanelInlineCard {
            VStack(alignment: .leading, spacing: 10) {
                TextField("待办标题", text: $title, axis: .vertical).font(.system(size: 16, weight: .semibold))
                    .textFieldStyle(.plain).disabled(readonly || model.mutating)
                Divider()
                TextField("备注", text: $notes, axis: .vertical).textFieldStyle(.plain)
                    .lineLimit(2...8).disabled(readonly || model.mutating)
                if let due = item.due { Label(due, systemImage: "calendar").font(.callout).foregroundStyle(.secondary) }
                if let priority = item.priority, priority > 0 {
                    Label("优先级 \(priority)", systemImage: "flag").font(.callout).foregroundStyle(.secondary)
                }
                if let images = model.nativeLists[item.listID?.lowercased() ?? ""]?.images?[item.id.lowercased()],
                    !images.isEmpty
                {
                    TaskPictures(model: model, item: item, ids: images, removable: !readonly)
                }
                if item != original {
                    PanelInlineNotice(text: "待办已在别处更新，请返回核对。", symbol: "exclamationmark.triangle", isError: true)
                }
                if !readonly {
                    HStack {
                        Spacer()
                        Button("取消", action: back)
                        Button("保存") { model.editItem(original, title: title, notes: notes, onSaved: back) }
                            .disabled(
                                model.mutating || item != original
                                    || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }.buttonStyle(PanelCommandButtonStyle())
                }
            }
        }
        .onChange(of: title != original.displayTitle || notes != (original.notes ?? ""), initial: true) { _, changed in
            dirty = changed
        }
    }
}
