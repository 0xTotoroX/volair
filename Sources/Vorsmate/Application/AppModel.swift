// [INPUT]: 系统驱动、PreferencesStore、SMAppService 与更新模型。
// [OUTPUT]: 插件装配、本机菜单栏固定入口和显示偏好、行情内存采样上限、配置与开关、iCloud 偏好回读、可见性分发、开发版与隔离预览、跨插件登录变更时作废旧额度和维护入口。
// [POS]: 应用组合入口；通过 PluginHost 控制各模块资源；关机先释放已授权助手再走系统事件。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import Combine
import ServiceManagement
import VorsmateCore
import VorsmateFan
import VorsmateSystem

@MainActor
final class AppModel: ObservableObject {
    let previewOptions: PreviewOptions
    @Published private(set) var menuBar: MenuBarPreferences
    @Published private(set) var pinnedPanel: PluginID?
    private var panelReady = false
    private var pinnedRefreshPending = false

    var visiblePins: [PluginID] {
        menuBar.pins.isEmpty ? [] : menuBar.visible(in: orderedEnabledPlugins)
    }

    func setPin(_ id: PluginID, pinned: Bool) {
        guard !pinned || enabledPlugins.contains(id) else { return }
        menuBar.setPin(id, pinned: pinned, defaults: preview ? nil : .standard)
        if !pinned && pinnedPanel == id { showPin(nil) }
    }

    func setUnattendedDisplay(_ display: UnattendedDisplay) {
        menuBar.setDisplay(display, defaults: preview ? nil : .standard)
    }

    func showPin(_ id: PluginID?) {
        if let id, !visiblePins.contains(id) { return }
        guard pinnedPanel != id else { return }
        pinnedPanel = id
        pinnedRefreshPending = id == .antigravity
    }

    // 菜单栏点入等同于主动打开列表。原生弹层就绪前不发请求。
    func pinnedPanelAppeared() {
        guard panelReady, panelVisible, pinnedRefreshPending, pinnedPanel == .antigravity else { return }
        pinnedRefreshPending = false
        antigravity.accountListOpened()
    }

