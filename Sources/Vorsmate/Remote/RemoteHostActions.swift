// [INPUT]: 来自已验签遥控器插件的固定动作。
// [OUTPUT]: 用现有控制器执行，等待设备和后台操作回读后提供菜单栏回执。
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
            statusFeedback.watch(
                StatusCue("正在收藏封面", symbol: "photo", section: .coverArchive), changes: coverArchive.objectWillChange
            ) { [weak model = coverArchive] _ in
                guard let model else { return nil }
                switch model.phase {
                case .idle, .saving: return nil
                case .failed(let message): return .failure(message, section: .coverArchive)
                case .saved, .duplicate:
                    return StatusCue(model.phase.status, symbol: "photo", section: .coverArchive)
                }
            }
        case .toggleKeepAwake:
            try require(.keepAwake)
            let enable = !keepAwake.preferredEnabled
            guard keepAwake.setEnabled(enable) else {
                throw HostActionError(message: keepAwake.error ?? "防锁屏状态未更新")
            }
            statusFeedback.show(
                StatusCue(
                    enable ? "防锁屏已开启" : "防锁屏已关闭", symbol: enable ? "sun.max" : "moon",
                    section: .keepAwake, title: enable ? "防锁屏开" : "防锁屏关"))
        case .drive(let open):
            try require(.openList)
            guard openList.pending == nil else { throw HostActionError(message: "网盘正在处理") }
            openList.perform(open ? .start : .stop)
            statusFeedback.watch(
                StatusCue(open ? "正在开启网盘" : "正在关闭网盘", symbol: "externaldrive", section: .openList),
                changes: openList.objectWillChange
            ) { [weak model = openList] _ in
                guard let model, model.pending == nil else { return nil }
                if let error = model.error { return .failure(error.localizedDescription, section: .openList) }
                guard let state = model.status, (state.connectionLoaded || state.mounted > 0) == open else {
                    return .failure("网盘状态未确认，请查看挂载状态", section: .openList)
                }
                return StatusCue(
                    model.feedback ?? (open ? "网盘已开启" : "网盘已关闭"), symbol: "externaldrive", section: .openList)
            }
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
            let label =
                switch preset {
                case .automatic: "自动"
                case .balanced: "均衡"
                case .enhanced: "增强"
                }
            statusFeedback.watch(
                StatusCue("正在切换风扇档位", symbol: "fan", section: .fan), changes: fan.objectWillChange
            ) { [weak model = fan] _ in
                guard let model, !model.busy else { return nil }
                if let error = model.error { return .failure(error, section: .fan) }
                let applied = model.snapshot.profiles[id] ?? FanProfile()
                guard model.controlConfirmed, applied == profile else {
                    return .failure("风扇档位未确认", section: .fan)
                }
                let detail = model.snapshot.safetyPause.map { " · \($0.message)" } ?? ""
                return StatusCue("风扇已选\(label)\(detail)", symbol: "fan", section: .fan, title: label)
            }
        case .deviceMode(let channel, let mode):
            let controller = try remoteChannel(channel)
            controller.setMode(mode.rawValue)
            if let error = controller.error { throw HostActionError(message: error) }
            watchChannel(controller, mode: mode)
        case .selectDevice(let channel, let id):
            let controller = try remoteChannel(channel)
            guard controller.snapshot.sources.contains(where: { $0.id == id }), controller.snapshot.isAvailable(id)
            else { throw HostActionError(message: "目标设备暂不可用") }
            controller.select(id)
            if let error = controller.error { throw HostActionError(message: error) }
            watchChannel(controller, mode: .locked, selectedID: id)
        case .power(let action):
            try require(.quickShutdown)
            guard ShutdownAction.systemActions.contains(action) else { throw HostActionError(message: "此操作仅在面板提供") }
            guard shutdown.pendingAction == nil, !shutdown.executing else {
                throw HostActionError(message: "已有电源操作进行中")
            }
            shutdown.start(action)
        case .cancelPower:
            try require(.quickShutdown)
            cancelPowerWithFeedback()
        }
    }

    func cancelPowerWithFeedback() {
        guard shutdown.canCancel, let action = shutdown.pendingAction else { return }
        shutdown.cancel()
        statusFeedback.show(StatusCue("已取消\(action.verb)", symbol: "xmark.circle", section: .quickShutdown))
    }

    private func watchChannel(
        _ controller: ChannelController, mode: RemoteHostAction.DeviceMode, selectedID: String? = nil
    ) {
        let channel = controller.channel
        let section = channel.pluginID
        statusFeedback.watch(
            StatusCue("等待\(channel.title)回读", symbol: section.symbol, section: section),
            changes: controller.objectWillChange, timeout: .seconds(4)
        ) { [weak controller] timedOut in
            guard let controller else { return nil }
            if let error = controller.error { return .failure(error, section: section) }
            if let selectedID, !controller.snapshot.isAvailable(selectedID) {
                return .failure("目标设备暂不可用", section: section)
            }
            let target = selectedID ?? controller.policy.target(in: controller.snapshot)
            guard controller.mode == mode.rawValue, !controller.pending, !controller.recovering,
                target == nil || controller.snapshot.selectedID == target
            else {
                return timedOut ? .failure("\(channel.title)切换尚未确认，请查看当前设备", section: section) : nil
            }
            let text: String
            if let selectedID, let selected = controller.snapshot.selected, selected.id == selectedID {
                text = "\(channel.title) · \(selected.name)"
            } else {
                let label =
                    switch mode {
                    case .off: "已关闭管理"
                    case .auto: "自动选择"
                    case .locked: "已锁定当前设备"
                    }
                text = "\(channel.title) · \(label)"
            }
            return StatusCue(text, symbol: section.symbol, section: section, title: channel.title)
        }
    }

    private func remoteChannel(_ channel: Channel) throws -> ChannelController {
        guard let plugin = PluginID(rawValue: channel.rawValue), enabledPlugins.contains(plugin),
            let controller = controllers.first(where: { $0.channel == channel })
        else { throw HostActionError(message: "请先启用「\(channel.title)」") }
        return controller
    }
}
