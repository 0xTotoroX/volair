// [INPUT]: ShutdownController 的应用清单、偏好与可取消执行状态。
// [OUTPUT]: 系统总览的关机、重启和仅退出软件、倒计时及向下展开的应用选择和退出选项。
// [POS]: 系统分类的原地展开行，执行状态复用既有控制器。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import VorsmateCore
import VorsmateSystem

private let forceExitWarning = "强制退出可能丢失未保存的更改。"

struct ShutdownSummary: View {
    @ObservedObject var controller: ShutdownController
    @Binding var expanded: Bool
    let protectInteraction: (Bool) -> Void
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding

    private var forceCloseApps: Bool { controller.policy.forceCloseApps && controller.appCount > 0 }

    private var status: String {
        if let seconds = controller.countdown, let action = controller.pendingAction {
            return "\(action.title)倒计时 \(seconds) 秒"
        }
        if controller.executing { return controller.status }
        return forceCloseApps ? "已开启强制退出" : "\(controller.appCount) 个应用提前退出"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: PluginID.quickShutdown.title,
                symbol: PluginID.quickShutdown.symbol,
                status: status,
                statusSymbol: forceCloseApps && controller.pendingAction == nil ? "exclamationmark.triangle" : nil,
                value: nil,
                pending: controller.executing,
                summaryIdentifier: "shutdown.summary",
                accessibilityValue: "\(status)，\(expanded ? "已展开" : "已收起")",
                open: { expanded.toggle() }
            ) {
                if controller.canCancel {
                    Button("取消") {
                        controller.cancel()
                    }
                    .accessibilityLabel("取消\(controller.pendingAction?.verb ?? "")")
                    .accessibilityIdentifier("shutdown.summary.cancel")
                    .keyboardShortcut(.cancelAction)
                } else if !controller.executing {
                    PanelChoiceMenu(title: "电源操作", current: "电源") {
                        Button("关机") { controller.start(.shutdown) }
                            .accessibilityIdentifier("shutdown.summary.start")
                        Button("重启") { controller.start(.restart) }
                            .accessibilityIdentifier("shutdown.summary.restart")
                        Divider()
                        Button(ShutdownAction.quitApps.title) { controller.start(.quitApps) }
                            .disabled(controller.appCount == 0)
                            .accessibilityIdentifier("shutdown.summary.quitApps")
                    }
                    .accessibilityIdentifier("shutdown.summary.menu")
                }
            }
            if forceCloseApps && controller.canCancel {
                PanelInlineNotice(text: forceExitWarning)
                    .padding(.leading, horizontalPadding + PanelRowContent.titleInset)
                    .padding(.trailing, horizontalPadding)
                    .padding(.bottom, 10)
            }
            if let message = controller.error ?? controller.message {
                PanelInlineNotice(text: message, isError: controller.error != nil)
                    .padding(.leading, horizontalPadding + PanelRowContent.titleInset)
                    .padding(.trailing, horizontalPadding)
                    .padding(.bottom, 10)
            }
            if expanded {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 8) {
                        if controller.pendingAction != nil || controller.executing {
                            Text(status).monospacedDigit()
                        }
                        QuickShutdownSettings(controller: controller, protectInteraction: protectInteraction)
                    }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }
        }
    }
}

