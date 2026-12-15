// [INPUT]: 清单节点、可写权限、聚焦路径、原生层级及图片。
// [OUTPUT]: 常驻层级图标、标题旁的计数、树枝锚点、按行新增、完成反馈及整枝拖放。
// [POS]: TaskTreeView 行渲染。仅从操作入口提交修改。见 Vorsmate/AGENTS.md。
import SwiftUI
import VorsmateCore
import VorsmateSystem

extension TaskTreeView {
    func heading(
        _ node: TaskNode, _ title: String, icon symbol: String, count: Int?, rename: TaskCatalogEdit?, add: DraftKind?
    ) -> some View {
        let current = route == node
        let editing = renaming(node)
        return HStack(alignment: .top, spacing: 6) {
            Button {
                toggle(node)
            } label: {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(count == nil ? Color.secondary : Color.primary)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .taskMarker(node)
            .disabled(filtering || draft != nil)
            .accessibilityLabel((isOpen(node) ? "收起" : "展开") + title)
            .accessibilityValue(count.map { history ? "\($0) 项已完成" : "\($0) 项未完成" } ?? "")
            if editing {
                editor
            } else {
                let writable = canEdit && rename != nil
                let edit = { if writable, let rename { begin(.catalog(rename), node) } }
                let open = { navigate(node) }
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    if current { breadcrumb.font(.system(size: 15)) }
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(title)
                            .font(.system(size: count == nil && !current ? 15 : 16, weight: .semibold))
                            .foregroundStyle(count == nil && !current ? Color.secondary : Color.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let count {
                            Text(count.formatted())
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .fixedSize().padding(.leading, 7)
                                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(count)))
                                .accessibilityHidden(true)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 24, alignment: .leading)
                    .layoutPriority(1)
                    .contentShape(Rectangle())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityAction(named: "进入", open)
                    .accessibilityIdentifier("tasks.branch.\(title)")
                    .focusable().focused($keyTarget, equals: node)
                    .taskClicks(single: edit, double: open)
                    .onKeyPress(.return, phases: .down) { key in
                        if key.modifiers.contains(.command) || !writable { open() } else { edit() }
                        return .handled
                    }
                    .onKeyPress(phases: .down) { key in
                        guard key.modifiers.contains(.command), key.characters == "v", canEdit, !filtering,
                            case .new(let target) = add
                        else { return .ignored }
                        paste(target)
                        return .handled
                    }
                    .help(writable ? "单击编辑，双击进入" : "双击进入")
                }.frame(maxWidth: .infinity, alignment: .leading)
                if canEdit, let add {
                    let label =
                        switch node {
                        case .group: "在\(title)新建列表"
                        case .list, .section: "在\(title)添加待办"
                        case .item: "添加子任务"
                        }
                    addButton(node, label) { begin(add, node) }
                } else if case .list(let id) = node, !outline.writable(id) {
                    Image(systemName: "lock").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        .frame(width: 24, height: 24).accessibilityLabel("只读")
                }
                if showsTools(on: node) { tools }
            }
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { over in trackHover(over, node: node) }
    }

    private func addButton(_ node: TaskNode, _ label: String, action: @escaping () -> Void) -> some View {
        let visible = (hovered ?? addFocus ?? keyTarget) == node && !drag.active
        return icon("plus", label, perform: action)
            .accessibilityIdentifier("tasks.add.\(node.identifier)")
            .focused($addFocus, equals: node)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
    }

    private func trackHover(_ over: Bool, node: TaskNode) {
        if over { hovered = node } else if hovered == node { hovered = nil }
    }

    func children(of item: ReminderItem) -> [ReminderItem] {
        outline.sections(item.listID ?? "").flatMap(\.items).first { $0.id == item.id }?.children ?? []
    }

