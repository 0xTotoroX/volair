// [INPUT]: ApplicationServices 辅助功能元素、CoreGraphics 键盘事件与 Security 代码签名核验。
// [OUTPUT]: Apple 进程验签、授权弹窗遍历、安全输入框计数与具名确认按钮、手表与密码并列提示、隐私及保护审阅请求识别、窗口存活判定与密码提交辅助函数。
// [POS]: VorsmateSystem 无人值守授权底层 AX / 签名工具；仅供无人值守授权驱动和专用规则调用，不读取密码框内容。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import Security

struct UnattendedAuthInspectedDialog {
    let texts: [String]
    let buttonTitles: [String]
    let passwordField: AXUIElement?
    let secureFieldCount: Int
    let explicitOKButton: AXUIElement?
    let approveButton: AXUIElement?
    let permissionApproveButton: AXUIElement?
    let usePasswordButton: AXUIElement?
    let protectionButtons: [UnattendedAuthAX.ProtectionAction: AXUIElement]
}

enum UnattendedAuthAX {
    enum ProtectionAction: Hashable {
        case enterReview
        case acknowledge(String)
        case allow
    }

    private static let protectionReviewItems: Set<String> = [
        "Read, Change, Delete, and Export All Your Data",
        "View Hidden and Recently Deleted Photos",
        "View History and Browse As You",
        "Control Your Mac, Apps, and Settings",
        "Read and Monitor Everything",
    ]
    private static let protectionCancelTitles: Set<String> = ["Cancel", "取消"]

    static func protectionAction(title: String) -> ProtectionAction? {
        switch title {
        case "Override System Protections", "覆盖系统保护", "覆蓋系統保護": return .enterReview
        case "Allow System & App Protection Override", "允许系统与应用保护覆盖", "允許系統與應用程式保護覆寫": return .allow
        default:
            for prefix in ["OK，", "OK, ", "好，", "好, "] where title.hasPrefix(prefix) {
                let item = String(title.dropFirst(prefix.count))
                if protectionReviewItems.contains(item) { return .acknowledge(item) }
            }
            return nil
        }
    }

    static func matchesProtectionDialog(texts: [String], buttonTitles: [String]) -> Bool {
        guard buttonTitles.contains(where: protectionCancelTitles.contains) else { return false }
        let actions = buttonTitles.compactMap(protectionAction)
        if actions.contains(.enterReview),
            texts.contains(where: {
                ($0.hasPrefix("Choose Apps for ") && $0.hasSuffix(" to Control"))
                    || ($0.hasPrefix("选取") && $0.contains("要控制的App"))
            }),
            texts.contains(where: { $0.localizedCaseInsensitiveContains("override system protections") })
        {
            return true
        }
        return actions.contains(.allow)
            && protectionReviewItems.isSubset(of: Set(texts))
    }

    static func matchesPrivacySettingsAuthorization(texts: [String]) -> Bool {
        let prompt = texts.joined(separator: " ").lowercased()
        guard prompt.contains("隐私与安全") || prompt.contains("privacy & security") else { return false }
        return prompt.contains("正在尝试解锁系统设置")
            || prompt.contains("is trying to unlock system settings")
            || prompt.contains("change files & folders settings")
            || ((prompt.contains(" change ") || prompt.contains("更改") || prompt.contains("修改"))
                && (prompt.contains("settings") || prompt.contains("设置")))
    }

    enum WatchChoice: Equatable {
        case ordinary, passwordOffered, manual
    }

    static func watchChoice(_ texts: [String]) -> WatchChoice {
        let prompt = texts.joined().lowercased().filter { !$0.isWhitespace && !$0.isNewline }
        guard prompt.contains("applewatch") else { return .ordinary }
        let alternatives = [
            "applewatch批准或输入密码", "applewatch批准或输入你的密码",
            "applewatch批准或輸入密碼", "applewatch核准或輸入密碼",
            "applewatchtoapproveorenteryourpassword", "applewatchorenteryourpassword",
            "approvewithapplewatchorenteryourpassword", "approvewithyourapplewatchorenteryourpassword",
        ]
        return alternatives.contains(where: prompt.contains) ? .passwordOffered : .manual
    }

