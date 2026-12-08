// [INPUT]: 防锁屏控制器的已保存开关、实时状态及模块标识。
// [OUTPUT]: 系统分类中的开启／关闭文字按钮与失败提示。
// [POS]: 直接开关，不另开设置面板。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct KeepAwakeView: View {
    @ObservedObject var controller: KeepAwakeController

    var body: some View {
        let preferredEnabled = controller.preferredEnabled
        PanelActionSummaryRow(
            title: PluginID.keepAwake.title, symbol: PluginID.keepAwake.symbol,
            status: controller.error ?? "",
            statusColor: controller.error == nil ? .secondary : .red, value: nil
        ) {
            Button(preferredEnabled ? "关闭" : "开启") { controller.setEnabled(!preferredEnabled) }
                .accessibilityLabel(preferredEnabled ? "关闭防锁屏" : "开启防锁屏")
                .accessibilityValue(controller.isEnabled ? "已开启" : "已关闭")
                .accessibilityIdentifier("keepAwake.enabled")
        }
    }
}
