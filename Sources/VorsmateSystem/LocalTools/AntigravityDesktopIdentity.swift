// [INPUT]: `com.google.antigravity` 只读 AX 树、唯一桌面进程与 Settings 侧栏。
// [OUTPUT]: 桌面 Settings 当前账号邮箱的无缓存读取，以及后台打开 Settings 的 AX 操作。
// [POS]: Antigravity 桌面身份核验器；只读账号按钮，不按键、不激活应用、不发起登录。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
@preconcurrency import ApplicationServices
import Foundation
import VorsmateCore

package protocol AntigravityDesktopIdentityDriver: Sendable {
    func readAuthenticatedEmail() async throws -> String
}

package protocol AntigravityDesktopAXNode {
    func role() throws -> String?
    func title() throws -> String?
    func domClassList() throws -> [String]
    func children() throws -> [Self]
}

package enum AntigravityDesktopIdentityError: LocalizedError, Equatable, Sendable {
    case accessibilityPermissionDenied
    case desktopNotRunning
    case multipleDesktopInstances(Int)
    case noDesktopWindow
    case multipleDesktopWindows(Int)
    case settingsNotOpen
    case ambiguousSettingsBackdrop(Int)
    case settingsDialogMissing
    case ambiguousSettingsDialog(Int)
    case settingsHeadingMissing
    case ambiguousSettingsHeading(Int)
    case accountButtonMissing
    case multipleAccountCandidates(Int)
    case settingsButtonMissing
    case incompleteTraversal
    case axReadFailed(Int32)

    package var errorDescription: String? {
        switch self {
        case .accessibilityPermissionDenied:
            "未授予辅助功能权限，无法只读检查 Antigravity 桌面设置"
        case .desktopNotRunning:
            "Antigravity 桌面端（com.google.antigravity）未运行"
        case .multipleDesktopInstances(let count):
            "检测到 \(count) 个 Antigravity 桌面端进程，拒绝在多实例下采信身份"
        case .noDesktopWindow:
            "Antigravity 桌面端没有可读的 AXWindow"
        case .multipleDesktopWindows(let count):
            "Antigravity 桌面端存在 \(count) 个 AXWindow，拒绝在多窗口下采信身份"
        case .settingsNotOpen:
            "未在唯一 AXWindow 内找到 settings-modal-backdrop，请确认桌面 Settings 已打开"
        case .ambiguousSettingsBackdrop(let count):
            "检测到 \(count) 个 settings-modal-backdrop 容器，无法唯一确定桌面设置"
        case .settingsDialogMissing:
            "在 settings-modal-backdrop 内未找到 agy-dialog"
        case .ambiguousSettingsDialog(let count):
            "在 settings-modal-backdrop 内检测到 \(count) 个 agy-dialog，无法唯一确定桌面设置"
        case .settingsHeadingMissing:
            "在 agy-dialog 内未找到标题为 Settings 的 AXHeading"
        case .ambiguousSettingsHeading(let count):
            "在 agy-dialog 内检测到 \(count) 个标题为 Settings 的 AXHeading，无法唯一确定侧栏"
        case .accountButtonMissing:
            "在 Settings 同级直接子节点中未找到带合法单行邮箱的当前账号 AXButton"
        case .multipleAccountCandidates(let count):
            "在 Settings 同级直接子节点中检测到 \(count) 个带邮箱的 AXButton，拒绝在多候选下采信"
        case .settingsButtonMissing:
            "未在 Antigravity 主窗口找到可打开的 Settings 按钮"
        case .incompleteTraversal:
            "未能完整遍历 Antigravity 桌面 AX 子树（超出深度或节点预算），拒绝在部分树上采信身份"
        case .axReadFailed(let code):
            "读取 Antigravity 桌面 AX 属性失败（AXError=\(code)），未能完整核验子树"
        }
    }
}

