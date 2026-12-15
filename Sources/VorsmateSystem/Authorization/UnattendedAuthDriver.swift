// [INPUT]: UnattendedAuthAX 辅助功能 / 验签工具、NSWorkspace 与锁屏/唤醒通知。
// [OUTPUT]: 授权弹窗模型、原生窗口去重、手表可选的管理员密码授权、计划今晚更新、隐私与保护审阅的事件监听、获准处理和失败诊断。
// [POS]: VorsmateSystem 无人值守授权驱动核心；已有弹窗遵循用户选项，未匹配请求留给本人或忽略，受阻绝不伪装已批准。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import OSLog
import VorsmateCore

public struct DetectedAuthDialog: Equatable, Sendable {
    public let id: String
    public let source: String
    public let summary: String
    public let category: UnattendedAuthDialogCategory
    public let isExisting: Bool
    public let isTouchIDOnly: Bool
    public let hasPasswordField: Bool
    public let manualConfirmationReason: String?

    public init(
        id: String,
        source: String,
        summary: String,
        category: UnattendedAuthDialogCategory = .systemAdmin,
        isExisting: Bool = false,
        isTouchIDOnly: Bool = false,
        hasPasswordField: Bool = true,
        manualConfirmationReason: String? = nil
    ) {
        self.id = id
        self.source = source
        self.summary = summary
        self.category = category
        self.isExisting = isExisting
        self.isTouchIDOnly = isTouchIDOnly
        self.hasPasswordField = hasPasswordField
        self.manualConfirmationReason = manualConfirmationReason
    }
}

public enum AuthDialogApprovalResult: Equatable, Sendable {
    case approved(detail: String?)
    case blocked(reason: String)
    case leftForUser(reason: String)
    case passwordRejected(reason: String)
}

@MainActor
public protocol UnattendedAuthSystemDriver: AnyObject {
    var isPreview: Bool { get }
    func isAccessibilityTrusted() -> Bool
    func requestAccessibilityTrust()
    func openAccessibilitySettings()
    func isScreenCurrentlyLocked() -> Bool
    func startMonitoring(
        onDialog: @escaping @MainActor (DetectedAuthDialog) -> Void,
        onScreenLockChanged: @escaping @MainActor (Bool) -> Void,
        onWake: @escaping @MainActor () -> Void
    ) throws
    func checkExistingDialogs()
    func stopMonitoring()
    func releaseDialog(id: String)
    func approveDialog(id: String, password: String) async -> AuthDialogApprovalResult
    func approveDialog(id: String, password: String, deadline: Date?) async -> AuthDialogApprovalResult
    func approveDialog(
        id: String, password: String, deadline: Date?, stillAllowed: @escaping @MainActor () -> Bool
    ) async -> AuthDialogApprovalResult
}

extension UnattendedAuthSystemDriver {
    public func releaseDialog(id: String) {}

    public func approveDialog(id: String, password: String, deadline: Date?) async -> AuthDialogApprovalResult {
        await approveDialog(id: id, password: password)
    }

    public func approveDialog(
        id: String, password: String, deadline: Date?, stillAllowed: @escaping @MainActor () -> Bool
    ) async -> AuthDialogApprovalResult {
        guard stillAllowed() else { return .leftForUser(reason: "自动批准选项已关闭") }
        return await approveDialog(id: id, password: password, deadline: deadline)
    }
}

@MainActor
public final class PreviewUnattendedAuthDriver: UnattendedAuthSystemDriver {
    public let isPreview = true
    public var trusted = true
    public var locked = false
    private var onDialog: (@MainActor (DetectedAuthDialog) -> Void)?
    private var onScreenLockChanged: (@MainActor (Bool) -> Void)?
    private var onWake: (@MainActor () -> Void)?

    public init(trusted: Bool = true) {
        self.trusted = trusted
    }

    public func isAccessibilityTrusted() -> Bool { trusted }
    public func requestAccessibilityTrust() { trusted = true }
    public func openAccessibilitySettings() {}
    public func isScreenCurrentlyLocked() -> Bool { locked }

    public func startMonitoring(
        onDialog: @escaping @MainActor (DetectedAuthDialog) -> Void,
        onScreenLockChanged: @escaping @MainActor (Bool) -> Void,
        onWake: @escaping @MainActor () -> Void
    ) throws {
        self.onDialog = onDialog
        self.onScreenLockChanged = onScreenLockChanged
        self.onWake = onWake
    }

    public func stopMonitoring() {
        onDialog = nil
        onScreenLockChanged = nil
        onWake = nil
    }

    public func checkExistingDialogs() {}

    public func approveDialog(id: String, password: String) async -> AuthDialogApprovalResult {
        .blocked(reason: "预览模式不向系统弹窗提交密码")
    }
}

@MainActor
public final class SystemUnattendedAuthDriver: UnattendedAuthSystemDriver {
    public let isPreview = false

    private nonisolated static let authHostBundleIDs: Set<String> = [
        "com.apple.SecurityAgent",
        "com.apple.coreservices.uiagent",
        "com.apple.CoreServicesUIAgent",
        "com.apple.LocalAuthentication.UIAgent",
        "com.apple.CoreAuthenticationUI",
    ]
    private nonisolated static let authHostNameFragments = [
        "SecurityAgent",
        "CoreServicesUIAgent",
        "coreautha",
        "CoreAuthenticationUI",
    ]
    private nonisolated static let embeddedAuthServiceBundleIDs: Set<String> = [
        "com.apple.LocalAuthenticationRemoteService",
        "com.apple.AuthenticationServices.Helper",
        "com.apple.AuthenticationServicesCore.AuthenticationServicesAgent",
        "com.apple.AuthKitUI.AKAuthorizationRemoteViewService",
    ]
    private nonisolated static let embeddedAuthServiceNameFragments = [
        "LocalAuthenticationRemoteService",
        "AuthenticationServicesHelper",
        "AuthenticationServicesAgent",
        "AKAuthorizationRemoteViewService",
    ]
    private nonisolated static let privacyExtensionID = "com.apple.settings.PrivacySecurity.extension"
    private nonisolated static let systemSettingsID = SoftwareUpdateAuthorization.settingsID
    private nonisolated static let appPermissionHostBundleIDs: Set<String> = [
        "com.apple.UserNotificationCenter",
        "com.apple.tcc.AuthorizationPromptService",
    ]
    private nonisolated static let appPermissionHostNameFragments = [
        "UserNotificationCenter",
        "AuthorizationPromptService",
    ]

    struct DialogIdentity {
        let window: AXUIElement
        let control: AXUIElement?
        var usesSharedWindow = false

        func matches(_ other: Self) -> Bool {
            if let control, let otherControl = other.control {
                if CFEqual(control, otherControl) { return true }
                if usesSharedWindow || other.usesSharedWindow { return false }
            }
            return CFEqual(window, other.window)
        }
    }

    private struct TrackedDialog {
        let pid: pid_t
        let identity: DialogIdentity
        let category: UnattendedAuthDialogCategory
        let fallbackPasswordField: AXUIElement?
        let softwareUpdate: SoftwareUpdateAuthorization?
        var window: AXUIElement { identity.window }
    }

    // 工作队列只读取这些 AX 对象，创建快照后交给主 actor 更新会话。
    private struct EmbeddedAuthWindow: @unchecked Sendable {
        let pid: pid_t
        let window: AXUIElement
        let inspected: UnattendedAuthInspectedDialog
        var fallbackName = "密码与通行密钥"
        var category: UnattendedAuthDialogCategory = .credentialAndAppAuth
        var fallbackPasswordField: AXUIElement?
        var softwareUpdate: SoftwareUpdateAuthorization?
    }

    public enum WindowPresence: Equatable, Sendable {
        case present
        case absent
        case unknown
    }

