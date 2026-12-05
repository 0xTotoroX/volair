// [INPUT]: 遥控器手势内保存的 Volair 动作，可选的框选后翻译或复制参数。
// [OUTPUT]: 宿主可以执行的固定动作及目标标识。
// [POS]: 宿主与配套应用共用的动作契约，不接触系统功能。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
package enum RemoteHostAction: Codable, Equatable, Sendable {
    package enum FanPreset: String, CaseIterable, Codable, Sendable {
        case automatic, balanced, enhanced
    }

    package enum DeviceMode: String, CaseIterable, Codable, Sendable {
        case off, auto, locked
    }

    case screenshot(translatesSelection: Bool? = nil, copiesSelection: Bool? = nil)
    case cleanup, cover, toggleKeepAwake
    case drive(open: Bool)
    case fan(id: Int, preset: FanPreset)
    case deviceMode(Channel, DeviceMode)
    case selectDevice(Channel, id: String)
    case power(ShutdownAction)
    case cancelPower
}