    static func explicitApprovalTitle(_ element: AXUIElement) -> String? {
        let title = buttonTitle(for: element)
        return approveButtonTitles.contains(title) ? title : nil
    }

    static func isEnabled(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &value) == .success
            && (value as? Bool) == true
    }

    private static let approveButtonTitles: Set<String> = [
        "好", "允许", "允许访问", "修改设置", "更新设置", "解锁", "安装软件", "安装帮助程序", "继续", "批准",
        "OK", "Allow", "Allow Access", "Modify Settings", "Update Settings", "Unlock", "Install Software",
        "Install Helper", "Continue", "Approve",
    ]
    private static let usePasswordButtonTitles: Set<String> = [
        "使用密码…", "使用密码...", "使用密码", "输入密码",
        "Use Password…", "Use Password...", "Use Password", "Enter Password",
    ]
    private static let permissionPrimaryApproveTitles: Set<String> = [
        "允许", "允许访问", "允许完全访问", "允许访问所有照片", "继续允许",
        "Allow", "Allow Access", "Allow Full Access", "Allow All Photos", "Continue Allowing",
    ]
    private static let permissionFallbackApproveTitles: Set<String> = ["好", "OK"]
    private static let permissionDenyTitles: Set<String> = [
        "不允许", "拒绝", "以后", "取消",
        "Don’t Allow", "Don't Allow", "Deny", "Not Now", "Cancel",
    ]
    private static let blockedPromptKeywords = [
        "恶意软件", "无法验证开发者", "移到废纸篓", "Move to Trash", "malware", "cannot be verified",
    ]
    private static let chinesePermissionActionWords = [
        "访问", "使用", "控制", "接收", "录制", "捕捉", "查找", "共享", "修改", "读取", "添加", "连接", "追踪", "关联",
    ]
    private static let chinesePermissionPhrases = [
        "想访问", "想要访问", "想使用", "想要使用", "想控制", "想要控制", "想修改", "想要修改",
        "想要捕捉", "想录制", "想要录制", "想查找", "想要查找", "想接收", "想要接收", "想获得授权",
    ]
    private static let englishPermissionActionWords = [
        "access", "control", "use", "capture", "record", "find", "modify", "receive", "add", "read",
        "administer", "update",
    ]
    private static let englishPermissionAllowPhrases = [
        "access", "to access", "to use", "to control", "to find", "to receive", "to add",
        "to capture", "to record", "full access",
    ]

    static func isVerifiedAppleProcess(pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        var guest: SecCode?
        let attributes = [kSecGuestAttributePid: pid] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess, let guest else {
            return false
        }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
            let requirement
        else {
            return false
        }
        return SecCodeCheckValidity(guest, [], requirement) == errSecSuccess
    }

    static func inspectWindow(
        _ window: AXUIElement,
        fallbackPasswordField: AXUIElement? = nil
    ) -> UnattendedAuthInspectedDialog {
        var texts: [String] = []
        var rawButtonTitles: [String] = []
        var passwordField: AXUIElement?
        var secureFieldCount = 0
        var buttonCount = 0
        var explicitOKButton: AXUIElement?
        var approveButton: AXUIElement? = copyElementAttribute(window, kAXDefaultButtonAttribute)
        var primaryPermissionApproveButton: AXUIElement?
        var fallbackPermissionApproveButton: AXUIElement?
        var usePasswordButton: AXUIElement?
        var protectionButtons: [ProtectionAction: AXUIElement] = [:]
        var ambiguousProtectionActions: Set<ProtectionAction> = []

        if let title = copyStringAttribute(window, kAXTitleAttribute), !title.isEmpty {
            texts.append(title)
        }

        var queue: [(AXUIElement, Int)] = [(window, 0)]
        var visited = 0
        while !queue.isEmpty && visited < 250 {
            let (node, depth) = queue.removeFirst()
            visited += 1
            let role = copyStringAttribute(node, kAXRoleAttribute) ?? ""
            let subrole = copyStringAttribute(node, kAXSubroleAttribute) ?? ""

            if role == kAXStaticTextRole || role == kAXTextAreaRole || role == "AXHeading" {
                if let value = copyStringAttribute(node, kAXValueAttribute), !value.isEmpty {
                    texts.append(value)
                } else if let title = copyStringAttribute(node, kAXTitleAttribute), !title.isEmpty {
                    texts.append(title)
                } else if let description = copyStringAttribute(node, kAXDescriptionAttribute), !description.isEmpty {
                    texts.append(description)
                }
            } else if role == kAXTextFieldRole && subrole == kAXSecureTextFieldSubrole {
                // 绝不读取密码框内容，只记录控件引用。
                secureFieldCount += 1
                if passwordField == nil { passwordField = node }
            } else if role == kAXButtonRole {
                let title = buttonTitle(for: node)
                buttonCount += 1
                if title == "好" || title == "OK" { explicitOKButton = node }
                if !title.isEmpty {
                    rawButtonTitles.append(title)
                }
                if let action = protectionAction(title: title), !ambiguousProtectionActions.contains(action) {
                    if let existing = protectionButtons.updateValue(node, forKey: action), !CFEqual(existing, node) {
                        ambiguousProtectionActions.insert(action)
                        protectionButtons.removeValue(forKey: action)
                    }
                }
                if usePasswordButton == nil && usePasswordButtonTitles.contains(title) {
                    usePasswordButton = node
                } else if approveButton == nil && approveButtonTitles.contains(title) {
                    approveButton = node
                }
                // 绝不回退到 kAXDefaultButtonAttribute，防止默认焦点为“不允许”时误点。
                if primaryPermissionApproveButton == nil && permissionPrimaryApproveTitles.contains(title) {
                    primaryPermissionApproveButton = node
                } else if fallbackPermissionApproveButton == nil && permissionFallbackApproveTitles.contains(title) {
                    fallbackPermissionApproveButton = node
                }
            }

            guard depth < 10 else { continue }
            for child in copyChildren(node) {
                queue.append((child, depth + 1))
            }
        }

        if passwordField == nil,
            let fallbackPasswordField,
            isSecureTextField(fallbackPasswordField)
        {
            passwordField = fallbackPasswordField
        }

        return UnattendedAuthInspectedDialog(
            texts: deduplicatePreservingOrder(texts),
            buttonTitles: deduplicatePreservingOrder(rawButtonTitles),
            passwordField: passwordField,
            secureFieldCount: secureFieldCount,
            // 其他规则使用去重标题，更新请求必须保留原始按钮数量，拒绝重复和无标题按钮。
            explicitOKButton: buttonCount == 2 ? explicitOKButton : nil,
            approveButton: approveButton,
            permissionApproveButton: primaryPermissionApproveButton ?? fallbackPermissionApproveButton,
            usePasswordButton: usePasswordButton,
            protectionButtons: protectionButtons
        )
    }

    static func matchesAppPermissionPrompt(texts: [String], buttonTitles: [String]) -> Bool {
        guard manualAppPermissionReason(texts: texts, buttonTitles: buttonTitles) == nil else { return false }
        let hasAllowButton = buttonTitles.contains {
            permissionPrimaryApproveTitles.contains($0) || permissionFallbackApproveTitles.contains($0)
        }
        let hasDenyButton = buttonTitles.contains { permissionDenyTitles.contains($0) }
        guard hasAllowButton && hasDenyButton else { return false }

        let combinedAll = (texts + buttonTitles).joined(separator: " ")
        if blockedPromptKeywords.contains(where: { combinedAll.localizedCaseInsensitiveContains($0) }) {
            return false
        }

        let joinedTexts = texts.joined(separator: " ")
        let matchesChinese =
            (joinedTexts.contains("允许")
                && chinesePermissionActionWords.contains(where: { joinedTexts.contains($0) }))
            || chinesePermissionPhrases.contains(where: { joinedTexts.contains($0) })
        if matchesChinese { return true }

        let lower = joinedTexts.lowercased()
        let matchesEnglishVerb =
            (lower.contains("would like to ") || lower.contains("wants to "))
            && englishPermissionActionWords.contains(where: { lower.contains($0) })
        let matchesEnglishAllow =
            lower.contains("allow ")
            && englishPermissionAllowPhrases.contains(where: { lower.contains($0) })
        return matchesEnglishVerb || matchesEnglishAllow
    }

    static func manualAppPermissionReason(texts: [String], buttonTitles: [String]) -> String? {
        let prompt = texts.joined(separator: " ").lowercased()
        let bypassesScreenPicker =
            (prompt.contains("绕过系统") && prompt.contains("窗口选择器") && prompt.contains("屏幕")
                && prompt.contains("音频"))
            || (prompt.contains("bypass") && prompt.contains("window picker") && prompt.contains("screen")
                && prompt.contains("audio"))
        if bypassesScreenPicker, buttonTitles.contains(where: permissionPrimaryApproveTitles.contains) {
            return "直接访问屏幕与音频需由本人确认"
        }

        let announcesCameraExtension =
            prompt.contains("想使用新相机扩展") || prompt.contains("wants to use a new camera extension")
        if announcesCameraExtension,
            buttonTitles.contains("打开系统设置") || buttonTitles.contains("Open System Settings"),
            buttonTitles.contains(where: permissionFallbackApproveTitles.contains)
        {
            return "请在系统设置的登录项与扩展中启用相机扩展"
        }
        return nil
    }

    private static func buttonTitle(for button: AXUIElement) -> String {
        if let title = copyStringAttribute(button, kAXTitleAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !title.isEmpty
        {
            return title
        }
        if let desc = copyStringAttribute(button, kAXDescriptionAttribute)?.trimmingCharacters(
            in: .whitespacesAndNewlines),
            !desc.isEmpty
        {
            return desc
        }
        var queue = copyChildren(button)
        var visited = 0
        while !queue.isEmpty && visited < 12 {
            let child = queue.removeFirst()
            visited += 1
            if copyStringAttribute(child, kAXRoleAttribute) == kAXStaticTextRole {
                if let value = copyStringAttribute(child, kAXValueAttribute)?.trimmingCharacters(
                    in: .whitespacesAndNewlines),
                    !value.isEmpty
                {
                    return value
                }
                if let title = copyStringAttribute(child, kAXTitleAttribute)?.trimmingCharacters(
                    in: .whitespacesAndNewlines),
                    !title.isEmpty
                {
                    return title
                }
            }
            queue.append(contentsOf: copyChildren(child))
        }
        return ""
    }

    @MainActor
    static func windowPresence(_ target: AXUIElement, pid: pid_t) -> SystemUnattendedAuthDriver.WindowPresence {
        if NSRunningApplication(processIdentifier: pid)?.isTerminated == true {
            return .absent
        }
        if kill(pid, 0) != 0 && errno == ESRCH {
            return .absent
        }

        let appElement = AXUIElementCreateApplication(pid)
        var windowsValue: CFTypeRef?
        let windowsErr = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsValue)
        var matchesWindowsOrSheets = false
        if windowsErr == .success, let windows = windowsValue as? [AXUIElement] {
            if windows.contains(where: { CFEqual($0, target) }) {
                matchesWindowsOrSheets = true
            } else {
                for window in windows where copySheets(window).contains(where: { CFEqual($0, target) }) {
                    matchesWindowsOrSheets = true
                    break
                }
            }
        }

        var focusedValue: CFTypeRef?
        let focusedErr = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedValue)
        let matchesFocused =
            focusedErr == .success
            && focusedValue.map { CFGetTypeID($0) == AXUIElementGetTypeID() && CFEqual($0, target) } == true

        var mainValue: CFTypeRef?
        let mainErr = AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &mainValue)
        let matchesMain =
            mainErr == .success
            && mainValue.map { CFGetTypeID($0) == AXUIElementGetTypeID() && CFEqual($0, target) } == true

        return SystemUnattendedAuthDriver.classifyWindowPresence(
            processTerminated: false,
            windowsError: windowsErr,
            matchesWindowsOrSheets: matchesWindowsOrSheets,
            focusedError: focusedErr,
            matchesFocused: matchesFocused,
            mainError: mainErr,
            matchesMain: matchesMain)
    }

    static func collectSheets(of appElement: AXUIElement) -> [AXUIElement] {
        var result: [AXUIElement] = []
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
            let windows = value as? [AXUIElement]
        {
            for window in windows {
                for sheet in copySheets(window) where !result.contains(where: { CFEqual($0, sheet) }) {
                    result.append(sheet)
                }
            }
        }
        if let focused = copyElementAttribute(appElement, kAXFocusedWindowAttribute),
            copyStringAttribute(focused, kAXRoleAttribute) == kAXSheetRole,
            !result.contains(where: { CFEqual($0, focused) })
        {
            result.append(focused)
        }
        return result
    }

    static func copySheets(_ window: AXUIElement) -> [AXUIElement] {
        var result: [AXUIElement] = []
        collectNestedSheets(from: window, depth: 0, into: &result)
        return result
    }

    private static func collectNestedSheets(from element: AXUIElement, depth: Int, into result: inout [AXUIElement]) {
        guard depth <= 3 else { return }
        var directSheets: [AXUIElement] = []
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXSheets" as CFString, &value) == .success,
            let sheets = value as? [AXUIElement]
        {
            directSheets.append(contentsOf: sheets)
        }
        for child in copyChildren(element) where copyStringAttribute(child, kAXRoleAttribute) == kAXSheetRole {
            directSheets.append(child)
        }
        for sheet in directSheets {
            if !result.contains(where: { CFEqual($0, sheet) }) {
                result.append(sheet)
            }
            collectNestedSheets(from: sheet, depth: depth + 1, into: &result)
        }
    }

    static func pid(of element: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return pid
    }

    static func focusedUIElement() -> AXUIElement? {
        copyElementAttribute(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute)
    }

    static func enclosingWindowOrSheet(for element: AXUIElement) -> AXUIElement? {
        var current: AXUIElement? = element
        for _ in 0..<12 {
            guard let node = current else { break }
            let role = copyStringAttribute(node, kAXRoleAttribute)
            if role == kAXSheetRole || role == kAXWindowRole {
                return node
            }
            current = copyElementAttribute(node, kAXParentAttribute)
        }
        if let topLevel = copyElementAttribute(element, kAXTopLevelUIElementAttribute) {
            return topLevel
        }
        return copyElementAttribute(element, kAXWindowAttribute)
    }

    static func isSecureTextField(_ element: AXUIElement) -> Bool {
        copyStringAttribute(element, kAXRoleAttribute) == kAXTextFieldRole
            && copyStringAttribute(element, kAXSubroleAttribute) == kAXSecureTextFieldSubrole
    }

    static func typePasswordAndReturn(_ password: String, into field: AXUIElement, pid: pid_t) -> Bool {
        _ = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }
        let utf16 = Array(password.utf16)
        for codeUnit in utf16 {
            var unit = codeUnit
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            else { return false }
            down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
            up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
            down.postToPid(pid)
            up.postToPid(pid)
        }
        return submitReturnKey(to: pid, focus: field)
    }

    static func submitReturnKey(to pid: pid_t, focus: AXUIElement) -> Bool {
        _ = AXUIElementSetAttributeValue(focus, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        guard let source = CGEventSource(stateID: .hidSystemState),
            let down = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: false)
        else { return false }
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    static func copyStringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    static func copyElementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value else {
            return nil
        }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func copyChildren(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
            let children = value as? [AXUIElement]
        else { return [] }
        return children
    }

    private static func deduplicatePreservingOrder(_ items: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for item in items {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}
