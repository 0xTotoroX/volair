// [INPUT]: 测试模式的遥控器宿主动作与 AppKit 菜单跟踪通知。
// [OUTPUT]: 动作分派、倒计时取消与菜单期间的面板保护验证。
// [POS]: 通过模拟控制器验收宿主动作，不改变真实系统。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import Testing
import VorsmateCore
import VorsmateSystem

@testable import Vorsmate

@MainActor
@Test("遥控器宿主动作使用测试模式的防锁屏与可取消电源控制")
func remoteHostActionDispatch() throws {
    let model = AppModel(previewOptions: PreviewOptions(arguments: ["--preview"]))
    model.setPlugin(.keepAwake, enabled: true)
    try model.performRemoteAction(.toggleKeepAwake)
    #expect(model.keepAwake.isEnabled)
    #expect(model.statusFeedback.receipt?.text == "防锁屏已开启")
    try model.performRemoteAction(.toggleKeepAwake)
    #expect(!model.keepAwake.isEnabled)
    #expect(model.statusFeedback.receipt?.text == "防锁屏已关闭")
    model.setPlugin(.keepAwake, enabled: false)
    #expect(throws: (any Error).self) { try model.performRemoteAction(.toggleKeepAwake) }

    #expect(throws: (any Error).self) { try model.performRemoteAction(.power(.quitApps)) }
    #expect(model.shutdown.pendingAction == nil)
    try model.performRemoteAction(.power(.restart))
    #expect(model.shutdown.pendingAction == .restart)
    #expect(model.shutdown.countdown == ShutdownController.countdownSeconds)
    #expect(throws: (any Error).self) { try model.performRemoteAction(.power(.shutdown)) }
    try model.performRemoteAction(.cancelPower)
    #expect(model.shutdown.pendingAction == nil)
    #expect(model.shutdown.countdown == nil)
    #expect(model.statusFeedback.receipt?.text == "已取消重启")
}

@MainActor
@Test("多级菜单、快速重开和选中回调期间保持面板")
func remoteMenuTrackingKeepsPopoverOpen() async {
    let popover = NSPopover()
    let anchor = NSView()
    let dismissal = PanelDismissal()
    dismissal.start(popover: popover, anchor: anchor)
    defer { dismissal.stop() }

    let root = NSMenu()
    let submenu = NSMenu()
    let center = NotificationCenter.default
    #expect(popover.behavior == .transient)
    center.post(name: NSMenu.didBeginTrackingNotification, object: root)
    center.post(name: NSMenu.didBeginTrackingNotification, object: submenu)
    #expect(popover.behavior == .applicationDefined)

    center.post(name: NSMenu.didEndTrackingNotification, object: submenu)
    await finishMenuEvent()
    #expect(popover.behavior == .applicationDefined)

    center.post(name: NSMenu.didEndTrackingNotification, object: root)
    #expect(popover.behavior == .applicationDefined)
    center.post(name: NSMenu.didBeginTrackingNotification, object: root)
    await finishMenuEvent()
    #expect(popover.behavior == .applicationDefined)

    dismissal.suspended = true
    center.post(name: NSMenu.didEndTrackingNotification, object: root)
    await finishMenuEvent()
    #expect(popover.behavior == .applicationDefined)
    dismissal.suspended = false
    #expect(popover.behavior == .transient)

    center.post(name: NSMenu.didBeginTrackingNotification, object: submenu)
    center.post(name: NSMenu.didEndTrackingNotification, object: submenu)
    #expect(popover.behavior == .applicationDefined)
    await finishMenuEvent()
    #expect(popover.behavior == .transient)
}

@MainActor
private func finishMenuEvent() async {
    await withCheckedContinuation { continuation in
        RunLoop.main.perform(inModes: [.default]) { continuation.resume() }
    }
}