package enum AntigravityDesktopIdentityExtractor {
    package struct TraversalBudget: Equatable, Sendable {
        package let maxDepth: Int
        package let maxVisitedNodes: Int

        package init(maxDepth: Int, maxVisitedNodes: Int) {
            self.maxDepth = maxDepth
            self.maxVisitedNodes = maxVisitedNodes
        }

        package static let `default` = TraversalBudget(maxDepth: 48, maxVisitedNodes: 25_000)
    }

    package static let bundleIdentifier = "com.google.antigravity"
    static let windowRole = "AXWindow"
    static let groupRole = "AXGroup"
    static let headingRole = "AXHeading"
    static let buttonRole = "AXButton"
    static let settingsBackdropClass = "settings-modal-backdrop"
    static let settingsDialogClass = "agy-dialog"
    static let settingsHeadingTitle = "Settings"

    private static let terminalLeafRoles: Set<String> = [
        "AXStaticText", "AXImage", "AXButton", "AXLink", "AXTextField", "AXTextArea",
        "AXHeading", "AXCheckBox", "AXRadioButton", "AXSlider", "AXMenuItem",
        "AXMenuBar", "AXMenuBarItem", "AXToolbar", "AXScrollBar", "AXPopUpButton", "AXComboBox",
    ]

    /// 精确限定：`唯一 AXWindow -> AXGroup(.settings-modal-backdrop) -> AXGroup(.agy-dialog)`
    /// `-> 同时包含 AXHeading("Settings") 的直接父节点 -> 仅看直接兄弟 AXButton 的 AXTitle`。
    /// 任一可遍历子树超出预算或发生实际 AX 读取错误均立即失败，绝不在部分树上声称唯一。
    package static func extractAuthenticatedEmail<Node: AntigravityDesktopAXNode>(
        fromWindows windows: [Node],
        budget: TraversalBudget = .default
    ) throws -> String {
        guard !windows.isEmpty else {
            throw AntigravityDesktopIdentityError.noDesktopWindow
        }
        guard windows.count == 1 else {
            throw AntigravityDesktopIdentityError.multipleDesktopWindows(windows.count)
        }
        let window = windows[0]
        guard try window.role() == windowRole else {
            throw AntigravityDesktopIdentityError.noDesktopWindow
        }

        let backdrops = try findGroups(
            startingFrom: try window.children(), matchingDOMClass: settingsBackdropClass, budget: budget)
        guard !backdrops.isEmpty else {
            throw AntigravityDesktopIdentityError.settingsNotOpen
        }
        guard backdrops.count == 1 else {
            throw AntigravityDesktopIdentityError.ambiguousSettingsBackdrop(backdrops.count)
        }

        let dialogs = try findGroups(
            startingFrom: try backdrops[0].children(), matchingDOMClass: settingsDialogClass, budget: budget)
        guard !dialogs.isEmpty else {
            throw AntigravityDesktopIdentityError.settingsDialogMissing
        }
        guard dialogs.count == 1 else {
            throw AntigravityDesktopIdentityError.ambiguousSettingsDialog(dialogs.count)
        }

        let sidebarChildren = try findUniqueSettingsSidebarChildren(in: dialogs[0], budget: budget)
        return try extractUniqueSiblingAccountEmail(fromSidebarChildren: sidebarChildren)
    }

    /// 实测 2.39 侧栏当前账号按钮 AXTitle 为「显示名 + 空格 + 合法邮箱」，且邮箱不在单独新行。
    package static func parseSidebarAccountEmail(from buttonTitle: String) -> String? {
        guard !buttonTitle.contains(where: { $0.isNewline || $0 == "\t" }) else { return nil }
        let trimmed = buttonTitle.trimmingCharacters(in: .whitespaces)
        guard let lastSpace = trimmed.lastIndex(of: " ") else { return nil }
        let displayName = trimmed[..<lastSpace].trimmingCharacters(in: .whitespaces)
        guard !displayName.isEmpty else { return nil }
        let candidate = String(trimmed[trimmed.index(after: lastSpace)...])
        let normalized = AntigravityOfficialOrigin.normalizeEmail(candidate)
        guard AntigravityOfficialOrigin.isValidEmail(normalized) else { return nil }
        return normalized
    }

    private static func findGroups<Node: AntigravityDesktopAXNode>(
        startingFrom roots: [Node],
        matchingDOMClass targetClass: String,
        budget: TraversalBudget
    ) throws -> [Node] {
        var matches: [Node] = []
        try traverseContainers(
            startingFrom: roots,
            budget: budget,
            visit: { node, role in
                if role == groupRole, try node.domClassList().contains(targetClass) {
                    matches.append(node)
                    return false
                }
                return true
            })
        return matches
    }

    private static func findUniqueSettingsSidebarChildren<Node: AntigravityDesktopAXNode>(
        in dialog: Node,
        budget: TraversalBudget
    ) throws -> [(node: Node, role: String?)] {
        var matchedSiblingLists: [[(node: Node, role: String?)]] = []
        var totalMatchingHeadings = 0

        try traverseContainers(
            startingFrom: [dialog],
            budget: budget,
            visit: { _, _ in true },
            inspectChildren: { directChildren in
                var directSettingsHeadingCount = 0
                for (child, childRole) in directChildren {
                    guard childRole == headingRole, let title = try child.title() else { continue }
                    if !title.contains(where: { $0.isNewline }),
                        title.trimmingCharacters(in: .whitespaces) == settingsHeadingTitle
                    {
                        directSettingsHeadingCount += 1
                    }
                }
                if directSettingsHeadingCount > 0 {
                    totalMatchingHeadings += directSettingsHeadingCount
                    matchedSiblingLists.append(directChildren)
                }
            })

        guard totalMatchingHeadings > 0 else {
            throw AntigravityDesktopIdentityError.settingsHeadingMissing
        }
        guard totalMatchingHeadings == 1, let sidebarChildren = matchedSiblingLists.first else {
            throw AntigravityDesktopIdentityError.ambiguousSettingsHeading(totalMatchingHeadings)
        }
        return sidebarChildren
    }

    /// 统一有限广度遍历：跳过已知终叶角色（不读其子树或正文）；
    /// 只要仍有未检查的可遍历容器节点超过节点或深度预算，立即抛 `incompleteTraversal`。
    private static func traverseContainers<Node: AntigravityDesktopAXNode>(
        startingFrom roots: [Node],
        budget: TraversalBudget,
        visit: (Node, String?) throws -> Bool,
        inspectChildren: ([(node: Node, role: String?)]) throws -> Void = { _ in }
    ) throws {
        var queue: [(node: Node, role: String?, depth: Int)] = []
        for root in roots {
            let role = try root.role()
            if let role, terminalLeafRoles.contains(role) { continue }
            queue.append((root, role, 0))
        }

        var index = 0
        var visited = 0
        while index < queue.count {
            guard visited < budget.maxVisitedNodes else {
                throw AntigravityDesktopIdentityError.incompleteTraversal
            }
            let (node, role, depth) = queue[index]
            index += 1
            visited += 1

            guard try visit(node, role) else { continue }
            let rawChildren = try node.children()
            var taggedChildren: [(node: Node, role: String?)] = []
            taggedChildren.reserveCapacity(rawChildren.count)
            var nextContainers: [(node: Node, role: String?)] = []

            for child in rawChildren {
                let childRole = try child.role()
                taggedChildren.append((child, childRole))
                if let childRole, terminalLeafRoles.contains(childRole) { continue }
                nextContainers.append((child, childRole))
            }

            try inspectChildren(taggedChildren)
            guard !nextContainers.isEmpty else { continue }
            guard depth < budget.maxDepth else {
                throw AntigravityDesktopIdentityError.incompleteTraversal
            }
            for child in nextContainers {
                queue.append((child.node, child.role, depth + 1))
            }
        }
    }

    private static func extractUniqueSiblingAccountEmail<Node: AntigravityDesktopAXNode>(
        fromSidebarChildren sidebarChildren: [(node: Node, role: String?)]
    ) throws -> String {
        var candidates: [String] = []
        for (sibling, siblingRole) in sidebarChildren {
            guard siblingRole == buttonRole, let title = try sibling.title() else { continue }
            if let email = parseSidebarAccountEmail(from: title) {
                candidates.append(email)
            }
        }
        guard !candidates.isEmpty else {
            throw AntigravityDesktopIdentityError.accountButtonMissing
        }
        guard candidates.count == 1 else {
            throw AntigravityDesktopIdentityError.multipleAccountCandidates(candidates.count)
        }
        return candidates[0]
    }
}