    var preview: Bool { previewOptions.enabled }
    let development: Bool
    let maintenance: Bool
    let canManageLogin: Bool
    private let canUseFanHelper: Bool
    lazy var fan = FanModel(
        preview: preview, savedProfiles: preferences.fanProfiles,
        driver: preview ? nil : SystemFanModelDriver(canUseHelper: canUseFanHelper)
    ) { [weak self] profiles in
        try self?.save { $0.fanProfiles = profiles }
    }
    lazy var shutdown = ShutdownController(
        driver: preview
            ? PreviewShutdownDriver(longList: previewOptions.longList)
            : SystemShutdownDriver(systemAction: SystemShutdownDriver.appleScript),
        policy: preferences.shutdownPolicy,
        persist: { [weak self] policy in try self?.save { $0.shutdownPolicy = policy } },
        prepareSystemAction: { [weak self] in
            guard let self else { return }
            if self.canUseFanHelper && SMAppService.daemon(plistName: FanServiceIdentity.plist).status == .enabled {
                try await self.fan.releaseForShutdown()
            }
        },
        recoverPreparedAction: { [weak self] in
            self?.fan.resumeAfterShutdownFailure()
        })
    lazy var unattendedAuth: UnattendedAuthController = {
        if preview {
            return UnattendedAuthController(
                driver: PreviewUnattendedAuthDriver(trusted: !previewOptions.unattendedRestore),
                passwordStore: InMemoryUnattendedPasswordStore(
                    initialPassword: previewOptions.unattendedActive || previewOptions.unattendedRestore
                        ? "preview-admin" : nil),
                passwordVerifier: FixedPasswordVerifier(),
                historyStore: .inMemory
            )
        }
        return UnattendedAuthController(
            driver: SystemUnattendedAuthDriver(),
            passwordStore: KeychainUnattendedPasswordStore(),
            passwordVerifier: OpenDirectoryPasswordVerifier(),
            historyStore: .standard,
            preferences: preferences.unattendedAuth,
            persist: { [weak self] prefs in
                try self?.save { $0.unattendedAuth = prefs }
            }
        )
    }()
    lazy var keepAwake = KeepAwakeController(preview: preview, preferredEnabled: preferences.keepAwakeEnabled) {
        [weak self] enabled in
        try self?.save { $0.keepAwakeEnabled = enabled }
    }
    lazy var missionControlClose = MissionControlCloseMonitor(preview: preview)
    lazy var windowDrag = WindowDragMonitor(modifier: preferences.windowDragModifier, preview: preview)
    let statusFeedback = StatusFeedback()
    let statusDestination = PassthroughSubject<PluginID, Never>()
    lazy var remote: RemoteCompanion = {
        let companion = RemoteCompanion(preview: preview)
        companion.performHostAction = { [weak self] action in try self?.performRemoteAction(action) }
        companion.onActivity = { [weak self] event in
            guard let feedback = self?.statusFeedback else { return }
            switch event {
            case .recording(let active): feedback.recording = active
            case .actionFailed(let message): feedback.show(.failure(message, section: .remote))
            case .shortcutSent:
                feedback.show(StatusCue("已发送 Typeless 快捷键", symbol: "keyboard", section: .remote))
            case .issue: break
            }
        }
        companion.onSessionClosed = { [weak self] in
            self?.statusFeedback.recording = false
            self?.statusFeedback.clear(.remote)
        }
        return companion
    }()
    lazy var translation = TranslationModel(preview: preview, preferences: preferences.translation) {
        [weak self] prefs in
        try self?.save { $0.translation = prefs }
    }
    lazy var tasks = TasksModel(
        preview: preview,
        offlinePreview: previewOptions.offlineTasks
    )
    let informationClient: WeatherMarketClient
    let weather = PanelFeed<WeatherReading>(interval: .seconds(900))
    let githubContributions = PanelFeed<GitHubContributionCalendar>(interval: .seconds(900))
    let marketFeeds = Dictionary(
        uniqueKeysWithValues: MarketInstrument.allCases.map { instrument in
            (
                instrument,
                PanelFeed<MarketQuote>(interval: .seconds(instrument == .dollarYuan ? 3600 : 300), historyLimit: 24)
            )
        })
    var widgetSources: [WidgetSource] { preferences.widgetSources }
    func updateWidgetSources(_ sources: [WidgetSource]) throws {
        try save { $0.widgetSources = sources }
    }

    let agentQuotaFeed = AgentQuotaFeed()
    var hiddenAgentQuotaSources: Set<String> { preferences.hiddenAgentQuotaSources }

    func setQuotaSource(_ source: AgentQuotaSource, visible: Bool) {
        do {
            try save {
                if visible {
                    $0.hiddenAgentQuotaSources.remove(source.preferenceKey)
                } else {
                    $0.hiddenAgentQuotaSources.insert(source.preferenceKey)
                }
            }
            if !visible { agentQuotaFeed.clear(source) }
        } catch {
            configurationError = error.localizedDescription
        }
    }

    var weatherCity: WeatherCity? { preferences.weatherCity }

