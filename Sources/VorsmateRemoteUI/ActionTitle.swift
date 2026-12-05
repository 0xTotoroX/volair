// [INPUT]: VorsmateCore 中的动作和修饰键编码。
// [OUTPUT]: 两个原生界面共用的动作、Typeless 功能和左右修饰键名称。
// [POS]: 遥控器宿主与配套应用共用的显示层。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import VorsmateCore

extension RemoteAction.Kind {
    package var title: String {
        switch self {
        case .none: "无动作"
        case .typeless, .shortcut: "自定义快捷键"
        case .openApplication: "打开应用…"
        case .volumeUp: "增大音量"
        case .volumeDown: "减小音量"
        case .mute: "静音"
        case .playPause: "播放 / 暂停"
        case .previousTrack: "上一首"
        case .nextTrack: "下一首"
        case .vorsmate: "Volair"
        }
    }
}
extension RemoteAction {
    package var keycaps: [String] { RemoteModifier.keycaps(code: keyCode ?? 0, flags: flags ?? 0, label: label) }
    package var title: String {
        if kind == .typeless { return editableAction.title }
        if kind == .openApplication { return label ?? "打开应用" }
        if let hostAction { return hostAction.title(label: label) }
        guard kind == .shortcut else { return kind.title }
        if let typelessMode { return "Typeless · " + typelessMode.title }
        return RemoteModifier.display(code: keyCode ?? 0, flags: flags ?? 0, label: label)
    }
}

extension RemoteAction.TypelessMode {
    package var title: String {
        switch self {
        case .dictate: "语音输入"
        case .translate: "翻译"
        case .askAnything: "问任何问题"
        }
    }
}

extension RemoteHostAction {
    package func title(label: String? = nil) -> String {
        switch self {
        case .screenshot(true, _): "截图翻译"
        case .screenshot(_, true): "截图到剪切板"
        case .screenshot: "截图"
        case .cleanup: "清理系统垃圾"
        case .cover: "收藏音乐封面"
        case .toggleKeepAwake: "切换防锁屏"
        case .drive(let open): open ? "打开网盘" : "关闭网盘"
        case .fan(_, let preset): (label ?? "风扇") + " · " + preset.title
        case .deviceMode(let channel, let mode): channel.title + " · " + mode.title
        case .selectDevice(let channel, _): channel.title + " · " + (label ?? "指定设备")
        case .power(let action): action.title
        case .cancelPower: "取消电源操作"
        }
    }
}

extension RemoteHostAction.FanPreset {
    package var title: String {
        switch self {
        case .automatic: "自动"
        case .balanced: "均衡"
        case .enhanced: "增强"
        }
    }
}

extension RemoteHostAction.DeviceMode {
    package var title: String {
        switch self {
        case .off: "关闭管理"
        case .auto: "自动"
        case .locked: "锁定当前"
        }
    }
}
