// [INPUT]: TasksModel、PanelSectionCard 与面板交互保护回调。
// [OUTPUT]: 一级待办清单、原地编辑、完成和失败回退，以及连接、显式升级和独立发布入口。
// [POS]: 由 PanelView 提供分类导航和单层滚动，本页负责清单内容与编辑焦点。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

struct TasksPageView: View {
    private let itemFont = Font.system(size: 16)
    private let completionColumnWidth: CGFloat = 24
    private let itemColumnSpacing: CGFloat = 8
    private static let strikeDuration = 0.26
    private static let fadeDuration = 0.16
    private static let connectorReleasesURL = URL(string: "https://github.com/0xTotoroX/reminders-connector/releases")!

    @ObservedObject var model: TasksModel
    var protectInteraction: (Bool) -> Void = { _ in }

    private enum Target: Hashable {
        case list(String)
        case item(String)
    }
    private struct Draft {
        var text: String
        var original: ReminderItem?
        var notice: String?
    }

    @State private var drafts: [Target: Draft] = [:]
    @State private var completingItemID: String?
    @State private var fadingCompletion = false
    @FocusState private var focused: Target?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PanelSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                if let count = model.summaryValue {
                    HStack {
                        Text(count)
                            .font(.system(size: 14))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Spacer()
                        Link("连接器更新", destination: Self.connectorReleasesURL)
                            .font(.callout)
                            .accessibilityIdentifier("tasks.connectorReleases")
                    }
                }
                if let error = model.actionError, model.connectionState == .connected {
                    PanelInlineNotice(text: error, symbol: "exclamationmark.triangle.fill", isError: true)
                        .accessibilityIdentifier("tasks.error")
                }
                if model.connectionState == .connected, model.connectorNeedsUpgrade {
                    connectorButton.buttonStyle(PanelCommandButtonStyle())
                }
                taskLists
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .onChange(of: focused) { _, target in
            protectInteraction(target != nil)
        }
        .onDisappear {
            focused = nil
            protectInteraction(false)
        }
    }

    @ViewBuilder
    private var taskLists: some View {
        if model.connectionState == .offline || model.connectionState == .readFailed {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.actionError ?? "打开提醒事项连接器，允许读取这台 Mac 的待办。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    connectorButton
                    Button("重试") { model.refresh() }
                        .accessibilityIdentifier("tasks.reconnect")
                }
                .buttonStyle(PanelCommandButtonStyle())
            }
            .padding(.vertical, 6)
        } else if model.connectionState == .connecting && model.projection.buckets.isEmpty {
            Text("正在读取待办…")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else if model.projection.projectLists.isEmpty {
            Text("暂无项目列表")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
        } else {
            let buckets = Dictionary(uniqueKeysWithValues: model.projection.buckets.map { ($0.list.id, $0.items) })
            VStack(alignment: .leading, spacing: 16) {
                ForEach(model.projection.projectLists) { list in
                    let target = Target.list(list.id)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Text(list.title)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)
                                .accessibilityAddTraits(.isHeader)
                            if list.writable {
                                Button {
                                    begin(target)
                                } label: {
                                    Image(systemName: "plus")
                                }
                                .buttonStyle(PanelBorderlessButtonStyle(iconOnly: true))
                                .accessibilityLabel("在\(list.title)添加待办")
                                .accessibilityIdentifier("tasks.add.\(list.id)")
                            } else {
                                Image(systemName: "lock")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("只读")
                            }
                        }
                        if list.writable, drafts[target] != nil { editor(target) }
                        ForEach(buckets[list.id] ?? []) { entry in
                            if list.writable {
                                taskRow(entry.item)
                            } else {
                                taskTitle(Text(entry.item.displayTitle))
                                    .padding(.leading, completionColumnWidth + itemColumnSpacing)
                                    .padding(.vertical, 6)
                                    .accessibilityValue("只读")
                            }
                        }
                    }
                }
            }
        }
    }

    private var connectorButton: some View {
        Button(model.connectorNeedsUpgrade ? "升级连接器" : "打开连接器") {
            Task { await model.openConnector() }
        }
        .disabled(model.openingConnector)
        .accessibilityIdentifier("tasks.connector")
    }

    private func taskRow(_ item: ReminderItem) -> some View {
        let target = Target.item(item.id)
        let completing = completingItemID == item.id
        let fading = completing && fadingCompletion
        return HStack(alignment: .top, spacing: itemColumnSpacing) {
            Button {
                complete(item)
            } label: {
                ZStack {
                    Circle().strokeBorder(
                        completing ? Color.accentColor : Color.secondary, lineWidth: 1.5)
                    if completing {
                        Circle().fill(Color.accentColor)
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.background)
                            .transition(.scale(scale: 0.7).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : PanelMotion.selection, value: completing)
                .frame(width: 18, height: 18)
            }
            .buttonStyle(PanelBorderlessButtonStyle(iconOnly: true))
            .frame(width: completionColumnWidth)
            .padding(.top, 3)
            .disabled(model.mutating || drafts[target] != nil)
            .accessibilityLabel("完成 \(item.displayTitle)")
            .accessibilityValue(completing ? "正在完成" : "")
            .accessibilityIdentifier("tasks.complete.\(item.id)")
            if drafts[target] != nil {
                editor(target, current: item)
            } else {
                Button {
                    begin(target, item: item)
                } label: {
                    taskTitle(Text(item.displayTitle))
                        .foregroundStyle(completing ? .secondary : .primary)
                        .overlay(alignment: .leading) {
                            taskTitle(Text(item.displayTitle).strikethrough(true, color: .accentColor))
                                .foregroundStyle(.clear)
                                .mask(alignment: .leading) {
                                    Rectangle().scaleEffect(x: completing ? 1 : 0, y: 1, anchor: .leading)
                                }
                                .accessibilityHidden(true)
                                .animation(
                                    reduceMotion ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: Self.strikeDuration),
                                    value: completing)
                        }
                        .animation(reduceMotion ? nil : .easeOut(duration: Self.strikeDuration), value: completing)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TasksTitleButtonStyle())
                .disabled(completing)
                .help("编辑标题")
                .accessibilityLabel("编辑 \(item.displayTitle)")
                .accessibilityIdentifier("tasks.edit.\(item.id)")
            }
        }
        .modifier(TaskRowHover(completing: completing))
        .opacity(fading ? 0 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: Self.fadeDuration), value: fading)
    }

    private func taskTitle(_ title: Text) -> some View {
        title.font(itemFont)
            .multilineTextAlignment(.leading)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func complete(_ item: ReminderItem) {
        guard model.active, !model.mutating, completingItemID == nil else { return }
        completingItemID = item.id
        let animate = !reduceMotion
        let clock = ContinuousClock()
        let strikeEnds = clock.now.advanced(by: .seconds(Self.strikeDuration))
        model.completeItem(
            item,
            beforeRemoving: {
                guard animate else { return }
                do {
                    try await clock.sleep(until: strikeEnds)
                    fadingCompletion = true
                    try await Task.sleep(for: .seconds(Self.fadeDuration))
                } catch {}
            },
            onFinished: {
                completingItemID = nil
                fadingCompletion = false
            })
    }

    private func begin(_ target: Target, item: ReminderItem? = nil) {
        if drafts[target] == nil {
            drafts[target] = Draft(text: item?.displayTitle ?? "", original: item)
        } else {
            focused = target
        }
    }

    private func editor(_ target: Target, current: ReminderItem? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                TextField(
                    "记一条待办…",
                    text: Binding(
                        get: { drafts[target]?.text ?? "" },
                        set: { drafts[target]?.text = $0 }
                    )
                )
                .textFieldStyle(.plain)
                .font(itemFont)
                .focused($focused, equals: target)
                .task {
                    await Task.yield()
                    if !Task.isCancelled { focused = target }
                }
                .onSubmit { submit(target, current: current) }
                .onExitCommand { cancel(target) }
                .accessibilityLabel("待办标题")
                .accessibilityIdentifier("tasks.titleInput")
                Button {
                    submit(target, current: current)
                } label: {
                    Image(systemName: "checkmark")
                }
                .accessibilityLabel("保存")
                .accessibilityIdentifier("tasks.save")
                .disabled(
                    model.mutating
                        || (drafts[target]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button {
                    cancel(target)
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("取消")
                .accessibilityIdentifier("tasks.cancel")
                .disabled(model.mutating)
            }
            .buttonStyle(PanelBorderlessButtonStyle(iconOnly: true))
            if let notice = drafts[target]?.notice {
                Text(notice).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func cancel(_ target: Target) {
        guard !model.mutating else { return }
        if focused == target { focused = nil }
        drafts.removeValue(forKey: target)
    }

    private func submit(_ target: Target, current: ReminderItem?) {
        guard !model.mutating, let draft = drafts[target] else { return }
        let title = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let saved: @MainActor () -> Void = {
            if drafts[target]?.text == draft.text {
                if focused == target { focused = nil }
                drafts.removeValue(forKey: target)
            } else if var original = draft.original {
                original.title = original.replacingDisplayTitle(with: title)
                drafts[target]?.original = original
            }
        }
        switch target {
        case .list(let listID):
            model.addItem(title: title, listID: listID, onSaved: saved)
        case .item:
            guard let original = draft.original, let current else { return }
            if title == original.displayTitle || title == current.displayTitle {
                cancel(target)
            } else if current.title != original.title {
                drafts[target]?.original = current
                drafts[target]?.notice = "最新标题为「\(current.displayTitle)」。再次保存将采用你的修改。"
            } else {
                model.renameItem(original, to: title, onSaved: saved)
            }
        }
    }
}

private struct TasksTitleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct TaskRowHover: ViewModifier {
    let completing: Bool
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background {
                if hovering && !completing {
                    RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.045))
                }
            }
            .onHover { hovering = $0 }
    }
}
