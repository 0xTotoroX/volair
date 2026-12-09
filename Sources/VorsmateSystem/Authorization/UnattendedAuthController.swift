// [INPUT]: UnattendedAuthSystemDriver、密码存储/核验协议、历史存储与可注入时钟。
// [OUTPUT]: 无人值守授权会话、截止与锁屏状态、请求批准前的选项复核及活动记录。
// [POS]: 重开时保留上次开启意愿和原截止时刻；未到期且凭据与权限就绪时自动续用，离线到期自动关闭。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Combine
import Foundation
import OSLog
import VorsmateCore

@MainActor
public final class UnattendedAuthController: ObservableObject {
    @Published public private(set) var isStarting = false
    @Published public private(set) var isResuming = false
    @Published public private(set) var isEnabled = false
    @Published public private(set) var hasSavedPassword = false
    @Published public private(set) var deadline: Date?
    @Published public private(set) var isScreenLocked = false
    @Published public private(set) var accessibilityTrusted = false
    @Published public private(set) var currentSession: UnattendedAuthSessionRecord?
    @Published public private(set) var history: [UnattendedAuthSessionRecord] = []
    @Published public private(set) var statusBannerMessage: String?
    @Published public private(set) var passwordInvalidated = false
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var preferences: UnattendedAuthPreferences
    @Published public private(set) var now: Date

    private let driver: any UnattendedAuthSystemDriver
    private let passwordStore: any UnattendedAuthPasswordStore
    private let passwordVerifier: any UnattendedAuthPasswordVerifier
    private let historyStore: UnattendedAuthHistoryStore
    private let persist: ((UnattendedAuthPreferences) throws -> Void)?
    private let clock: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void
    private let tickInterval: Duration
    private let logger = Logger(subsystem: "app.vorsmate.mac", category: "UnattendedAuth")

    public static let autoResumeBackoffSeconds = [2, 5, 10, 30]

    private var active = false
    private var generation = 0
    private var startGeneration = 0
    private var autoResumeRetryGeneration = 0
    private var autoResumeRetryAttempt = 0
    private var scheduledPendingExpiryDeadline: Date?
    private var startTask: Task<Void, Never>?
    private var autoResumeRetryTask: Task<Void, Never>?
    private var tickerTask: Task<Void, Never>?
    private var approvalTasks: [UUID: Task<Void, Never>] = [:]

    public var isPreview: Bool { driver.isPreview }

    private var pendingSessionLimit: UnattendedAuthSessionLimit? {
        guard !isEnabled, preferences.offerRestoreOnLaunch != false else { return nil }
        if let limit = preferences.lastSessionLimit {
            // 停用时偏好文件可能写入失败，已落盘的同一会话结束记录仍有效。
            if let id = limit.sessionID, let previous = history.first, previous.id == id,
                previous.stopReason != .appTerminated
            {
                return nil
            }
            return limit
        }
        // 早期版本只在正常退出时写历史。新版开启标记可能来自另一次异常退出。
        if preferences.offerRestoreOnLaunch == nil {
            guard let previous = history.first, previous.stopReason == .appTerminated else { return nil }
            return .init(deadline: previous.deadline)
        }
        switch preferences.deadlineChoice {
        case .some(.none): return .init(deadline: nil)
        case .specificDate(let date): return .init(deadline: date)
        case .durationMinutes, nil: return nil
        }
    }

    public var hasPendingAutoResume: Bool {
        guard !isEnabled, !passwordInvalidated, let limit = pendingSessionLimit else { return false }
        return limit.deadline.map { $0 > now } ?? true
    }

    public var pendingRestoreDeadline: Date? { pendingSessionLimit?.deadline }

    private func clearSessionRestore() {
        cancelAutoResumeRetry(resetBackoff: true)
        cancelPendingExpiry()
        updatePreferences {
            $0.offerRestoreOnLaunch = false
            $0.lastSessionLimit = nil
        }
    }

    public func keepSessionClosed() {
        guard isResuming || pendingSessionLimit != nil || preferences.offerRestoreOnLaunch == true else { return }
        cancelStart()
        cancelAutoResumeRetry(resetBackoff: true)
        errorMessage = nil
        statusBannerMessage = nil
        clearSessionRestore()
    }

