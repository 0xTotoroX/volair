// [INPUT]: `com.google.antigravity` 只读 AX 树（或离线假节点）与 `AntigravityCLIIdentityDriver`。
// [OUTPUT]: 无缓存的桌面 Settings 侧栏账号提取器、实时只读 AX 驱动与「桌面（前）→ 新开普通 agy → 桌面（后）」三步双端身份核验器。
// [POS]: 仅限 VorsmateCoreTests 的双端切号验收测试驱动，不触发按键、激活应用、正文扫描、登录或切号。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import ApplicationServices
import Foundation
import VorsmateCore
import VorsmateSystem

protocol AntigravityDesktopIdentityDriver: Sendable {
    func readAuthenticatedEmail() async throws -> String
}

protocol AntigravityDesktopAXNode {
    func role() throws -> String?
    func title() throws -> String?
    func domClassList() throws -> [String]
    func children() throws -> [Self]
}

enum AntigravityDesktopIdentityError: LocalizedError, Equatable, Sendable {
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
    case incompleteTraversal
    case axReadFailed(Int32)

    var errorDescription: String? {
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
        case .incompleteTraversal:
            "未能完整遍历 Antigravity 桌面 AX 子树（超出深度或节点预算），拒绝在部分树上采信身份"
        case .axReadFailed(let code):
            "读取 Antigravity 桌面 AX 属性失败（AXError=\(code)），未能完整核验子树"
        }
    }
}

enum AntigravityDualIdentityVerificationError: LocalizedError, Equatable, Sendable {
    case invalidExpectedEmail
    case desktopBeforeFailed(AntigravityDesktopIdentityError)
    case desktopBeforeMismatch(actual: String, expected: String)
    case cliFailed(AntigravityCLIIdentityError)
    case cliMismatch(actual: String, expected: String)
    case desktopAfterFailed(AntigravityDesktopIdentityError)
    case desktopChangedDuringVerification(before: String, after: String, expected: String)

    var errorDescription: String? {
        switch self {
        case .invalidExpectedEmail:
            "预期邮箱格式无效，请通过 \(AntigravityDualIdentityVerifier.expectedEmailEnvKey) 提供完整合法邮箱"
        case .desktopBeforeFailed(let error):
            "首次读取桌面设置身份失败：\(error.localizedDescription)"
        case .desktopBeforeMismatch(let actual, let expected):
            "首次读取桌面设置邮箱不匹配（实际：\(actual)，预期：\(expected)）"
        case .cliFailed(let error):
            "读取新开普通 agy 邮箱失败：\(error.localizedDescription)"
        case .cliMismatch(let actual, let expected):
            "新开普通 agy 邮箱不匹配（实际：\(actual)，预期：\(expected)）"
        case .desktopAfterFailed(let error):
            "复核读取桌面设置身份失败：\(error.localizedDescription)"
        case .desktopChangedDuringVerification(let before, let after, let expected):
            "复核期间桌面设置邮箱发生变化（前：\(before)，后：\(after)，预期：\(expected)）"
        }
    }
}

struct AntigravityDualIdentityVerificationResult: Equatable, Sendable {
    let expectedEmail: String
    let desktopBefore: String
    let cli: String
    let desktopAfter: String
}

enum AntigravityDesktopIdentityExtractor {
    struct TraversalBudget: Equatable, Sendable {
        let maxDepth: Int
        let maxVisitedNodes: Int

        static let `default` = TraversalBudget(maxDepth: 48, maxVisitedNodes: 25_000)
    }

