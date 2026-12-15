// [INPUT]: 系统设置中的 AXSheet、软件更新扩展安全输入框和系统设置原生按钮。
// [OUTPUT]: 核对「计划今晚更新」请求及原控件归属，单次提交并交给驱动复核关闭。
// [POS]: 无人值守「密码与通行密钥」下的专用规则，不扩展通用授权服务名单。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import ApplicationServices

struct SoftwareUpdateAuthorization {
    static let extensionID = "com.apple.Software-Update-Settings.extension"
    static let settingsID = "com.apple.systempreferences"

    let prompt: String
    let field: AXUIElement
    let confirm: AXUIElement

    // OSUpdate 的 SU_CONFIRM_LACONTEXT_LATER_TITLE。安装、移除安全改进等提示不能共用此权限。
    static func matches(
        texts: [String], buttons: [String],
        hostID: String?, fieldID: String?, signed: Bool, sameButtonHost: Bool, fieldCount: Int
    ) -> Bool {
        guard signed, sameButtonHost, hostID == settingsID, fieldID == extensionID,
            fieldCount == 1, buttons.count == 2, texts.count == 1
        else { return false }
        switch texts[0] {
        case "输入密码计划今晚更新软件。":
            return Set(buttons) == ["好", "取消"]
        case "Enter your password to schedule the software update for tonight.":
            return Set(buttons) == ["OK", "Cancel"]
        default: return false
        }
    }

    static func inspect(sheet: AXUIElement, dialog: UnattendedAuthInspectedDialog) -> Self? {
        guard let field = dialog.passwordField, let confirm = dialog.explicitOKButton,
            UnattendedAuthAX.copyStringAttribute(sheet, kAXRoleAttribute) == kAXSheetRole,
            UnattendedAuthAX.isSecureTextField(field),
            UnattendedAuthAX.copyStringAttribute(confirm, kAXRoleAttribute) == kAXButtonRole
        else { return nil }
        let hostPID = UnattendedAuthAX.pid(of: sheet)
        let fieldPID = UnattendedAuthAX.pid(of: field)
        guard let host = NSRunningApplication(processIdentifier: hostPID), !host.isTerminated,
            let owner = NSRunningApplication(processIdentifier: fieldPID), !owner.isTerminated,
            owner.bundleIdentifier == extensionID,
            matches(
                texts: dialog.texts, buttons: dialog.buttonTitles,
                hostID: host.bundleIdentifier, fieldID: owner.bundleIdentifier,
                signed: UnattendedAuthAX.isVerifiedAppleProcess(pid: hostPID)
                    && UnattendedAuthAX.isVerifiedAppleProcess(pid: fieldPID),
                sameButtonHost: UnattendedAuthAX.pid(of: confirm) == hostPID,
                fieldCount: dialog.secureFieldCount)
        else { return nil }
        return Self(prompt: dialog.texts[0], field: field, confirm: confirm)
    }

    func isCurrent(in sheet: AXUIElement) -> Bool {
        guard let current = Self.inspect(sheet: sheet, dialog: UnattendedAuthAX.inspectWindow(sheet)) else {
            return false
        }
        return current.prompt == prompt && CFEqual(current.field, field) && CFEqual(current.confirm, confirm)
    }

    @MainActor
    static func submit(
        validate: () -> AuthDialogApprovalResult?, writeOnce: () -> Bool,
        ready: () -> Bool, pressOnce: () -> Bool, verify: () async -> AuthDialogApprovalResult,
        wait: () async throws -> Void = { try await Task.sleep(for: .milliseconds(125)) }
    ) async -> AuthDialogApprovalResult {
        if let stop = validate() { return stop }
        guard writeOnce() else { return .blocked(reason: "系统未接受软件更新密码输入，请本人确认") }
        for _ in 0..<8 {
            do { try await wait() } catch { return .leftForUser(reason: "已取消，未提交更新授权") }
            if let stop = validate() { return stop }
            guard ready() else { continue }
            guard pressOnce() else { return .blocked(reason: "系统未接受软件更新确认操作，请本人确认") }
            return await verify()
        }
        return .leftForUser(reason: "软件更新确认按钮尚未就绪，请本人确认")
    }
}