    public var preferredDeadlineChoice: UnattendedAuthDeadlineChoice {
        if let saved = preferences.deadlineChoice { return saved }
        // 升级前只记录实际结束时刻，没有记录“时长／指定时刻”的区别。
        if let lastSession = history.first, lastSession.deadline == nil { return .none }
        return .durationMinutes(30)
    }

    public var fullStatusText: String {
        UnattendedAuthStatusFormatter.fullStatus(isEnabled: isEnabled, deadline: deadline, now: now)
    }

    public var menuBarTitle: String? {
        UnattendedAuthStatusFormatter.menuBarTitle(isEnabled: isEnabled, deadline: deadline, now: now)
    }

    public var summaryStatusText: String {
        UnattendedAuthStatusFormatter.summaryStatus(
            isEnabled: isEnabled,
            hasSavedPassword: hasSavedPassword,
            passwordInvalidated: passwordInvalidated,
            deadline: deadline,
            now: now,
            isResuming: isResuming,
            hasPendingAutoResume: hasPendingAutoResume
        )
    }

    public var summaryValueText: String {
        UnattendedAuthStatusFormatter.summaryValue(
            isEnabled: isEnabled,
            passwordInvalidated: passwordInvalidated,
            deadline: deadline,
            now: now,
            isResuming: isResuming,
            hasPendingAutoResume: hasPendingAutoResume
        )
    }

    public init(
        driver: any UnattendedAuthSystemDriver,
        passwordStore: any UnattendedAuthPasswordStore,
        passwordVerifier: any UnattendedAuthPasswordVerifier,
        historyStore: UnattendedAuthHistoryStore = .standard,
        preferences: UnattendedAuthPreferences = UnattendedAuthPreferences(),
        persist: ((UnattendedAuthPreferences) throws -> Void)? = nil,
        clock: @escaping @Sendable () -> Date = Date.init,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        tickInterval: Duration = .seconds(1)
    ) {
        self.driver = driver
        self.passwordStore = passwordStore
        self.passwordVerifier = passwordVerifier
        self.historyStore = historyStore
        self.preferences = preferences
        self.persist = persist
        self.clock = clock
        self.sleep = sleep
        self.tickInterval = tickInterval
        self.now = clock()
    }

    public func activate() {
        guard !active else { return }
        active = true
        now = clock()
        isEnabled = false
        deadline = nil
        currentSession = nil
        history = historyStore.load()
        refresh()
    }

    private func cancelPendingExpiry() {
        tickerTask?.cancel()
        tickerTask = nil
        scheduledPendingExpiryDeadline = nil
    }

    private func cancelAutoResumeRetry(resetBackoff: Bool) {
        autoResumeRetryGeneration &+= 1
        autoResumeRetryTask?.cancel()
        autoResumeRetryTask = nil
        if resetBackoff {
            autoResumeRetryAttempt = 0
        }
    }

    private func schedulePendingExpiry() {
        guard active, !isEnabled, let date = pendingRestoreDeadline else {
            cancelPendingExpiry()
            return
        }
        if tickerTask != nil, scheduledPendingExpiryDeadline == date { return }
        cancelPendingExpiry()
        guard date > clock() else { return }
        scheduledPendingExpiryDeadline = date
        let token = generation
        tickerTask = Task { [weak self, clock, sleep] in
            let remaining = date.timeIntervalSince(clock())
            if remaining > 0 {
                do { try await sleep(.seconds(remaining)) } catch { return }
            }
            guard !Task.isCancelled, let self, self.active, !self.isEnabled, self.generation == token else { return }
            self.tickerTask = nil
            self.scheduledPendingExpiryDeadline = nil
            self.reconcileDeadlineAndHealth()
            // 等待期间系统时间可能调早。
            if !self.isEnabled, self.pendingRestoreDeadline != nil { self.schedulePendingExpiry() }
        }
    }

