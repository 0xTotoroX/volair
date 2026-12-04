// [INPUT]: 防锁屏控制器的实时状态及模块标识。
// [OUTPUT]: 系统分类中的开启／关闭文字按钮、当前状态与失败提示。
// [POS]: 直接开关，不另开设置面板。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct KeepAwakeView: View {
    @ObservedObject var controller: KeepAwakeController

    var body: some View {
        let enabled = controller.isEnabled
        PanelActionSummaryRow(
            title: PluginID.keepAwake.title, symbol: PluginID.keepAwake.symbol,
            status: controller.error ?? (enabled ? "正在保持屏幕唤醒" : "已关闭"),
            statusColor: controller.error == nil ? .secondary : .red, value: nil
        ) {
            Button(enabled ? "关闭" : "开启") { controller.setEnabled(!enabled) }
                .accessibilityLabel(enabled ? "关闭防锁屏" : "开启防锁屏")
                .accessibilityValue(enabled ? "已开启" : "已关闭")
                .accessibilityIdentifier("keepAwake.enabled")
        }
    }
}