    func selectWeatherCity(_ city: WeatherCity) {
        guard preferences.weatherCity != city else { return }
        do {
            try save { $0.weatherCity = city }
            weather.clear()
        } catch {
            configurationError = error.localizedDescription
        }
    }
    lazy var typelessRecovery: TypelessRecoveryModel = {
        if preview {
            return .preview(
                remoteFault: previewOptions.typelessRemote,
                timesOut: previewOptions.typelessTimeout)
        }
        return TypelessRecoveryModel(
            read: { [weak self] in
                TypelessSystem.diagnose(
                    companionPresent: self?.remote.available == true,
                    companionEnabled: self?.enabledPlugins.contains(.remote) == true,
                    companionReady: self?.remote.keyboardReady == true)
            },
            save: TypelessSystem.save, target: TypelessSystem.restartTarget)
    }()
    lazy var imageHost = PhotoPanelModel(preview: preview)
    lazy var coverArchive = CoverArchiveModel(preview: preview)
    lazy var moleCleanup = MoleCleanupModel(preview: preview, feedback: statusFeedback)
    lazy var openList = preview ? OpenListModel.preview() : OpenListModel()
    lazy var antigravity = AntigravityModel(
        preview: preview,
        previewFailure: previewOptions.antigravityFailure,
        loginChanged: { [agentQuotaFeed] in agentQuotaFeed.antigravityLoginChanged(changing: $0) },
        preferences: preferences.antigravity,
        history: preview ? nil : AntigravityQuotaHistory(defaults: .standard),
        sessionStore: preview ? nil : VolairGoogleSessionStore(),
        readCLIAccount: { try await AntigravityCLILogin().currentAccount() },
        readDesktopAccount: { try await LiveAntigravityDesktopIdentityReader().readAuthenticatedEmail() },
        persistPreferences: { [weak self] prefs in
            try self?.save { $0.antigravity = prefs }
        },
        switchAccount: { email in try await AntigravityAccountSwitcher().switchAccount(to: email) },
        captureLogin: { email in try await AntigravityAccountSwitcher().capture(email: email) },
        captureCurrentLogin: { emails in
            await AntigravityAccountSwitcher().captureCurrent(knownEmails: emails)
        },
        forgetLogin: { email in await AntigravityAccountSwitcher().forget(email: email) })
    private lazy var panelPlugins = Dictionary(
        uniqueKeysWithValues: registerPanelPlugins().map { ($0.plugin.id, $0) })
    lazy var plugins = PluginHost(plugins: panelPlugins.values.map(\.plugin), disabled: preferences.disabledAtRuntime) {
        [weak self] disabled in
        try self?.save { $0.disabledAtRuntime = disabled }
    }
    let updates: UpdateModel
    lazy var cloudSync = CloudSyncModel(
        preview: preview,
        readPreferences: { [weak self] in
            guard let self, self.canSave else { throw CocoaError(.fileReadCorruptFile) }
            return PortablePreferences(self.preferences)
        },
        applyPreferences: { [weak self] value, expected in
            guard let self, PortablePreferences(self.preferences) == expected else {
                throw PreferenceError.changedOnDisk
            }
            try self.applyCloudPreferences(value)
        },
        canApplyRemote: { [weak self] in self?.remote.pending == nil },
        remoteDidChange: { [weak self] in self?.remote.reloadSavedMapping() }
    )
    @Published var configurationError: String?
    @Published var loginEnabled = false
    @Published var loginMessage: String?
    @Published var panelVisible = false {
        didSet {
            guard panelVisible != oldValue else { return }
            if panelVisible {
                observeChildModels()
            } else {
                panelReady = false
                showPin(nil)
                agentQuotaFeed.hide()
                childCancellables.removeAll()
                plugins.panelDidChangeVisibility(false)
            }
        }
    }
    @Published private var preferences = Preferences()
    private(set) var controllers: [ChannelController] = []
    private let store = PreferencesStore.standard
    private var canSave = true
    private var childCancellables: [AnyCancellable] = []

    static func supportsLoginItem(bundle: Bundle = .main, preview: Bool) -> Bool {
        !preview && bundle.bundleURL.pathExtension == "app" && bundle.bundleIdentifier == FanServiceIdentity.app
    }

