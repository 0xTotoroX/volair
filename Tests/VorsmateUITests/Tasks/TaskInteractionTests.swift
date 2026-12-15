// [INPUT]: 测试模式清单、原生输入、拖动会话和面板承载。
// [OUTPUT]: 覆盖移动、缩进、完成恢复、撤销、冲突、树枝和真实 SwiftUI 布局，不访问个人待办。
// [POS]: 待办面板隔离回归，见 VorsmateUITests/AGENTS.md。
import AppKit
import SwiftUI
import Testing
import VorsmateCore
import VorsmateSystem

@testable import Vorsmate

@Suite("Volair 待办的编辑与归类")
@MainActor
struct TaskInteractionTests {
    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition() && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }
    private func preview() async throws -> TasksModel {
        let model = TasksModel(preview: true)
        model.activate()
        model.panelDidChangeVisibility(true)
        try await wait { model.nativeLists["list-vorsmate"]?.version != nil }
        return model
    }
    private func saved(_ model: TasksModel, location: SourceLocation = #_sourceLocation) async throws {
        try await wait { !model.mutating }
        try #require(model.actionError == nil, "保存错误 \(model.actionError ?? "")", sourceLocation: location)
    }
    @Test("全部目录，按原身份跨清单归类、提升和撤销重做")
    func transfer() async throws {
        let model = try await preview()
        defer { model.deactivate() }
        #expect(model.outline.groups.count == 3)
        #expect(model.projection.projectLists.count == 6)
        let row = try #require(model.outline.item("item-inbox"))
        let target = TaskPlace(list: "list-palboo", section: "sec-test", parent: "item-1")
        model.place(row, at: target)
        try await saved(model)
        let moved = try #require(model.outline.item(row.id))
        #expect(model.outline.place(moved) == target)
        model.place(moved, at: .init(list: "list-palboo", section: "sec-test"))
        try await saved(model)
        #expect(model.outline.sections("list-palboo").last?.items.map(\.id) == ["item-1", row.id])
        model.undo()
        try await saved(model)
        #expect(model.outline.place(try #require(model.outline.item(row.id))) == target)
        model.undo()
        try await saved(model)
        #expect(model.outline.item(row.id) == row)
        model.redo()
        try await saved(model)
        #expect(model.outline.item(row.id)?.listID == "list-palboo")
    }

    @Test("完成父项时没有子项浮到顶层，恢复和撤销都不打扰原本完成的子项")
    func completion() async throws {
        let model = try await preview()
        defer { model.deactivate() }
        let row = try #require(model.outline.item("item-2"))
        let count = model.projection.totalIncompleteCount
        model.completeItem(row)
        try await saved(model)
        #expect(model.projection.totalIncompleteCount == count - 2)
        #expect(model.outline.sections("list-vorsmate").first?.items.map(\.id) == ["item-next"])
        #expect(model.outline.sections("list-vorsmate", completed: true).first?.items.count == 3)
        model.undo()
        try await saved(model)
        #expect(model.outline.item("item-done")?.completed == true)
        #expect(model.outline.item("item-child")?.completed == false)
        model.redo()
        try await saved(model)
        model.completeItem(try #require(model.outline.item(row.id)))
        try await saved(model)
        #expect(model.outline.item("item-done")?.completed == true)
        #expect(model.outline.item("item-child")?.completed == false)
        #expect(model.projection.totalIncompleteCount == count)
    }

    @Test("真实层级按顺序缩进，编辑标题同步保存，过期编辑不覆盖")
    func indent() async throws {
        let model = try await preview()
        defer { model.deactivate() }
        let row = try #require(model.outline.item("item-next"))
        let parent = try #require(model.outline.indentTarget(row))
        model.order(row, beside: parent, after: false)
        try await saved(model)
        #expect(model.outline.indentTarget(row) == nil)
        model.undo()
        try await saved(model)
        model.place(row, at: .init(list: "list-vorsmate", parent: parent.id), title: "同步标题")
        try await saved(model)
        let edited = try #require(model.outline.item(row.id))
        #expect(model.outline.place(edited).parent == parent.id)
        #expect(edited.displayTitle == "同步标题")
        model.editItem(row, title: "旧快照", notes: "")
        try await wait { !model.mutating }
        #expect(model.actionError != nil)
        #expect(model.outline.item(row.id) == edited)
    }

    @Test("撤销创建需要确认，重做用新身份，目录改名可撤销")
    func create() async throws {
        let model = try await preview()
        defer { model.deactivate() }
        let place = TaskPlace(list: "list-vorsmate", parent: "item-2")
        model.add(title: "新任务", notes: "备注", to: place)
        try await saved(model)
        let created = try #require(model.tree.items.first { $0.notes == "备注" })
        #expect(model.outline.place(created) == place)
        #expect(model.undoRequiresDeletion)
        model.undo()
        #expect(!model.mutating)
        #expect(model.outline.item(created.id) != nil)
        model.undo(confirmRemoval: true)
        try await saved(model)
        #expect(model.outline.item(created.id) == nil)
        model.redo()
        try await saved(model)
        #expect(model.tree.items.contains { $0.id != created.id && $0.notes == "备注" })
        model.catalog(
            .init(.renameGroup, list: "list-vorsmate", group: "grp-project", original: "Project", title: "项目")
        ) {}
        try await saved(model)
        #expect(model.tree.groups.first?.title == "项目")
        model.undo()
        try await saved(model)
        #expect(model.tree.groups.first?.title == "Project")
    }

    @Test("仅接受当前面板这一次拖动，取消和释放后清除整组高亮")
    func drag() async throws {
        let session = TaskDragSession()
        let row = ReminderItem(id: "row", title: "预览")
        let goal = TaskDrop.inside(.list("L"), TaskPlace(list: "L"))
        var accepted: [ReminderItem] = []
        let provider = session.start(row)
        session.mark = goal
        #expect(session.accept(provider, at: goal) { value, _ in accepted.append(value) })
        try await wait { !session.active }
        #expect(accepted == [row])
        #expect(session.mark == nil)
        _ = session.start(row)
        session.mark = goal
        #expect(session.accept(provider, at: goal) { value, _ in accepted.append(value) })
        try await wait { !session.active }
        #expect(accepted == [row])
        _ = session.start(row)
        session.mark = goal
        session.finish()
        #expect(session.mark == nil)
    }

    @Test("原生输入框截获层级键、回车和取消，保留正常文字操作")
    func keyboard() throws {
        var actions: [String] = []
        let input = TaskInput(
            text: .constant("草稿"), label: "标题", busy: false, selectTitle: true,
            adjust: { out in
                actions.append(out ? "out" : "in")
                return true
            }, save: { command in actions.append(command ? "command-save" : "save") },
            cancel: { actions.append("cancel") })
        let coordinator = input.makeCoordinator()
        let field = NSTextField()
        let editor = NSTextView()
        for selector in [
            #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)),
            #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:)),
        ] {
            #expect(coordinator.control(field, textView: editor, doCommandBy: selector))
        }
        #expect(!coordinator.control(field, textView: editor, doCommandBy: #selector(NSResponder.deleteBackward(_:))))
        #expect(actions == ["in", "out", "save", "cancel"])
    }

    @Test("386 点面板在深浅外观及禁用动画下可容纳多行、分区和只读列表")
    func nativeLayout() async throws {
        let model = try await preview()
        defer { model.deactivate() }
        for dark in [false, true] {
            let view = TasksPageView(model: model)
                .padding(.horizontal, 16).frame(width: 386).background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, dark ? .dark : .light)
                .transaction { $0.disablesAnimations = dark }
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let size = host.fittingSize
            #expect(size.width <= 386.5 && size.height > 250)
            try render(host, name: dark ? "dark.png" : "light.png")
        }
    }

    @Test("聚焦分区时展示实际路径，拖放时整棵列表分支覆盖落点")
    func focusedLayout() async throws {
        let model = try await preview()
        defer { model.deactivate() }
        let session = TaskDragSession()
        let node = TaskNode.section("list-palboo", "sec-test")
        let focused = TaskTreeView(model: model, outline: model.outline, protectInteraction: { _ in }, route: node)
        #expect(focused.path.map { $0.1 } == ["Project", "Palboo", "测试分区"])
        let host = NSHostingView(
            rootView: focused.padding(16).frame(width: 386).background(Color(nsColor: .windowBackgroundColor)))
        #expect(host.fittingSize.width <= 386.5)
        try render(host, name: "focused.png")
        session.mark = .inside(.list("list-vorsmate"), .init(list: "list-vorsmate"))
        let view = TaskTreeView(model: model, outline: model.outline, protectInteraction: { _ in }, drag: session)
        let drop = NSHostingView(
            rootView: view.padding(16).frame(width: 386).background(Color(nsColor: .windowBackgroundColor)))
        #expect(drop.fittingSize.width <= 386.5)
        try render(drop, name: "drop.png")
    }

    @Test("每个父项只有一条树干，末端在最后一个直属子项处停止")
    func guideGeometry() {
        for scale: CGFloat in [1, 2] {
            let start = CGPoint(x: 12.1, y: 15)
            let points = [CGPoint(x: 34, y: 48.3), CGPoint(x: 34, y: 169.2)]
            let path = TaskGuidePath.branch(from: start, to: points, scale: scale)
            var trunks = 0
            var bends = 0
            var lastPoint = CGPoint.zero
            func countSegments(_ element: Path.Element) {
                switch element {
                case .move(let point): lastPoint = point
                case .line(let point):
                    if point.x == lastPoint.x { trunks += 1 }
                    lastPoint = point
                case .quadCurve(let point, _):
                    bends += 1
                    lastPoint = point
                default: break
                }
            }
            path.forEach(countSegments)
            #expect(trunks == 1 && bends == 2)
            #expect(abs(path.boundingRect.maxY - points[1].y) <= 0.5)
            #expect(abs(path.boundingRect.maxX - points[1].x + 10) <= 0.5)
            let edge = (path.boundingRect.minX - 0.5) * scale
            #expect(edge.rounded() == edge)
            #expect(TaskGuidePath.branch(from: start, to: [], scale: scale).isEmpty)
        }
    }

    @Test("双列表、行尾加号、数字名称和长标题在窄卡片里保持对齐，折叠仅收起自己的树枝")
    func overviewLayout() async throws {
        let model = try await preview()
        defer { model.deactivate() }
        var tree = model.tree
        tree.groups = [ReminderGroup(id: "work", title: "Project")]
        tree.lists = [
            ReminderList(id: "list-vorsmate", title: "作品网页", groupID: "work"),
            ReminderList(id: "list-palboo", title: "112", groupID: "work"),
        ]
        tree.sections = []
        tree.items = [
            ReminderItem(id: "item-2", title: "完善作品网页动效与视觉定稿", listID: "list-vorsmate"),
            ReminderItem(id: "item-next", title: "撰写文案", listID: "list-vorsmate"),
            ReminderItem(id: "assets", title: "资料管理", listID: "list-vorsmate"),
            ReminderItem(id: "item-1", title: "归档文档", listID: "list-palboo"),
        ]
        let outline = TaskOutline(tree: tree, layouts: model.nativeLists)
        func host(hover: TaskNode? = nil, folded: Bool = false) -> NSView {
            let view = TaskTreeView(
                model: model, outline: outline, protectInteraction: { _ in },
                closed: folded ? [.list("list-vorsmate")] : [], hovered: hover)
            let card = PanelSectionCard { view.padding(.vertical, 12).padding(.horizontal, 14) }
                .frame(width: 354).padding(.horizontal, 16).padding(.vertical, 12)
                .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: card)
            host.appearance = NSAppearance(named: .darkAqua)
            return host
        }
        let overview = host()
        let hover = host(hover: .item("item-2"))
        let folded = host(folded: true)
        #expect(overview.fittingSize.width <= 386.5)
        #expect(overview.fittingSize == hover.fittingSize)
        #expect(overview.fittingSize.height - folded.fittingSize.height > 80)
        try render(overview, name: "overview.png")
        try render(hover, name: "hover.png")
        try render(folded, name: "folded.png")
    }

    private func render(_ host: NSView, name: String) throws {
        let size = host.fittingSize
        guard let dir = ProcessInfo.processInfo.environment["VOLAIR_TASK_REVIEW"] else { return }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: dir).appending(path: name))
        window.contentView = nil
    }
}
