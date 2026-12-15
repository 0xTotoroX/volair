// [INPUT]: 应用启动参数、模块分类和默认偏好。
// [OUTPUT]: 内存预览的入口、模块开关与样例选项，包括账号额度更新失败对照。
// [POS]: 预览参数的唯一解析点，普通启动不会应用预览偏好。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import VorsmateCore

struct PreviewOptions {
    private let flags: Set<String>

    init(arguments: [String]) {
        flags = arguments.contains("--preview") ? Set(arguments) : []
    }

    var enabled: Bool { flags.contains("--preview") }
    var dark: Bool { flags.contains("--preview-dark") }
    var light: Bool { flags.contains("--preview-light") }
    var popover: Bool { flags.contains("--preview-popover") }
    var statusRecording: Bool { popover && flags.contains("--preview-status-recording") }
    var statusFailure: Bool { popover && flags.contains("--preview-status-failure") }
    var statusPower: Bool { popover && flags.contains("--preview-status-power") }
    var longList: Bool { flags.contains("--preview-long-list") }
    var offlineTasks: Bool { flags.contains("--preview-tasks-offline") }
    var translationWindow: Bool { flags.contains("--preview-translate-window") }
    var pluginManager: Bool { flags.contains("--preview-plugin-manager") }
    var unattendedDeadline: Bool { flags.contains("--preview-unattended-deadline") }
    var unattendedRestore: Bool { flags.contains("--preview-unattended-restore") }
    var unattendedActive: Bool { unattendedDeadline || flags.contains("--preview-unattended-active") }
    var typelessRemote: Bool { flags.contains("--preview-typeless-remote") }
    var typelessTimeout: Bool { flags.contains("--preview-typeless-timeout") }
    private var tasksDetail: Bool { flags.contains("--preview-tasks-detail") }
    private var windowDrag: Bool { flags.contains("--preview-window-drag") }
    private var information: Bool { flags.contains("--preview-information") }
    private var githubContributions: Bool { flags.contains("--preview-github-contributions") }
    var antigravityFailure: Bool { flags.contains("--preview-antigravity-failure") }
    var antigravity: Bool { flags.contains("--preview-antigravity") || antigravityFailure }
    private var translation: Bool { flags.contains("--preview-translate") }
    private var toolIntegrations: Bool { flags.contains("--preview-tool-integrations") }
    private var tasks: Bool { flags.contains("--preview-tasks") || tasksDetail || offlineTasks }

    var initialSection: PluginID? {
        if flags.contains("--preview-image-host") { return .imageHost }
        if flags.contains("--preview-unattended-detail") { return .unattendedAuth }
        if flags.contains("--preview-agent-quota") { return .agentQuota }
        if antigravity { return .antigravity }
        return nil
    }

    var initialCategory: PluginCategory? {
        if let initialSection { return initialSection.defaultCategory }
        if tasksDetail || offlineTasks { return .tasks }
        if windowDrag || translation || toolIntegrations || flags.contains("--preview-mission-control-close")
            || flags.contains("--preview-mole")
        {
            return .tools
        }
        if tasks || information || githubContributions { return .information }
        return nil
    }

    func apply(to preferences: inout Preferences) {
        if flags.contains("--preview-offline") {
            preferences[.audioInput] = SelectionPolicy(
                enabled: true,
                priority: [Source(id: "preview-offline", name: "DJI 无线麦克风接收器 · 桌面录音备用设备")],
                lockedID: "preview-offline"
            )
        }
        if flags.contains("--preview-mission-control-close") { preferences.missionControlCloseEnabled = true }
        if windowDrag { preferences.windowDragEnabled = true }
        if popover { preferences.remoteEnabled = true }
        if information {
            preferences.weatherEnabled = true
            preferences.marketsEnabled = true
            preferences.weatherCity = WeatherCity(name: "示例市", latitude: 0, longitude: 0)
        }
        if githubContributions { preferences.githubContributionsEnabled = true }
        if initialSection == .agentQuota { preferences.agentQuotaEnabled = true }
        if antigravity { preferences.antigravityEnabled = true }
        if translation || translationWindow { preferences.translateEnabled = true }
        if tasks { preferences.tasksEnabled = true }
        if flags.contains("--preview-mole") { preferences.moleCleanupEnabled = true }
        if initialSection == .imageHost { preferences.imageHostEnabled = true }
        if toolIntegrations {
            preferences.imageHostEnabled = true
            preferences.coverArchiveEnabled = true
            preferences.openListEnabled = true
        }
    }
}
