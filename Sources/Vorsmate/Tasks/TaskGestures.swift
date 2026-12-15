// [INPUT]: 本页原生键盘事件、当前行及同面板发起的拖放。
// [OUTPUT]: 编辑时的 Tab/回车处理、唯一拖动会话与分支或行边缘反馈。
// [POS]: 仅待办页使用。拖动不导出标题、备注或 Apple 身份。见 Vorsmate/AGENTS.md。
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VorsmateCore

enum TaskNode: Hashable {
    case group(String)
    case list(String)
    case section(String, String)
    case item(String)
}
enum TaskDrop: Equatable {
    case inside(TaskNode, TaskPlace)
    case beside(ReminderItem, after: Bool)
    var node: TaskNode {
        switch self {
        case .inside(let node, _): node
        case .beside(let item, _): .item(item.id)
        }
    }
}

@MainActor
final class TaskDragSession: ObservableObject {
    static let typeID = "com.volair.local-task-move"
    private(set) var item: ReminderItem?
    private var token: UUID?
    private var watcher: Task<Void, Never>?
    @Published var mark: TaskDrop?
    @Published private(set) var active = false

    func start(_ row: ReminderItem) -> NSItemProvider {
        finish()
        let ticket = UUID()
        item = row
        token = ticket
        active = true
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: Self.typeID, visibility: .ownProcess) { send in
            send(Data(ticket.uuidString.utf8), nil)
            return nil
        }
        watcher = Task { [weak self] in
            while !Task.isCancelled && NSEvent.pressedMouseButtons != 0 {
                try? await Task.sleep(for: .milliseconds(75))
            }
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled, self?.token == ticket { self?.finish() }
        }
        return provider
    }
    func finish() {
        watcher?.cancel()
        watcher = nil
        token = nil
        item = nil
        if active { active = false }
        if mark != nil { mark = nil }
    }
    func accept(
        _ provider: NSItemProvider, at destination: TaskDrop,
        perform: @escaping @MainActor (ReminderItem, TaskDrop) -> Void
    ) -> Bool {
        guard let row = item, let ticket = token, mark == destination else { return false }
        mark = nil
        provider.loadDataRepresentation(forTypeIdentifier: Self.typeID) { [weak self] data, _ in
            Task { @MainActor in
                guard let self, self.token == ticket else { return }
                self.finish()
                if data == Data(ticket.uuidString.utf8) { perform(row, destination) }
            }
        }
        return true
    }
}

struct TaskLanding: ViewModifier {
    var delegate: TaskDropZone
    @State private var height: CGFloat = 32
    func body(content: Content) -> some View {
        var zone = delegate
        zone.height = height
        return content.onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            height = max($0, 1)
        }
        .onDrop(of: [TaskDragSession.typeID], delegate: zone)
    }
}

struct TaskDropZone: DropDelegate {
    var height: CGFloat = 1
    let session: TaskDragSession
    let node: TaskNode
    let destination: @MainActor (ReminderItem, CGFloat) -> TaskDrop?
    let perform: @MainActor (ReminderItem, TaskDrop) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        session.item != nil && info.hasItemsConforming(to: [TaskDragSession.typeID])
    }
    func dropEntered(info: DropInfo) { _ = dropUpdated(info: info) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        let value = session.item.flatMap { destination($0, info.location.y / height) }
        if session.mark != value { session.mark = value }
        return DropProposal(operation: value == nil ? .forbidden : .move)
    }
    func dropExited(info: DropInfo) {
        if session.mark?.node == node { session.mark = nil }
    }
    func performDrop(info: DropInfo) -> Bool {
        guard let row = session.item, let goal = destination(row, info.location.y / height),
            let provider = info.itemProviders(for: [TaskDragSession.typeID]).first
        else { return false }
        return session.accept(provider, at: goal, perform: perform)
    }
}

extension View {
    func taskClicks(single: @escaping () -> Void, double: @escaping () -> Void) -> some View {
        gesture(
            TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { result in
                switch result {
                case .first: double()
                case .second: single()
                }
            })
    }
    // 背景随整个分支的实际高度变化，排序线只标记标题行。
    func taskDropFill(_ mark: TaskDrop?, _ node: TaskNode) -> some View {
        background {
            if case .inside(let target, _) = mark, target == node {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(
                            Color.accentColor, lineWidth: 1)
                    }
                    .padding(.horizontal, -5).padding(.vertical, -2)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct TaskInput: NSViewRepresentable {
    @Binding var text: String
    let label: String
    let busy: Bool
    let selectTitle: Bool
    var adjust: ((Bool) -> Bool)?
    let save: (Bool) -> Void
    let cancel: () -> Void

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var owner: TaskInput
        var needsFocus = true
        init(_ owner: TaskInput) { self.owner = owner }
        func controlTextDidChange(_ notification: Notification) {
            if let control = notification.object as? NSTextField { owner.text = control.stringValue }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if textView.hasMarkedText() { return false }
            if owner.busy { return true }
            switch commandSelector {
            case #selector(NSResponder.insertTab(_:)): return owner.adjust?(false) ?? false
            case #selector(NSResponder.insertBacktab(_:)): return owner.adjust?(true) ?? false
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                owner.save(NSApp?.currentEvent?.modifierFlags.contains(.command) == true)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                owner.cancel()
                return true
            default: return false
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isBezeled = false
        field.drawsBackground = false
        field.font = .systemFont(ofSize: 16)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setAccessibilityIdentifier("tasks.titleInput")
        field.setAccessibilityLabel(label)
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.owner = self
        field.placeholderString = label
        if field.stringValue != text && field.currentEditor() == nil { field.stringValue = text }
        field.isEditable = !busy
        guard !busy, context.coordinator.needsFocus else { return }
        context.coordinator.needsFocus = false
        DispatchQueue.main.async { [weak field] in
            guard let field, field.isEditable, let window = field.window else { return }
            window.makeFirstResponder(field)
            if selectTitle {
                field.selectText(nil)
            } else {
                field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
            }
        }
    }
}