    private func scheduleAutoResumeRetry() {
        cancelAutoResumeRetry(resetBackoff: false)
        guard active, !isEnabled, !isStarting, !passwordInvalidated, hasPendingAutoResume else { return }
        let index = min(autoResumeRetryAttempt, Self.autoResumeBackoffSeconds.count - 1)
        let delaySeconds = Self.autoResumeBackoffSeconds[index]
        let current = clock()
        if let deadline = pendingRestoreDeadline {
            let remaining = deadline.timeIntervalSince(current)
            guard remaining > 0 else {
                reconcileDeadlineAndHealth()
                return
            }
            // 下次退避落点已到或越过原截止时刻，不再发起额外重试，交由截止定时器收尾。
            guard Double(delaySeconds) < remaining else { return }
        }
        autoResumeRetryAttempt += 1
        autoResumeRetryGeneration &+= 1
        let retryToken = autoResumeRetryGeneration
        autoResumeRetryTask = Task { [weak self, sleep] in
            do { try await sleep(.seconds(delaySeconds)) } catch { return }
            guard !Task.isCancelled, let self, self.active, self.autoResumeRetryGeneration == retryToken else {
                return
            }
            self.autoResumeRetryTask = nil
            guard !self.isEnabled, !self.isStarting else { return }
            self.now = self.clock()
            self.reconcileDeadlineAndHealth()
            guard !self.isEnabled, !self.isStarting, self.hasPendingAutoResume else { return }
            self.isScreenLocked = self.driver.isScreenCurrentlyLocked()
            if self.isScreenLocked {
                // 锁屏期间只低频检查锁屏状态，不读钥匙串、不核验密码、不启动监听。
                self.scheduleAutoResumeRetry()
                return
            }
            self.attemptAutoResumeIfNeeded()
        }
    }

    public func deactivate() {
        guard active else { return }
        cancelStart()
        cancelAutoResumeRetry(resetBackoff: true)
        if isEnabled {
            disable(reason: .pluginDisabled)
        } else {
            keepSessionClosed()
        }
        cancelPendingExpiry()
        active = false
    }

    public func terminate() {
        cancelStart()
        cancelAutoResumeRetry(resetBackoff: true)
        if isEnabled { reconcileDeadlineAndHealth() }
        if isEnabled {
            disable(reason: .appTerminated)
        }
        cancelPendingExpiry()
        active = false
    }

    public func refresh() {
        guard active else { return }
        now = clock()
        hasSavedPassword = passwordStore.hasPassword()
        accessibilityTrusted = driver.isAccessibilityTrusted()
        isScreenLocked = driver.isScreenCurrentlyLocked()
        reconcileDeadlineAndHealth()
        attemptAutoResumeIfNeeded()
    }

    public func panelDidChangeVisibility(_ visible: Bool) {
        if visible { refresh() }
    }

    public func requestAccessibilityTrust() {
        driver.requestAccessibilityTrust()
        accessibilityTrusted = driver.isAccessibilityTrusted()
        if accessibilityTrusted {
            attemptAutoResumeIfNeeded()
        }
    }

    public func openAccessibilitySettings() {
        driver.openAccessibilitySettings()
    }