    static let bundleIdentifier = "com.google.antigravity"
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
    static func extractAuthenticatedEmail<Node: AntigravityDesktopAXNode>(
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
    static func parseSidebarAccountEmail(from buttonTitle: String) -> String? {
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
struct LiveAntigravityDesktopIdentityReader: AntigravityDesktopIdentityDriver, Sendable {
    private static let manualAccessibilityAttribute = "AXManualAccessibility"
    private static let domClassListAttribute = "AXDOMClassList"
    private static let electronAXWarmupNanoseconds: UInt64 = 150_000_000

    func readAuthenticatedEmail() async throws -> String {
        try Task.checkCancellation()
        guard AXIsProcessTrusted() else {
            throw AntigravityDesktopIdentityError.accessibilityPermissionDenied
        }

        let initialPID = try resolveUniqueDesktopPID()
        let enabledManualAXNow = ensureManualAccessibilityIfNeeded(pid: initialPID)
        if enabledManualAXNow {
            try await Task.sleep(nanoseconds: Self.electronAXWarmupNanoseconds)
        }

        try Task.checkCancellation()
        let freshPID = try resolveUniqueDesktopPID()
        return try readFreshDesktopEmail(pid: freshPID)
    }

    private func resolveUniqueDesktopPID() throws -> pid_t {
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

    private func ensureManualAccessibilityIfNeeded(pid: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        var manualValue: CFTypeRef?
        let alreadyEnabled =
            AXUIElementCopyAttributeValue(appElement, Self.manualAccessibilityAttribute as CFString, &manualValue)
            == .success
            && (manualValue as? Bool) == true
        guard !alreadyEnabled else { return false }
        return AXUIElementSetAttributeValue(appElement, Self.manualAccessibilityAttribute as CFString, kCFBooleanTrue)
            == .success
    }

    private func readFreshDesktopEmail(pid: pid_t) throws -> String {
        let appElement = AXUIElementCreateApplication(pid)
        guard let windowsValue = try Self.copyOptionalAttribute(kAXWindowsAttribute as CFString, from: appElement)
        else {
            throw AntigravityDesktopIdentityError.noDesktopWindow
        }
        let rawWindows = (windowsValue as? [AXUIElement]) ?? []
        let nodes = rawWindows.map(LiveAXNode.init)
        return try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: nodes)
    }

    /// 正常缺失的可选属性（`noValue` / `attributeUnsupported`）返回 `nil`；
    /// `apiDisabled`、`cannotComplete`、`invalidUIElement` 等实际读取错误直接抛出。
    private static func copyOptionalAttribute(_ attribute: CFString, from element: AXUIElement) throws -> CFTypeRef? {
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

struct AntigravityDualIdentityVerifier: Sendable {
    static let expectedEmailEnvKey = "VOLAIR_VERIFY_ANTIGRAVITY_EMAIL"

    private let desktopReader: any AntigravityDesktopIdentityDriver
    private let cliReader: any AntigravityCLIIdentityDriver

    init(
        desktopReader: any AntigravityDesktopIdentityDriver = LiveAntigravityDesktopIdentityReader(),
        cliReader: any AntigravityCLIIdentityDriver = AntigravityCLIIdentityClient()
    ) {
        self.desktopReader = desktopReader
        self.cliReader = cliReader
    }

    static func rawExpectedEmail(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        guard let raw = environment[expectedEmailEnvKey] else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func hasOptInEnvironmentVariable(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        rawExpectedEmail(environment: environment) != nil
    }

    /// 严格按顺序执行三次无缓存真实读取：桌面设置（前）→ 新开普通 `agy` → 桌面设置（后），三者全部等于预期邮箱才通过。
    func verify(expectedEmail rawExpectedEmail: String) async throws -> AntigravityDualIdentityVerificationResult {
        let expected = AntigravityOfficialOrigin.normalizeEmail(rawExpectedEmail)
        guard AntigravityOfficialOrigin.isValidEmail(expected) else {
            throw AntigravityDualIdentityVerificationError.invalidExpectedEmail
        }

        let desktopBefore: String
        do {
            desktopBefore = AntigravityOfficialOrigin.normalizeEmail(try await desktopReader.readAuthenticatedEmail())
        } catch let error as AntigravityDesktopIdentityError {
            throw AntigravityDualIdentityVerificationError.desktopBeforeFailed(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AntigravityDualIdentityVerificationError.desktopBeforeFailed(.axReadFailed(-1))
        }
        guard desktopBefore == expected else {
            throw AntigravityDualIdentityVerificationError.desktopBeforeMismatch(
                actual: desktopBefore, expected: expected)
        }

        let cliEmail: String
        do {
            cliEmail = AntigravityOfficialOrigin.normalizeEmail(try await cliReader.readAuthenticatedEmail())
        } catch let error as AntigravityCLIIdentityError {
            throw AntigravityDualIdentityVerificationError.cliFailed(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AntigravityDualIdentityVerificationError.cliFailed(.unavailable)
        }
        guard cliEmail == expected else {
            throw AntigravityDualIdentityVerificationError.cliMismatch(actual: cliEmail, expected: expected)
        }

        let desktopAfter: String
        do {
            desktopAfter = AntigravityOfficialOrigin.normalizeEmail(try await desktopReader.readAuthenticatedEmail())
        } catch let error as AntigravityDesktopIdentityError {
            throw AntigravityDualIdentityVerificationError.desktopAfterFailed(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AntigravityDualIdentityVerificationError.desktopAfterFailed(.axReadFailed(-1))
        }
        guard desktopAfter == desktopBefore, desktopAfter == expected else {
            throw AntigravityDualIdentityVerificationError.desktopChangedDuringVerification(
                before: desktopBefore, after: desktopAfter, expected: expected)
        }

        return AntigravityDualIdentityVerificationResult(
            expectedEmail: expected,
            desktopBefore: desktopBefore,
            cli: cliEmail,
            desktopAfter: desktopAfter)
    }
}