    private var onDialog: (@MainActor (DetectedAuthDialog) -> Void)?
    private var onScreenLockChanged: (@MainActor (Bool) -> Void)?
    private var onWake: (@MainActor () -> Void)?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var axObservers: [pid_t: AXObserver] = [:]
    private var trackedDialogs: [String: TrackedDialog] = [:]
    private var handledWindows: [pid_t: [DialogIdentity]] = [:]
    private let logger = Logger(subsystem: "app.vorsmate.mac", category: "UnattendedAuth")
    private var embeddedAuthApplicationObserver: NSKeyValueObservation?
    private let embeddedAuthReadQueue = DispatchQueue(label: "app.vorsmate.unattended-auth.read")
    private var embeddedAuthScanTask: Task<Void, Never>?
    private var embeddedAuthRescanRequested = false
    private var appPermissionScanTask: Task<Void, Never>?
    private var monitoringID: UUID?
    private var monitoring = false
    private let clock: @Sendable () -> Date

    public init(clock: @escaping @Sendable () -> Date = Date.init) {
        self.clock = clock
    }

    public func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    public func requestAccessibilityTrust() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: kCFBooleanTrue] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public func isScreenCurrentlyLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    public func startMonitoring(
        onDialog: @escaping @MainActor (DetectedAuthDialog) -> Void,
        onScreenLockChanged: @escaping @MainActor (Bool) -> Void,
        onWake: @escaping @MainActor () -> Void
    ) throws {
        stopMonitoring()
        monitoring = true
        let id = UUID()
        monitoringID = id
        self.onDialog = onDialog
        self.onScreenLockChanged = onScreenLockChanged
        self.onWake = onWake

        registerWorkspaceObservers()
        registerScreenLockObservers()
        registerEmbeddedAuthObserver(monitoringID: id)
        attachEmbeddedAuthObservers()
        attachAppPermissionHostObservers()
    }

    public func checkExistingDialogs() {
        guard monitoring else { return }
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated && isAuthHost(app) {
            attachAXObserver(for: app)
            _ = inspectApplicationWindows(
                pid: app.processIdentifier,
                fallbackName: app.localizedName ?? "系统授权",
                category: .systemAdmin,
                isExisting: true)
        }
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated && isAppPermissionHost(app) {
            attachAXObserver(for: app)
            _ = inspectApplicationWindows(
                pid: app.processIdentifier,
                fallbackName: app.localizedName ?? "软件权限许可",
                category: .appPermissions,
                isExisting: true)
        }
        attachEmbeddedAuthObservers()
        scheduleEmbeddedAuthScan(isExisting: true)
    }

    public func stopMonitoring() {
        monitoring = false
        monitoringID = nil
        embeddedAuthApplicationObserver?.invalidate()
        embeddedAuthApplicationObserver = nil
        embeddedAuthScanTask?.cancel()
        embeddedAuthScanTask = nil
        embeddedAuthRescanRequested = false
        appPermissionScanTask?.cancel()
        appPermissionScanTask = nil
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceObservers = []
        for observer in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        distributedObservers = []
        for pid in Array(axObservers.keys) {
            detachAXObserver(for: pid)
        }
        trackedDialogs = [:]
        handledWindows = [:]
        onDialog = nil
        onScreenLockChanged = nil
        onWake = nil
    }

    public func releaseDialog(id: String) {
        guard let tracked = trackedDialogs.removeValue(forKey: id) else { return }
        markWindowHandled(tracked)
    }

    public func approveDialog(id: String, password: String) async -> AuthDialogApprovalResult {
        await approveDialog(id: id, password: password, deadline: nil)
    }

    public func approveDialog(id: String, password: String, deadline: Date?) async -> AuthDialogApprovalResult {
        let explicitlyGated = trackedDialogs[id]?.category == .systemProtectionOverride
        return await approveDialog(id: id, password: password, deadline: deadline, stillAllowed: { !explicitlyGated })
    }

    public func approveDialog(
        id: String, password: String, deadline: Date?, stillAllowed: @escaping @MainActor () -> Bool
    ) async -> AuthDialogApprovalResult {
        guard let capturedMonitoringID = monitoringID else {
            return .leftForUser(reason: "模式已关闭，未提交授权")
        }
        if let stopped = checkSubmissionAllowed(monitoringID: capturedMonitoringID, deadline: deadline) {
            return stopped
        }
        guard let tracked = trackedDialogs[id] else {
            return .leftForUser(reason: "授权弹窗已不存在")
        }
        defer {
            trackedDialogs.removeValue(forKey: id)
            if monitoringID == capturedMonitoringID { markWindowHandled(tracked) }
        }

        guard stillAllowed() else { return .leftForUser(reason: "自动批准选项已关闭") }

        guard let hostApp = NSRunningApplication(processIdentifier: tracked.pid),
            !hostApp.isTerminated,
            isValidDialogHost(hostApp, category: tracked.category)
        else {
            return .blocked(reason: "无法验证系统授权弹窗签名身份，已保留由本人确认")
        }

        if let unavailable = checkWindowPresentOrStop(tracked) { return unavailable }

        if let request = tracked.softwareUpdate {
            return await SoftwareUpdateAuthorization.submit(
                validate: {
                    if let stop = self.checkSubmissionAllowed(monitoringID: capturedMonitoringID, deadline: deadline) {
                        return stop
                    }
                    guard stillAllowed(), !self.isScreenCurrentlyLocked(),
                        self.checkWindowPresentOrStop(tracked) == nil, request.isCurrent(in: tracked.window)
                    else { return .leftForUser(reason: "软件更新请求或授权条件已变化，请本人确认") }
                    return nil
                },
                writeOnce: {
                    UnattendedAuthAX.isEnabled(request.field)
                        && AXUIElementSetAttributeValue(
                            request.field, kAXValueAttribute as CFString, password as CFTypeRef)
                            == .success
                },
                ready: { UnattendedAuthAX.isEnabled(request.confirm) },
                pressOnce: { AXUIElementPerformAction(request.confirm, kAXPressAction as CFString) == .success },
                verify: {
                    await self.verifyDialogDismissed(
                        tracked, monitoringID: capturedMonitoringID, approvedDetail: "已提交今晚更新授权，弹窗已关闭")
                })
        }

        if tracked.category == .appPermissions {
            return await approveAppPermissionDialog(
                tracked, monitoringID: capturedMonitoringID, deadline: deadline)
        }
        if tracked.category == .systemProtectionOverride {
            return await approveProtectionOverride(
                tracked, password: password, monitoringID: capturedMonitoringID, deadline: deadline,
                stillAllowed: stillAllowed)
        }

        return await approvePasswordDialog(
            tracked, password: password, monitoringID: capturedMonitoringID, deadline: deadline,
            stillAllowed: stillAllowed)
    }

    private func approvePasswordDialog(
        _ tracked: TrackedDialog,
        password: String,
        monitoringID capturedMonitoringID: UUID,
        deadline: Date?,
        stillAllowed: @MainActor () -> Bool
    ) async -> AuthDialogApprovalResult {
        let controlCategory = tracked.category == .systemProtectionOverride ? .privacySettings : tracked.category
        var inspected = UnattendedAuthAX.inspectWindow(
            tracked.window, fallbackPasswordField: tracked.fallbackPasswordField)
        if tracked.identity.usesSharedWindow, let original = tracked.identity.control {
            guard let current = inspected.passwordField ?? inspected.usePasswordButton, CFEqual(original, current)
            else {
                return .leftForUser(reason: "原授权请求已关闭或已更换")
            }
        }
        if tracked.category == .systemAdmin {
            switch UnattendedAuthAX.watchChoice(inspected.texts) {
            case .ordinary: break
            case .manual: return .leftForUser(reason: "请本人使用 Apple Watch 或按系统提示确认")
            case .passwordOffered:
                return await handleWatchAlternative(
                    tracked, original: inspected, password: password, monitoringID: capturedMonitoringID,
                    deadline: deadline, stillAllowed: stillAllowed)
            }
        }
        if inspected.passwordField == nil, let usePasswordButton = inspected.usePasswordButton {
            guard
                verifiedControlPID(for: usePasswordButton, category: controlCategory, fallbackHostPID: tracked.pid)
                    != nil
            else {
                return .blocked(reason: "无法验证密码切换按钮所属系统进程，已保留由本人确认")
            }
            guard AXUIElementPerformAction(usePasswordButton, kAXPressAction as CFString) == .success else {
                return .blocked(reason: "触控 ID 界面无法切换到密码输入，已保留由本人确认")
            }
            try? await Task.sleep(for: .milliseconds(350))
            if let stopped = checkSubmissionAllowed(monitoringID: capturedMonitoringID, deadline: deadline) {
                return stopped
            }
            if let unavailable = checkWindowPresentOrStop(tracked) { return unavailable }
            inspected = UnattendedAuthAX.inspectWindow(
                tracked.window, fallbackPasswordField: tracked.fallbackPasswordField)
        }

        guard let passwordField = inspected.passwordField else {
            return .leftForUser(reason: "未识别到管理员密码输入框，已保留由本人确认")
        }

        guard
            let inputPID = verifiedControlPID(
                for: passwordField, category: controlCategory, fallbackHostPID: tracked.pid)
        else {
            logger.debug(
                "Password control verification failed. category=\(tracked.category.rawValue, privacy: .public) hostPID=\(tracked.pid, privacy: .public) controlPID=\(UnattendedAuthAX.pid(of: passwordField), privacy: .public)"
            )
            return .blocked(reason: "无法验证密码输入框所属系统进程，已保留由本人确认")
        }

        if let stopped = checkSubmissionAllowed(monitoringID: capturedMonitoringID, deadline: deadline) {
            return stopped
        }

        guard stillAllowed() else { return .leftForUser(reason: "自动批准选项已关闭") }
        if let button = inspected.approveButton,
            verifiedControlPID(for: button, category: controlCategory, fallbackHostPID: tracked.pid) == nil
        {
            return .blocked(reason: "无法验证确认按钮所属系统进程，已保留由本人确认")
        }

        guard submitPassword(password, into: passwordField, approveButton: inspected.approveButton, pid: inputPID)
        else {
            return .blocked(reason: "系统限制自动输入或提交密码，已保留由本人确认")
        }

        return await verifyDialogDismissed(tracked, monitoringID: capturedMonitoringID, submittedField: passwordField)
    }

    // 仅处理系统同时提供密码的管理员弹窗。手表确认可能先完成，每次等待后都重新核对原请求。
    private func handleWatchAlternative(
        _ tracked: TrackedDialog, original: UnattendedAuthInspectedDialog, password: String,
        monitoringID expectedID: UUID, deadline: Date?, stillAllowed: @MainActor () -> Bool
    ) async -> AuthDialogApprovalResult {
        guard let field = original.passwordField, let button = original.approveButton,
            let title = UnattendedAuthAX.explicitApprovalTitle(button),
            let originalField = tracked.identity.control, CFEqual(originalField, field)
        else { return .leftForUser(reason: "未确认 Apple Watch 提示中的密码选项，请本人确认") }

        func validate() -> AuthDialogApprovalResult? {
            if let stopped = checkSubmissionAllowed(monitoringID: expectedID, deadline: deadline) { return stopped }
            guard stillAllowed(), !isScreenCurrentlyLocked() else {
                return .leftForUser(reason: "自动授权条件已变化，请本人确认")
            }
            if let unavailable = checkWindowPresentOrStop(tracked) { return unavailable }
            let current = UnattendedAuthAX.inspectWindow(tracked.window)
            guard current.texts == original.texts,
                let currentField = current.passwordField, CFEqual(currentField, field),
                let currentButton = current.approveButton, CFEqual(currentButton, button),
                UnattendedAuthAX.explicitApprovalTitle(currentButton) == title,
                verifiedControlPID(for: field, category: .systemAdmin, fallbackHostPID: tracked.pid) == tracked.pid,
                verifiedControlPID(for: button, category: .systemAdmin, fallbackHostPID: tracked.pid) == tracked.pid
            else { return .leftForUser(reason: "Apple Watch 授权窗口已变化，请本人确认") }
            return nil
        }

        return await Self.performWatchPasswordChoice(
            validate: validate,
            writeOnce: {
                UnattendedAuthAX.isEnabled(field)
                    && AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, password as CFTypeRef)
                        == .success
            },
            buttonReady: { UnattendedAuthAX.isEnabled(button) },
            pressOnce: { AXUIElementPerformAction(button, kAXPressAction as CFString) == .success },
            verify: {
                await self.verifyDialogDismissed(
                    tracked, monitoringID: expectedID,
                    approvedDetail: "已使用系统提供的密码选项提交，弹窗已关闭", submittedField: field)
            })
    }

    // 等候系统初始化并列选项。只等按钮就绪，不重复输入或提交。测试替身不接触密码。
    static func performWatchPasswordChoice(
        validate: () -> AuthDialogApprovalResult?,
        writeOnce: () -> Bool, buttonReady: () -> Bool, pressOnce: () -> Bool,
        verify: () async -> AuthDialogApprovalResult,
        wait: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async -> AuthDialogApprovalResult {
        do {
            try await wait(.milliseconds(300))
            try Task.checkCancellation()
            if let stopped = validate() { return stopped }
            guard writeOnce() else {
                return .blocked(reason: "系统密码框暂不可用，请使用 Apple Watch 或密码确认")
            }
            for _ in 0..<8 {
                try await wait(.milliseconds(125))
                try Task.checkCancellation()
                if let stopped = validate() { return stopped }
                guard buttonReady() else { continue }
                guard pressOnce() else {
                    return .blocked(reason: "系统未接受确认操作，请本人确认")
                }
                return await verify()
            }
            return .leftForUser(reason: "系统确认按钮尚未就绪，请使用 Apple Watch 或密码确认")
        } catch {
            return .leftForUser(reason: "已取消，未提交授权")
        }
    }

    public nonisolated static func isVerifiedAppleProcess(pid: pid_t) -> Bool {
        UnattendedAuthAX.isVerifiedAppleProcess(pid: pid)
    }

    public nonisolated static func matchesAuthHost(bundleIdentifier: String?, processNames: [String]) -> Bool {
        if let bundleID = bundleIdentifier,
            authHostBundleIDs.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame })
        {
            return true
        }
        return processNames.contains { name in
            !name.isEmpty && authHostNameFragments.contains { name.localizedCaseInsensitiveContains($0) }
        }
    }

    public nonisolated static func matchesEmbeddedAuthService(bundleIdentifier: String?, processNames: [String]) -> Bool
    {
        if let bundleID = bundleIdentifier,
            embeddedAuthServiceBundleIDs.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame })
        {
            return true
        }
        return processNames.contains { name in
            !name.isEmpty && embeddedAuthServiceNameFragments.contains { name.localizedCaseInsensitiveContains($0) }
        }
    }

    public nonisolated static func matchesPrivacyAuthHost(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return bundleIdentifier.caseInsensitiveCompare(privacyExtensionID) == .orderedSame
            || bundleIdentifier.caseInsensitiveCompare(systemSettingsID) == .orderedSame
    }

    public nonisolated static func matchesAppPermissionHost(bundleIdentifier: String?, processNames: [String]) -> Bool {
        if let bundleID = bundleIdentifier,
            appPermissionHostBundleIDs.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame })
        {
            return true
        }
        return processNames.contains { name in
            !name.isEmpty && appPermissionHostNameFragments.contains { name.localizedCaseInsensitiveContains($0) }
        }
    }

    public static func matchesAppPermissionPrompt(texts: [String], buttonTitles: [String]) -> Bool {
        UnattendedAuthAX.matchesAppPermissionPrompt(texts: texts, buttonTitles: buttonTitles)
    }

    public static func manualAppPermissionReason(texts: [String], buttonTitles: [String]) -> String? {
        UnattendedAuthAX.manualAppPermissionReason(texts: texts, buttonTitles: buttonTitles)
    }

    public static func isPasswordRejectedText(_ text: String) -> Bool {
        text.contains("重试")
            || text.contains("无效")
            || text.contains("错误")
            || text.localizedCaseInsensitiveContains("try again")
            || text.localizedCaseInsensitiveContains("incorrect")
            || text.localizedCaseInsensitiveContains("invalid")
    }

    public static func classifyWindowPresence(
        processTerminated: Bool,
        windowsError: AXError,
        matchesWindowsOrSheets: Bool,
        focusedError: AXError,
        matchesFocused: Bool,
        mainError: AXError,
        matchesMain: Bool
    ) -> WindowPresence {
        if processTerminated { return .absent }
        if matchesWindowsOrSheets || matchesFocused || matchesMain { return .present }
        let nonFatalErrors: Set<AXError> = [.success, .noValue, .attributeUnsupported]
        if !nonFatalErrors.contains(windowsError)
            || !nonFatalErrors.contains(focusedError)
            || !nonFatalErrors.contains(mainError)
        {
            return .unknown
        }
        return .absent
    }

    private func registerWorkspaceObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
        ] {
            workspaceObservers.append(
                wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                    let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    Task { @MainActor [weak self] in
                        guard let self, self.monitoring, let app else { return }
                        self.handleApplicationEvent(app)
                    }
                })
        }
        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
            ) { [weak self] notification in
                let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                    .processIdentifier
                Task { @MainActor [weak self] in
                    guard let self, let pid else { return }
                    self.detachAXObserver(for: pid)
                }
            })
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspaceObservers.append(
                wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, self.monitoring else { return }
                        self.onWake?()
                    }
                })
        }
    }

    private func registerScreenLockObservers() {
        let distCenter = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            distributedObservers.append(
                distCenter.addObserver(
                    forName: NSNotification.Name(name), object: nil, queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, self.monitoring else { return }
                        self.onScreenLockChanged?(locked)
                    }
                })
        }
    }

    private func registerEmbeddedAuthObserver(monitoringID id: UUID) {
        embeddedAuthApplicationObserver = NSWorkspace.shared.observe(\.runningApplications, options: [.old, .new]) {
            [weak self] _, change in
            let previousApps = change.oldValue ?? []
            let currentApps = change.newValue ?? []
            let previousEmbedded = Set(previousApps.filter(Self.isObservedEmbeddedProcess).map(\.processIdentifier))
            let currentEmbedded = Set(currentApps.filter(Self.isObservedEmbeddedProcess).map(\.processIdentifier))
            let previousPermission = Set(
                previousApps.filter(Self.isObservedAppPermissionProcess).map(\.processIdentifier))
            let currentPermission = Set(
                currentApps.filter(Self.isObservedAppPermissionProcess).map(\.processIdentifier))
            guard currentEmbedded != previousEmbedded || currentPermission != previousPermission else { return }
            Task { @MainActor [weak self] in
                guard let self, self.monitoringID == id else { return }
                let removed =
                    previousEmbedded.subtracting(currentEmbedded)
                    .union(previousPermission.subtracting(currentPermission))
                for pid in removed {
                    self.detachAXObserver(for: pid)
                }
                if !currentEmbedded.subtracting(previousEmbedded).isEmpty {
                    self.attachEmbeddedAuthObservers()
                    self.scheduleEmbeddedAuthScan()
                }
                if !currentPermission.subtracting(previousPermission).isEmpty {
                    self.attachAppPermissionHostObservers()
                    self.scheduleAppPermissionScan()
                }
            }
        }
    }

    private func checkSubmissionAllowed(monitoringID expectedID: UUID, deadline: Date?) -> AuthDialogApprovalResult? {
        guard !Task.isCancelled, monitoring, monitoringID == expectedID else {
            return .leftForUser(reason: "模式已关闭，未提交授权")
        }
        if let deadline, clock() >= deadline {
            return .leftForUser(reason: "已到达截止时间，未提交授权")
        }
        return nil
    }

    private func checkWindowPresentOrStop(_ tracked: TrackedDialog) -> AuthDialogApprovalResult? {
        switch UnattendedAuthAX.windowPresence(tracked.window, pid: tracked.pid) {
        case .present:
            return nil
        case .absent:
            return .leftForUser(reason: "授权弹窗已关闭")
        case .unknown:
            return .blocked(reason: "无法确认原授权弹窗仍在，已保留由本人确认")
        }
    }

    private func isValidDialogHost(_ app: NSRunningApplication, category: UnattendedAuthDialogCategory) -> Bool {
        switch category {
        case .systemAdmin:
            return isAuthHost(app)
        case .privacySettings:
            return
                (Self.matchesPrivacyAuthHost(bundleIdentifier: app.bundleIdentifier) || isEmbeddedAuthService(app)
                || isAuthHost(app))
                && Self.isVerifiedAppleProcess(pid: app.processIdentifier)
        case .appPermissions:
            return isAppPermissionHost(app) || isAuthHost(app)
        case .credentialAndAppAuth:
            // 通行密钥 / 应用内验证弹层可能挂载在普通宿主应用窗口上，控制元素自身会再做 Apple 签名校验。
            return true
        case .systemProtectionOverride:
            return Self.matchesPrivacyAuthHost(bundleIdentifier: app.bundleIdentifier)
                && Self.isVerifiedAppleProcess(pid: app.processIdentifier)
        }
    }

    private nonisolated func verifiedControlPID(
        for element: AXUIElement,
        category: UnattendedAuthDialogCategory,
        fallbackHostPID: pid_t
    ) -> pid_t? {
        let rawPID = UnattendedAuthAX.pid(of: element)
        let controlPID = rawPID != 0 ? rawPID : fallbackHostPID
        guard Self.isVerifiedAppleProcess(pid: controlPID),
            let controlApp = NSRunningApplication(processIdentifier: controlPID),
            !controlApp.isTerminated
        else { return nil }
        switch category {
        case .systemAdmin:
            return isAuthHost(controlApp) ? controlPID : nil
        case .privacySettings:
            return
                (Self.matchesPrivacyAuthHost(bundleIdentifier: controlApp.bundleIdentifier)
                || isEmbeddedAuthService(controlApp)
                || isAuthHost(controlApp)) ? controlPID : nil
        case .appPermissions:
            return (isAppPermissionHost(controlApp) || isAuthHost(controlApp)) ? controlPID : nil
        case .credentialAndAppAuth:
            return (isEmbeddedAuthService(controlApp) || isAuthHost(controlApp)) ? controlPID : nil
        case .systemProtectionOverride:
            return rawPID != 0 && Self.matchesPrivacyAuthHost(bundleIdentifier: controlApp.bundleIdentifier)
                ? controlPID : nil
        }
    }

    private func approveProtectionOverride(
        _ tracked: TrackedDialog,
        password: String,
        monitoringID capturedMonitoringID: UUID,
        deadline: Date?,
        stillAllowed: @MainActor () -> Bool
    ) async -> AuthDialogApprovalResult {
        var pressed: Set<UnattendedAuthAX.ProtectionAction> = []
        var submitted = false
        var absentReads = 0
        // 授权 UI 逐步更新。每个明确识别的按钮至多按一次。
        for attempt in 0..<18 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(150)) }
            if let stopped = checkSubmissionAllowed(monitoringID: capturedMonitoringID, deadline: deadline) {
                return stopped
            }
            guard stillAllowed() else { return .leftForUser(reason: "系统与应用保护覆盖自动批准已关闭") }
            let presence = UnattendedAuthAX.windowPresence(tracked.window, pid: tracked.pid)
            absentReads = presence == .absent ? absentReads + 1 : 0
            if submitted, absentReads >= 3 {
                return .approved(detail: "已提交系统与应用保护覆盖，系统审阅弹窗已关闭")
            }
            guard presence == .present else { continue }

            let inspected = UnattendedAuthAX.inspectWindow(tracked.window)
            if submitted {
                if UnattendedAuthAX.matchesPrivacySettingsAuthorization(texts: inspected.texts),
                    inspected.passwordField != nil || inspected.usePasswordButton != nil
                {
                    return await approvePasswordDialog(
                        tracked, password: password, monitoringID: capturedMonitoringID, deadline: deadline,
                        stillAllowed: stillAllowed)
                }
                continue
            }
            guard
                UnattendedAuthAX.matchesProtectionDialog(texts: inspected.texts, buttonTitles: inspected.buttonTitles)
            else { continue }

            // 必须先完成系统的逐项审阅，最终允许按钮也须由 macOS 自行启用。
            let reviews = inspected.protectionButtons.filter {
                if case .acknowledge = $0.key { return true }
                return false
            }
            let candidates = reviews.isEmpty ? inspected.protectionButtons : reviews
            guard
                let (action, button) = candidates.first(where: {
                    !pressed.contains($0.key) && UnattendedAuthAX.isEnabled($0.value)
                })
            else { continue }
            guard
                verifiedControlPID(for: button, category: .systemProtectionOverride, fallbackHostPID: tracked.pid)
                    != nil
            else { return .blocked(reason: "无法验证保护审阅按钮所属系统进程，已保留由本人确认") }
            guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
                return .blocked(reason: "macOS 未接受保护审阅按钮的操作，已保留由本人确认")
            }
            pressed.insert(action)
            submitted = action == .allow
        }
        return .blocked(
            reason: submitted
                ? "无法确认保护审阅弹窗已关闭，已保留由本人确认"
                : "保护审阅未完成或最终允许按钮未启用，已保留由本人确认")
    }

    private func approveAppPermissionDialog(
        _ tracked: TrackedDialog,
        monitoringID capturedMonitoringID: UUID,
        deadline: Date?
    ) async -> AuthDialogApprovalResult {
        let inspected = UnattendedAuthAX.inspectWindow(tracked.window)
        guard Self.matchesAppPermissionPrompt(texts: inspected.texts, buttonTitles: inspected.buttonTitles),
            let allowButton = inspected.permissionApproveButton
        else {
            return .leftForUser(reason: "未识别到可安全批准的许可按钮，已保留由本人确认")
        }

        guard
            verifiedControlPID(for: allowButton, category: .appPermissions, fallbackHostPID: tracked.pid) != nil
        else {
            return .blocked(reason: "无法验证许可按钮所属系统进程，已保留由本人确认")
        }

        if let stopped = checkSubmissionAllowed(monitoringID: capturedMonitoringID, deadline: deadline) {
            return stopped
        }

        guard AXUIElementPerformAction(allowButton, kAXPressAction as CFString) == .success else {
            return .blocked(reason: "系统限制自动点击许可按钮，已保留由本人确认")
        }

        return await verifyDialogDismissed(
            tracked,
            monitoringID: capturedMonitoringID,
            checkPasswordRejection: false,
            approvedDetail: "已点击允许且弹窗已关闭")
    }

    private func submitPassword(
        _ password: String, into passwordField: AXUIElement, approveButton: AXUIElement?, pid inputPID: pid_t
    ) -> Bool {
        let setValueErr = AXUIElementSetAttributeValue(
            passwordField, kAXValueAttribute as CFString, password as CFTypeRef)
        if setValueErr == .success {
            if let approveButton,
                AXUIElementPerformAction(approveButton, kAXPressAction as CFString) == .success
            {
                return true
            }
            return UnattendedAuthAX.submitReturnKey(to: inputPID, focus: passwordField)
        }
        // 系统保护可能阻止 AXValue 写入；仅在前台窗口可读时尝试一次键入并立即复核结果。
        return UnattendedAuthAX.typePasswordAndReturn(password, into: passwordField, pid: inputPID)
    }

    private func verifyDialogDismissed(
        _ tracked: TrackedDialog,
        monitoringID expectedID: UUID,
        checkPasswordRejection: Bool = true,
        approvedDetail: String = "已提交授权且弹窗已关闭",
        submittedField: AXUIElement? = nil
    ) async -> AuthDialogApprovalResult {
        // 有界复核：仅在明确确认弹窗已消失时才判为已批准，AX 报错或未知状态绝不假阳性报告。
        var sawUnknown = false
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, monitoring, monitoringID == expectedID else {
                return .blocked(reason: "无法确认弹窗是否关闭，已保留由本人确认")
            }
            switch UnattendedAuthAX.windowPresence(tracked.window, pid: tracked.pid) {
            case .absent:
                return .approved(detail: approvedDetail)
            case .present:
                if tracked.identity.usesSharedWindow, let submittedField {
                    var value: CFTypeRef?
                    let status = AXUIElementCopyAttributeValue(submittedField, kAXRoleAttribute as CFString, &value)
                    if status == .invalidUIElement {
                        return .approved(detail: approvedDetail)
                    }
                }
                sawUnknown = false
            case .unknown:
                sawUnknown = true
            }
        }

        if sawUnknown {
            return .blocked(reason: "无法确认弹窗是否关闭，已保留由本人确认")
        }
        if checkPasswordRejection {
            let afterTexts = UnattendedAuthAX.inspectWindow(
                tracked.window, fallbackPasswordField: tracked.fallbackPasswordField
            ).texts.joined(separator: " ")
            if Self.isPasswordRejectedText(afterTexts) {
                return .passwordRejected(reason: "系统提示密码未通过验证")
            }
        }
        return .blocked(reason: "弹窗未关闭，已保留由本人确认")
    }

    private nonisolated static func isObservedEmbeddedProcess(_ app: NSRunningApplication) -> Bool {
        if let bundleID = app.bundleIdentifier {
            if bundleID.caseInsensitiveCompare(privacyExtensionID) == .orderedSame { return true }
            if embeddedAuthServiceBundleIDs.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }) {
                return true
            }
        }
        let names = [app.localizedName, app.executableURL?.lastPathComponent].compactMap { $0 }
        return names.contains { name in
            !name.isEmpty && embeddedAuthServiceNameFragments.contains { name.localizedCaseInsensitiveContains($0) }
        }
    }

    private nonisolated static func isObservedAppPermissionProcess(_ app: NSRunningApplication) -> Bool {
        let names = [app.localizedName, app.executableURL?.lastPathComponent].compactMap { $0 }
        return matchesAppPermissionHost(bundleIdentifier: app.bundleIdentifier, processNames: names)
    }

    private func hasRunningEmbeddedAuthService() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            !app.isTerminated && isEmbeddedAuthService(app)
        }
    }

    private func scheduleEmbeddedAuthScan(isExisting: Bool = false) {
        guard let expectedID = monitoringID else { return }
        guard embeddedAuthScanTask == nil else {
            // 扫描取快照期间收到的事件可能不在当前快照里。
            if !isExisting { embeddedAuthRescanRequested = true }
            return
        }
        embeddedAuthScanTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.monitoringID == expectedID {
                    self.embeddedAuthScanTask = nil
                    if self.embeddedAuthRescanRequested {
                        self.embeddedAuthRescanRequested = false
                        self.scheduleEmbeddedAuthScan()
                    }
                }
            }
            // 后台服务可能先注册，界面弹层与远程密码框随后才挂入窗口树。
            for delay in [0, 150, 450, 900, 1_500] {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                guard !Task.isCancelled, let self, self.monitoringID == expectedID else { return }
                if await self.inspectEmbeddedAuthDialogs(isExisting: isExisting, monitoringID: expectedID) { return }
            }
        }
    }

    private func attachEmbeddedAuthObservers() {
        let bundleIDs = Array(Self.embeddedAuthServiceBundleIDs) + [Self.privacyExtensionID, Self.systemSettingsID]
        for bundleID in bundleIDs {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where !app.isTerminated
            {
                attachAXObserver(for: app)
            }
        }
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated && isEmbeddedAuthService(app) {
            attachAXObserver(for: app)
        }
    }

    private func inspectEmbeddedAuthDialogs(isExisting: Bool, monitoringID expectedID: UUID) async -> Bool {
        let windows = await withCheckedContinuation { continuation in
            embeddedAuthReadQueue.async {
                continuation.resume(returning: self.readEmbeddedAuthDialogs())
            }
        }
        guard !Task.isCancelled, monitoringID == expectedID else { return false }
        var reported = false
        for snapshot in windows {
            if report(
                window: snapshot.window, pid: snapshot.pid, fallbackName: snapshot.fallbackName,
                category: snapshot.category, isExisting: isExisting, inspected: snapshot.inspected,
                fallbackPasswordField: snapshot.fallbackPasswordField, softwareUpdate: snapshot.softwareUpdate)
            {
                reported = true
            }
        }
        return reported
    }

    private nonisolated func readEmbeddedAuthDialogs() -> [EmbeddedAuthWindow] {
        var windows = readPrivacySettingsDialogs()
        let services = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && isEmbeddedAuthService($0) }
        windows += services.flatMap { Self.readEmbeddedAuthWindows(pid: $0.processIdentifier) }
        if let focused = readFocusedEmbeddedPasswordField() { windows.append(focused) }
        if !services.isEmpty { windows += readFrontmostEmbeddedSheets() }
        return windows
    }

    private nonisolated func readPrivacySettingsDialogs() -> [EmbeddedAuthWindow] {
        var windows: [EmbeddedAuthWindow] = []
        for bundleID in [Self.systemSettingsID, Self.privacyExtensionID] {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            where !app.isTerminated && Self.isVerifiedAppleProcess(pid: app.processIdentifier) {
                let pid = app.processIdentifier
                let appElement = Self.authReadApplication(pid: pid)
                var candidates = UnattendedAuthAX.collectSheets(of: appElement)
                if let focused = UnattendedAuthAX.copyElementAttribute(appElement, kAXFocusedWindowAttribute),
                    !candidates.contains(where: { CFEqual($0, focused) })
                {
                    candidates.append(focused)
                }
                for candidate in candidates {
                    let inspected = UnattendedAuthAX.inspectWindow(candidate)
                    let role = UnattendedAuthAX.copyStringAttribute(candidate, kAXRoleAttribute)
                    let candidatePID = UnattendedAuthAX.pid(of: candidate)
                    guard candidatePID > 0,
                        let host = NSRunningApplication(processIdentifier: candidatePID),
                        !host.isTerminated,
                        Self.matchesPrivacyAuthHost(bundleIdentifier: host.bundleIdentifier),
                        Self.isVerifiedAppleProcess(pid: candidatePID)
                    else { continue }
                    if role == kAXSheetRole,
                        let request = SoftwareUpdateAuthorization.inspect(
                            sheet: candidate, dialog: inspected)
                    {
                        windows.append(
                            EmbeddedAuthWindow(
                                pid: candidatePID, window: candidate, inspected: inspected, fallbackName: "软件更新",
                                softwareUpdate: request))
                    } else if role == kAXSheetRole,
                        UnattendedAuthAX.matchesProtectionDialog(
                            texts: inspected.texts, buttonTitles: inspected.buttonTitles)
                    {
                        windows.append(
                            EmbeddedAuthWindow(
                                pid: pid, window: candidate, inspected: inspected,
                                fallbackName: "系统与应用保护覆盖", category: .systemProtectionOverride))
                    } else if role == kAXSheetRole
                        || UnattendedAuthAX.matchesPrivacySettingsAuthorization(texts: inspected.texts),
                        inspected.passwordField != nil || inspected.usePasswordButton != nil,
                        !inspected.texts.isEmpty
                    {
                        windows.append(
                            EmbeddedAuthWindow(
                                pid: pid, window: candidate, inspected: inspected, fallbackName: "隐私与安全",
                                category: .privacySettings))
                    }
                }
            }
        }
        return windows.filter { $0.softwareUpdate != nil }
            + windows.filter { $0.category == .systemProtectionOverride }
            + windows.filter { $0.category == .privacySettings }
    }

    private nonisolated static func authReadApplication(pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.25)
        return element
    }

    private nonisolated static func readEmbeddedAuthWindows(pid: pid_t) -> [EmbeddedAuthWindow] {
        let appElement = authReadApplication(pid: pid)
        let messageTimeout: Float = 0.25
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
        guard status != .cannotComplete else { return [] }
        var candidates = value as? [AXUIElement] ?? []
        if let focused = UnattendedAuthAX.copyElementAttribute(appElement, kAXFocusedWindowAttribute),
            !candidates.contains(where: { CFEqual($0, focused) })
        {
            candidates.append(focused)
        }
        for window in candidates {
            AXUIElementSetMessagingTimeout(window, messageTimeout)
            for sheet in UnattendedAuthAX.copySheets(window) where !candidates.contains(where: { CFEqual($0, sheet) }) {
                AXUIElementSetMessagingTimeout(sheet, messageTimeout)
                candidates.append(sheet)
            }
        }
        return candidates.compactMap { window in
            let inspected = UnattendedAuthAX.inspectWindow(window)
            guard inspected.passwordField != nil || inspected.usePasswordButton != nil else { return nil }
            return EmbeddedAuthWindow(pid: pid, window: window, inspected: inspected)
        }
    }

    private nonisolated func readFocusedEmbeddedPasswordField() -> EmbeddedAuthWindow? {
        guard let focused = UnattendedAuthAX.focusedUIElement() else { return nil }
        let focusedPID = UnattendedAuthAX.pid(of: focused)
        guard let focusedApp = NSRunningApplication(processIdentifier: focusedPID),
            !focusedApp.isTerminated,
            isEmbeddedAuthService(focusedApp) || isAuthHost(focusedApp)
        else { return nil }

        let fallbackField = UnattendedAuthAX.isSecureTextField(focused) ? focused : nil
        let frontmost = NSWorkspace.shared.frontmostApplication
        let fallbackName = frontmost?.localizedName ?? "密码与通行密钥"

        let enclosing = UnattendedAuthAX.enclosingWindowOrSheet(for: focused)
        if let container = enclosing {
            let containerPID = UnattendedAuthAX.pid(of: container)
            let containerRole = UnattendedAuthAX.copyStringAttribute(container, kAXRoleAttribute)
            let containerIsAuth =
                NSRunningApplication(processIdentifier: containerPID).map {
                    isEmbeddedAuthService($0) || isAuthHost($0)
                } ?? false
            if containerIsAuth || containerRole == kAXSheetRole {
                let inspected = UnattendedAuthAX.inspectWindow(container, fallbackPasswordField: fallbackField)
                if hasTrustedEmbeddedControl(inspected, category: .credentialAndAppAuth, fallbackPID: focusedPID) {
                    return EmbeddedAuthWindow(
                        pid: containerPID, window: container, inspected: inspected, fallbackName: fallbackName,
                        fallbackPasswordField: fallbackField)
                }
            } else {
                // 若容器是普通宿主应用主窗口，优先取其最内层 AXSheet。
                let sheets = UnattendedAuthAX.copySheets(container)
                for sheet in sheets.reversed() {
                    let sheetPID = UnattendedAuthAX.pid(of: sheet)
                    let inspected = UnattendedAuthAX.inspectWindow(sheet, fallbackPasswordField: fallbackField)
                    if hasTrustedEmbeddedControl(inspected, category: .credentialAndAppAuth, fallbackPID: focusedPID) {
                        return EmbeddedAuthWindow(
                            pid: sheetPID, window: sheet, inspected: inspected, fallbackName: fallbackName,
                            fallbackPasswordField: fallbackField)
                    }
                }
            }
        }

        // 回退到焦点应用自身的窗口，或前台应用的最内层弹层。
        let focusedAppElement = Self.authReadApplication(pid: focusedPID)
        if let appWindow = UnattendedAuthAX.copyElementAttribute(focusedAppElement, kAXFocusedWindowAttribute) {
            let inspected = UnattendedAuthAX.inspectWindow(appWindow, fallbackPasswordField: fallbackField)
            if hasTrustedEmbeddedControl(inspected, category: .credentialAndAppAuth, fallbackPID: focusedPID) {
                return EmbeddedAuthWindow(
                    pid: focusedPID, window: appWindow, inspected: inspected, fallbackName: fallbackName,
                    fallbackPasswordField: fallbackField)
            }
        }
        if let frontmost, !frontmost.isTerminated {
            let sheets = UnattendedAuthAX.collectSheets(of: Self.authReadApplication(pid: frontmost.processIdentifier))
            for sheet in sheets.reversed() {
                let sheetPID = UnattendedAuthAX.pid(of: sheet)
                let inspected = UnattendedAuthAX.inspectWindow(sheet, fallbackPasswordField: fallbackField)
                if hasTrustedEmbeddedControl(inspected, category: .credentialAndAppAuth, fallbackPID: focusedPID) {
                    return EmbeddedAuthWindow(
                        pid: sheetPID, window: sheet, inspected: inspected, fallbackName: fallbackName,
                        fallbackPasswordField: fallbackField)
                }
            }
        }
        return nil
    }

    private nonisolated func readFrontmostEmbeddedSheets() -> [EmbeddedAuthWindow] {
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
            !frontmost.isTerminated,
            !isAuthHost(frontmost),
            !Self.matchesPrivacyAuthHost(bundleIdentifier: frontmost.bundleIdentifier)
        else { return [] }

        let pid = frontmost.processIdentifier
        let appElement = Self.authReadApplication(pid: pid)
        var candidates = UnattendedAuthAX.collectSheets(of: appElement)
        if let focused = UnattendedAuthAX.copyElementAttribute(appElement, kAXFocusedWindowAttribute),
            UnattendedAuthAX.copyStringAttribute(focused, kAXRoleAttribute) == kAXSheetRole,
            !candidates.contains(where: { CFEqual($0, focused) })
        {
            candidates.append(focused)
        }

        let fallbackName = frontmost.localizedName ?? "密码与通行密钥"
        return candidates.reversed().compactMap { sheet in
            let inspected = UnattendedAuthAX.inspectWindow(sheet)
            guard hasTrustedEmbeddedControl(inspected, category: .credentialAndAppAuth, fallbackPID: pid) else {
                return nil
            }
            return EmbeddedAuthWindow(pid: pid, window: sheet, inspected: inspected, fallbackName: fallbackName)
        }
    }

    private nonisolated func hasTrustedEmbeddedControl(
        _ inspected: UnattendedAuthInspectedDialog,
        category: UnattendedAuthDialogCategory,
        fallbackPID: pid_t
    ) -> Bool {
        if let passwordField = inspected.passwordField {
            return verifiedControlPID(for: passwordField, category: category, fallbackHostPID: fallbackPID) != nil
        }
        if let usePasswordButton = inspected.usePasswordButton {
            return verifiedControlPID(for: usePasswordButton, category: category, fallbackHostPID: fallbackPID) != nil
        }
        return false
    }

    private func handleApplicationEvent(_ app: NSRunningApplication) {
        if isAuthHost(app) {
            attachAXObserver(for: app)
            _ = inspectApplicationWindows(
                pid: app.processIdentifier,
                fallbackName: app.localizedName ?? "系统授权",
                category: .systemAdmin,
                isExisting: false)
            return
        }
        if isAppPermissionHost(app) {
            attachAXObserver(for: app)
            if !inspectApplicationWindows(
                pid: app.processIdentifier,
                fallbackName: app.localizedName ?? "软件权限许可",
                category: .appPermissions,
                isExisting: false)
            {
                scheduleAppPermissionScan()
            }
            return
        }
        if (Self.isObservedEmbeddedProcess(app) || Self.matchesPrivacyAuthHost(bundleIdentifier: app.bundleIdentifier))
            && Self.isVerifiedAppleProcess(pid: app.processIdentifier)
        {
            attachAXObserver(for: app)
            scheduleEmbeddedAuthScan()
            return
        }
        if hasRunningEmbeddedAuthService() {
            scheduleEmbeddedAuthScan()
        }
    }

    private nonisolated func isAuthHost(_ app: NSRunningApplication) -> Bool {
        let names = [app.localizedName, app.executableURL?.lastPathComponent].compactMap { $0 }
        guard Self.matchesAuthHost(bundleIdentifier: app.bundleIdentifier, processNames: names) else {
            return false
        }
        return Self.isVerifiedAppleProcess(pid: app.processIdentifier)
    }

    private nonisolated func isAppPermissionHost(_ app: NSRunningApplication) -> Bool {
        let names = [app.localizedName, app.executableURL?.lastPathComponent].compactMap { $0 }
        guard Self.matchesAppPermissionHost(bundleIdentifier: app.bundleIdentifier, processNames: names) else {
            return false
        }
        return Self.isVerifiedAppleProcess(pid: app.processIdentifier)
    }

    private func attachAppPermissionHostObservers() {
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated && isAppPermissionHost(app) {
            attachAXObserver(for: app)
        }
    }

    private func scheduleAppPermissionScan() {
        guard let expectedID = monitoringID else { return }
        appPermissionScanTask?.cancel()
        appPermissionScanTask = Task { @MainActor [weak self] in
            for delay in [150, 450, 900] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self, self.monitoring, self.monitoringID == expectedID else { return }
                if self.inspectRunningAppPermissionDialogs(isExisting: false) { return }
            }
        }
    }

    private func inspectRunningAppPermissionDialogs(isExisting: Bool) -> Bool {
        var found = false
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated && isAppPermissionHost(app) {
            attachAXObserver(for: app)
            if inspectApplicationWindows(
                pid: app.processIdentifier,
                fallbackName: app.localizedName ?? "软件权限许可",
                category: .appPermissions,
                isExisting: isExisting)
            {
                found = true
            }
        }
        return found
    }

    private nonisolated func isEmbeddedAuthService(_ app: NSRunningApplication) -> Bool {
        let names = [app.localizedName, app.executableURL?.lastPathComponent].compactMap { $0 }
        guard Self.matchesEmbeddedAuthService(bundleIdentifier: app.bundleIdentifier, processNames: names) else {
            return false
        }
        return Self.isVerifiedAppleProcess(pid: app.processIdentifier)
    }

    private func attachAXObserver(for app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard axObservers[pid] == nil, isAccessibilityTrusted() else { return }
        var observer: AXObserver?
        let callback: AXObserverCallback = { _, element, notification, refcon in
            guard let refcon else { return }
            let driver = Unmanaged<SystemUnattendedAuthDriver>.fromOpaque(refcon).takeUnretainedValue()
            let notifName = notification as String
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            Task { @MainActor [weak driver] in
                driver?.handleAXNotification(name: notifName, element: element, pid: pid)
            }
        }
        let creation = AXObserverCreate(pid, callback, &observer)
        guard creation == .success, let observer else {
            logger.debug(
                "AX observer could not start. pid=\(pid, privacy: .public) error=\(creation.rawValue, privacy: .public)"
            )
            return
        }
        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications = [
            kAXWindowCreatedNotification,
            kAXFocusedWindowChangedNotification,
            kAXMainWindowChangedNotification,
            kAXSheetCreatedNotification,
            kAXFocusedUIElementChangedNotification,
        ]
        var addedAny = false
        for name in notifications {
            if AXObserverAddNotification(observer, appElement, name as CFString, refcon) == .success {
                addedAny = true
            }
        }
        guard addedAny else {
            logger.debug("Authorization host has no supported AX notifications. pid=\(pid, privacy: .public)")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        axObservers[pid] = observer
    }

    private func detachAXObserver(for pid: pid_t) {
        handledWindows.removeValue(forKey: pid)
        guard let observer = axObservers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    private func handleAXNotification(name: String, element: AXUIElement, pid: pid_t) {
        guard monitoring else { return }
        let app = NSRunningApplication(processIdentifier: pid)
        if Self.matchesPrivacyAuthHost(bundleIdentifier: app?.bundleIdentifier) {
            if Self.isVerifiedAppleProcess(pid: pid) { scheduleEmbeddedAuthScan() }
            return
        }
        if let app, !app.isTerminated, isEmbeddedAuthService(app) {
            scheduleEmbeddedAuthScan()
            return
        }
        if let app, !app.isTerminated, isAppPermissionHost(app) {
            let fallback = app.localizedName ?? "软件权限许可"
            let role = UnattendedAuthAX.copyStringAttribute(element, kAXRoleAttribute)
            let targetWindow =
                (role == kAXWindowRole || role == kAXSheetRole)
                ? element
                : UnattendedAuthAX.enclosingWindowOrSheet(for: element)
            var found = false
            if let targetWindow {
                found = report(
                    window: targetWindow, pid: pid, fallbackName: fallback, category: .appPermissions,
                    isExisting: false, inspected: UnattendedAuthAX.inspectWindow(targetWindow))
            }
            if !found {
                found = inspectApplicationWindows(
                    pid: pid, fallbackName: fallback, category: .appPermissions, isExisting: false)
            }
            if !found {
                scheduleAppPermissionScan()
            }
            return
        }
        guard let app, !app.isTerminated, isAuthHost(app) else { return }
        let fallback = app.localizedName ?? "系统授权"
        let role = UnattendedAuthAX.copyStringAttribute(element, kAXRoleAttribute)
        guard
            let target = (role == kAXWindowRole || role == kAXSheetRole)
                ? element : UnattendedAuthAX.enclosingWindowOrSheet(for: element)
        else { return }
        report(
            window: target, pid: pid, fallbackName: fallback, category: .systemAdmin,
            isExisting: false, inspected: UnattendedAuthAX.inspectWindow(target))
    }

    @discardableResult
    private func inspectApplicationWindows(
        pid: pid_t,
        fallbackName: String,
        category: UnattendedAuthDialogCategory,
        isExisting: Bool
    ) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
        var windows = value as? [AXUIElement] ?? []
        if let focused = UnattendedAuthAX.copyElementAttribute(appElement, kAXFocusedWindowAttribute),
            !windows.contains(where: { CFEqual($0, focused) })
        {
            windows.append(focused)
        }
        var reported = false
        for window in windows {
            if report(
                window: window, pid: pid, fallbackName: fallbackName, category: category,
                isExisting: isExisting, inspected: UnattendedAuthAX.inspectWindow(window))
            {
                reported = true
            }
        }
        return reported
    }

    private func markWindowHandled(_ tracked: TrackedDialog) {
        markWindowHandled(tracked.identity, pid: tracked.pid)
    }

    private func markWindowHandled(_ identity: DialogIdentity, pid: pid_t) {
        var list = handledWindows[pid] ?? []
        if !list.contains(where: { $0.matches(identity) }) {
            list.append(identity)
            handledWindows[pid] = list
        }
    }

    @discardableResult
    private func report(
        window: AXUIElement,
        pid: pid_t,
        fallbackName: String,
        category: UnattendedAuthDialogCategory,
        isExisting: Bool,
        inspected: UnattendedAuthInspectedDialog,
        fallbackPasswordField: AXUIElement? = nil,
        manualReason: String? = nil,
        softwareUpdate: SoftwareUpdateAuthorization? = nil
    ) -> Bool {
        guard monitoring, let onDialog else { return false }
        let hasPassword = inspected.passwordField != nil
        let isTouchIDOnly = !hasPassword && inspected.usePasswordButton != nil
        let permissionReason = Self.manualAppPermissionReason(
            texts: inspected.texts, buttonTitles: inspected.buttonTitles)
        let matchesPermission =
            permissionReason != nil
            || (inspected.permissionApproveButton != nil
                && Self.matchesAppPermissionPrompt(texts: inspected.texts, buttonTitles: inspected.buttonTitles))
        var effectiveCategory = category
        if category == .systemAdmin && !hasPassword && !isTouchIDOnly && matchesPermission,
            UnattendedAuthAX.watchChoice(inspected.texts) == .ordinary
        {
            effectiveCategory = .appPermissions
        }
        if category == .systemAdmin || category == .credentialAndAppAuth,
            hasPassword || isTouchIDOnly,
            UnattendedAuthAX.matchesPrivacySettingsAuthorization(texts: inspected.texts),
            let app = NSRunningApplication(processIdentifier: pid),
            !app.isTerminated, isValidDialogHost(app, category: .privacySettings)
        {
            effectiveCategory = .privacySettings
        }
        let manualReason = manualReason ?? (effectiveCategory == .appPermissions ? permissionReason : nil)
        if effectiveCategory == .appPermissions {
            guard !hasPassword, !isTouchIDOnly, matchesPermission else { return false }
        } else if effectiveCategory != .systemProtectionOverride {
            if (effectiveCategory == .privacySettings || effectiveCategory == .credentialAndAppAuth
                || manualReason != nil)
                && !hasPassword && !isTouchIDOnly
            {
                return false
            }
            guard hasPassword || isTouchIDOnly || !inspected.texts.isEmpty else { return false }
            guard hasPassword || isTouchIDOnly || inspected.approveButton != nil else { return false }
        }

        let control =
            inspected.passwordField ?? inspected.usePasswordButton
            ?? inspected.protectionButtons[.allow] ?? inspected.protectionButtons[.enterReview]
            ?? inspected.permissionApproveButton
        let identity = DialogIdentity(
            window: window, control: control,
            usesSharedWindow: effectiveCategory == .privacySettings
                && Self.matchesPrivacyAuthHost(
                    bundleIdentifier: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier)
                && UnattendedAuthAX.copyStringAttribute(window, kAXRoleAttribute) == kAXWindowRole)
        if trackedDialogs.values.contains(where: { $0.identity.matches(identity) }) { return false }
        for (ownerPID, identities) in handledWindows {
            for handled in identities where ownerPID == pid || handled.matches(identity) {
                if UnattendedAuthAX.windowPresence(handled.window, pid: ownerPID) == .absent {
                    handledWindows[ownerPID]?.removeAll { $0.matches(handled) }
                    if handledWindows[ownerPID]?.isEmpty == true { handledWindows.removeValue(forKey: ownerPID) }
                } else if handled.matches(identity) {
                    return false
                }
            }
        }

        let joinedText = inspected.texts.joined(separator: " ")
        let defaultPrompt =
            switch effectiveCategory {
            case .systemAdmin: "\(fallbackName) 管理员授权请求"
            case .privacySettings: "隐私与安全 管理员授权请求"
            case .appPermissions: "\(fallbackName) 软件权限许可请求"
            case .credentialAndAppAuth: "\(fallbackName) 密码与通行密钥验证请求"
            case .systemProtectionOverride: "系统与应用保护覆盖审阅请求"
            }
        let summary = UnattendedAuthSanitizer.sanitizeText(joinedText.isEmpty ? defaultPrompt : joinedText)
        let effectiveFallbackName = effectiveCategory == .privacySettings ? "隐私与安全" : fallbackName
        let source = UnattendedAuthSanitizer.extractRequester(from: summary, fallback: effectiveFallbackName)

        let dialogID = UUID().uuidString
        if manualReason != nil {
            markWindowHandled(identity, pid: pid)
        } else {
            trackedDialogs[dialogID] = TrackedDialog(
                pid: pid,
                identity: identity,
                category: effectiveCategory,
                fallbackPasswordField: fallbackPasswordField,
                softwareUpdate: softwareUpdate
            )
        }
        let detected = DetectedAuthDialog(
            id: dialogID,
            source: source,
            summary: summary,
            category: effectiveCategory,
            isExisting: isExisting,
            isTouchIDOnly: isTouchIDOnly,
            hasPasswordField: hasPassword,
            manualConfirmationReason: manualReason
        )
        onDialog(detected)
        return true
    }
}