/// 每次调用均重新查找进程并新建 `AXUIElement` 实时读取，不缓存任何窗口、节点或邮箱。
package struct LiveAntigravityDesktopIdentityReader: AntigravityDesktopIdentityDriver, Sendable {
    private static let manualAccessibilityAttribute = "AXManualAccessibility"
    private static let domClassListAttribute = "AXDOMClassList"
    private static let electronAXWarmupNanoseconds: UInt64 = 150_000_000

    package init() {}

    package func readAuthenticatedEmail() async throws -> String {
        try Task.checkCancellation()
        guard AXIsProcessTrusted() else {
            throw AntigravityDesktopIdentityError.accessibilityPermissionDenied
        }

        let initialPID = try Self.resolveUniqueDesktopPID()
        let enabledManualAXNow = Self.ensureManualAccessibilityIfNeeded(pid: initialPID)
        if enabledManualAXNow {
            try await Task.sleep(nanoseconds: Self.electronAXWarmupNanoseconds)
        }

        try Task.checkCancellation()
        let freshPID = try Self.resolveUniqueDesktopPID()
        return try Self.readFreshDesktopEmail(pid: freshPID)
    }

    /// Settings 未打开时在后台按 AX 打开，不激活桌面应用；读取后保留 Settings 供本人核对。
    package func readOrOpenSettings() async throws -> String {
        do {
            return try await readAuthenticatedEmail()
        } catch AntigravityDesktopIdentityError.settingsNotOpen {
            try await openSettingsWithRetry()
        } catch let error as AntigravityDesktopIdentityError {
            switch error {
            case .accessibilityPermissionDenied, .desktopNotRunning, .multipleDesktopInstances,
                .multipleDesktopWindows:
                throw error
            default:
                break
            }
        }

        var lastError: Error?
        for attempt in 0..<12 {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(attempt == 0 ? 700 : 350))
            do {
                return try await readAuthenticatedEmail()
            } catch let error as AntigravityDesktopIdentityError {
                lastError = error
                switch error {
                case .accessibilityPermissionDenied, .desktopNotRunning, .multipleDesktopInstances,
                    .multipleDesktopWindows:
                    throw error
                default:
                    continue
                }
            }
        }
        throw lastError ?? AntigravityDesktopIdentityError.accountButtonMissing
    }

    private func openSettingsWithRetry() async throws {
        var lastError: Error?
        for attempt in 0..<5 {
            try Task.checkCancellation()
            do {
                try await AntigravityDesktopSettingsOpener.open()
                return
            } catch let error as AntigravityDesktopIdentityError {
                lastError = error
                switch error {
                case .accessibilityPermissionDenied, .desktopNotRunning, .multipleDesktopInstances,
                    .multipleDesktopWindows:
                    throw error
                default:
                    break
                }
            }
            if attempt < 4 {
                try await Task.sleep(for: .milliseconds(350))
            }
        }
        throw lastError ?? AntigravityDesktopIdentityError.settingsButtonMissing
    }

    static func resolveUniqueDesktopPID() throws -> pid_t {
        let apps = NSRunningApplication.runningApplications(
            withBundleIdentifier: AntigravityDesktopIdentityExtractor.bundleIdentifier
        ).filter { !$0.isTerminated && $0.processIdentifier > 0 }
        guard !apps.isEmpty else {
            throw AntigravityDesktopIdentityError.desktopNotRunning
        }
        guard apps.count == 1 else {
            throw AntigravityDesktopIdentityError.multipleDesktopInstances(apps.count)
        }
        return apps[0].processIdentifier
    }

    static func ensureManualAccessibilityIfNeeded(pid: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        var manualValue: CFTypeRef?
        let alreadyEnabled =
            AXUIElementCopyAttributeValue(appElement, manualAccessibilityAttribute as CFString, &manualValue)
            == .success
            && (manualValue as? Bool) == true
        guard !alreadyEnabled else { return false }
        return AXUIElementSetAttributeValue(appElement, manualAccessibilityAttribute as CFString, kCFBooleanTrue)
            == .success
    }

    private static func readFreshDesktopEmail(pid: pid_t) throws -> String {
        let appElement = AXUIElementCreateApplication(pid)
        guard let windowsValue = try copyOptionalAttribute(kAXWindowsAttribute as CFString, from: appElement)
        else {
            throw AntigravityDesktopIdentityError.noDesktopWindow
        }
        let rawWindows = (windowsValue as? [AXUIElement]) ?? []
        let nodes = rawWindows.map(LiveAXNode.init)
        return try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: nodes)
    }

    /// 正常缺失的可选属性（`noValue` / `attributeUnsupported`）返回 `nil`；
    /// `apiDisabled`、`cannotComplete`、`invalidUIElement` 等实际读取错误直接抛出。
    static func copyOptionalAttribute(_ attribute: CFString, from element: AXUIElement) throws -> CFTypeRef? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        switch status {
        case .success:
            return value
        case .noValue, .attributeUnsupported:
            return nil
        case .apiDisabled:
            throw AntigravityDesktopIdentityError.accessibilityPermissionDenied
        default:
            throw AntigravityDesktopIdentityError.axReadFailed(status.rawValue)
        }
    }

    private struct LiveAXNode: AntigravityDesktopAXNode {
        let element: AXUIElement

        func role() throws -> String? {
            try LiveAntigravityDesktopIdentityReader.copyOptionalAttribute(kAXRoleAttribute as CFString, from: element)
                as? String
        }

        func title() throws -> String? {
            try LiveAntigravityDesktopIdentityReader.copyOptionalAttribute(kAXTitleAttribute as CFString, from: element)
                as? String
        }

        func domClassList() throws -> [String] {
            guard
                let value = try LiveAntigravityDesktopIdentityReader.copyOptionalAttribute(
                    LiveAntigravityDesktopIdentityReader.domClassListAttribute as CFString, from: element)
            else {
                return []
            }
            if let classes = value as? [String] {
                return
                    classes
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
            if let raw = value as? String {
                return raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            }
            return []
        }

        func children() throws -> [LiveAXNode] {
            guard
                let value = try LiveAntigravityDesktopIdentityReader.copyOptionalAttribute(
                    kAXChildrenAttribute as CFString, from: element),
                let list = value as? [AXUIElement]
            else {
                return []
            }
            return list.map(LiveAXNode.init)
        }
    }
}

