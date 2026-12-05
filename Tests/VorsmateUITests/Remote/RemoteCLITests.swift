// [INPUT]: 遥控器 CLI 参数、内存预设与临时配置文件。
// [OUTPUT]: 生效键位读回、单预设继承、全预设原子保存和错误回滚的回归测试。
// [POS]: 覆盖用户命令到遥控器配置的适配，不接触日常配置或实体设备。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateCore

@testable import Vorsmate

@Suite("遥控器命令行")
struct RemoteCLITests {
    private let browser = "com.google.Chrome"

    @Test("列出预设 ID 并同时显示生效绑定和应用覆盖")
    func showPresets() throws {
        let profile = RemoteProfile.editorPreview
        let list = try RemoteCLI.execute(["presets"], read: { profile }, save: unexpectedSave)
        #expect(list.remotePresets?.map(\.id) == ["default", browser])
        #expect(list.remotePresets?.allSatisfy { $0.buttons == nil } == true)

        let result = try RemoteCLI.execute(["show", "all", "left"], read: { profile }, save: unexpectedSave)
        let entries = try #require(result.remotePresets)
        #expect(entries[0].buttons?.keys.sorted() == ["left"])
        #expect(entries[0].buttons?["left"]?.single.keyCode == 123)
        #expect(entries[1].buttons?["left"]?.single.keyCode == 33)
        #expect(entries[1].overrides?["left"]?.actions["single"]?.keyCode == 33)

        let native = try RemoteCLI.execute(["show", "default", "home"], read: { profile }, save: unexpectedSave)
        #expect(native.remotePresets?.first?.buttons?.isEmpty == true)
    }

    @Test("指定预设保存自定义组合键、无动作、连发和恢复继承")
    func editApplication() throws {
        let original = RemoteProfile.editorPreview
        var profile = original
        let result = try RemoteCLI.execute(
            ["set", browser, "left", "single=shortcut:command+shift:0:A", "double=none", "hold=repeatSingle"],
            read: { profile }, save: { next, _ in profile = next })
        #expect(result.values["state"] == "saved")
        #expect(profile.buttons == original.buttons)
        let binding = try #require(profile.resolved(for: browser).buttons["left"])
        #expect(binding.single.keyCode == 0)
        #expect(RemoteModifier.keys(binding.single.flags ?? 0).map(\.genericTitle) == ["⇧", "⌘"])
        #expect(binding.double.kind == RemoteAction.Kind.none)
        #expect(binding.hold == .repeatSingle)

        _ = try RemoteCLI.execute(
            ["set", browser, "left", "single=inherit", "double=inherit", "hold=inherit"],
            read: { profile }, save: { next, _ in profile = next })
        #expect(profile.applications?[browser]?.buttons["left"] == nil)
        #expect(profile.resolved(for: browser).buttons["left"] == original.buttons["left"])
        #expect(profile.applications?[browser]?.buttons["right"] == original.applications?[browser]?.buttons["right"])
    }

    @Test("批量保存一次，只清除指定字段，各应用保留其余覆盖")
    func writeAllPresets() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "buttons.json")
        let chat = "com.example.chat"
        let original = try RemoteProfile.editorPreview.applying([
            .addApp(id: chat, name: "聊天"),
            .action(app: browser, button: .left, gesture: .double, value: RemoteAction(.mute)),
            .action(app: chat, button: .left, gesture: .long, value: RemoteAction(.playPause)),
            .hold(app: chat, button: .left, mode: .repeatLong),
        ])
        try original.save(replacing: RemoteProfile(), at: file)
        let previousFile = RemoteProfile.advancedLocation(for: file)
        let oldData = try Data(contentsOf: previousFile)

        var count = 0
        let result = try RemoteCLI.execute(
            ["set", "all", "left", "hold=once", "single=paste", "long=screenshot-clipboard"],
            read: { try RemoteProfile.read(from: file) },
            save: { next, previous in
                count += 1
                try next.save(replacing: previous, at: file)
            })
        #expect(count == 1)
        #expect(result.values["state"] == "saved")
        let saved = try RemoteProfile.read(from: file)
        #expect(saved.version == 3)
        #expect(try Data(contentsOf: previousFile) == oldData)
        for app in [nil, browser, chat] {
            let binding = try #require(saved.resolved(for: app).buttons["left"])
            #expect(binding.single.label == "V")
            #expect(binding.long.hostAction == .screenshot(copiesSelection: true))
            #expect(binding.hold == nil)
        }
        #expect(saved.applications?[chat]?.buttons["left"] == nil)
        #expect(saved.applications?[browser]?.buttons["left"]?.actions == ["double": RemoteAction(.mute)])
        #expect(saved.applications?[browser]?.buttons["right"] == original.applications?[browser]?.buttons["right"])
    }

    @Test("无效参数与重复字段都不会写入，无变化时跳过保存")
    func rejectInvalidBatch() throws {
        let profile = RemoteProfile.editorPreview
        for arguments in [
            ["set", "all", "home", "single=paste", "double=unknown"],
            ["set", "all", "home", "single=paste", "single=copy"],
            ["set", "all", "home", "single=inherit"],
            ["set", "all", "voice", "single=paste"],
            ["set", "missing", "home", "single=paste"],
            ["set", "all", "home", "single=paste", #"long={"kind":"shortcut","keyCode":128}"#],
        ] {
            #expect(throws: (any Error).self) {
                try RemoteCLI.execute(arguments, read: { profile }, save: unexpectedSave)
            }
        }
        let result = try RemoteCLI.execute(
            ["set", "default", "left", "hold=once"], read: { profile }, save: unexpectedSave)
        #expect(result.values["state"] == "unchanged")
    }

    @Test("全预设可为只有应用动作的键设置连发")
    func setHoldWhenDefaultHasNoAction() throws {
        var profile = try RemoteProfile.editorPreview.applying(
            .action(app: browser, button: .home, gesture: .single, value: RemoteAction(.volumeUp))
        )
        #expect(profile.buttons["home"] == nil)
        _ = try RemoteCLI.execute(
            ["set", "all", "home", "hold=repeatSingle"],
            read: { profile }, save: { next, _ in profile = next })
        #expect(profile.buttons["home"] == nil)
        let binding = try #require(profile.resolved(for: browser).buttons["home"])
        #expect(binding.single.kind == .volumeUp)
        #expect(binding.hold == .repeatSingle)
    }

    private func unexpectedSave(_ updated: RemoteProfile, _ previous: RemoteProfile) {
        Issue.record("本次命令应保持配置")
    }
}
