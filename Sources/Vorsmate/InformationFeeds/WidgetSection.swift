// [INPUT]: 本机绑定列表、可见状态及用户显式选择的 JSON 快照。
// [OUTPUT]: 可独立排序、停用和悬停的来源摘要、原生详情与文件更新反馈。
// [POS]: 信息页唯一的自定义信息模块，不执行写入端的任何指令。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import UniformTypeIdentifiers
import VorsmateCore
import VorsmateSystem

struct WidgetSection: View {
    let sources: [WidgetSource]
    let visible: Bool
    @Binding var expanded: Bool
    let protectInteraction: (Bool) -> Void
    let save: ([WidgetSource]) throws -> Void

    @State private var selected: UUID?
    @State private var feedback: String?
    @State private var refresh = 0
    private var enabled: [WidgetSource] { sources.filter(\.enabled) }
    private var focus: UUID? {
        if let selected, enabled.contains(where: { $0.id == selected }) { return selected }
        return enabled.first?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if enabled.isEmpty {
                PanelActionSummaryRow(
                    title: PluginID.widgets.title, symbol: PluginID.widgets.symbol,
                    status: sources.isEmpty ? "选择本机 JSON 文件" : "所有来源已停用", value: nil
                ) {
                    if sources.isEmpty {
                        Button("添加文件…") { pick() }.accessibilityIdentifier("widgets.add")
                    } else {
                        menu
                    }
                }
            }
            ForEach(enabled) { source in
                WidgetRow(
                    source: source, visible: visible, refresh: refresh,
                    open: expanded && focus == source.id,
                    toggle: {
                        if expanded && focus == source.id {
                            expanded = false
                        } else {
                            selected = source.id
                            expanded = true
                        }
                    }
                ) {
                    if source.id == enabled.first?.id { menu }
                }
                // 一条来源的标题、操作和详情共用悬停状态，隔开外层插件的整块跟踪。
                .panelIconHoverRegion()
            }
            if let feedback {
                HStack {
                    Text(feedback).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("知道了") { self.feedback = nil }.buttonStyle(PanelCommandButtonStyle())
                }.padding(.horizontal, 14).padding(.bottom, 10)
            }
        }
    }

    private func sourceName(_ source: WidgetSource) -> String {
        let url = URL(fileURLWithPath: source.path)
        let name = url.lastPathComponent
        let matches = sources.filter { URL(fileURLWithPath: $0.path).lastPathComponent == name }
        guard matches.count > 1, let index = matches.firstIndex(of: source) else { return name }
        return "\(name) · \(url.deletingLastPathComponent().lastPathComponent) (\(index + 1))"
    }

    private var menu: some View {
        PanelChoiceMenu(title: "管理自定义信息", current: "来源") {
            Button("添加文件…") { pick() }
            Button("重新读取") { refresh += 1 }.disabled(enabled.isEmpty)
            Divider()
            ForEach(sources) { source in
                Menu {
                    Toggle(
                        "显示",
                        isOn: Binding(
                            get: { source.enabled },
                            set: { _ in
                                change(source) { list, index in list[index].enabled.toggle() }
                            }))
                    Button("上移") { move(source, -1) }.disabled(source.id == sources.first?.id)
                    Button("下移") { move(source, 1) }.disabled(source.id == sources.last?.id)
                    Divider()
                    Button("移除绑定") { change(source) { list, index in list.remove(at: index) } }
                } label: {
                    Label(
                        sourceName(source),
                        systemImage: source.enabled ? "checkmark.circle" : "circle")
                }
            }
        }.accessibilityIdentifier("widgets.manage")
    }

    private func change(_ source: WidgetSource, _ edit: (inout [WidgetSource], Int) -> Void) {
        guard let index = sources.firstIndex(of: source) else { return }
        var list = sources
        edit(&list, index)
        persist(list)
    }

    private func move(_ source: WidgetSource, _ offset: Int) {
        change(source) { list, index in
            if list.indices.contains(index + offset) { list.swapAt(index, index + offset) }
        }
    }

    private func persist(_ list: [WidgetSource]) {
        do {
            try save(list)
            feedback = nil
            if !list.contains(where: { $0.id == focus && $0.enabled }) { expanded = false }
        } catch { feedback = "保存失败，请重新打开面板后再试" }
    }

    private func pick() {
        protectInteraction(true)
        defer { protectInteraction(false) }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json]
        picker.resolvesAliases = false
        picker.prompt = "添加"
        picker.message = "选择本机状态文件。移除绑定时会保留原文件。"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        let path = url.standardizedFileURL.path
        if let existing = sources.first(where: { $0.path == path }) {
            if !existing.enabled {
                change(existing) { list, index in list[index].enabled = true }
            } else {
                feedback = "已添加此文件"
            }
            return
        }
        persist(sources + [WidgetSource(path: path)])
    }
}

private struct WidgetRow<Trailing: View>: View {
    let source: WidgetSource
    let visible: Bool
    let refresh: Int
    let open: Bool
    let toggle: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @State private var reading = WidgetReading()
    @Environment(\.panelRowHorizontalPadding) private var padding

