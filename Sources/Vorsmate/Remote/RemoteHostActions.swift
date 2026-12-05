// [INPUT]: 来自已验签遥控器插件的固定动作。
// [OUTPUT]: 使用运行中的 Vorsmate 控制器执行，并保留原有权限、确认与设备回读。
// [POS]: 宿主动作派发层，将遥控器请求交给既有插件控制器。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import VorsmateCore
import VorsmateSystem

private struct HostActionError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension AppModel {
    func performRemoteAction(_ action: RemoteHostAction) throws {
        func require(_ plugin: PluginID) throws {
            guard enabledPlugins.contains(plugin) else { throw HostActionError(message: "请先启用「\(plugin.title)」") }
        }
        switch action {
        case .screenshot(let translatesSelection, let copiesSelection):
            try require(.translate)
            guard !translation.busy else { throw HostActionError(message: "截图正在处理") }
            if translatesSelection == true {
                translation.triggerScreenshotTranslate()
            } else if copiesSelection == true {
                translation.triggerScreenshotToClipboard()
            } else {
                translation.triggerScreenshot()
            }
        case .cleanup:
            try require(.moleCleanup)
            guard !moleCleanup.busy else { throw HostActionError(message: "正在清理") }
            moleCleanup.clean()
        case .cover:
            try require(.coverArchive)
            guard coverArchive.phase != .saving else { throw HostActionError(message: "封面正在收藏") }
            coverArchive.save()
        case .toggleKeepAwake:
            try require(.keepAwake)
            let enable = !keepAwake.isEnabled
            keepAwake.setEnabled(enable)
            guard keepAwake.isEnabled == enable else {
                throw HostActionError(message: keepAwake.error ?? "防锁屏状态未更新")
            }
        case .drive(let open):
            try require(.openList)
            guard openList.pending == nil else { throw HostActionError(message: "网盘正在处理") }
            openList.perform(open ? .start : .stop)
        case .fan(let id, let preset):
            try require(.fan)
            guard fan.snapshot.fans.contains(where: { $0.id == id }) else {
                throw HostActionError(message: "找不到对应风扇")
            }
            guard fan.helperEnabled, fan.controlConfirmed, fan.competingApp == nil, !fan.busy else {
                throw HostActionError(message: "风扇控制当前不可用")
            }
            let profile: FanProfile =
                switch preset {
                case .automatic: FanProfile()
                case .balanced: FanCurvePreset.balanced.profile
                case .enhanced: FanCurvePreset.cooling.profile
                }
            fan.configure(id: id, profile: profile)
            guard fan.busy else { throw HostActionError(message: fan.error ?? "风扇未接受切档") }
        case .deviceMode(let channel, let mode):
            let controller = try remoteChannel(channel)
            controller.setMode(mode.rawValue)
            if let error = controller.error { throw HostActionError(message: error) }
        case .selectDevice(let channel, let id):
            let controller = try remoteChannel(channel)
            guard controller.snapshot.sources.contains(where: { $0.id == id }), controller.snapshot.isAvailable(id)
            else { throw HostActionError(message: "目标设备暂不可用") }
            controller.select(id)
            if let error = controller.error { throw HostActionError(message: error) }
        case .power(let action):
            try require(.quickShutdown)
            guard shutdown.pendingAction == nil, !shutdown.executing else {
                throw HostActionError(message: "已有电源操作进行中")
            }
            shutdown.start(action)
        case .cancelPower:
            try require(.quickShutdown)
            if shutdown.canCancel { shutdown.cancel() }
        }
    }

    private func remoteChannel(_ channel: Channel) throws -> ChannelController {
        guard let plugin = PluginID(rawValue: channel.rawValue), enabledPlugins.contains(plugin),
            let controller = controllers.first(where: { $0.channel == channel })
        else { throw HostActionError(message: "请先启用「\(channel.title)」") }
        return controller
    }
}