package enum AntigravityDesktopSettingsOpener {
    private static let settingsButtonTitle = "Settings"
    private static let warmupNanoseconds: UInt64 = 150_000_000

    package static func open() async throws {
        try Task.checkCancellation()
        guard AXIsProcessTrusted() else {
            throw AntigravityDesktopIdentityError.accessibilityPermissionDenied
        }
        let pid = try LiveAntigravityDesktopIdentityReader.resolveUniqueDesktopPID()
        if LiveAntigravityDesktopIdentityReader.ensureManualAccessibilityIfNeeded(pid: pid) {
            try await Task.sleep(nanoseconds: warmupNanoseconds)
        }
        let appElement = AXUIElementCreateApplication(pid)
        guard
            let windowsValue = try LiveAntigravityDesktopIdentityReader.copyOptionalAttribute(
                kAXWindowsAttribute as CFString, from: appElement)
        else {
            throw AntigravityDesktopIdentityError.noDesktopWindow
        }
        let windows = (windowsValue as? [AXUIElement]) ?? []
        guard windows.count == 1, let window = windows.first else {
            throw AntigravityDesktopIdentityError.multipleDesktopWindows(windows.count)
        }
        guard let button = try findButton(titled: settingsButtonTitle, in: window) else {
            throw AntigravityDesktopIdentityError.settingsButtonMissing
        }
        let status = AXUIElementPerformAction(button, kAXPressAction as CFString)
        guard status == .success else {
            throw AntigravityDesktopIdentityError.axReadFailed(status.rawValue)
        }
    }

    private static func findButton(titled target: String, in root: AXUIElement) throws -> AXUIElement? {
        var queue: [AXUIElement] = [root]
        var index = 0
        var visited = 0
        while index < queue.count {
            guard visited < 25_000 else {
                throw AntigravityDesktopIdentityError.incompleteTraversal
            }
            let element = queue[index]
            index += 1
            visited += 1

            let role =
                try LiveAntigravityDesktopIdentityReader.copyOptionalAttribute(
                    kAXRoleAttribute as CFString, from: element)
                as? String
            if role == AntigravityDesktopIdentityExtractor.buttonRole,
                let title = try LiveAntigravityDesktopIdentityReader.copyOptionalAttribute(
                    kAXTitleAttribute as CFString, from: element) as? String,
                title.trimmingCharacters(in: .whitespacesAndNewlines) == target
            {
                return element
            }
            if let children = try LiveAntigravityDesktopIdentityReader.copyOptionalAttribute(
                kAXChildrenAttribute as CFString, from: element) as? [AXUIElement]
            {
                queue.append(contentsOf: children)
            }
        }
        return nil
    }
}
