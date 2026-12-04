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
    try model.performRemoteAction(.toggleKeepAwake)
    #expect(!model.keepAwake.isEnabled)
    model.setPlugin(.keepAwake, enabled: false)
    #expect(throws: (any Error).self) { try model.performRemoteAction(.toggleKeepAwake) }

    try model.performRemoteAction(.power(.restart))
    #expect(model.shutdown.pendingAction == .restart)
    #expect(model.shutdown.countdown == ShutdownController.countdownSeconds)
    #expect(throws: (any Error).self) { try model.performRemoteAction(.power(.shutdown)) }
    try model.performRemoteAction(.cancelPower)
    #expect(model.shutdown.pendingAction == nil)
    #expect(model.shutdown.countdown == nil)
}
