// [INPUT]: 内置与可选资源计数插件、AppModel、PanelView 与临时配置存储。
// [OUTPUT]: 边界/成对/分类/多模块顺序与启停、幂等启停、持久化失败、防锁屏恢复、同一身份的额度缓存、禁用不刷新、时间对照按序分组与跨分类指示点响应式刷新测试。
// [POS]: 内置宿主生命周期与主面板组织回归，不调用设备 API。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Combine
import Foundation
import Testing
import VorsmateCore
import VorsmateSystem

@testable import Vorsmate

@Suite("插件宿主")
@MainActor
struct PluginHostTests {
    // 覆盖全开/全关、单插件边界、任意两插件成对组合、按分类组合及确定性伪随机子集，避免随插件数按 2^N 指数膨胀。
    @Test("边界、成对、分类及多模块组合保留顺序且关闭立即释放资源")
    func combinations() throws {
        let ids = PluginID.allCases
        let probes = ids.map { PluginProbe(id: $0) }
        var saved: Set<PluginID> = []
        let host = PluginHost(plugins: probes, disabled: [], persist: { saved = $0 })
        host.panelDidChangeVisibility(true)
        host.start()
        defer { host.stop() }

        func verify(disabled: Set<PluginID>, label: String) throws {
            for id in saved.symmetricDifference(disabled) {
                try host.setEnabled(!disabled.contains(id), for: id)
            }
            guard saved == disabled, host.enabledIDs == ids.filter({ !disabled.contains($0) }),
                probes.allSatisfy({ probe in
                    let enabled = !disabled.contains(probe.id)
                    return probe.starts - probe.stops == (enabled ? 1 : 0)
                        && probe.shows == probe.starts && probe.visible == enabled
                })
            else {
                Issue.record("组合 \(label) 的启用顺序、保存或显隐分发不正确")
                return
            }
        }

        try verify(disabled: [], label: "all-enabled")
        try verify(disabled: Set(ids), label: "all-disabled")
        for id in ids {
            try verify(disabled: [id], label: "single-disabled-\(id.rawValue)")
            try verify(disabled: Set(ids).subtracting([id]), label: "single-enabled-\(id.rawValue)")
        }

        for first in 0..<ids.count {
            for second in (first + 1)..<ids.count {
                let pair: Set<PluginID> = [ids[first], ids[second]]
                try verify(disabled: pair, label: "pair-disabled-\(first)-\(second)")
                try verify(disabled: Set(ids).subtracting(pair), label: "pair-enabled-\(first)-\(second)")
            }
        }

        let categories = PluginCategory.allCases
        for categoryMask in 0..<(1 << categories.count) {
            let disabledCategories = Set(
                categories.enumerated().compactMap { (categoryMask & (1 << $0.offset)) == 0 ? nil : $0.element })
            let disabled = Set(ids.filter { disabledCategories.contains($0.defaultCategory) })
            try verify(disabled: disabled, label: "category-\(categoryMask)")
        }
        for count in 1..<ids.count {
            try verify(disabled: Set(ids.prefix(count)), label: "prefix-\(count)")
        }
        try verify(
            disabled: Set(ids.enumerated().compactMap { $0.offset.isMultiple(of: 2) ? $0.element : nil }),
            label: "even")
        try verify(
            disabled: Set(ids.enumerated().compactMap { !$0.offset.isMultiple(of: 2) ? $0.element : nil }),
            label: "odd")

        var state: UInt64 = 0x564F_4C41_4952_2026
        let fullMask = (UInt64(1) << UInt64(ids.count)) - 1
        for step in 0..<256 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            let mask = (z ^ (z >> 31)) & fullMask
            let disabled = Set(
                ids.enumerated().compactMap { (mask & (UInt64(1) << UInt64($0.offset))) == 0 ? nil : $0.element })
            if step.isMultiple(of: 2) {
                try verify(disabled: disabled, label: "random-toggle-\(step)")
            } else {
                saved = disabled
                host.applyDisabled(disabled)
                #expect(host.enabledIDs == ids.filter { !disabled.contains($0) })
                #expect(
                    probes.allSatisfy { probe in
                        let enabled = !disabled.contains(probe.id)
                        return probe.starts - probe.stops == (enabled ? 1 : 0)
                            && probe.shows == probe.starts && probe.visible == enabled
                    })
            }
        }

        host.stop()
        host.stop()
        #expect(probes.allSatisfy { $0.stops == $0.starts })
        host.start()
        host.start()
        #expect(probes.allSatisfy { $0.starts - $0.stops == (saved.contains($0.id) ? 0 : 1) })
    }

    @Test("面板内切换开关只通知目标模块，同一显隐状态不重复刷新", arguments: PluginID.allCases)
    func toggleWhileVisible(id: PluginID) throws {
        let probes = PluginID.allCases.map { PluginProbe(id: $0) }
        let target = try #require(probes.first { $0.id == id })
        let host = PluginHost(plugins: probes, disabled: [], persist: { _ in })
        host.start()
        host.panelDidChangeVisibility(true)
        host.panelDidChangeVisibility(true)
        try host.setEnabled(false, for: id)
        try host.setEnabled(false, for: id)
        #expect(!target.visible && target.stops == 1)
        try host.setEnabled(true, for: id)
        try host.setEnabled(true, for: id)
        #expect(target.visible && target.starts == 2 && target.shows == 2)
        #expect(probes.filter { $0.id != id }.allSatisfy { $0.shows == 1 && $0.stops == 0 })
        host.stop()
    }
    @Test("失败保存不停止插件；成功设置跨实例生效")
    func persistence() throws {
        let probe = PluginProbe(id: .fan)
        let bad = PluginHost(plugins: [probe], disabled: []) { _ in throw CocoaError(.fileWriteUnknown) }
        bad.start()
        #expect(throws: (any Error).self) { try bad.setEnabled(false, for: .fan) }
        #expect(probe.stops == 0)
        bad.stop()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PreferencesStore(url: folder.appending(path: "settings.json"))
        let host = PluginHost(plugins: [], disabled: []) { disabled in
            var preferences = Preferences()
            preferences.disabledPlugins = disabled
            try store.save(preferences)
        }
        try host.setEnabled(false, for: .fan)
        let restored = PluginHost(plugins: [probe], disabled: try store.load().disabledPlugins) { _ in }
        restored.start()
        #expect(probe.starts == 1)
        try restored.setEnabled(true, for: .fan)
        #expect(probe.starts == 2)
        restored.stop()
    }

    @Test("调度中心关闭窗口默认关闭，独立启停且预览不安装监听")
    func missionControlCloseLifecycle() {
        let model = AppModel(previewOptions: PreviewOptions(arguments: ["--preview"]))
        defer { model.stop() }
        #expect(!model.enabledPlugins.contains(.missionControlClose))
        #expect(model.missionControlClose.status == .inactive)
        model.setPlugin(.missionControlClose, enabled: true)
        #expect(model.missionControlClose.status == .ready)
        #expect(model.orderedEnabledPlugins.contains(.missionControlClose))
        #expect(!model.orderedOverviewPlugins.contains(.missionControlClose))
        #expect(model.windowDrag.status == .inactive)
        #expect(!model.missionControlClose.sample(at: .zero))
        model.setPlugin(.missionControlClose, enabled: false)
        #expect(model.missionControlClose.status == .inactive)
    }

    @Test("窗口拖动默认关闭，内存预览可改键、停用并重新启用")
    func windowDragLifecycle() {
        let model = AppModel(previewOptions: PreviewOptions(arguments: ["--preview"]))
        defer { model.stop() }
        #expect(!model.enabledPlugins.contains(.windowDrag))
        #expect(model.windowDrag.status == .inactive)
        model.setPlugin(.windowDrag, enabled: true)
        #expect(model.windowDrag.status == .ready)
        #expect(model.orderedEnabledPlugins.contains(.windowDrag))
        #expect(!model.orderedOverviewPlugins.contains(.windowDrag))
        model.setWindowDragModifier(.commandOption)
        model.setPlugin(.windowDrag, enabled: false)
        model.panelVisible = true
        model.panelDidShow()
        #expect(model.windowDrag.status == .inactive)
        model.setPlugin(.windowDrag, enabled: true)
        #expect(model.windowDrag.modifier == .commandOption)
        #expect(model.windowDrag.status == .ready)
    }

    @Test("待办预览只在明确预览时启用，并直接打开一级分类")
    func tasksPreviewRequiresExplicitPreviewMode() {
        let detail = "--preview-tasks-detail"
        let regular = PreviewOptions(arguments: [detail, "--preview-dark", "--preview-popover"])
        var prefs = Preferences()
        regular.apply(to: &prefs)
        #expect(!regular.enabled && !regular.dark && !regular.popover)
        #expect(regular.initialCategory == nil && regular.initialSection == nil)
        #expect(!prefs.tasksEnabled)

        let preview = PreviewOptions(arguments: ["--preview", detail])
        preview.apply(to: &prefs)
        #expect(preview.initialCategory == .tasks && preview.initialSection == nil)
        #expect(prefs.tasksEnabled)
    }

    @Test("每个模块都有面板登记；模拟工具只通过明确的预览选项启用")
    func panelRegistrationCoverage() {
        let model = AppModel(previewOptions: PreviewOptions(arguments: ["--preview"]))
        defer { model.stop() }
        #expect(PluginID.allCases.allSatisfy { model.panelPlugin($0)?.plugin.id == $0 })
        #expect(!model.enabledPlugins.contains(.coverArchive) && !model.enabledPlugins.contains(.openList))
        let fixture = AppModel(
            previewOptions: PreviewOptions(arguments: ["--preview", "--preview-tool-integrations"]))
        defer { fixture.stop() }
        #expect(
            PluginCategory.tools.orderedPlugins(in: fixture.orderedEnabledPlugins) == [
                .coverArchive, .openList, .imageHost,
            ])
    }

    @Test("停用模块和退出会释放防锁屏，重新启用模块会恢复已保存开关")
    func keepAwakeModeWithPluginLifecycle() {
        let model = AppModel(previewOptions: PreviewOptions(arguments: ["--preview"]))
        defer { model.stop() }
        #expect(model.enabledPlugins.contains(.keepAwake))
        #expect(!model.keepAwake.isEnabled)
        model.keepAwake.setEnabled(true)
        #expect(model.keepAwake.isEnabled)
        #expect(model.categoryIndicator(for: .system) == .active)
        model.setPlugin(.keepAwake, enabled: false)
        #expect(!model.keepAwake.isEnabled)
        #expect(model.keepAwake.preferredEnabled)
        model.setPlugin(.keepAwake, enabled: true)
        #expect(model.keepAwake.isEnabled)
        model.stop()
        #expect(!model.keepAwake.isEnabled)
        #expect(model.keepAwake.preferredEnabled)
    }

    @Test("防锁屏兼容旧配置，重开恢复开关，保存冲突时保留运行状态")
    func keepsAwakeAcrossLaunches() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PreferencesStore(url: directory.appending(path: "settings.json"))
        try Data(#"{"version":1,"weatherEnabled":true}"#.utf8).write(to: store.url)

        var preferences = try store.load()
        #expect(!preferences.keepAwakeEnabled)
        func launch() -> KeepAwakeController {
            let controller = KeepAwakeController(preview: true, preferredEnabled: preferences.keepAwakeEnabled) {
                enabled in
                var next = preferences
                next.keepAwakeEnabled = enabled
                try store.save(next, replacing: preferences)
                preferences = next
            }
            controller.activate()
            return controller
        }

        let first = launch()
        #expect(first.setEnabled(true))
        first.deactivate()
        preferences = try store.load()
        #expect(preferences.keepAwakeEnabled && preferences.weatherEnabled)

        let reopened = launch()
        #expect(reopened.isEnabled)
        var external = preferences
        external.marketsEnabled = true
        try store.save(external, replacing: preferences)
        #expect(!reopened.setEnabled(false))
        #expect(reopened.preferredEnabled && reopened.isEnabled && reopened.error != nil)

        preferences = try store.load()
        #expect(reopened.setEnabled(false))
        preferences = try store.load()
        #expect(!launch().isEnabled)
        #expect(preferences.weatherEnabled && preferences.marketsEnabled)
    }

    @Test("时间对照与其他信息模块一起排序，待办分类独立")
    func informationOrderAfterMovingTimeComparison() {
        let model = AppModel(
            previewOptions: PreviewOptions(arguments: ["--preview", "--preview-information", "--preview-tasks"]))
        defer { model.stop() }

        let information = PluginCategory.information
        #expect(information.orderedPlugins(in: model.orderedEnabledPlugins) == [.time, .weather, .markets])
        model.movePlugin(.time, in: information, by: 1)
        #expect(information.orderedPlugins(in: model.orderedEnabledPlugins) == [.weather, .time, .markets])
        model.movePlugin(.tasks, in: information, by: -1)
        #expect(information.orderedPlugins(in: model.orderedEnabledPlugins) == [.weather, .time, .markets])
        #expect(PluginCategory.tasks.orderedPlugins(in: model.orderedEnabledPlugins) == [.tasks])
    }

    @Test("子模型状态变更时 AppModel 转发 objectWillChange 以刷新跨分类指示点")
    func appModelForwardsChildObjectWillChangeForCategoryIndicators() async {
        let model = AppModel(previewOptions: PreviewOptions(arguments: ["--preview"]))
        model.panelVisible = true
        var changes = 0
        let cancellable = model.objectWillChange.sink { _ in
            changes += 1
        }
        defer {
            cancellable.cancel()
            model.stop()
        }

        let before = changes
        model.setPlugin(.translate, enabled: true)
        #expect(model.categoryIndicator(for: .tools) == .none)

        model.translation.saveAPIKey("")
        #expect(changes > before)
        #expect(model.categoryIndicator(for: .tools) == .error)

        let afterError = changes
        model.shutdown.start(.shutdown)
        #expect(changes > afterError)
        #expect(model.categoryIndicator(for: .system) == .active)
        model.shutdown.cancel()
        model.panelVisible = false
        let closed = changes
        model.shutdown.start(.shutdown)
        #expect(changes == closed)
        model.shutdown.cancel()
        model.panelVisible = true
        let reopened = changes
        model.shutdown.start(.shutdown)
        #expect(changes > reopened)
        model.shutdown.cancel()
    }
}

