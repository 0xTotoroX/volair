// [INPUT]: 模拟菜单栏状态、模块回读与并发 UI 更新。
// [OUTPUT]: 状态优先级和模块回执的回归检查。
// [POS]: 不启动遥控器、录音或系统动作。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Combine
import Foundation
import Testing
import VorsmateCore

@testable import Vorsmate

@Test("电源保留主状态，无人值守可同时显示收音，其他异常保留详情")
func menuBarActivityPriority() {
    let power = StatusCue("8 秒后重启 · 右键取消", symbol: "power", section: .quickShutdown, title: "重启 8s")
    let auth = StatusCue("无人值守授权已开启", symbol: "checkmark.shield", section: .unattendedAuth, title: "无人值守")
    let voice = StatusCue("遥控器麦克风正在收音", symbol: "mic.fill", section: .remote)
    let fault = StatusCue.failure("需要输入监控权限", section: .remote)
    let duringPower = StatusPresentation(
        power: power, unattended: auth, voice: voice, receipt: nil, issue: fault, progress: nil, appName: "Volair")
    #expect(duringPower.title == power.title)
    #expect(duringPower.symbol == "power")
    #expect(duringPower.destination == .quickShutdown)
    #expect(duringPower.panelOpeningDestination == .quickShutdown)
    #expect(duringPower.description.contains(auth.text))
    #expect(duringPower.description.contains(voice.text))
    #expect(duringPower.description.contains(fault.text))
    let duringVoice = StatusPresentation(
        power: nil, unattended: auth, voice: voice, receipt: nil, issue: fault, progress: nil, appName: "Volair")
    #expect(duringVoice.title == auth.title)
    #expect(duringVoice.symbol == "mic.fill")
    #expect(duringVoice.panelOpeningDestination == nil)
    let unattendedOnly = StatusPresentation(
        power: nil, unattended: auth, voice: nil, receipt: nil, issue: nil, progress: nil, appName: "Volair")
    #expect(unattendedOnly.destination == .unattendedAuth)
    #expect(unattendedOnly.panelOpeningDestination == nil)
    let afterVoice = StatusPresentation(
        power: nil, unattended: nil, voice: nil, receipt: nil, issue: fault, progress: nil, appName: "Volair")
    #expect(afterVoice.symbol == "exclamationmark.triangle")
    #expect(afterVoice.destination == .remote)
    #expect(afterVoice.panelOpeningDestination == nil)
    #expect(afterVoice.title == nil)
}

@MainActor
@Test("等待回读后才确认，停用清除进度且迟到读数不冒出提示")
func menuBarAcknowledgesReadback() async {
    let feedback = StatusFeedback()
    let changes = ObservableObjectPublisher()
    let waiting = StatusCue("正在切换", symbol: "mic", section: .audioInput)
    let done = StatusCue("麦克风已切换", symbol: "mic", section: .audioInput)
    let readback = ReadbackProbe()
    feedback.watch(waiting, changes: changes) { _ in readback.isConfirmed ? done : nil }
    #expect(feedback.progress == waiting)
    #expect(feedback.receipt == nil)

    changes.send()
    readback.isConfirmed = true
    await flushStatusUpdates()
    #expect(feedback.progress == nil)
    #expect(feedback.receipt == done)

    readback.isConfirmed = false
    feedback.watch(waiting, changes: changes) { _ in readback.isConfirmed ? done : nil }
    changes.send()
    feedback.clear(.audioInput)
    readback.isConfirmed = true
    await flushStatusUpdates()
    #expect(feedback.progress == nil)
    #expect(feedback.receipt == nil)
}

@MainActor
private final class ReadbackProbe {
    var isConfirmed = false
}

@MainActor
private func flushStatusUpdates() async {
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
}
