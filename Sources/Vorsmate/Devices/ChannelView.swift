// [INPUT]: ChannelController、单项展开绑定、PanelInlineCard/PanelInlineNotice 原语与主线程内的 SwiftUI 模式提交。
// [OUTPUT]: 标题行模式菜单、展开设备列表、原生拖动优先级与恢复／离线反馈。
// [POS]: 三种选择通道复用的界面；由 PanelView 装配，不承担面板生命周期。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct ChannelView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var controller: ChannelController
    @Binding var expanded: Bool
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding

    private var status: String {
        if controller.suspended { return "已暂停" }
        if controller.recovering { return "恢复中" }
        return ""
    }
    private var currentName: String { controller.snapshot.selected?.name ?? "暂无可用项目" }
    private var modeTitle: String {
        switch controller.mode {
        case "auto": "自动"
        case "locked": "锁定"
        default: "关闭"
        }
    }
    private func waitingMessage(_ name: String) -> String {
        guard let id = controller.policy.lockedID, let availability = controller.snapshot.availability[id] else {
            return "等待 \(name) 接入"
        }
        return availability == .waitingForTransmitter ? "等待 \(name) 发射器连接" : "等待 \(name) 确认连接"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: controller.channel.title, symbol: controller.channel.symbol, status: status,
                value: currentName,
                pending: controller.pending,
                summaryIdentifier: "selection.\(controller.channel.rawValue)",
                accessibilityValue: [currentName, status, expanded ? "已展开" : "已收起"]
                    .filter { !$0.isEmpty }
                    .joined(separator: "，"),
                open: { expanded.toggle() }
            ) {
                modeMenu
            }

            if expanded {
                PanelInlineCard(leadingContentInset: SourceList.titleInset, verticalPadding: 10) {
                    sources
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }

            if let error = controller.error {
                PanelInlineNotice(text: error, isError: true)
                    .padding(.leading, horizontalPadding + PanelRowContent.titleInset)
                    .padding(.trailing, horizontalPadding)
                    .padding(.bottom, 12)
            } else if let waiting = controller.waitingName {
                PanelInlineNotice(text: waitingMessage(waiting))
                    .padding(.leading, horizontalPadding + PanelRowContent.titleInset)
                    .padding(.trailing, horizontalPadding)
                    .padding(.bottom, 12)
            }
        }
    }

    private var modeMenu: some View {
        PanelChoiceMenu(title: controller.channel.title + "管理模式", current: modeTitle) {
            Picker(
                "管理模式",
                selection: Binding(get: { controller.mode }, set: { controller.setMode($0) })
            ) {
                Text("关闭").tag("off")
                Text("自动").tag("auto")
                Text("锁定").tag("locked")
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if controller.error != nil {
                Button("重试") { controller.retry() }
                    .disabled(controller.pending)
            }
        }
        .accessibilityIdentifier("selection.mode.\(controller.channel.rawValue)")
    }

    private var sources: some View {
        let priorityCount = controller.policy.priority.count
        let section = controller.channel.pluginID
        let showsStatus = !status.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            if showsStatus {
                Text(status).font(.callout).foregroundStyle(.secondary)
                    .panelDisclosureFirstRow(section)
            }
            SourceList(controller: controller)
                .opacity(controller.mode == "off" ? 0.65 : 1)
                .animation(reduceMotion ? nil : PanelMotion.feedback, value: controller.mode == "off")
                .frame(
                    height: (priorityCount > 8 ? 7.5 : CGFloat(priorityCount)) * SourceListView.rowHeight
                )
                .overlay(alignment: .top) {
                    if !showsStatus && priorityCount > 0 {
                        // 设备列表来自 AppKit，面板只定位其第一行。
                        Color.clear.frame(height: SourceListView.rowHeight)
                            .panelDisclosureFirstRow(section)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }

            if priorityCount == 0 {
                Text("暂无可用项目")
                    .foregroundStyle(.secondary)
                    .padding(.leading, SourceList.titleInset)
                    .padding(.vertical, 6)
                    .panelDisclosureFirstRow(section, when: !showsStatus)
            }
        }
    }
}
