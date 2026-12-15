// [INPUT]: 窗口拖动监听状态。
// [OUTPUT]: 固定入口的触发键及工具分类中的权限／重试入口。
// [POS]: 触发键由快捷键页管理，总览只在需要处理时显示。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct WindowDragSectionView: View {
    @ObservedObject var monitor: WindowDragMonitor

    private var statusText: String {
        switch monitor.status {
        case .inactive: "已停用"
        case .ready: "按住 \(monitor.modifier.summaryTitle) 拖动"
        case .permissionRequired: "需要辅助功能权限"
        case .unavailable: "鼠标监听未启动"
        }
    }

    var body: some View {
        PanelActionSummaryRow(
            title: PluginID.windowDrag.title, symbol: PluginID.windowDrag.symbol, status: statusText,
            statusColor: monitor.status.needsAttention ? .red : .secondary, value: nil
        ) {
            if monitor.status == .permissionRequired {
                Button("打开设置") { monitor.openAccessibilitySettings() }
                    .accessibilityLabel("打开辅助功能设置")
                    .accessibilityIdentifier("windowDrag.permission")
            } else if monitor.status == .unavailable {
                Button("重试") { monitor.refresh() }
                    .accessibilityIdentifier("windowDrag.retry")
            }
        }
    }
}