    init(previewOptions: PreviewOptions, development: Bool = false) {
        self.previewOptions = previewOptions
        let preview = previewOptions.enabled
        menuBar = MenuBarPreferences(defaults: preview ? nil : .standard)
        self.development = development
        informationClient = preview ? .preview : WeatherMarketClient()
        self.canUseFanHelper = !development || FanServiceIdentity.teamID() != nil
        self.maintenance = !preview && !development && CommandLine.arguments.contains("--maintenance")
        self.canManageLogin = Self.supportsLoginItem(preview: preview)
        self.updates = UpdateModel(enabled: !preview && !development)
        if !preview {
            if canManageLogin { refreshLoginStatus() }
            do { preferences = try store.loadForManagement() } catch {
                configurationError = "无法读取配置：\(error.localizedDescription)"
                canSave = false
            }
        } else {
            previewOptions.apply(to: &preferences)
        }
        for channel in Channel.allCases {
            let driver: any SourceDriver =
                preview
                ? PreviewDriver(channel: channel, longList: previewOptions.longList) : Self.driver(for: channel)
            if channel == .audioInput, let input = driver as? AudioDeviceDriver {
                remote.voiceReadiness = { [weak input] in input?.setRemoteVoiceReady($0) }
            }
            let controller = ChannelController(
                channel: channel, driver: driver, policy: preferences[channel],
                persist: { [weak self] policy in
                    try self?.save { $0[channel] = policy }
                })
            controllers.append(controller)
        }
        translation.onCaptureFailure = { [weak self] message in
            self?.statusFeedback.show(.failure(message, section: .translate))
        }
        if canSave { plugins.start() }
        if previewOptions.unattendedRestore {
            unattendedAuth.updatePreferences {
                $0.offerRestoreOnLaunch = true
                $0.lastSessionLimit = .init(deadline: nil)
                $0.deadlineChoice = UnattendedAuthDeadlineChoice.none
            }
            unattendedAuth.refresh()
        } else if previewOptions.unattendedActive {
            unattendedAuth.loadPreviewSampleHistory(now: unattendedAuth.now, longList: previewOptions.longList)
            _ = unattendedAuth.enable(deadlineChoice: previewOptions.unattendedDeadline ? .durationMinutes(25) : .none)
        }
        if !preview { cloudSync.start() }
    }