    func taskBranch(_ branch: Branch) -> some View {
        let node = TaskNode.item(branch.id)
        return VStack(alignment: .leading, spacing: 1) {
            taskRow(branch.item, child: false, hasChildren: !branch.children.isEmpty)
            if isOpen(node) {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(branch.children) { child in taskRow(child, child: true) }
                    inputRow(node)
                }
                .taskChildren(of: node)
            }
        }
        .taskDropFill(drag.mark, node)
    }

    func taskRow(_ item: ReminderItem, child: Bool, hasChildren: Bool = false) -> some View {
        let node = TaskNode.item(item.id)
        let metadata = outline.layout(item.listID ?? "")
        let writable = outline.writable(item.listID ?? "")
        let pending = finishing == item.id
        let done = pending || item.completed
        let images = metadata?.images?[item.id.lowercased()] ?? []
        let editing = renaming(node)
        let row = HStack(alignment: .top, spacing: 6) {
            Button {
                complete(item)
            } label: {
                Circle()
                    .strokeBorder(done ? Color.accentColor : Color.secondary, lineWidth: 1.25)
                    .background(Circle().fill(done ? Color.accentColor : Color.clear))
                    .frame(width: 16, height: 16)
                    .animation(reduceMotion ? nil : PanelMotion.selection, value: done)
            }
            .buttonStyle(PanelBorderlessButtonStyle(iconOnly: true))
            .frame(width: 24).taskMarker(node).padding(.top, 3)
            .disabled(!writable || model.mutating || draft != nil)
            .accessibilityIdentifier("tasks.complete.\(item.id)")
            .accessibilityLabel((item.completed ? "恢复 " : "完成 ") + item.displayTitle)
            .accessibilityValue(pending ? "正在保存" : "")
            if editing {
                editor
            } else {
                taskLabel(item, writable: writable, done: done)
                if !images.isEmpty {
                    TaskPictures(
                        model: model, item: item, ids: images,
                        removable: writable && !history && metadata?.canRemove == true)
                }
                if hasChildren {
                    icon("list.bullet.indent", isOpen(node) ? "收起子任务" : "展开子任务") { toggle(node) }
                        .foregroundStyle(isOpen(node) ? Color.primary : Color.secondary)
                        .padding(.top, 3).disabled(filtering)
                }
                if !child && canEdit && writable && metadata?.canParent == true {
                    addButton(node, "添加子任务") { addChild(item) }.padding(.top, 3)
                }
            }
        }
        .onHover { over in trackHover(over, node: node) }
        .modifier(TaskRowHover(completing: pending))
        .opacity(pending && fading ? 0 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: fading)
        .contextMenu { if !editing && draft == nil { taskMenu(item) } }
        .overlay(alignment: .top) {
            if case .beside(let anchor, let after) = drag.mark, anchor.id == item.id {
                VStack(spacing: 0) {
                    if after { Spacer(minLength: 0) }
                    Rectangle().fill(Color.accentColor).frame(height: 2)
                    if !after { Spacer(minLength: 0) }
                }.allowsHitTesting(false)
            }
        }
        return row.modifier(TaskLanding(delegate: dropZone(node, anchor: item)))
    }

    @ViewBuilder private func taskLabel(_ item: ReminderItem, writable: Bool, done: Bool) -> some View {
        let editable = writable && canEdit
        let node = TaskNode.item(item.id)
        let title = Text(item.displayTitle).font(.system(size: 15, weight: .regular))
        let label = title.foregroundStyle(done ? Color.secondary : Color.primary)
            .overlay(alignment: .leading) {
                title.strikethrough(true, color: .accentColor).foregroundStyle(.clear)
                    .mask(alignment: .leading) { Rectangle().scaleEffect(x: done ? 1 : 0, y: 1, anchor: .leading) }
                    .accessibilityHidden(true)
                    .animation(reduceMotion ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.26), value: done)
            }
            .multilineTextAlignment(.leading).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
            .contentShape(Rectangle())
            .focusable().focused($keyTarget, equals: node)
            .taskClicks(single: { if editable { begin(.item(item), node) } }, double: { navigate(node) })
            .help(editable ? "单击编辑，双击查看详情" : "双击查看详情")
            .accessibilityLabel(item.displayTitle)
            .accessibilityIdentifier("tasks.edit.\(item.id)")
            .accessibilityAction(named: "查看详情") { navigate(node) }
            .onKeyPress(phases: .down) { key in taskKey(key, item) }
        if editable && !filtering && draft == nil && outline.layout(item.listID ?? "")?.version != nil {
            label.onDrag { drag.start(item) }
        } else {
            label
        }
    }

    func complete(_ item: ReminderItem) {
        guard model.active, !model.mutating, finishing == nil else { return }
        finishing = item.id
        let animate = !reduceMotion && !item.completed
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(260))
        model.completeItem(
            item,
            beforeRemoving: {
                if animate {
                    try? await Task.sleep(until: deadline, clock: .continuous)
                    fading = true
                    try? await Task.sleep(for: .milliseconds(160))
                }
            },
            onFinished: {
                finishing = nil
                fading = false
            })
    }

    func dropZone(_ node: TaskNode, place: TaskPlace? = nil, anchor: ReminderItem? = nil) -> TaskDropZone {
        TaskDropZone(
            session: drag, node: node,
            destination: { row, fraction in
                guard canEdit, !filtering, draft == nil, outline.item(row.id) == row else { return nil }
                if let anchor {
                    guard row.id != anchor.id, !anchor.completed else { return nil }
                    if fraction < 0.25 || fraction > 0.75 || outline.place(anchor).parent != nil,
                        outline.place(row) == outline.place(anchor),
                        outline.layout(anchor.listID ?? "")?.canMove == true
                    {
                        return .beside(anchor, after: fraction > 0.5)
                    }
                    var to = outline.place(anchor)
                    to.parent = anchor.id
                    if outline.canPlace(row, at: to) { return .inside(node, to) }
                } else if let place, outline.canPlace(row, at: place) {
                    return .inside(node, place)
                }
                return nil
            },
            perform: { source, goal in
                switch goal {
                case .inside(let target, let place):
                    model.place(source, at: place, onSaved: { closed.remove(target) })
                case .beside(let anchor, let after):
                    model.order(source, beside: anchor, after: after)
                }
            })
    }
}

extension TaskNode {
    var identifier: String {
        switch self {
        case .group(let id), .list(let id), .section(_, let id), .item(let id): id
        }
    }
}

private struct TaskRowHover: ViewModifier {
    let completing: Bool
    @State private var hovering = false
    func body(content: Content) -> some View {
        content.background {
            if hovering && !completing { RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.045)) }
        }.onHover { hovering = $0 }
    }
}
