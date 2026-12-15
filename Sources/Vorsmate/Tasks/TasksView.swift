// [INPUT]: TasksModel、PanelSectionCard 与面板交互保护回调。
// [OUTPUT]: 全部分组、原生清单和连接状态，只在无法使用时显示必要的连接恢复操作。
// [POS]: 由 PanelView 提供分类导航和单层滚动，本页负责清单内容与编辑焦点。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct TasksPageView: View {
    @ObservedObject var model: TasksModel
    var protectInteraction: (Bool) -> Void = { _ in }

    var body: some View {
        PanelSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                if let error = model.actionError, model.connectionState == .connected {
                    PanelInlineNotice(text: error, symbol: "exclamationmark.triangle.fill", isError: true)
                        .accessibilityIdentifier("tasks.error")
                }
                taskLists
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var taskLists: some View {
        if model.connectionState == .offline || model.connectionState == .readFailed {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.actionError ?? "尚未连接到提醒事项。")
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
            PanelLoadingShape {
                VStack(alignment: .leading, spacing: 15) {
                    Capsule().frame(width: 84, height: 9)
                    ForEach([0.82, 0.63, 0.74], id: \.self) { fraction in
                        HStack(spacing: 10) {
                            Circle().strokeBorder(lineWidth: 1.5).frame(width: 18, height: 18)
                            GeometryReader { proxy in
                                Capsule().frame(width: proxy.size.width * fraction, height: 8)
                            }.frame(height: 8)
                        }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("正在读取待办")
        } else if model.tree.lists.isEmpty && model.tree.groups.isEmpty {
            Text("暂无提醒事项列表").font(.callout).foregroundStyle(.secondary)
        } else {
            TaskTreeView(model: model, outline: model.outline, protectInteraction: protectInteraction)
        }
    }

    private var connectorButton: some View {
        Button("打开连接器") {
            Task { await model.openConnector() }
        }
        .disabled(model.openingConnector)
        .accessibilityIdentifier("tasks.connector")
    }

}