private struct QuickShutdownSettings: View {
    @ObservedObject var controller: ShutdownController
    let protectInteraction: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var options = false
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    private var busy: Bool { controller.countdown != nil || controller.executing }
    private var searchable: Bool { controller.apps.count > 6 }
    private var shown: [RunningAppItem] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? controller.apps : controller.apps.filter { $0.name.localizedStandardContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !controller.apps.isEmpty { selectionHeader }
            applications
            Button {
                withAnimation(reduceMotion ? nil : PanelMotion.disclosure) { options.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(options ? 90 : 0))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("退出选项").font(.callout)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PanelTitleButtonStyle())
            .accessibilityValue(options ? "已展开" : "已收起")
            .accessibilityIdentifier("shutdown.options")
            if options { settings }
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: searchable) { _, available in if !available { search = "" } }
        .onChange(of: busy) { _, started in if started { search = "" } }
        .onChange(of: searchFocused) { _, focused in protectInteraction(focused) }
        .onDisappear {
            searchFocused = false
            protectInteraction(false)
        }
    }

    private var selectionHeader: some View {
        let apps = shown
        let allSelected = !apps.isEmpty && apps.allSatisfy { !controller.policy.excludedBundleIDs.contains($0.id) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("退出应用").font(.headline)
                    .help("仅退出软件时，未选的应用继续运行。关机或重启时，系统仍会退出它们。")
                Text("\(controller.appCount)/\(controller.apps.count)").monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityLabel("已选 \(controller.appCount) 个，共 \(controller.apps.count) 个应用")
                Spacer()
                if !apps.isEmpty && !busy {
                    Button(search.isEmpty ? (allSelected ? "取消全选" : "全选") : (allSelected ? "取消选中结果" : "选中结果")) {
                        controller.setIncluded(!allSelected, ids: Set(apps.map(\.id)))
                    }
                    .buttonStyle(PanelCommandButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("shutdown.selectAll")
                }
            }
            if searchable {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("查找应用", text: $search)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .accessibilityIdentifier("shutdown.search")
                    if !search.isEmpty {
                        Button {
                            search = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(PanelBorderlessButtonStyle(iconOnly: true)).accessibilityLabel("清除搜索")
                    }
                }
                .padding(7)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                )
                .disabled(busy)
            }
        }
    }

    private var applications: some View {
        let apps = shown
        return VStack(alignment: .leading, spacing: 8) {
            if apps.isEmpty {
                Text(controller.apps.isEmpty ? "当前没有需要提前退出的应用" : "没有匹配的应用")
                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 15)
                    .panelDisclosureFirstRow(.quickShutdown)
            } else {
                VStack(spacing: 0) {
                    ForEach(apps) { app in
                        let included = !controller.policy.excludedBundleIDs.contains(app.id)
                        let row = HStack(spacing: 10) {
                            ShutdownAppIcon(app: app, preview: controller.isPreview)
                            Text(app.name).lineLimit(1).truncationMode(.tail).help(app.name)
                            Spacer(minLength: 8)
                            Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(included ? Color.accentColor : Color.secondary)
                                .contentTransition(.opacity)
                                .animation(reduceMotion ? nil : PanelMotion.feedback, value: included)
                        }.frame(minHeight: 36).contentShape(Rectangle())
                        Group {
                            if busy {
                                row.accessibilityElement(children: .ignore).accessibilityLabel(app.name)
                                    .accessibilityValue(included ? "提前退出" : "跳过")
                            } else {
                                Button {
                                    controller.toggleExcluded(app.id)
                                } label: {
                                    row
                                }
                                .buttonStyle(ShutdownAppRowStyle()).accessibilityLabel(app.name)
                                .accessibilityValue(included ? "提前退出" : "跳过")
                                .accessibilityAddTraits(included ? .isSelected : [])
                                .accessibilityIdentifier("shutdown.app." + app.id)
                            }
                        }
                        .panelDisclosureFirstRow(.quickShutdown, when: app.id == apps.first?.id)
                    }
                }
            }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            setting("强制退出应用", hint: "应用没有响应退出请求时强制结束。", key: \.forceCloseApps, id: "force")
            setting("下次开机不恢复窗口", hint: "仅关机或重启时生效。关闭后沿用 macOS 的窗口恢复设置。", key: \.disableReopenWindows, id: "windows")
        }
        .disabled(busy)
    }

    private func setting(_ title: String, hint: String, key: WritableKeyPath<ShutdownPolicy, Bool>, id: String)
        -> some View
    {
        HStack {
            Text(title).font(.body.weight(.medium))
            Spacer()
            Toggle(
                title,
                isOn: Binding(
                    get: { controller.policy[keyPath: key] },
                    set: {
                        var policy = controller.policy
                        policy[keyPath: key] = $0
                        controller.updatePolicy(policy)
                    })
            ).labelsHidden().toggleStyle(.switch).accessibilityLabel(title).accessibilityHint(hint)
                .accessibilityIdentifier("shutdown." + id)
        }
        .help(hint)
    }

    @ViewBuilder
    private var footer: some View {
        if let action = controller.pendingAction {
            if controller.canCancel {
                Button("取消" + action.verb) { controller.cancel() }
                    .buttonStyle(PanelCommandButtonStyle())
                    .accessibilityIdentifier("shutdown.cancel")
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        } else if controller.policy.forceCloseApps && controller.appCount > 0 {
            PanelInlineNotice(text: forceExitWarning, symbol: "exclamationmark.triangle")
        }
    }
}

private struct ShutdownAppRowStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.10 : hovering ? 0.05 : 0))
            .onHover { hovering = $0 }
    }
}

private struct ShutdownAppIcon: View {
    let app: RunningAppItem
    let preview: Bool
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                let style: (String, Color) =
                    switch app.id {
                    case "preview.editor": ("doc.text.fill", .blue)
                    case "preview.browser": ("safari.fill", .teal)
                    case "preview.notes": ("note.text", .orange)
                    default: ("app.fill", .secondary)
                    }
                Image(systemName: style.0).font(.system(size: 15, weight: .medium)).foregroundStyle(style.1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(style.1.opacity(0.13), in: RoundedRectangle(cornerRadius: 5))
            }
        }.frame(width: 25, height: 25).accessibilityHidden(true)
            .task(id: app.id) {
                if !preview, let pid = app.pids.first, let process = NSRunningApplication(processIdentifier: pid),
                    process.bundleIdentifier == app.bundleID
                {
                    icon = process.icon
                }
            }
    }
}
