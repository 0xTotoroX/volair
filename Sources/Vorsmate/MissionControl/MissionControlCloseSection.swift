// [INPUT]: 关闭窗口模块生命周期和辅助功能权限状态。
// [OUTPUT]: 后台模块登记、固定入口的状态和工具页的权限／重试入口。
// [POS]: 模块管理页共用 PluginHost 的持久化开关。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

extension MissionControlCloseMonitor {
    var registration: PanelPluginRegistration {
        PanelPluginRegistration(
            plugin: BuiltinPlugin(
                id: .missionControlClose, activate: { self.start() }, deactivate: { self.stop() },
                visibility: { if $0 { self.refresh() } }),
            changes: objectWillChange,
            indicator: { self.status == .permissionRequired || self.status == .unavailable ? .error : .none },
            attentionOnly: true,
            row: { _ in MissionControlCloseSection(monitor: self) })
    }
}

private struct MissionControlCloseSection: View {
    @ObservedObject var monitor: MissionControlCloseMonitor

    var body: some View {
        PanelActionSummaryRow(
            title: PluginID.missionControlClose.title, symbol: PluginID.missionControlClose.symbol,
            status: subtitle,
            statusColor: monitor.status == .permissionRequired || monitor.status == .unavailable ? .red : .secondary,
            value: nil
        ) {
            if monitor.status == .permissionRequired {
                Button("授权") { monitor.openSettings() }
            } else if monitor.status == .unavailable {
                Button("重试") { monitor.refresh() }
            }
        }
    }

    private var subtitle: String {
        switch monitor.status {
        case .ready: "运行中"
        case .permissionRequired: "需要辅助功能权限"
        case .unavailable: "鼠标监听未启动"
        case .inactive: "已停用"
        }
    }
}
