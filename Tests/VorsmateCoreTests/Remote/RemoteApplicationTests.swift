// [INPUT]: 内存档案、模拟按键和临时配置目录。
// [OUTPUT]: 应用方案继承与回退、安全输入下的音量键、按住连发及上下文切换的回归。
// [POS]: 遥控器方案、宿主动作档案与连发规则的回归测试。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateCore

@Test("截图翻译与直接复制沿用旧截图动作的配置编码")
func screenshotActionCompatibility() throws {
    enum LegacyAction: Codable, Equatable { case screenshot(translatesSelection: Bool? = nil) }
    let decoder = JSONDecoder()
    let encoder = JSONEncoder()
    let legacy = try encoder.encode(LegacyAction.screenshot())
    #expect(try decoder.decode(RemoteHostAction.self, from: legacy) == .screenshot())

    let translate = RemoteHostAction.screenshot(translatesSelection: true)
    let legacyTranslate = try encoder.encode(LegacyAction.screenshot(translatesSelection: true))
    #expect(try decoder.decode(RemoteHostAction.self, from: legacyTranslate) == translate)

    let copy = RemoteHostAction.screenshot(copiesSelection: true)
    let current = try encoder.encode(copy)
    #expect(try decoder.decode(RemoteHostAction.self, from: current) == copy)
    #expect(try decoder.decode(LegacyAction.self, from: current) == .screenshot())
}

@Test("Vorsmate 键位保存到独立档案，保留旧配置和无发送按键权限时的动作")
func hostActionProfile() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appending(path: "buttons.json")
    let previous = RemoteProfile()
    try previous.save(replacing: previous, at: url)
    let oldData = try Data(contentsOf: url)
    let original = try previous.applying(.hold(app: nil, button: .power, mode: .repeatSingle))
    var profile = try original.applying(
        .action(app: nil, button: .power, gesture: .single, value: .init(hostAction: .power(.restart))))
    profile = try profile.applying(.addApp(id: "com.example.browser", name: "浏览器"))
    #expect(profile.version == 3)
    try profile.save(replacing: previous, at: url)
    #expect(try Data(contentsOf: url) == oldData)
    #expect(FileManager.default.fileExists(atPath: RemoteProfile.hostActionsLocation(for: url).path))
    let saved = try RemoteProfile.read(from: url)
    #expect(saved == profile)
    #expect(saved.action(for: .ok, gesture: .single) == previous.action(for: .ok, gesture: .single))
    #expect(saved.deviceMap(canPost: false)[UInt64(7) << 32 | UInt64(RemoteButton.power.usage)] == 0)

    let reply = RemoteEditorReply.perform(.power(.restart))
    let decoded = try JSONDecoder().decode(RemoteEditorReply.self, from: JSONEncoder().encode(reply))
    guard case .perform(let received) = decoded else {
        Issue.record("未收到宿主动作")
        return
    }
    #expect(received == .power(.restart))
}

@Test("旧连发设置遇到宿主动作时按住只执行一次")
func hostActionDoesNotRepeat() throws {
    var profile = try RemoteProfile().applying(
        .action(app: nil, button: .power, gesture: .single, value: .init(hostAction: .power(.shutdown))))
    profile = try profile.applying(.hold(app: nil, button: .power, mode: .repeatSingle))
    var gestures = RemoteGestures()
    #expect(gestures.ingest([.power], at: 0, profile: profile).isEmpty)
    #expect(gestures.advance(to: profile.longMilliseconds) == [RemoteStroke(.power, .single)])
    #expect(gestures.advance(to: profile.longMilliseconds + 1000).isEmpty)
    #expect(gestures.ingest([], at: profile.longMilliseconds + 1100, profile: profile).isEmpty)
}

@Test("应用只覆盖指定手势，显式无动作、恢复继承和移除方案可区分")
func applicationInheritance() throws {
    let id = "com.example.browser"
    var p = try RemoteProfile().applying(
        .action(app: nil, button: .left, gesture: .single, value: .init(.previousTrack)))
    let defaultOK = p.action(for: .ok, gesture: .single)
    p = try p.applying(.addApp(id: id, name: "浏览器"))
    p = try p.applying(.action(app: id, button: .left, gesture: .single, value: .init(.none)))
    p = try p.applying(.action(app: nil, button: .left, gesture: .long, value: .init(.volumeUp)))
    p = try p.applying(.hold(app: id, button: .left, mode: .repeatLong))
    let browser = p.resolved(for: id)
    #expect(browser.action(for: .left, gesture: .single).kind == .none)
    #expect(browser.action(for: .left, gesture: .long).kind == .volumeUp)
    #expect(browser.action(for: .ok, gesture: .single) == defaultOK)
    #expect(browser.buttons["left"]?.hold == .repeatLong)
    #expect(p.resolved(for: "com.example.other").action(for: .left, gesture: .single).kind == .previousTrack)
    p = try p.applying(.action(app: id, button: .left, gesture: .single, value: nil))
    #expect(p.resolved(for: id).action(for: .left, gesture: .single).kind == .previousTrack)
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: RemoteProfile.advancedLocation(for: url))
    }
    let legacy = RemoteProfile()
    try legacy.save(replacing: legacy, at: url)
    let before = try Data(contentsOf: url)
    try p.save(replacing: legacy, at: url)
    #expect(try Data(contentsOf: url) == before)
    #expect(FileManager.default.fileExists(atPath: RemoteProfile.advancedLocation(for: url).path))
    #expect(try RemoteProfile.read(from: url) == p)
    p = try p.applying(.removeApp(id: id))
    #expect(p.applications == nil)
    #expect(throws: PreferenceError.self) { try p.applying(.hold(app: id, button: .left, mode: .repeatSingle)) }
}

