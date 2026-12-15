// [INPUT]: 受信任宿主与配套插件之间的继承管道。
// [OUTPUT]: 带会话标识的方向键、面板订阅、电量、配置回读、单键修改、独立的菜单栏活动和共用预览档案。每个 JSON 消息占一行。
// [POS]: 宿主与配套应用共用的消息契约，包含配置回执与宿主动作。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation

package enum RemoteEditorCommand: Codable, Equatable {
    case observe, stopObserving, inputPermission, postPermission
    case navigatePanel(UUID?)
    case configure(id: UUID, revision: UUID, edit: RemoteMappingEdit)
    case change(id: UUID, button: RemoteButton, gesture: RemoteGesture, previous: RemoteAction, action: RemoteAction)
}

package struct RemoteEditorState: Codable, Equatable {
    package var profile: RemoteProfile
    package var status: String
    package var voice: String
    package var batteryPercent: Int?
    package var revision: UUID?
    package var frontApp: String?
    package var highlightedButtons: [RemoteButton]?
    package var needsInput: Bool
    package var needsPost: Bool
    package var feedback: String?
    package var problem: String?

    package var validBatteryPercent: Int? {
        guard let batteryPercent, (0...100).contains(batteryPercent) else { return nil }
        return batteryPercent
    }

    package var batteryLabel: String? {
        validBatteryPercent.map { "电量 \($0)%" }
    }

    package init(
        profile: RemoteProfile, status: String, voice: String, needsInput: Bool, needsPost: Bool, problem: String?,
        feedback: String?
    ) {
        self.profile = profile
        self.status = status
        self.voice = voice
        self.needsInput = needsInput
        self.needsPost = needsPost
        self.feedback = feedback
        self.problem = problem
    }
}

package enum RemoteEditorReply: Codable {
    case state(RemoteEditorState)
    case saved(UUID, state: RemoteEditorState, error: String?)
    case perform(RemoteHostAction)
    case activity(RemoteActivity)
    case panelKey(session: UUID, button: RemoteButton)
}

package enum RemoteActivity: Codable {
    case recording(Bool)
    case actionFailed(String)
    case shortcutSent
    case issue(String?)
}

extension RemoteProfile {
    package func action(for button: RemoteButton, gesture: RemoteGesture) -> RemoteAction {
        buttons[button.rawValue]?[gesture] ?? RemoteAction(.none)
    }

    package func editing(_ button: RemoteButton, gesture: RemoteGesture, previous: RemoteAction, action: RemoteAction)
        throws -> Self
    {
        guard self.action(for: button, gesture: gesture) == previous else {
            throw PreferenceError.changedOnDisk
        }
        return try applying(.action(app: nil, button: button, gesture: gesture, value: action))
    }
}

extension RemoteProfile {
    package static var editorPreview: Self {
        var profile = Self()
        func shortcut(_ code: UInt16, _ label: String) -> RemoteAction {
            var value = RemoteAction(.shortcut)
            value.keyCode = code
            value.flags = 0
            value.label = label
            return value
        }
        for (button, action) in [
            (RemoteButton.power, shortcut(53, "Esc")), (.left, shortcut(123, "←")), (.right, shortcut(124, "→")),
            (.up, shortcut(126, "↑")), (.down, shortcut(125, "↓")), (.back, shortcut(51, "退格")),
            (.volumeUp, RemoteAction(.volumeUp)), (.volumeDown, RemoteAction(.volumeDown)),
        ] {
            var binding = RemoteBinding()
            binding.single = action
            profile.buttons[button.rawValue] = binding
        }
        var ok = RemoteBinding()
        ok.single = .dictationShortcut
        ok.double = shortcut(87, "Numpad5")
        ok.long = shortcut(36, "回车")
        profile.buttons[RemoteButton.ok.rawValue] = ok
        // Representative per-app overrides are confined to the in-memory previews.
        let chrome = "com.google.Chrome"
        do {
            profile = try profile.applying(.addApp(id: chrome, name: "Google Chrome"))
            var previous = shortcut(33, "[")
            previous.flags = RemoteModifier.flags(RemoteModifier.all.filter { $0.code == 55 })
            var next = previous
            next.keyCode = 30
            next.label = "]"
            profile = try profile.applying(.action(app: chrome, button: .left, gesture: .single, value: previous))
            profile = try profile.applying(.action(app: chrome, button: .right, gesture: .single, value: next))
        } catch { assertionFailure("无效的遥控器预览配置") }
        return profile
    }
}