@MainActor
private final class PluginProbe: VorsmatePlugin {
    let id: PluginID
    var starts = 0
    var stops = 0
    var shows = 0
    var visible = false
    init(id: PluginID) { self.id = id }
    func activate() { starts += 1 }
    func deactivate() { stops += 1 }
    func panelDidChangeVisibility(_ visible: Bool) {
        self.visible = visible
        if visible { shows += 1 }
    }
}

@MainActor
@Test("同一已核实账号重查时保留上次读数，隐藏时清除并忽略迟到结果")
func agentQuotaVisibilityAndCache() async throws {
    let model = AppModel(previewOptions: PreviewOptions(arguments: ["--preview", "--preview-agent-quota"]))
    defer { model.stop() }
    let feed = model.agentQuotaFeed
    await feed.refresh(.copilot, identify: { "test-account" }, read: { _ in AgentQuotaSource.copilot.preview })
    await feed.refresh(.codex, identify: { "test-account" }, read: { _ in AgentQuotaSource.codex.preview })
    await feed.refresh(
        .copilot, identify: { "test-account" },
        read: { _ in
            #expect(feed.readings[.copilot]?.limits == AgentQuotaSource.copilot.preview)
            model.setQuotaSource(.copilot, visible: false)
            return AgentQuotaSource.copilot.preview
        })
    #expect(model.hiddenAgentQuotaSources == ["copilot"])
    #expect(feed.readings[.copilot] == nil && feed.pending[.copilot] == nil)
    let previous = try #require(feed.readings[.codex])
    await feed.refresh(.codex, identify: { "test-account" }, read: { _ in [] })
    #expect(feed.readings[.codex]?.date == previous.date)
    #expect(feed.readings[.codex]?.limits == previous.limits)
    #expect(feed.readings[.codex]?.failed == true)
    await feed.refresh(.codex, identify: { "test-account" }, read: { _ in AgentQuotaSource.codex.preview })
    #expect(feed.readings[.codex]?.failed == false)
    model.setQuotaSource(.copilot, visible: true)
    #expect(model.hiddenAgentQuotaSources.isEmpty)
    #expect(feed.readings[.copilot] == nil)
}