@Test("版本 1 键位可继续使用，只有新功能要求版本 2；单修饰键仅在执行一次时直通")
func legacyProfileAndHoldRouting() throws {
    let old = Data(#"{"version":1,"buttons":{},"doubleMilliseconds":300,"longMilliseconds":550,"voiceFn":true}"#.utf8)
    let original = try JSONDecoder().decode(RemoteProfile.self, from: old)
    try original.validate()
    var mod = RemoteAction(.shortcut)
    mod.keyCode = 61
    let p = try original.applying(.action(app: nil, button: .left, gesture: .single, value: mod))
    #expect(p.version == 1)
    let source: UInt64 = 0x7_0000_0050
    #expect(p.deviceMap[source] == 0x7_0000_00e6)
    let repeatProfile = try p.applying(.hold(app: nil, button: .left, mode: .repeatSingle))
    #expect(repeatProfile.version == 2)
    #expect(repeatProfile.deviceMap[source] == 0)
    #expect(throws: PreferenceError.self) { try p.applying(.hold(app: nil, button: .voice, mode: .repeatSingle)) }
}

@Test("连发两种目标均只在按住时执行；迟到不补发，释放无尾击")
func holdRepeat() throws {
    for mode in [RemoteHoldMode.repeatSingle, .repeatLong] {
        let p = try RemoteProfile().applying(.action(app: nil, button: .ok, gesture: .long, value: .init(.volumeDown)))
            .applying(.action(app: nil, button: .ok, gesture: .double, value: .init(.mute)))
            .applying(.hold(app: nil, button: .ok, mode: mode))
        var g = RemoteGestures()
        let trigger: RemoteGesture = mode == .repeatSingle ? .single : .long
        #expect(g.ingest([.ok], at: 0, profile: p).isEmpty)
        #expect(g.advance(to: 549).isEmpty)
        #expect(g.advance(to: 550) == [RemoteStroke(.ok, trigger)])
        #expect(g.advance(to: 669).isEmpty)
        #expect(g.advance(to: 670) == [RemoteStroke(.ok, trigger, repeated: true)])
        #expect(g.advance(to: 1100) == [RemoteStroke(.ok, trigger, repeated: true)])
        #expect(g.ingest([], at: 1300, profile: p).isEmpty)
        #expect(g.deadline == nil)
        #expect(g.advance(to: 2000).isEmpty)
        #expect(g.ingest([.ok], at: 2001, profile: p).isEmpty)
        #expect(g.ingest([], at: 2040, profile: p).isEmpty)
        #expect(g.ingest([.ok], at: 2140, profile: p).isEmpty)
        #expect(g.ingest([], at: 2180, profile: p) == [RemoteStroke(.ok, .double)])
    }
}

@Test("切换应用或停用时丢弃待判单击和连发，持续按住的键须先松手")
func cancelHeldContext() throws {
    let p = try RemoteProfile().applying(.action(app: nil, button: .ok, gesture: .double, value: .init(.mute)))
        .applying(.hold(app: nil, button: .ok, mode: .repeatSingle))
    var g = RemoteGestures()
    _ = g.ingest([.ok], at: 0, profile: p)
    _ = g.advance(to: 550)
    g.cancel(holding: [.ok])
    #expect(g.ingest([.ok], at: 600, profile: p).isEmpty)
    #expect(g.advance(to: 1600).isEmpty)
    #expect(g.ingest([], at: 1700, profile: p).isEmpty)
    _ = g.ingest([.ok], at: 1900, profile: p)
    _ = g.ingest([], at: 1920, profile: p)
    g.cancel(holding: [])
    #expect(g.advance(to: 2300).isEmpty)
}

@Test("应用禁用连发目标后，长按和松开都不触发另一个动作")
func disabledRepeatTarget() throws {
    let id = "example.editor"
    for mode in [RemoteHoldMode.repeatSingle, .repeatLong] {
        let target: RemoteGesture = mode == .repeatSingle ? .single : .long
        let profile = try RemoteProfile()
            .applying(.action(app: nil, button: .ok, gesture: .long, value: .init(.mute)))
            .applying(.hold(app: nil, button: .ok, mode: mode))
            .applying(.addApp(id: id, name: "编辑器"))
            .applying(.action(app: id, button: .ok, gesture: target, value: .init(.none)))
            .resolved(for: id)
        var gestures = RemoteGestures()
        _ = gestures.ingest([.ok], at: 0, profile: profile)
        #expect(gestures.advance(to: 550).isEmpty)
        #expect(gestures.deadline == nil)
        #expect(gestures.ingest([], at: 800, profile: profile).isEmpty)
    }
}

@Test("空白按键仅设置执行方式时保留原生按键，显式禁用时接管")
func unassignedHoldMode() throws {
    let id = "example.editor"
    let original = RemoteProfile()
    for mode in RemoteHoldMode.allCases {
        #expect(try original.applying(.hold(app: nil, button: .left, mode: mode)) == original)
    }
    let profile = try original.applying(.addApp(id: id, name: "编辑器"))
        .applying(.hold(app: id, button: .left, mode: .once))
    #expect(profile.resolved(for: id).deviceMap == original.deviceMap)
    let disabled = try profile.applying(.action(app: id, button: .left, gesture: .single, value: .init(.none)))
    #expect(disabled.resolved(for: id).deviceMap[0x7_0000_0050] == 0)
    #expect(disabled.resolved(for: id).deviceMap(canPost: false)[0x7_0000_0050] == 0)
}

@Test("同时编辑同一份旧配置只有一次保存成功，首次升级保留原件")
func concurrentProfileUpgrade() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "buttons.json")
    let original = RemoteProfile()
    try original.save(replacing: original, at: url)
    let before = try Data(contentsOf: url)
    let winners = try await withThrowingTaskGroup(of: RemoteProfile?.self) { group in
        for i in 0..<24 {
            group.addTask {
                let edited = try original.applying(.addApp(id: "test.app.\(i)", name: "App \(i)"))
                do {
                    try edited.save(replacing: original, at: url)
                    return edited
                } catch PreferenceError.changedOnDisk { return nil }
            }
        }
        var saved: [RemoteProfile] = []
        for try await result in group {
            if let result { saved.append(result) }
        }
        return saved
    }
    #expect(winners == [try RemoteProfile.read(from: url)])
    #expect(try Data(contentsOf: url) == before)
}

