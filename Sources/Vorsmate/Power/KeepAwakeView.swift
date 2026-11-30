// [INPUT]: 防锁屏控制器的实时状态及模块标识。
// [OUTPUT]: 系统分类中的原生开关与失败提示。
// [POS]: 直接开关，不另开设置面板。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct KeepAwakeView: View {
    @ObservedObject var controller: KeepAwakeController
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding

    var body: some View {
        Toggle(isOn: Binding(get: { controller.isEnabled }, set: { controller.setEnabled($0) })) {
            HStack(spacing: 12) {
                Image(systemName: PluginID.keepAwake.symbol)
                    .font(.system(size: 18))
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(PluginID.keepAwake.title).font(.system(size: 14, weight: .semibold))
                    Text(controller.error ?? "空闲时保持屏幕唤醒")
                        .font(.system(size: 12))
                        .foregroundStyle(controller.error == nil ? Color.secondary : Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 12)
        .accessibilityLabel(PluginID.keepAwake.title)
        .accessibilityHint(controller.error ?? "空闲时保持屏幕唤醒")
        .accessibilityIdentifier("keepAwake.enabled")
    }
}