    @discardableResult
    public func savePassword(_ password: String) -> Bool {
        cancelStart()
        errorMessage = nil
        guard !password.isEmpty else {
            errorMessage = "请输入管理员密码。"
            return false
        }
        switch passwordVerifier.verifyPassword(password) {
        case .valid:
            break
        case .invalid:
            errorMessage = "管理员密码不正确，请核对后重试。"
            return false
        case .unavailable(let reason):
            errorMessage = reason
            return false
        }
        do {
            try passwordStore.savePassword(password)
            hasSavedPassword = true
            passwordInvalidated = false
            statusBannerMessage = nil
            errorMessage = nil
            logger.info("Admin password saved in local Keychain.")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func deletePassword() {
        cancelStart()
        errorMessage = nil
        do {
            try passwordStore.deletePassword()
            hasSavedPassword = false
            passwordInvalidated = false
            if isEnabled {
                disable(reason: .passwordDeleted)
            } else {
                keepSessionClosed()
                statusBannerMessage = nil
            }
            logger.info("Admin password deleted from local Keychain.")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private enum StartVerification: Sendable {
        case missing
        case verified(UnattendedAuthPasswordVerification)
        case failed(String)
    }

    private nonisolated static func verifyStart(
        store: any UnattendedAuthPasswordStore, verifier: any UnattendedAuthPasswordVerifier
    ) -> StartVerification {
        do {
            guard let password = try store.loadPassword(), !password.isEmpty else { return .missing }
            return .verified(verifier.verifyPassword(password))
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func canStart(isRestore: Bool = false) -> Bool {
        guard active, !isEnabled, !isStarting else { return false }
        errorMessage = nil
        statusBannerMessage = nil
        accessibilityTrusted = driver.isAccessibilityTrusted()
        guard accessibilityTrusted else {
            errorMessage = isRestore ? "恢复前需授予 Volair 辅助功能权限。" : "开启前需授予 Volair 辅助功能权限。"
            return false
        }
        return true
    }

    private func attemptAutoResumeIfNeeded() {
        guard active, !isEnabled, !isStarting, !passwordInvalidated else { return }
        guard let limit = pendingSessionLimit else { return }
        now = clock()
        if let target = limit.deadline, now >= target {
            reconcileDeadlineAndHealth()
            return
        }
        cancelAutoResumeRetry(resetBackoff: false)
        isScreenLocked = driver.isScreenCurrentlyLocked()
        guard !isScreenLocked else {
            schedulePendingExpiry()
            scheduleAutoResumeRetry()
            return
        }
        accessibilityTrusted = driver.isAccessibilityTrusted()
        guard accessibilityTrusted else {
            errorMessage = "恢复前需授予 Volair 辅助功能权限。"
            schedulePendingExpiry()
            scheduleAutoResumeRetry()
            return
        }
        schedulePendingExpiry()
        let choice = limit.deadline.map(UnattendedAuthDeadlineChoice.specificDate) ?? .none
        requestStart(choice: choice, preference: preferredDeadlineChoice, isRestore: true)
    }

    public func requestEnable(deadlineChoice: UnattendedAuthDeadlineChoice) {
        requestStart(choice: deadlineChoice, preference: deadlineChoice, isRestore: false)
    }

    private func requestStart(
        choice: UnattendedAuthDeadlineChoice, preference: UnattendedAuthDeadlineChoice, isRestore: Bool
    ) {
        guard canStart(isRestore: isRestore) else { return }
        let requestedAt = clock()
        startGeneration &+= 1
        let startToken = startGeneration
        isStarting = true
        isResuming = isRestore
        startTask = Task { [weak self, passwordStore, passwordVerifier] in
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Self.verifyStart(store: passwordStore, verifier: passwordVerifier)
            }.value
            guard !Task.isCancelled, let self, self.active, self.startGeneration == startToken else { return }
            self.startTask = nil
            self.isStarting = false
            self.isResuming = false
            guard self.canStart(isRestore: isRestore) else {
                if isRestore {
                    self.schedulePendingExpiry()
                    self.scheduleAutoResumeRetry()
                }
                return
            }
            if !self.finishStart(
                result, choice: choice, requestedAt: requestedAt, preference: preference, isRestore: isRestore
            ), isRestore {
                self.schedulePendingExpiry()
                self.scheduleAutoResumeRetry()
            }
        }
    }

    public func cancelStart() {
        startGeneration &+= 1
        startTask?.cancel()
        startTask = nil
        if isStarting { isStarting = false }
        if isResuming { isResuming = false }
    }

    @discardableResult
    public func enable(deadlineChoice: UnattendedAuthDeadlineChoice) -> Bool {
        guard canStart() else { return false }
        let requestedAt = clock()
        let result = Self.verifyStart(store: passwordStore, verifier: passwordVerifier)
        return finishStart(result, choice: deadlineChoice, requestedAt: requestedAt)
    }

    private func finishStart(
        _ result: StartVerification, choice deadlineChoice: UnattendedAuthDeadlineChoice, requestedAt: Date,
        preference: UnattendedAuthDeadlineChoice? = nil, isRestore: Bool = false
    ) -> Bool {
        now = clock()
        switch result {
        case .missing:
            hasSavedPassword = false
            if isRestore { clearSessionRestore() }
            errorMessage = "请先录入管理员密码。"
            return false
        case .verified(.valid):
            hasSavedPassword = true
            passwordInvalidated = false
        case .verified(.invalid):
            passwordInvalidated = true
            if isRestore { clearSessionRestore() }
            statusBannerMessage = "已保存的管理员密码已失效，请更新密码后重新开启。"
            return false
        case .verified(.unavailable(let reason)), .failed(let reason):
            errorMessage = reason
            return false
        }

        let resolvedDeadline = deadlineChoice.resolveDeadline(from: requestedAt)
        if deadlineChoice.requiresFutureDeadline && (resolvedDeadline.map { $0 <= now } ?? true) {
            if isRestore {
                clearSessionRestore()
                statusBannerMessage = "上次授权已到达截止时间。"
                return false
            }
            if case .durationMinutes(let minutes) = deadlineChoice,
                minutes > UnattendedAuthDeadlineChoice.maxCustomMinutes
            {
                errorMessage = "授权时长最长支持 \(UnattendedAuthDeadlineChoice.maxCustomMinutes) 分钟（24 小时）。"
            } else {
                errorMessage = "截止时间需晚于当前时间。"
            }
            return false
        }

        do {
            try driver.startMonitoring(
                onDialog: { [weak self] dialog in self?.handleDetectedDialog(dialog) },
                onScreenLockChanged: { [weak self] locked in self?.handleScreenLockChanged(locked) },
                onWake: { [weak self] in self?.handleSystemWake() }
            )
        } catch {
            errorMessage = "无法启动授权监听：\(error.localizedDescription)"
            return false
        }

        let session = UnattendedAuthSessionRecord(startedAt: now, deadline: resolvedDeadline)
        guard
            updatePreferences({
                $0.offerRestoreOnLaunch = true
                $0.lastSessionLimit = .init(sessionID: session.id, deadline: resolvedDeadline)
                $0.deadlineChoice = preference ?? deadlineChoice
            })
        else {
            driver.stopMonitoring()
            return false
        }
        cancelAutoResumeRetry(resetBackoff: true)
        generation += 1
        isEnabled = true
        deadline = resolvedDeadline
        isScreenLocked = driver.isScreenCurrentlyLocked()
        currentSession = session
        startTicker(token: generation)
        logger.info("Unattended authorization enabled. hasDeadline=\(resolvedDeadline != nil, privacy: .public)")
        driver.checkExistingDialogs()
        return isEnabled
    }

    public func disable(reason: UnattendedAuthStopReason = .manual, at endTime: Date? = nil) {
        cancelStart()
        cancelAutoResumeRetry(resetBackoff: true)
        guard isEnabled else { return }
        generation += 1
        cancelPendingExpiry()
        for task in approvalTasks.values { task.cancel() }
        approvalTasks = [:]
        driver.stopMonitoring()

        let closedAt = endTime ?? clock()
        now = closedAt
        isEnabled = false
        deadline = nil

        if var session = currentSession {
            session.endedAt = closedAt
            session.stopReason = reason
            history.insert(session, at: 0)
            if history.count > UnattendedAuthHistoryStore.maxSessions {
                history = Array(history.prefix(UnattendedAuthHistoryStore.maxSessions))
            }
            currentSession = nil
            persistHistory()
        }

        if reason != .appTerminated {
            clearSessionRestore()
        }
        switch reason {
        case .manual:
            statusBannerMessage = nil
        case .deadlineReached:
            statusBannerMessage = "已到达截止时间，无人值守授权已自动关闭。"
        case .passwordInvalid:
            passwordInvalidated = true
            statusBannerMessage = "已保存的管理员密码已失效，已自动关闭。请更新密码。"
        case .passwordDeleted:
            statusBannerMessage = "已删除管理员密码，无人值守授权已关闭。"
        case .pluginDisabled, .appTerminated:
            statusBannerMessage = nil
        }
        logger.info("Unattended authorization disabled. reason=\(reason.rawValue, privacy: .public)")
    }

    public func clearHistory() {
        history = []
        persistHistory()
    }

    @discardableResult
    public func updatePreferences(_ update: (inout UnattendedAuthPreferences) -> Void) -> Bool {
        var next = preferences
        update(&next)
        guard next != preferences else { return true }
        do {
            try persist?(next)
            preferences = next
            errorMessage = nil
            return true
        } catch {
            errorMessage = "无法保存选项：\(error.localizedDescription)"
            return false
        }
    }

    public func reloadPreferences(_ newPreferences: UnattendedAuthPreferences) {
        preferences = newPreferences
    }

    public func reconcileDeadlineAndHealth() {
        now = clock()
        guard isEnabled else {
            if let previousDeadline = pendingRestoreDeadline, now >= previousDeadline {
                if isResuming { cancelStart() }
                errorMessage = nil
                clearSessionRestore()
                statusBannerMessage = "上次授权已到达截止时间。"
            }
            return
        }
        if let deadline, now >= deadline {
            disable(reason: .deadlineReached, at: deadline)
            return
        }
        if !passwordStore.hasPassword() {
            hasSavedPassword = false
            disable(reason: .passwordDeleted)
        }
    }

    public func handleScreenLockChanged(_ locked: Bool) {
        // 锁屏本身不改变开关状态；解锁或锁屏时均按墙钟核对截止时间与状态健康。
        isScreenLocked = locked
        reconcileDeadlineAndHealth()
        guard isEnabled else {
            if locked {
                if hasPendingAutoResume {
                    schedulePendingExpiry()
                    if autoResumeRetryTask == nil { scheduleAutoResumeRetry() }
                }
            } else {
                attemptAutoResumeIfNeeded()
            }
            return
        }
        guard !locked else { return }
        accessibilityTrusted = driver.isAccessibilityTrusted()
        if let password = try? passwordStore.loadPassword(),
            case .invalid = passwordVerifier.verifyPassword(password)
        {
            disable(reason: .passwordInvalid)
        }
    }

    public func handleSystemWake() {
        if isEnabled {
            reconcileDeadlineAndHealth()
        } else {
            refresh()
        }
    }

    public func handleDetectedDialog(_ dialog: DetectedAuthDialog) {
        guard isEnabled else { return }
        reconcileDeadlineAndHealth()
        guard isEnabled else { return }

        let token = generation
        let detectedAt = clock()

        let password: String
        do {
            guard let loaded = try passwordStore.loadPassword(), !loaded.isEmpty else {
                hasSavedPassword = false
                appendEvent(
                    UnattendedAuthDialogEvent(
                        timestamp: detectedAt,
                        source: dialog.source,
                        summary: UnattendedAuthSanitizer.sanitizeText(dialog.summary),
                        outcome: .leftForUser,
                        detail: "未找到已保存密码"
                    ))
                disable(reason: .passwordDeleted)
                return
            }
            password = loaded
        } catch {
            driver.releaseDialog(id: dialog.id)
            appendEvent(
                UnattendedAuthDialogEvent(
                    timestamp: detectedAt,
                    source: dialog.source,
                    summary: UnattendedAuthSanitizer.sanitizeText(dialog.summary),
                    outcome: .blocked,
                    detail: "无法读取本机钥匙串"
                ))
            return
        }

        let safeSummary = UnattendedAuthSanitizer.sanitizeText(dialog.summary, excludingSecret: password)
        let safeSource = UnattendedAuthSanitizer.sanitizeText(dialog.source, excludingSecret: password)

        let manualReason =
            dialog.manualConfirmationReason
            ?? preferences.manualConfirmationReason(for: dialog.category, isExisting: dialog.isExisting)
        if let manualReason {
            driver.releaseDialog(id: dialog.id)
            appendEvent(
                UnattendedAuthDialogEvent(
                    timestamp: detectedAt, source: safeSource, summary: safeSummary,
                    outcome: .leftForUser, detail: manualReason))
            return
        }

        if case .invalid = passwordVerifier.verifyPassword(password) {
            appendEvent(
                UnattendedAuthDialogEvent(
                    timestamp: detectedAt,
                    source: safeSource,
                    summary: safeSummary,
                    outcome: .passwordInvalid,
                    detail: "密码已失效，保留由本人确认"
                ))
            disable(reason: .passwordInvalid)
            return
        }

        let taskID = UUID()
        let activeDeadline = deadline
        approvalTasks[taskID] = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.generation == token {
                    self.approvalTasks.removeValue(forKey: taskID)
                }
            }
            guard self.isEnabled, self.generation == token, !Task.isCancelled else { return }
            if let currentDeadline = self.deadline, self.clock() >= currentDeadline {
                self.disable(reason: .deadlineReached, at: currentDeadline)
                return
            }

            if let reason = self.preferences.manualConfirmationReason(
                for: dialog.category, isExisting: dialog.isExisting)
            {
                self.driver.releaseDialog(id: dialog.id)
                self.recordDialogEvent(
                    at: detectedAt, source: safeSource, summary: safeSummary, outcome: .leftForUser, detail: reason)
                return
            }
            let result = await self.driver.approveDialog(id: dialog.id, password: password, deadline: activeDeadline) {
                [weak self] in
                guard let self else { return false }
                return self.isEnabled && self.generation == token
                    && self.preferences.manualConfirmationReason(for: dialog.category, isExisting: dialog.isExisting)
                        == nil
            }

            let withinDeadline = self.deadline.map { self.clock() < $0 } ?? true
            guard self.isEnabled, self.generation == token, !Task.isCancelled, withinDeadline else {
                if !withinDeadline, self.isEnabled, self.generation == token {
                    self.reconcileDeadlineAndHealth()
                }
                // 在提交完成前已被手动关闭或到期停止：若已批准，记入刚结束的会话。
                if case .approved(let detail) = result {
                    self.appendEventToLatestClosedSession(
                        UnattendedAuthDialogEvent(
                            timestamp: detectedAt,
                            source: safeSource,
                            summary: safeSummary,
                            outcome: .approved,
                            detail: detail
                        ))
                }
                return
            }

            switch result {
            case .approved(let detail):
                self.recordDialogEvent(
                    at: detectedAt, source: safeSource, summary: safeSummary, outcome: .approved, detail: detail)
            case .blocked(let reason):
                self.logger.info(
                    "Automatic approval was blocked. category=\(dialog.category.rawValue, privacy: .public)")
                self.recordDialogEvent(
                    at: detectedAt, source: safeSource, summary: safeSummary, outcome: .blocked, detail: reason)
            case .leftForUser(let reason):
                self.recordDialogEvent(
                    at: detectedAt, source: safeSource, summary: safeSummary, outcome: .leftForUser, detail: reason)
            case .passwordRejected(let reason):
                if case .invalid = self.passwordVerifier.verifyPassword(password) {
                    self.recordDialogEvent(
                        at: detectedAt, source: safeSource, summary: safeSummary, outcome: .passwordInvalid,
                        detail: reason)
                    self.disable(reason: .passwordInvalid)
                } else {
                    self.recordDialogEvent(
                        at: detectedAt, source: safeSource, summary: safeSummary, outcome: .blocked, detail: reason)
                }
            }
        }
    }

    public func loadPreviewSampleHistory(now reference: Date, longList: Bool = false) {
        guard isPreview else { return }
        history = [
            UnattendedAuthSessionRecord(
                startedAt: reference.addingTimeInterval(-3600),
                endedAt: reference.addingTimeInterval(-1800),
                deadline: reference.addingTimeInterval(-1800),
                stopReason: .deadlineReached,
                events: (1...(longList ? 24 : 1)).map { index in
                    UnattendedAuthDialogEvent(
                        timestamp: reference.addingTimeInterval(-2900 + Double(index - 1)),
                        source: longList ? "示例应用 \(index)" : "zsh",
                        summary: "zsh 想要进行更改。输入您的密码以允许此操作。",
                        outcome: .blocked,
                        detail: "弹窗未关闭，已保留由本人确认"
                    )
                }
            )
        ]
    }

    private func startTicker(token: Int) {
        cancelPendingExpiry()
        tickerTask = Task { [weak self, sleep, tickInterval] in
            while !Task.isCancelled {
                try? await sleep(tickInterval)
                guard !Task.isCancelled else { return }
                guard let self, self.isEnabled, self.generation == token else { return }
                self.reconcileDeadlineAndHealth()
            }
        }
    }

    private func recordDialogEvent(
        at timestamp: Date, source: String, summary: String, outcome: UnattendedAuthEventOutcome, detail: String?
    ) {
        appendEvent(
            UnattendedAuthDialogEvent(
                timestamp: timestamp, source: source, summary: summary, outcome: outcome, detail: detail))
    }

    private func appendEvent(_ event: UnattendedAuthDialogEvent) {
        guard var session = currentSession else { return }
        session.events.insert(event, at: 0)
        currentSession = session
    }

    private func appendEventToLatestClosedSession(_ event: UnattendedAuthDialogEvent) {
        guard !history.isEmpty else { return }
        history[0].events.insert(event, at: 0)
        persistHistory()
    }

    private func persistHistory() {
        try? historyStore.save(history)
    }
}