@Test("安全输入只放行原生音量控制，退出后恢复多手势接管")
func nativeVolumeDuringSecureInput() throws {
    let profile = try RemoteProfile()
        .applying(.action(app: nil, button: .volumeUp, gesture: .single, value: .init(.volumeUp)))
        .applying(.action(app: nil, button: .volumeUp, gesture: .double, value: .init(.previousTrack)))
        .applying(.action(app: nil, button: .volumeDown, gesture: .single, value: .init(.volumeDown)))
        .applying(.action(app: nil, button: .volumeDown, gesture: .long, value: .init(.mute)))
    let up: UInt64 = 0x7_0000_0080
    let down: UInt64 = 0x7_0000_0081
    let normal = profile.deviceMap
    #expect(normal[up] == 0)
    #expect(normal[down] == 0)
    #expect(profile.deviceMap(canPost: true, secureInput: true) == normal.filter { $0.key != up && $0.key != down })
    #expect(profile.deviceMap(canPost: true, secureInput: false) == normal)

    let custom =
        try profile
        .applying(.action(app: nil, button: .volumeUp, gesture: .single, value: .init(.mute)))
        .applying(.action(app: nil, button: .volumeDown, gesture: .single, value: .init(.none)))
    #expect(custom.deviceMap(canPost: true, secureInput: true) == normal)
}

@Test("没有发送权限时，应用禁用确定键或只给它配双击也不会漏出回车")
func confirmWithoutPostPermission() throws {
    let id = "example.editor"
    let profile = try RemoteProfile()
        .applying(.addApp(id: id, name: "编辑器"))
        .applying(.action(app: id, button: .ok, gesture: .single, value: .init(.none)))
    #expect(profile.resolved(for: id).deviceMap(canPost: false)[0x7_0000_0028] == 0)
    let double = try profile.applying(.action(app: id, button: .ok, gesture: .double, value: .dictationShortcut))
        .applying(.action(app: nil, button: .left, gesture: .single, value: .dictationShortcut))
        .resolved(for: id)
    let map = double.deviceMap(canPost: false)
    #expect(map[0x7_0000_0028] == 0)
    #expect(map[0x7_0000_0050] == nil)
}
