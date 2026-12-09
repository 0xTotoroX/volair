// [INPUT]: 临时文件目录、两台模拟 Mac 的配置与现有本地凭据设置。
// [OUTPUT]: 双向回读、离线冲突、历史恢复及便携字段边界的断言。
// [POS]: 使用临时目录验证实际读写和合并，不依赖 iCloud 文件协调服务。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing

@testable import VorsmateCore

@Test func cloudConfigurationSynchronizesBothDirectionsWithoutItselfCreatingVersions() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let journal = ConfigurationJournal<String>(localDirectory: directory)
    let initial = try #require(journal.synchronize(local: "A", base: nil).current)
    let adopted = try journal.synchronize(local: "A", base: nil)
    #expect(adopted.current?.id == initial.id)
    #expect(adopted.history.count == 1)

    let macA = try #require(journal.synchronize(local: "B", base: initial.id).current)
    #expect(try journal.synchronize(local: "A", base: initial.id).current?.id == macA.id)
    let macB = try #require(journal.synchronize(local: "C", base: macA.id).current)
    let roundTrip = try journal.synchronize(local: "B", base: macA.id)
    #expect(roundTrip.current?.id == macB.id)
    #expect(roundTrip.history.map(\.value) == ["C", "B", "A"])
}

@Test func cloudConfigurationPreservesOfflineConflictsAndExplicitRestores() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let journal = ConfigurationJournal<String>(localDirectory: directory)
    let baseline = try #require(journal.synchronize(local: "基线", base: nil).current)
    let first = try #require(journal.synchronize(local: "甲", base: baseline.id).current)
    let conflict = try journal.synchronize(local: "乙", base: baseline.id)
    #expect(conflict.needsChoice)
    #expect(conflict.heads.count == 2)
    #expect(conflict.history.count == 3)
    #expect(try journal.synchronize(local: "乙", base: baseline.id).history.count == 3)
    #expect(throws: CloudConfigurationError.historyChanged) {
        _ = try journal.synchronize(
            local: "乙", base: baseline.id, choice: .restore(first.id), expectedHeads: [first.id])
    }
    let resolved = try journal.synchronize(
        local: "乙", base: baseline.id, choice: .restore(first.id), expectedHeads: conflict.heads)
    #expect(resolved.current?.value == "甲")
    #expect(resolved.history.dropFirst().map(\.value).contains("乙"))

    let newMac = try journal.synchronize(local: "丙", base: nil)
    #expect(newMac.needsChoice)
    let reset = try journal.synchronize(
        local: "丙", base: nil, choice: .restore(baseline.id), expectedHeads: newMac.heads)
    #expect(reset.current?.value == "基线")
    #expect(reset.history.dropFirst().map(\.value).contains("丙"))
}

@Test func cloudConfigurationKeepsHostStateAndRemotePathsLocal() throws {
    var old = Preferences()
    old.pluginOrder = [.weather, .time]
    old.weatherEnabled = true
    old.openListEnabled = true
    old.translation.targetLanguage = .simplifiedChinese
    var new = Preferences()
    new.remoteEnabled = true
    new.translation.engine = .openAICompatible
    PortablePreferences(old).apply(to: &new)
    #expect(new.weatherEnabled)
    #expect(new.pluginOrder == old.pluginOrder)
    #expect(new.translation.targetLanguage == .simplifiedChinese)
    #expect(new.translation.engine == .openAICompatible)
    #expect(new.remoteEnabled)
    #expect(!new.openListEnabled)

    var profile = RemoteProfile()
    var app = RemoteAction(.openApplication)
    app.bundleID = "example.app"
    app.path = "/Users/example/Private/App.app"
    var binding = RemoteBinding()
    binding.single = app
    profile.buttons[RemoteButton.home.rawValue] = binding
    let portable = profile.portable
    try portable.validate()
    #expect(portable.buttons[RemoteButton.home.rawValue]?.single.path == "/")
    #expect(portable.restoringPaths(from: profile) == profile)
    #expect(portable.portable == portable)
}
