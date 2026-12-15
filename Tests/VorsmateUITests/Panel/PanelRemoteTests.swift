// [INPUT]: 模拟 HID 报告、控制管道消息与测试模式中的真实 SwiftUI 窗口。
// [OUTPUT]: 验证临时键位、单次确认、跨行选择、设置入口和隐藏时失效。
// [POS]: 不写真实遥控器档案或应用设置，不触发系统操作。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import Testing
import VorsmateCore

@testable import Vorsmate

@Suite("遥控器操作面板")
struct PanelRemoteTests {
    @Test("面板只临时接管六个按键，安全输入恢复原策略，管道回传会话")
    func mapping() throws {
        var profile = RemoteProfile()
        profile.voiceFn = true
        let original = profile.deviceMap
        for canPost in [true, false] {
            let normal = profile.deviceMap(canPost: canPost)
            let temporary = profile.deviceMap(canPost: canPost, panel: true)
            for button in RemoteButton.allCases {
                let usage = UInt64(7) << 32 | UInt64(button.usage)
                if [.up, .left, .down, .right, .ok, .back].contains(button) {
                    #expect(temporary[usage] == 0)
                } else {
                    #expect(temporary[usage] == normal[usage])
                }
            }
            #expect(
                profile.deviceMap(canPost: canPost, secureInput: true, panel: true)
                    == profile.deviceMap(canPost: canPost, secureInput: true))
        }
        #expect(original == profile.deviceMap)
        let id = UUID()
        for message in [RemoteEditorCommand.navigatePanel(id), .navigatePanel(nil)] {
            #expect(try JSONDecoder().decode(RemoteEditorCommand.self, from: JSONEncoder().encode(message)) == message)
        }
        let reply = try JSONEncoder().encode(RemoteEditorReply.panelKey(session: id, button: .right))
        guard case .panelKey(let actual, let button) = try JSONDecoder().decode(RemoteEditorReply.self, from: reply)
        else {
            Issue.record("未收到面板按键")
            return
        }
        #expect(actual == id && button == .right)
    }

    @Test("按住、同时按下、安全输入和无关按键不触发确认")
    func edge() throws {
        let ok = try #require(RemoteButton.pressed(reportID: 1, bytes: [0x28, 0, 0, 0, 0, 0]))
        #expect(RemoteButton.panelPress(ok, previous: [], secureInput: false) == .ok)
        #expect(RemoteButton.panelPress(ok, previous: ok, secureInput: false) == nil)
        #expect(RemoteButton.panelPress(ok, previous: [], secureInput: true) == nil)
        #expect(RemoteButton.panelPress([.left, .ok], previous: [], secureInput: false) == nil)
        #expect(RemoteButton.panelPress([.power], previous: [], secureInput: false) == nil)
    }

    @Test("左右在一行移动，上下优先选择开关，不越过边界")
    func focus() {
        let targets = [
            PanelTarget("back"), PanelTarget("move", row: "module", primary: false),
            PanelTarget("toggle", row: "module"), PanelTarget("next"),
        ]
        #expect(PanelTarget.move(.down, from: nil, in: targets) == "toggle")
        #expect(PanelTarget.move(.left, from: "toggle", in: targets) == "move")
        #expect(PanelTarget.move(.right, from: "move", in: targets) == "toggle")
        #expect(PanelTarget.move(.right, from: "toggle", in: targets) == "toggle")
        #expect(PanelTarget.move(.up, from: "next", in: targets) == "toggle")
        #expect(PanelTarget.move(.ok, from: nil, in: []) == nil)
    }

    @MainActor
    @Test("从分类栏进入功能模块并切换首行，返回或关闭后不再触发旧开关")
    func settings() async throws {
        _ = NSApplication.shared
        let model = AppModel(
            previewOptions: PreviewOptions(arguments: ["--preview", "--preview-information", "--preview-tasks"]))
        defer { model.stop() }
        model.panelVisible = true
        let before = model.enabledPlugins
        let first = try #require(PluginCategory.information.orderedPlugins(in: model.orderedAvailablePlugins).first)
        var received = 0
        let view = PanelView(
            model: model, maximumHeight: 320,
            remoteActivity: {
                received += 1
                return true
            }, protectInteraction: { _ in }, onHeightChange: { _ in })
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 386, height: 320))
        func waitForLayout() async throws {
            for _ in 0..<5 {
                host.view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(16))
            }
        }
        func press(_ button: RemoteButton) async throws {
            model.remote.panelKeys.send(button)
            try await waitForLayout()
        }
        try await waitForLayout()
        for _ in 0..<PluginCategory.allCases.count { try await press(.right) }
        try await press(.ok)
        try await press(.down)
        try await press(.ok)
        try await press(.down)
        #expect(model.enabledPlugins == before)
        try await press(.ok)
        #expect(Set(model.enabledPlugins).symmetricDifference(before) == [first])
        try await press(.ok)
        #expect(model.enabledPlugins == before)
        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        let scroll = try #require(scrollView(in: host.view))
        let start = scroll.contentView.bounds.minY
        for _ in model.orderedAvailablePlugins { try await press(.down) }
        #expect(scroll.contentView.bounds.minY > start + 100)
        try await press(.back)
        try await press(.ok)
        #expect(model.enabledPlugins == before)
        // 再从更多进入快捷键页，展开触发键选项并取消，不修改按键配置。
        let trigger = model.windowDrag.modifier
        for _ in 0..<PluginCategory.allCases.count { try await press(.right) }
        for key in [RemoteButton.ok, .down, .down, .ok, .down, .down, .ok, .down, .back, .back] {
            try await press(key)
        }
        #expect(model.windowDrag.modifier == trigger)
        #expect(model.enabledPlugins == before)
        model.panelVisible = false
        try await waitForLayout()
        let count = received
        try await press(.ok)
        #expect(count > 0 && received == count)
    }
}