    private func observeChildModels() {
        childCancellables.removeAll()
        let publishers =
            panelPlugins.values.compactMap(\.changes) + [plugins.objectWillChange]
        for publisher in publishers {
            publisher.sink { [weak self] _ in
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        self?.objectWillChange.send()
                    }
                } else {
                    Task { @MainActor [weak self] in
                        self?.objectWillChange.send()
                    }
                }
            }
            .store(in: &childCancellables)
        }
    }
    private func save(_ change: (inout Preferences) -> Void) throws {
        guard canSave else { throw CocoaError(.fileReadCorruptFile) }
        var next = preferences
        change(&next)
        if !preview { try store.save(next, replacing: preferences) }
        preferences = next
    }

    private func applyCloudPreferences(_ value: PortablePreferences) throws {
        let previousCity = preferences.weatherCity
        try save { value.apply(to: &$0) }
        if preferences.weatherCity != previousCity { weather.clear() }
        windowDrag.setModifier(preferences.windowDragModifier)
        translation.reloadPreferences(preferences.translation)
        plugins.applyDisabled(preferences.disabledAtRuntime)
        statusFeedback.clearDisabled(preferences.disabledAtRuntime)
    }
    func panelPlugin(_ id: PluginID) -> PanelPluginRegistration? { panelPlugins[id] }

    var availablePlugins: [PluginID] { PluginID.allCases.filter { panelPlugins[$0]?.available() == true } }
    var enabledPlugins: [PluginID] { availablePlugins.filter { !plugins.disabledPlugins.contains($0) } }
    var orderedAvailablePlugins: [PluginID] { preferences.resolvedOrder(from: availablePlugins) }
    var orderedEnabledPlugins: [PluginID] { preferences.resolvedOrder(from: enabledPlugins) }
    var orderedOverviewPlugins: [PluginID] {
        orderedEnabledPlugins.filter { panelPlugins[$0]?.showsInOverview == true }
    }
    var hasCustomPluginOrder: Bool { !preferences.pluginOrder.isEmpty }

    func setPlugin(_ id: PluginID, enabled: Bool) {
        do {
            try plugins.setEnabled(enabled, for: id)
            if !enabled {
                if pinnedPanel == id { showPin(nil) }
                statusFeedback.clear(id)
            }
        } catch { configurationError = error.localizedDescription }
    }

    func setWindowDragModifier(_ modifier: WindowDragModifier) {
        guard modifier != windowDrag.modifier else { return }
        do {
            try save { $0.windowDragModifier = modifier }
            windowDrag.setModifier(modifier)
        } catch {
            configurationError = error.localizedDescription
        }
    }

    func movePlugin(_ id: PluginID, in category: PluginCategory, by offset: Int, visibleOnly: Bool = false) {
        let nextOrder = preferences.reorderedPluginOrder(
            moving: id, within: category, by: offset, available: visibleOnly ? orderedOverviewPlugins : availablePlugins
        )
        guard nextOrder != preferences.pluginOrder else { return }
        do {
            try save { $0.pluginOrder = nextOrder }
        } catch {
            configurationError = error.localizedDescription
        }
    }

    func resetPluginOrder() {
        guard !preferences.pluginOrder.isEmpty else { return }
        do {
            try save { $0.pluginOrder = [] }
        } catch {
            configurationError = error.localizedDescription
        }
    }

    func categoryIndicator(for category: PluginCategory) -> PanelPluginIndicator {
        var result = PanelPluginIndicator.none
        for id in PluginID.allCases where id.defaultCategory == category && !plugins.disabledPlugins.contains(id) {
            guard let registration = panelPlugins[id], registration.available() else { continue }
            result = max(result, registration.indicator())
        }
        return result
    }

    static func driver(for channel: Channel) -> any SourceDriver {
        switch channel {
        case .inputSource: InputSourceDriver()
        case .audioInput: AudioDeviceDriver(input: true)
        case .audioOutput: AudioDeviceDriver(input: false)
        }
    }
    func panelDidShow() {
        guard panelVisible else { return }
        remote.discover()
        if canManageLogin { refreshLoginStatus() }
        if !canSave {
            do {
                preferences = try store.loadForManagement()
                canSave = true
                configurationError = nil
                for controller in controllers { controller.reload(preferences[controller.channel], start: false) }
                fan.reloadSavedProfiles(preferences.fanProfiles)
                shutdown.reloadPolicy(preferences.shutdownPolicy)
                unattendedAuth.reloadPreferences(preferences.unattendedAuth)
                keepAwake.reloadPreference(preferences.keepAwakeEnabled)
                translation.reloadPreferences(preferences.translation)
                antigravity.reloadPreferences(preferences.antigravity)
                windowDrag.setModifier(preferences.windowDragModifier)
                plugins.reloadDisabled(preferences.disabledAtRuntime)
                plugins.start()
            } catch {
                configurationError = "无法读取配置：\(error.localizedDescription)"
            }
        }
        plugins.panelDidChangeVisibility(true)
        panelReady = true
        pinnedPanelAppeared()
    }
    func stop() {
        cloudSync.stop()
        remote.stopDiscovery()
        updates.stop()
        unattendedAuth.terminate()
        plugins.stop()
    }
    func setLogin(_ enabled: Bool) {
        guard !preview else {
            loginEnabled = enabled
            return
        }
        guard canManageLogin else { return }
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            refreshLoginStatus()
        } catch { loginMessage = error.localizedDescription }
        let status = SMAppService.mainApp.status
        loginEnabled = status == .enabled || status == .requiresApproval
    }
    private func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        loginEnabled = status == .enabled || status == .requiresApproval
        loginMessage = status == .requiresApproval ? "请在系统设置的登录项中允许 Vorsmate。" : nil
    }
}

@MainActor
private final class PreviewDriver: SourceDriver {
    private var snapshot: Snapshot
    init(channel: Channel, longList: Bool) {
        var names: [String]
        switch channel {
        case .inputSource: names = ["简体拼音", "ABC"]
        case .audioInput: names = ["USB 麦克风", "蓝牙耳机", "内置麦克风"]
        case .audioOutput: names = ["蓝牙耳机", "内置扬声器"]
        }
        if longList {
            names += (1...6).map { "备用设备 \($0)" }
        }
        snapshot = Snapshot(
            sources: names.enumerated().map { Source(id: "preview-\($0.offset)", name: $0.element) },
            selectedID: "preview-0")
    }
    func read() throws -> Snapshot { snapshot }
    func select(_ id: String) throws { snapshot.selectedID = id }
    func start(onChange: @escaping @MainActor () -> Void) throws {}
    func stop() {}
}
