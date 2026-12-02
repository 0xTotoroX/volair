// [INPUT]: 关闭窗口模块生命周期和辅助功能权限状态。
// [OUTPUT]: 工具分类的模块登记、使用提示与权限入口。
// [POS]: 模块管理页共用 PluginHost 的持久化开关。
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
            row: { _ in MissionControlCloseSection(monitor: self) })
    }
}

private struct MissionControlCloseSection: View {
    @ObservedObject var monitor: MissionControlCloseMonitor
    @Environment(\.panelRowHorizontalPadding) private var padding

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: PluginID.missionControlClose.symbol)
                .font(.system(size: 18)).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(PluginID.missionControlClose.title).font(.system(size: 14, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if monitor.status == .permissionRequired {
                Button("授权") { monitor.openSettings() }
            } else if monitor.status == .unavailable {
                Button("重试") { monitor.refresh() }
            }
        }
        .padding(.horizontal, padding)
        .padding(.vertical, 12)
    }

    private var subtitle: String {
        switch monitor.status {
        case .ready: "移到窗口预览，点左上角 × 关闭"
        case .permissionRequired: "需要辅助功能权限"
        case .unavailable: "鼠标监听未启动"
        case .inactive: "已停用"
        }
    }
}