    var body: some View {
        let snapshot = reading.snapshot
        let title = snapshot?.title ?? URL(fileURLWithPath: source.path).deletingPathExtension().lastPathComponent
        let line = reading.summary
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: title, symbol: symbol(snapshot?.icon),
                status: line, statusSymbol: reading.tone.symbol, statusColor: reading.tone.color,
                value: nil, readoutLineLimit: 1,
                summaryIdentifier: "widgets.summary." + source.id.uuidString,
                accessibilityValue: line + (open ? "，已展开" : "，已收起"),
                open: toggle, trailing: trailing
            )
            .environment(\.panelModuleExpanded, open)
            .environment(\.panelFlexibleTitle, true)
            .help(title)
            if open {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 10) {
                        if let snapshot, reading.current {
                            if snapshot.items.isEmpty || snapshot.tone == .error || snapshot.tone == .warning {
                                Text(snapshot.summary).foregroundStyle(snapshot.tone.color).lineLimit(3).fixedSize(
                                    horizontal: false, vertical: true)
                            }
                            ForEach(snapshot.items.indices, id: \.self) { index in
                                WidgetItemView(item: snapshot.items[index])
                            }
                        } else {
                            Text(line).foregroundStyle(.secondary)
                        }
                        if let snapshot, !reading.expired {
                            let label = reading.current ? "更新于" : "上次更新"
                            Text("\(label) \(snapshot.updatedAt.formatted(.dateTime.month().day().hour().minute()))")
                                .foregroundStyle(.secondary).font(.callout.monospacedDigit())
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panelDisclosureFirstRow(.widgets)
                }
                .padding(.horizontal, padding)
                .padding(.bottom, 12)
            }
        }
        .task(id: visible ? refresh : nil) {
            guard visible else {
                reading = WidgetReading()
                return
            }
            while !Task.isCancelled {
                let result = await WidgetFile.load(source.path)
                guard !Task.isCancelled else { return }
                var next = reading
                next.receive(result, now: Date())
                if next != reading { reading = next }
                let delay = next.snapshot?.expiresAt?.timeIntervalSinceNow ?? 0
                try? await Task.sleep(for: .seconds(delay > 0 ? min(delay, 3) : 3))
                guard !Task.isCancelled else { return }
                if let snapshot = reading.snapshot, snapshot.isExpired(at: Date()), reading.current {
                    reading.receive(.success(snapshot), now: Date())
                }
            }
        }
    }

    private func symbol(_ icon: String?) -> String {
        switch icon {
        case "cloud": "cloud"
        case "check": "checkmark.circle"
        case "bell": "bell"
        case "terminal": "terminal"
        case "calendar": "calendar"
        case "bolt": "bolt"
        case "server": "server.rack"
        default: PluginID.widgets.symbol
        }
    }
}

struct WidgetReading: Equatable {
    private(set) var snapshot: WidgetSnapshot?
    private(set) var issue: String?
    private(set) var expired = false
    var current: Bool { snapshot != nil && issue == nil }
    var summary: String { issue ?? snapshot?.summary ?? "正在读取" }
    var tone: WidgetSnapshot.Tone { issue != nil ? .warning : snapshot?.tone ?? .neutral }

    mutating func receive(_ value: Result<WidgetSnapshot, WidgetProblem>, now: Date) {
        switch value {
        case .failure(let problem):
            expired = false
            issue = problem.message
        case .success(let fresh):
            snapshot = fresh
            expired = fresh.isExpired(at: now)
            issue = expired ? "已过期 · 上次 \(fresh.updatedAt.formatted(.dateTime.month().day().hour().minute()))" : nil
        }
    }
}

extension WidgetSnapshot.Tone {
    fileprivate var color: Color {
        switch self {
        case .ok: .green
        case .warning: .orange
        case .error: .red
        case .neutral: .secondary
        }
    }
    fileprivate var symbol: String? {
        switch self {
        case .ok: "checkmark.circle"
        case .warning: "exclamationmark.triangle"
        case .error: "xmark.circle"
        case .neutral: nil
        }
    }
}

struct WidgetItemView: View {
    let item: WidgetSnapshot.Item
    var body: some View {
        switch item {
        case .text(let text):
            Text(text).font(.callout).foregroundStyle(.secondary)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true).help(text)
        case .row(let label, let value, let tone):
            HStack(spacing: 6) {
                Text(label).help(label)
                Spacer(minLength: 2)
                if let symbol = tone.symbol {
                    Image(systemName: symbol).foregroundStyle(tone.color).accessibilityHidden(true)
                }
                Text(value).monospacedDigit().help(value)
            }.lineLimit(1).accessibilityElement(children: .combine)
        case .progress(let label, let value, let max, let unit):
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(label).help(label)
                    Spacer()
                    Text("\(value.formatted()) / \(max.formatted()) \(unit)").monospacedDigit()
                }.lineLimit(1)
                ProgressView(value: value, total: max).progressViewStyle(.linear).controlSize(.small)
            }.accessibilityElement(children: .combine)
        case .calendar(let label, let days):
            VStack(alignment: .leading, spacing: 6) {
                Text(label).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(label)
                HStack(spacing: 4) {
                    ForEach(days, id: \.date) { day in
                        VStack(spacing: 5) {
                            Text(String(day.date.suffix(2))).font(.callout.monospacedDigit())
                            Image(systemName: day.tone.symbol ?? "minus.circle")
                                .foregroundStyle(day.tone.color)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(day.tone.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                        .help(day.date + " · " + day.text)
                        .accessibilityElement(children: .ignore).accessibilityLabel(day.date + " " + day.text)
                    }
                }
            }
        }
    }
}
