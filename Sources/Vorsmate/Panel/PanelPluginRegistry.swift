// [INPUT]: 应用已装配的模块、生命周期和模块本身的状态。
// [OUTPUT]: 同一份登记提供启停、观察信号、可用性、分类指示和接收面板可见状态的界面入口，待办登记提供一级页内容，虚构账号只用于测试模式的额度展示。
// [POS]: 面板应用的组合层；系统驱动与纯规则不依赖面板。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Combine
import SwiftUI
import VorsmateCore
import VorsmateSystem

enum PanelPluginIndicator: Int, Comparable {
    case none
    case active
    case error

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

@MainActor
struct PanelPluginRegistration {
    struct RowContext {
        let expanded: Binding<Bool>
        let panelVisible: Bool
        let configurationAvailable: Bool
        let protectInteraction: (Bool) -> Void
    }

    let plugin: any VorsmatePlugin
    let changes: ObservableObjectPublisher?
    let available: () -> Bool
    let indicator: () -> PanelPluginIndicator
    let attentionOnly: Bool
    let row: (RowContext) -> AnyView

    var showsInOverview: Bool { !attentionOnly || indicator() == .error }

    init<Row: View>(
        plugin: any VorsmatePlugin, changes: ObservableObjectPublisher? = nil,
        available: @escaping () -> Bool = { true },
        indicator: @escaping () -> PanelPluginIndicator = { .none },
        attentionOnly: Bool = false,
        @ViewBuilder row: @escaping (RowContext) -> Row
    ) {
        self.plugin = plugin
        self.changes = changes
        self.available = available
        self.indicator = indicator
        self.attentionOnly = attentionOnly
        self.row = { context in AnyView(row(context)) }
    }
}

@MainActor
extension AppModel {
    func registerPanelPlugins() -> [PanelPluginRegistration] {
        let channelPlugins = controllers.map { controller in
            PanelPluginRegistration(
                plugin: BuiltinPlugin(
                    id: controller.channel.pluginID, activate: { controller.start() },
                    deactivate: { controller.stop() }, visibility: { if $0 { controller.refresh() } }),
                changes: controller.objectWillChange,
                indicator: { controller.error == nil ? .none : .error },
                row: { context in
                    ChannelView(controller: controller, expanded: context.expanded)
                        .disabled(!context.configurationAvailable)
                })
        }
        let fan = fan
        let shutdown = shutdown
        let unattendedAuth = unattendedAuth
        let keepAwake = keepAwake
        let windowDrag = windowDrag
        let translation = translation
        let tasks = tasks
        let enablesFanHelperInstallation = !development
        let remote = remote

        let time = PanelPluginRegistration(plugin: BuiltinPlugin(id: .time)) { context in
            TimeComparisonView(
                isExpanded: context.expanded, panelVisible: context.panelVisible,
                protectInteraction: context.protectInteraction)
        }
        return [time] + channelPlugins + [
            PanelPluginRegistration(
                plugin: BuiltinPlugin(
                    id: .fan, activate: { fan.activate() }, deactivate: { fan.stop() },
                    visibility: { fan.setPanelVisible($0) }),
                changes: fan.objectWillChange,
                indicator: { fan.error != nil || fan.snapshot.safetyPause != nil ? .error : .none },
                row: { context in
                    FanView(
                        model: fan, expanded: context.expanded, panelVisible: context.panelVisible,
                        enablesHelperInstallation: enablesFanHelperInstallation)
                }),
            PanelPluginRegistration(
                plugin: BuiltinPlugin(
                    id: .quickShutdown, activate: { shutdown.activate() }, deactivate: { shutdown.deactivate() },
                    visibility: { shutdown.panelDidChangeVisibility($0) }),
                changes: shutdown.objectWillChange,
                indicator: {
                    if shutdown.error != nil { return .error }
                    return shutdown.canCancel || shutdown.executing ? .active : .none
                },
                row: { context in
                    ShutdownSummary(
                        controller: shutdown, expanded: context.expanded,
                        protectInteraction: context.protectInteraction)
                }),
            PanelPluginRegistration(
                plugin: BuiltinPlugin(
                    id: .unattendedAuth, activate: { unattendedAuth.activate() },
                    deactivate: { unattendedAuth.deactivate() },
                    visibility: { unattendedAuth.panelDidChangeVisibility($0) }),
                changes: unattendedAuth.objectWillChange,
                indicator: {
                    if unattendedAuth.errorMessage != nil
                        || unattendedAuth.passwordInvalidated
                        || (unattendedAuth.isEnabled && !unattendedAuth.accessibilityTrusted)
                    {
                        return .error
                    }
                    return (unattendedAuth.isEnabled || unattendedAuth.isResuming) ? .active : .none
                },
                row: { context in
                    UnattendedAuthView(
                        controller: unattendedAuth, expanded: context.expanded,
                        protectInteraction: context.protectInteraction)
                }),
            PanelPluginRegistration(
                plugin: BuiltinPlugin(
                    id: .keepAwake, activate: { keepAwake.activate() }, deactivate: { keepAwake.deactivate() }),
                changes: keepAwake.objectWillChange,
                indicator: {
                    if keepAwake.error != nil { return .error }
                    return keepAwake.isEnabled ? .active : .none
                },
                row: { context in
                    KeepAwakeView(controller: keepAwake).disabled(!context.configurationAvailable)
                }),
            PanelPluginRegistration(
                plugin: BuiltinPlugin(
                    id: .windowDrag, activate: { windowDrag.start() }, deactivate: { windowDrag.stop() },
                    visibility: { if $0 { windowDrag.refresh() } }),
                changes: windowDrag.objectWillChange,
                indicator: { windowDrag.status.needsAttention ? .error : .none },
                attentionOnly: true,
                row: { _ in
                    WindowDragSectionView(monitor: windowDrag)
                }),
            PanelPluginRegistration(
                plugin: remote, changes: remote.objectWillChange, available: { remote.available },
                indicator: { remote.issue != nil || remote.actionError != nil ? .error : .none },
                row: { [weak self] context in
                    if let self {
                        RemoteRow(
                            plugin: remote, model: self, expanded: context.expanded,
                            protectInteraction: context.protectInteraction)
                    }
                }),
            PanelPluginRegistration(
                plugin: translation, changes: translation.objectWillChange,
                indicator: {
                    if translation.hotKeyConflict != nil || translation.feedbackIsError { return .error }
                    return translation.busy || translation.translating || translation.ocrRunning ? .active : .none
                },
                row: { context in
                    TranslationSectionView(
                        model: translation, expanded: context.expanded, protectInteraction: context.protectInteraction)
                }),
            PanelPluginRegistration(
                plugin: tasks, changes: tasks.objectWillChange,
                indicator: {
                    if tasks.actionError != nil { return .error }
                    return tasks.loading || tasks.mutating ? .active : .none
                },
                row: { context in
                    TasksPageView(model: tasks, protectInteraction: context.protectInteraction)
                }),
            PanelPluginRegistration(
                plugin: BuiltinPlugin(id: .weather, deactivate: { [weather] in weather.clear() }),
                row: { [weak self, weather, informationClient] context in
                    WeatherSection(
                        feed: weather, city: self?.weatherCity, client: informationClient,
                        visible: context.panelVisible, expanded: context.expanded,
                        selectCity: { [weak self] in self?.selectWeatherCity($0) },
                        protectInteraction: context.protectInteraction)
                }),
            PanelPluginRegistration(
                plugin: BuiltinPlugin(
                    id: .markets,
                    deactivate: { [marketFeeds] in
                        for feed in marketFeeds.values { feed.clear() }
                    }),
                row: { [marketFeeds, informationClient] context in
                    MarketsSection(
                        feeds: marketFeeds, client: informationClient,
                        visible: context.panelVisible, expanded: context.expanded)
                }),
            PanelPluginRegistration(
                plugin: BuiltinPlugin(
                    id: .githubContributions,
                    deactivate: { [githubContributions] in
                        githubContributions.clear()
                    }),
                row: { [githubContributions, preview] context in
                    GitHubContributionsView(
                        feed: githubContributions, visible: context.panelVisible,
                        expanded: context.expanded
                    ) {
                        if preview { return GitHubContributionsClient.preview() }
                        return try await GitHubContributionsClient.read()
                    }
                }),
            PanelPluginRegistration(
                plugin: BuiltinPlugin(id: .agentQuota, deactivate: { [agentQuotaFeed] in agentQuotaFeed.clear() }),
                row: { [weak self, preview, agentQuotaFeed] context in
                    AgentQuotaSection(
                        feed: agentQuotaFeed, preview: preview,
                        previewEmail: preview ? self?.antigravity.currentCLIEmail ?? "alpha@example.com" : nil,
                        visible: context.panelVisible,
                        expanded: context.expanded,
                        hidden: self?.hiddenAgentQuotaSources ?? [],
                        setVisible: { [weak self] in self?.setQuotaSource($0, visible: $1) })
                }),
            PanelPluginRegistration(
                plugin: BuiltinPlugin(id: .widgets),
                row: { [weak self] context in
                    if let self {
                        WidgetSection(
                            sources: self.widgetSources, visible: context.panelVisible,
                            expanded: context.expanded, protectInteraction: context.protectInteraction,
                            save: self.updateWidgetSources)
                    }
                }),
            missionControlClose.registration,
            coverArchive.registration,
            imageHost.registration,
            openList.registration,
            moleCleanup.registration,
            antigravity.registration,
        ]
    }
}

extension Channel {
    var pluginID: PluginID {
        switch self {
        case .inputSource: .inputSource
        case .audioInput: .audioInput
        case .audioOutput: .audioOutput
        }
    }
}
