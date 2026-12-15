// [INPUT]: 可注入时钟、内存密码存储与驱动替身，以及无需 UI 的 AX 身份和提示匹配。
// [OUTPUT]: 无人值守授权的开关、截止时间、锁屏一致性、弹窗处理、密码管理、脱敏持久化与停用回归测试。
// [POS]: VorsmateCoreTests 纯内存无硬件验收测试，绝不触碰真实 Keychain、辅助功能或锁屏。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import ApplicationServices
import Foundation
import Testing
import VorsmateCore

@testable import VorsmateSystem

@Suite("无人值守授权模式")
@MainActor
struct UnattendedAuthTests {
    private static let baseDate = Date(timeIntervalSince1970: 1_760_000_400)  // 整秒，便于 ISO8601 精确往返

    @Test("首次激活默认关闭；上次开启未到期时正常退出和异常退出后重开均自动续用")
    func defaultOffOnActivateAndAutoResumeAfterRestart() async throws {
        let clock = MutableTestClock(Self.baseDate)
        let passwordStore = InMemoryUnattendedPasswordStore(initialPassword: "Admin#2026")
        let verifier = MutablePasswordVerifier(expected: "Admin#2026")
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = PreferencesStore(url: dir.appending(path: "settings.json"))
        let historyStore = UnattendedAuthHistoryStore(url: dir.appending(path: "history.json"))

        func launch(driver: FakeUnattendedAuthDriver) throws -> UnattendedAuthController {
            let controller = UnattendedAuthController(
                driver: driver,
                passwordStore: passwordStore,
                passwordVerifier: verifier,
                historyStore: historyStore,
                preferences: try settings.load().unattendedAuth,
                persist: { prefs in
                    var next = try settings.load()
                    next.unattendedAuth = prefs
                    try settings.save(next)
                },
                clock: { clock.now() }
            )
            controller.activate()
            return controller
        }

        let firstDriver = FakeUnattendedAuthDriver()
        let first = try launch(driver: firstDriver)
        #expect(!first.isEnabled)
        #expect(!first.isStarting)
        #expect(!first.isResuming)
        #expect(first.deadline == nil)
        #expect(first.currentSession == nil)
        #expect(first.menuBarTitle == nil)
        #expect(first.fullStatusText == "已关闭")
        #expect(first.hasSavedPassword)

        #expect(first.enable(deadlineChoice: .durationMinutes(30)))
        let originalDeadline = try #require(first.deadline)
        #expect(first.isEnabled)
        first.terminate()
        #expect(!first.isEnabled)
        #expect(!firstDriver.isMonitoring)
        #expect(first.history.first?.stopReason == .appTerminated)

        // 模拟正常退出后在截止时间内重新启动：自动续用并保留原截止时刻
        clock.advance(by: 5 * 60)
        let secondDriver = FakeUnattendedAuthDriver()
        let second = try launch(driver: secondDriver)
        await waitForStart(second)
        #expect(second.isEnabled)
        #expect(!second.isResuming)
        #expect(second.deadline == originalDeadline)
        #expect(second.hasSavedPassword)
        #expect(secondDriver.isMonitoring)
        #expect(secondDriver.startMonitoringCount == 1)
        #expect(second.history.first?.stopReason == .appTerminated)

        // 模拟未调用 terminate 直接重建控制器的异常重启：保留原截止时刻并自动续用
        let thirdDriver = FakeUnattendedAuthDriver()
        let third = try launch(driver: thirdDriver)
        await waitForStart(third)
        #expect(third.isEnabled)
        #expect(third.deadline == originalDeadline)
        #expect(thirdDriver.isMonitoring)
        #expect(thirdDriver.startMonitoringCount == 1)

        second.terminate()
        third.terminate()
    }

    @Test("未录入密码或缺少辅助功能权限时禁止开启")
    func enableRejectedWithoutPasswordOrAccessibility() {
        let driver = FakeUnattendedAuthDriver()
        let passwordStore = InMemoryUnattendedPasswordStore()
        let verifier = MutablePasswordVerifier(expected: "Admin#2026")
        let controller = UnattendedAuthController(
            driver: driver,
            passwordStore: passwordStore,
            passwordVerifier: verifier,
            historyStore: .inMemory
        )
        controller.activate()

        #expect(!controller.enable(deadlineChoice: .none))
        #expect(!controller.isEnabled)
        #expect(!driver.isMonitoring)
        #expect(controller.errorMessage == "请先录入管理员密码。")
        #expect(controller.summaryStatusText == "未配置密码")
        #expect(controller.summaryValueText == "未开启")

        #expect(controller.savePassword("Admin#2026"))
        driver.trusted = false
        #expect(!controller.enable(deadlineChoice: .none))
        #expect(!controller.isEnabled)
        #expect(!driver.isMonitoring)
        #expect(controller.errorMessage == "开启前需授予 Volair 辅助功能权限。")
    }

    @Test("密码录入校验拒绝空密码、错密码与核验不可用，接受正确密码")
    func passwordValidationRules() throws {
        let driver = FakeUnattendedAuthDriver()
        let passwordStore = InMemoryUnattendedPasswordStore()
        let verifier = MutablePasswordVerifier(expected: "Admin#2026")
        let controller = UnattendedAuthController(
            driver: driver,
            passwordStore: passwordStore,
            passwordVerifier: verifier,
            historyStore: .inMemory
        )
        controller.activate()

        #expect(!controller.savePassword(""))
        #expect(!controller.hasSavedPassword)
        #expect(controller.errorMessage == "请输入管理员密码。")

        #expect(!controller.savePassword("WrongPassword"))
        #expect(!controller.hasSavedPassword)
        #expect(controller.errorMessage == "管理员密码不正确，请核对后重试。")

        verifier.setUnavailable("无法核验本机账户密码：测试不可用")
        #expect(!controller.savePassword("Admin#2026"))
        #expect(!controller.hasSavedPassword)
        #expect(controller.errorMessage == "无法核验本机账户密码：测试不可用")

        verifier.setExpected("Admin#2026")
        #expect(controller.savePassword("Admin#2026"))
        #expect(controller.hasSavedPassword)
        #expect(!controller.passwordInvalidated)
        #expect(controller.errorMessage == nil)
        #expect(try passwordStore.loadPassword() == "Admin#2026")
    }

    @Test("未设截止时间开启不含到期或剩余时长文案且可随时手动关闭")
    func enableWithoutDeadlineOmitsExpiryAndManualDisable() {
        let clock = MutableTestClock(Self.baseDate)
        let driver = FakeUnattendedAuthDriver()
        let controller = makeReadyController(driver: driver, clock: clock)

        #expect(controller.enable(deadlineChoice: .none))
        #expect(controller.isEnabled)
        #expect(controller.deadline == nil)
        #expect(driver.isMonitoring)

        let forbiddenFragments = ["至", "剩余", ":", "分钟", "小时", "秒"]
        let texts = [
            controller.fullStatusText,
            controller.menuBarTitle ?? "",
            controller.summaryStatusText,
            controller.summaryValueText,
        ]
        #expect(controller.fullStatusText == "无人值守授权已开启 · 手动关闭")
        #expect(controller.menuBarTitle == "无人值守")
        #expect(controller.summaryStatusText == "已开启 · 手动关闭")
        #expect(controller.summaryValueText == "运行中")
        for text in texts {
            for fragment in forbiddenFragments {
                #expect(!text.contains(fragment))
            }
        }

        clock.advance(by: 120)
        controller.disable(reason: .manual)
        #expect(!controller.isEnabled)
        #expect(controller.deadline == nil)
        #expect(controller.menuBarTitle == nil)
        #expect(controller.fullStatusText == "已关闭")
        #expect(controller.summaryStatusText == "已关闭")
        #expect(controller.summaryValueText == "未开启")
        #expect(!driver.isMonitoring)
        #expect(controller.history.count == 1)
        #expect(controller.history[0].stopReason == .manual)
        #expect(controller.history[0].deadline == nil)
        #expect(controller.history[0].endedAt == Self.baseDate.addingTimeInterval(120))
    }

    @Test("按时长和按指定时刻开启拒绝过去时间、准确展示剩余时长并在到期时自动关闭")
    func deadlineDurationSpecificDateRejectPastAndAutoExpire() async {
        let clock = MutableTestClock(Self.baseDate)
        let sleeper = TestSleeper()
        let driver = FakeUnattendedAuthDriver()
        let controller = makeReadyController(driver: driver, clock: clock, sleeper: sleeper)

        // 拒绝非正时长、超上限（> 1440 分钟）与过去/当前时刻，且不发生整数溢出
        #expect(UnattendedAuthPolicy.maxCustomMinutes == 1440)
        #expect(UnattendedAuthDeadlineChoice.durationMinutes(1440).resolveDeadline(from: Self.baseDate) != nil)
        #expect(UnattendedAuthDeadlineChoice.durationMinutes(1441).resolveDeadline(from: Self.baseDate) == nil)
        #expect(UnattendedAuthDeadlineChoice.durationMinutes(Int.max).resolveDeadline(from: Self.baseDate) == nil)
        #expect(!controller.enable(deadlineChoice: .durationMinutes(0)))
        #expect(controller.errorMessage == "截止时间需晚于当前时间。")
        #expect(!controller.enable(deadlineChoice: .durationMinutes(1441)))
        #expect(controller.errorMessage == "授权时长最长支持 1440 分钟（24 小时）。")
        #expect(!controller.enable(deadlineChoice: .durationMinutes(-5)))
        #expect(!controller.enable(deadlineChoice: .specificDate(Self.baseDate)))
        #expect(!controller.enable(deadlineChoice: .specificDate(Self.baseDate.addingTimeInterval(-60))))
        #expect(!controller.isEnabled)

        // 按时长 25 分钟开启
        #expect(controller.enable(deadlineChoice: .durationMinutes(25)))
        let durationDeadline = Self.baseDate.addingTimeInterval(25 * 60)
        #expect(controller.isEnabled)
        #expect(controller.deadline == durationDeadline)
        #expect(controller.fullStatusText.contains("无人值守授权已开启 · 至 "))
        #expect(controller.fullStatusText.contains("剩余 25 分钟"))
        #expect(controller.menuBarTitle == "无人值守 · 剩余 25 分钟")
        #expect(controller.summaryStatusText.hasPrefix("已开启 · 至 "))
        #expect(controller.summaryValueText == "剩余 25 分钟")

        // 推进至超过截止时间，由定时器触发到期自动关闭
        clock.advance(by: 25 * 60 + 5)
        await sleeper.tick()
        #expect(!controller.isEnabled)
        #expect(controller.deadline == nil)
        #expect(controller.menuBarTitle == nil)
        #expect(!driver.isMonitoring)
        #expect(controller.history.count == 1)
        #expect(controller.history.first?.stopReason == .deadlineReached)
        #expect(controller.history.first?.deadline == durationDeadline)
        #expect(controller.history.first?.endedAt == durationDeadline)
        #expect(controller.statusBannerMessage?.contains("截止时间") == true)

        // 按指定时刻（+90 分钟）开启
        let specificStart = clock.now()
        let specificTarget = specificStart.addingTimeInterval(90 * 60)
        #expect(controller.enable(deadlineChoice: .specificDate(specificTarget)))
        #expect(controller.isEnabled)
        #expect(controller.deadline == specificTarget)
        #expect(controller.menuBarTitle == "无人值守 · 剩余 1 小时 30 分钟")
        #expect(controller.summaryValueText == "剩余 1 小时 30 分钟")
        #expect(controller.fullStatusText.contains("剩余 1 小时 30 分钟"))

        clock.advance(by: 90 * 60)
        controller.reconcileDeadlineAndHealth()
        #expect(!controller.isEnabled)
        #expect(controller.history.count == 2)
        #expect(controller.history.first?.stopReason == .deadlineReached)
        #expect(controller.history.first?.endedAt == specificTarget)
    }

    @Test("状态文案格式化覆盖当日、次日、跨日与秒/分/小时粒度")
    func statusFormatterCalendarAndUnits() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .gmt
        let now = calendar.date(from: DateComponents(year: 2026, month: 5, day: 10, hour: 14, minute: 0))!
        let sameDay = calendar.date(from: DateComponents(year: 2026, month: 5, day: 10, hour: 14, minute: 30))!
        let nextDay = calendar.date(from: DateComponents(year: 2026, month: 5, day: 11, hour: 9, minute: 15))!
        let laterDay = calendar.date(from: DateComponents(year: 2026, month: 5, day: 13, hour: 8, minute: 5))!

        #expect(UnattendedAuthStatusFormatter.deadlineClockText(sameDay, now: now, calendar: calendar) == "14:30")
        #expect(UnattendedAuthStatusFormatter.deadlineClockText(nextDay, now: now, calendar: calendar) == "明日 09:15")
        #expect(
            UnattendedAuthStatusFormatter.deadlineClockText(laterDay, now: now, calendar: calendar) == "5月13日 08:05")
        #expect(
            UnattendedAuthStatusFormatter.remainingText(until: now.addingTimeInterval(45), now: now) == "剩余 45 秒")
        #expect(
            UnattendedAuthStatusFormatter.remainingText(until: now.addingTimeInterval(120 * 60), now: now)
                == "剩余 2 小时")
    }

    @Test("未设截止时间时锁屏与解锁全程保持开启")
    func lockAndUnlockWithoutDeadlineKeepsSessionActive() async {
        let clock = MutableTestClock(Self.baseDate)
        let sleeper = TestSleeper()
        let driver = FakeUnattendedAuthDriver()
        let controller = makeReadyController(driver: driver, clock: clock, sleeper: sleeper)

        #expect(controller.enable(deadlineChoice: .none))
        let sessionID = controller.currentSession?.id
        #expect(sessionID != nil)

        driver.emitScreenLockChanged(true)
        #expect(controller.isScreenLocked)
        #expect(controller.isEnabled)
        #expect(driver.isMonitoring)
        #expect(controller.currentSession?.id == sessionID)

        clock.advance(by: 2 * 3600)
        await sleeper.tick()
        #expect(controller.isEnabled)
        #expect(controller.deadline == nil)

        driver.emitScreenLockChanged(false)
        #expect(!controller.isScreenLocked)
        #expect(controller.isEnabled)
        #expect(driver.isMonitoring)
        #expect(controller.currentSession?.id == sessionID)
        #expect(controller.history.isEmpty)
        controller.deactivate()
    }

    @Test("已设截止时间且锁屏期间未到期，解锁保持开启并准确更新剩余时长")
    func lockAndUnlockBeforeDeadlineUpdatesRemaining() {
        let clock = MutableTestClock(Self.baseDate)
        let driver = FakeUnattendedAuthDriver()
        let controller = makeReadyController(driver: driver, clock: clock)

        #expect(controller.enable(deadlineChoice: .durationMinutes(30)))
        let sessionID = controller.currentSession?.id
        driver.emitScreenLockChanged(true)
        #expect(controller.isScreenLocked)
        #expect(controller.isEnabled)

        clock.advance(by: 12 * 60)
        driver.emitScreenLockChanged(false)
        #expect(!controller.isScreenLocked)
        #expect(controller.isEnabled)
        #expect(controller.currentSession?.id == sessionID)
        #expect(controller.summaryValueText == "剩余 18 分钟")
        #expect(controller.menuBarTitle == "无人值守 · 剩余 18 分钟")
        #expect(controller.history.isEmpty)
        controller.deactivate()
    }

    @Test("已设截止时间且锁屏期间到期，触发核对或解锁后自动关闭并如实展示到期记录")
    func deadlineReachedDuringScreenLockAutoDisables() {
        let clock = MutableTestClock(Self.baseDate)
        let driver = FakeUnattendedAuthDriver()
        let controller = makeReadyController(driver: driver, clock: clock)

        // 场景 A：锁屏期间越过截止时间，解锁触发关闭
        #expect(controller.enable(deadlineChoice: .durationMinutes(10)))
        let firstDeadline = Self.baseDate.addingTimeInterval(10 * 60)
        driver.emitScreenLockChanged(true)
        clock.advance(by: 15 * 60)
        driver.emitScreenLockChanged(false)

        #expect(!controller.isScreenLocked)
        #expect(!controller.isEnabled)
        #expect(controller.deadline == nil)
        #expect(controller.menuBarTitle == nil)
        #expect(controller.fullStatusText == "已关闭")
        #expect(!driver.isMonitoring)
        #expect(controller.history.first?.stopReason == .deadlineReached)
        #expect(controller.history.first?.endedAt == firstDeadline)
        #expect(controller.statusBannerMessage?.contains("截止时间") == true)

        // 场景 B：锁屏期间越过截止时间，先由 reconcileDeadlineAndHealth 自动关闭，再解锁仍展示已关闭
        let secondStart = clock.now()
        let secondDeadline = secondStart.addingTimeInterval(10 * 60)
        #expect(controller.enable(deadlineChoice: .durationMinutes(10)))
        driver.emitScreenLockChanged(true)
        clock.advance(by: 12 * 60)
        controller.reconcileDeadlineAndHealth()

        #expect(!controller.isEnabled)
        #expect(!driver.isMonitoring)
        #expect(controller.history.first?.stopReason == .deadlineReached)
        #expect(controller.history.first?.endedAt == secondDeadline)

        controller.handleScreenLockChanged(false)
        #expect(!controller.isScreenLocked)
        #expect(!controller.isEnabled)
        #expect(controller.fullStatusText == "已关闭")
        #expect(controller.history.first?.stopReason == .deadlineReached)
    }

    @Test("锁屏期间密码失效，解锁核验后自动关闭并标记密码失效")
    func passwordInvalidatedDuringScreenLockDisablesOnUnlock() {
        let clock = MutableTestClock(Self.baseDate)
        let driver = FakeUnattendedAuthDriver()
        let verifier = MutablePasswordVerifier(expected: "Admin#2026")
        let controller = makeReadyController(driver: driver, verifier: verifier, clock: clock)

        #expect(controller.enable(deadlineChoice: .none))
        driver.emitScreenLockChanged(true)
        #expect(controller.isEnabled)
        #expect(controller.isScreenLocked)

        verifier.setExpected("ChangedWhileLocked#99")
        driver.emitScreenLockChanged(false)

        #expect(!controller.isScreenLocked)
        #expect(!controller.isEnabled)
        #expect(!driver.isMonitoring)
        #expect(controller.passwordInvalidated)
        #expect(controller.summaryStatusText == "密码已失效")
        #expect(controller.summaryValueText == "需更新")
        #expect(controller.history.first?.stopReason == .passwordInvalid)
        #expect(controller.statusBannerMessage?.contains("更新密码") == true)
    }

    @Test("锁屏期间保持开启，重开后凭持久化设置自动续用")
    func lockScreenActiveAutoResumesAcrossRestart() async {
        let clock = MutableTestClock(Self.baseDate)
        let passwordStore = InMemoryUnattendedPasswordStore(initialPassword: "Admin#2026")
        let verifier = MutablePasswordVerifier(expected: "Admin#2026")
        var persisted = UnattendedAuthPreferences()
        let driver1 = FakeUnattendedAuthDriver()
        let controller1 = UnattendedAuthController(
            driver: driver1,
            passwordStore: passwordStore,
            passwordVerifier: verifier,
            historyStore: .inMemory,
            preferences: persisted,
            persist: { persisted = $0 },
            clock: { clock.now() }
        )
        controller1.activate()
        #expect(controller1.enable(deadlineChoice: .none))
        driver1.emitScreenLockChanged(true)
        #expect(controller1.isEnabled)
        #expect(controller1.isScreenLocked)

        // 模拟锁屏后重启重建控制器：沿用无期限设置自动续用
        let driver2 = FakeUnattendedAuthDriver()
        let controller2 = UnattendedAuthController(
            driver: driver2,
            passwordStore: passwordStore,
            passwordVerifier: verifier,
            historyStore: .inMemory,
            preferences: persisted,
            persist: { persisted = $0 },
            clock: { clock.now() }
        )
        controller2.activate()
        await waitForStart(controller2)
        #expect(controller2.isEnabled)
        #expect(controller2.deadline == nil)
        #expect(controller2.currentSession != nil)
        #expect(driver2.isMonitoring)
        controller1.terminate()
        controller2.terminate()
    }

    @Test("关闭状态下收到弹窗回调完全不介入且不写事件")
    func disabledStateIgnoresDialogCallbacks() async {
        let driver = FakeUnattendedAuthDriver()
        let controller = makeReadyController(driver: driver)
        #expect(!controller.isEnabled)

        controller.handleDetectedDialog(
            DetectedAuthDialog(id: "d1", source: "zsh", summary: "zsh 想要进行更改"))
        await settle()

        #expect(driver.approvalCalls.isEmpty)
        #expect(controller.currentSession == nil)
        #expect(controller.history.isEmpty)
    }

    @Test("默认开启四项，按选项处理请求并支持运行中切换与持久化")
    func approvalOptionsRouteCategoriesAndExistingDialogs() async {
        let driver = FakeUnattendedAuthDriver()
        driver.existingDialogs = [
            DetectedAuthDialog(
                id: "existing-admin", source: "终端", summary: "终端想要进行更改",
                category: .systemAdmin, isExisting: true)
        ]
        driver.defaultApprovalResult = .approved(detail: "已提交授权且弹窗已关闭")

        var persisted: [UnattendedAuthPreferences] = []
        let controller = UnattendedAuthController(
            driver: driver,
            passwordStore: InMemoryUnattendedPasswordStore(initialPassword: "Admin#2026"),
            passwordVerifier: MutablePasswordVerifier(expected: "Admin#2026"),
            historyStore: .inMemory,
            preferences: UnattendedAuthPreferences(),
            persist: { persisted.append($0) }
        )
        controller.activate()

        #expect(controller.preferences.optionsSummaryText == "已选 4/5")
        #expect(controller.enable(deadlineChoice: .none))
        await settle()
        #expect(driver.approvalCalls.map(\.id) == ["existing-admin"])
        #expect(controller.currentSession?.events.first?.outcome == .approved)

        driver.emitDialog(
            DetectedAuthDialog(
                id: "privacy-auto", source: "隐私与安全", summary: "正在尝试修改你的系统设置",
                category: .privacySettings))
        await settle()
        driver.emitDialog(
            DetectedAuthDialog(
                id: "permission-auto", source: "ChatGPT.app", summary: "允许“ChatGPT.app”访问提醒事项？",
                category: .appPermissions, hasPasswordField: false))
        await settle()
        driver.emitDialog(
            DetectedAuthDialog(
                id: "passkey-auto", source: "ego lite", summary: "通过“user@example.com”登录。输入密码以解锁。",
                category: .credentialAndAppAuth))
        await settle()
        #expect(
            driver.approvalCalls.map(\.id) == [
                "existing-admin", "privacy-auto", "permission-auto", "passkey-auto",
            ])
        #expect(controller.currentSession?.events.count == 4)
        #expect(controller.currentSession?.events.allSatisfy { $0.outcome == .approved } == true)

        // 2. 运行中逐项关闭对应选项后，仅未勾选类别保留本人确认并释放弹窗追踪
        controller.updatePreferences { $0.approvePrivacySettings = false }
        #expect(controller.preferences.optionsSummaryText == "已选 3/5")
        controller.updatePreferences { $0.approveAppPermissions = false }
        #expect(controller.preferences.optionsSummaryText == "已选 2/5")
        controller.updatePreferences { $0.approveCredentialAndAppAuth = false }
        #expect(controller.preferences.optionsSummaryText == "已选 1/5")
        controller.updatePreferences { $0.approveExistingDialogs = false }
        #expect(controller.preferences.optionsSummaryText == "仅常规管理员")
        #expect(persisted.map(\.optionsSummaryText) == ["已选 4/5", "已选 3/5", "已选 2/5", "已选 1/5", "仅常规管理员"])

        driver.emitDialog(
            DetectedAuthDialog(
                id: "privacy-manual", source: "隐私与安全", summary: "正在尝试修改你的系统设置",
                category: .privacySettings))
        await settle()
        #expect(controller.currentSession?.events.first?.outcome == .leftForUser)
        #expect(controller.currentSession?.events.first?.detail == "隐私与安全请求由本人确认")

        driver.emitDialog(
            DetectedAuthDialog(
                id: "permission-manual", source: "ChatGPT.app", summary: "允许“ChatGPT.app”访问提醒事项？",
                category: .appPermissions, hasPasswordField: false))
        await settle()
        #expect(controller.currentSession?.events.first?.outcome == .leftForUser)
        #expect(controller.currentSession?.events.first?.detail == "软件权限许可请求由本人确认")

        driver.emitDialog(
            DetectedAuthDialog(
                id: "passkey-manual", source: "Safari", summary: "输入密码以使用通行密钥",
                category: .credentialAndAppAuth))
        await settle()
        #expect(controller.currentSession?.events.first?.outcome == .leftForUser)
        #expect(controller.currentSession?.events.first?.detail == "密码与通行密钥请求由本人确认")

        driver.emitDialog(
            DetectedAuthDialog(
                id: "existing-manual", source: "终端", summary: "终端想要进行更改",
                category: .systemAdmin, isExisting: true))
        await settle()
        #expect(controller.currentSession?.events.first?.outcome == .leftForUser)
        #expect(controller.currentSession?.events.first?.detail == "开启前已存在的请求由本人确认")

        driver.emitDialog(
            DetectedAuthDialog(
                id: "explicit-manual", source: "测试", summary: "仅手动确认弹窗",
                manualConfirmationReason: "显式要求本人确认"))
        await settle()
        #expect(controller.currentSession?.events.first?.outcome == .leftForUser)
        #expect(controller.currentSession?.events.first?.detail == "显式要求本人确认")
        #expect(
            driver.releasedDialogIDs == [
                "privacy-manual", "permission-manual", "passkey-manual", "existing-manual", "explicit-manual",
            ])

        // 3. 常规系统管理员弹窗仍照常自动批准
        driver.emitDialog(DetectedAuthDialog(id: "new-auth", source: "brew", summary: "brew 想要安装软件"))
        await settle()
        #expect(driver.approvalCalls.last?.id == "new-auth")
        #expect(controller.currentSession?.events.first?.outcome == .approved)
        controller.disable()
    }

    @Test("开启状态下如实记录已批准、受阻与保留本人确认，绝不伪装为已批准")
    func enabledDialogOutcomesRecordedAccurately() async {
        let clock = MutableTestClock(Self.baseDate)
        let driver = FakeUnattendedAuthDriver()
        let controller = makeReadyController(driver: driver, clock: clock)
        #expect(controller.enable(deadlineChoice: .none))

        let resultsByID: [String: AuthDialogApprovalResult] = [
            "approved": .approved(detail: "已提交授权且弹窗已关闭"),
            "blocked": .blocked(reason: "系统限制自动输入或提交密码，已保留由本人确认"),
            "left": .leftForUser(reason: "未识别到管理员密码输入框，已保留由本人确认"),
        ]
        driver.approveHandler = { id, _ in
            resultsByID[id] ?? .leftForUser(reason: "未知")
        }

        driver.emitDialog(DetectedAuthDialog(id: "approved", source: "zsh", summary: "zsh 想要进行更改"))
        await settle()
        clock.advance(by: 5)
        driver.emitDialog(DetectedAuthDialog(id: "blocked", source: "Installer", summary: "安装器想要安装帮助程序"))
        await settle()
        clock.advance(by: 5)
        driver.emitDialog(
            DetectedAuthDialog(
                id: "left", source: "TouchID", summary: "仅支持触控 ID 验证", isTouchIDOnly: true,
                hasPasswordField: false))
        await settle()

        let events = controller.currentSession?.events ?? []
        #expect(events.count == 3)
        #expect(events[2].outcome == .approved)
        #expect(events[2].detail == "已提交授权且弹窗已关闭")
        #expect(events[1].outcome == .blocked)
        #expect(events[1].outcome != .approved)
        #expect(events[1].detail == "系统限制自动输入或提交密码，已保留由本人确认")
        #expect(events[0].outcome == .leftForUser)
        #expect(events[0].outcome != .approved)
        #expect(events[0].detail == "未识别到管理员密码输入框，已保留由本人确认")
        controller.deactivate()
    }

    @Test("手动关闭后不再介入新弹窗，在途未提交请求不重开或误记批准，已获批操作保留记录")
    func manualDisableStopsFutureDialogsAndHandlesInFlightRequests() async {
        let clock = MutableTestClock(Self.baseDate)
        let driver = FakeUnattendedAuthDriver()
        let controller = makeReadyController(driver: driver, clock: clock)
        #expect(controller.enable(deadlineChoice: .none))

        // 1. 已完成的获批操作
        driver.defaultApprovalResult = .approved(detail: "已提交授权且弹窗已关闭")
        driver.emitDialog(DetectedAuthDialog(id: "done-1", source: "zsh", summary: "zsh 想要进行更改"))
        await settle()
        #expect(controller.currentSession?.events.count == 1)
        #expect(controller.currentSession?.events.first?.outcome == .approved)

        // 2. 在途未提交/被取消的弹窗请求
        var inFlightContinuation: CheckedContinuation<AuthDialogApprovalResult, Never>?
        driver.approveHandler = { _, _ in
            await withCheckedContinuation { continuation in
                inFlightContinuation = continuation
            }
        }
        driver.emitDialog(DetectedAuthDialog(id: "inflight-cancel", source: "brew", summary: "brew 想要安装软件"))
        for _ in 0..<100 where inFlightContinuation == nil { await Task.yield() }
        #expect(inFlightContinuation != nil)

        // 在途期间手动关闭
        controller.disable(reason: .manual)
        #expect(!controller.isEnabled)
        #expect(!driver.isMonitoring)
        #expect(controller.history.count == 1)
        #expect(controller.history[0].events.count == 1)
        #expect(controller.history[0].events[0].outcome == .approved)

        // 在途任务返回未提交结果，不得重开模式也不得误记批准
        inFlightContinuation?.resume(returning: .leftForUser(reason: "模式已关闭，未提交授权"))
        inFlightContinuation = nil
        await settle()
        #expect(!controller.isEnabled)
        #expect(controller.history[0].events.count == 1)
        #expect(controller.history[0].events[0].outcome == .approved)

        // 3. 关闭后新到弹窗不再介入
        let callsBefore = driver.approvalCalls.count
        controller.handleDetectedDialog(DetectedAuthDialog(id: "after-off", source: "zsh", summary: "新弹窗"))
        await settle()
        #expect(driver.approvalCalls.count == callsBefore)
        #expect(controller.history[0].events.count == 1)

        // 4. 在关闭前已经完成提交并返回 .approved 的在途请求保留记录且不重开模式
        #expect(controller.enable(deadlineChoice: .none))
        var committedContinuation: CheckedContinuation<AuthDialogApprovalResult, Never>?
        driver.approveHandler = { _, _ in
            await withCheckedContinuation { continuation in
                committedContinuation = continuation
            }
        }
        driver.emitDialog(DetectedAuthDialog(id: "inflight-approved", source: "pkg", summary: "pkg 想要修改设置"))
        for _ in 0..<100 where committedContinuation == nil { await Task.yield() }
        controller.disable(reason: .manual)
        #expect(!controller.isEnabled)
        #expect(controller.history[0].events.isEmpty)

        committedContinuation?.resume(returning: .approved(detail: "已提交授权且弹窗已关闭"))
        await settle()
        #expect(!controller.isEnabled)
        #expect(controller.history[0].events.count == 1)
        #expect(controller.history[0].events[0].outcome == .approved)
    }

    @Test("密码在弹窗触发前或弹窗拒绝复验时失效均自动关闭并提示更新")
    func passwordInvalidationBeforeDialogAndAfterRejection() async {
        let clock = MutableTestClock(Self.baseDate)
        let driver = FakeUnattendedAuthDriver()
        let verifier = MutablePasswordVerifier(expected: "Pass#1")
        let controller = makeReadyController(
            driver: driver,
            passwordStore: InMemoryUnattendedPasswordStore(initialPassword: "Pass#1"),
            verifier: verifier,
            clock: clock
        )

        // 场景 1：弹窗触发前校验已失效
        #expect(controller.enable(deadlineChoice: .none))
        verifier.setExpected("Pass#2")
        driver.emitDialog(DetectedAuthDialog(id: "pre-invalid", source: "zsh", summary: "zsh 想要进行更改"))
        await settle()

        #expect(driver.approvalCalls.isEmpty)
        #expect(!controller.isEnabled)
        #expect(!driver.isMonitoring)
        #expect(controller.passwordInvalidated)
        #expect(controller.summaryStatusText == "密码已失效")
        #expect(controller.summaryValueText == "需更新")
        #expect(controller.statusBannerMessage?.contains("更新密码") == true)
        #expect(controller.history.first?.stopReason == .passwordInvalid)
        #expect(controller.history.first?.events.first?.outcome == .passwordInvalid)

        // 场景 2：弹窗返回 .passwordRejected 且复验失效
        #expect(controller.savePassword("Pass#2"))
        #expect(!controller.passwordInvalidated)
        #expect(controller.enable(deadlineChoice: .none))
        driver.approveHandler = { _, _ in
            verifier.setExpected("Pass#3")
            return .passwordRejected(reason: "系统提示密码未通过验证")
        }
        driver.emitDialog(DetectedAuthDialog(id: "rejected-invalid", source: "zsh", summary: "zsh 想要修改设置"))
        await settle()

        #expect(!controller.isEnabled)
        #expect(!driver.isMonitoring)
        #expect(controller.passwordInvalidated)
        #expect(controller.statusBannerMessage?.contains("更新密码") == true)
        #expect(controller.history.first?.stopReason == .passwordInvalid)
        #expect(controller.history.first?.events.first?.outcome == .passwordInvalid)

        // 场景 3：弹窗返回 .passwordRejected 但本机口令复验仍有效，不误判密码失效也不伪装批准
        #expect(controller.savePassword("Pass#3"))
        #expect(controller.enable(deadlineChoice: .none))
        driver.approveHandler = { _, _ in .passwordRejected(reason: "系统临时拒绝输入") }
        driver.emitDialog(DetectedAuthDialog(id: "rejected-transient", source: "zsh", summary: "zsh 想要继续"))
        await settle()

        #expect(controller.isEnabled)
        #expect(!controller.passwordInvalidated)
        #expect(controller.currentSession?.events.first?.outcome == .blocked)
        controller.deactivate()
    }

    @Test("更换密码即时生效，删除密码立即停止会话且无法再次开启")
    func changePasswordTakesEffectAndDeletePasswordStopsSession() async {
        let driver = FakeUnattendedAuthDriver()
        let passwordStore = InMemoryUnattendedPasswordStore(initialPassword: "OldPass#1")
        let verifier = MutablePasswordVerifier(expected: "OldPass#1")
        let controller = makeReadyController(driver: driver, passwordStore: passwordStore, verifier: verifier)

        #expect(controller.enable(deadlineChoice: .none))
        driver.emitDialog(DetectedAuthDialog(id: "d1", source: "zsh", summary: "第一次授权"))
        await settle()
        #expect(driver.approvalCalls.map(\.password) == ["OldPass#1"])

        // 更换密码即时生效
        verifier.setExpected("NewPass#2")
        #expect(controller.savePassword("NewPass#2"))
        #expect(controller.isEnabled)
        driver.emitDialog(DetectedAuthDialog(id: "d2", source: "zsh", summary: "第二次授权"))
        await settle()
        #expect(driver.approvalCalls.map(\.password) == ["OldPass#1", "NewPass#2"])

        // 删除密码立即关闭当前会话且无法再次开启
        controller.deletePassword()
        #expect(!controller.hasSavedPassword)
        #expect(!controller.isEnabled)
        #expect(!driver.isMonitoring)
        #expect(controller.history.first?.stopReason == .passwordDeleted)
        #expect(!controller.enable(deadlineChoice: .none))
        #expect(!controller.isEnabled)
        #expect(!driver.isMonitoring)
    }

    @Test("活动记录持久化往返正确，且内存与磁盘 JSON 绝不包含真实密码")
    func historyPersistenceRoundtripAndSecretRedaction() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let historyURL = dir.appending(path: "unattended-auth-history.json")
        let historyStore = UnattendedAuthHistoryStore(url: historyURL)

        let secret = "TopS3cr3t!Admin9482"
        let clock = MutableTestClock(Self.baseDate)
        let driver = FakeUnattendedAuthDriver()
        let passwordStore = InMemoryUnattendedPasswordStore(initialPassword: secret)
        let verifier = MutablePasswordVerifier(expected: secret)
        let controller = makeReadyController(
            driver: driver,
            passwordStore: passwordStore,
            verifier: verifier,
            historyStore: historyStore,
            clock: clock
        )

        #expect(controller.enable(deadlineChoice: .durationMinutes(15)))
        clock.advance(by: 30)
        driver.emitDialog(
            DetectedAuthDialog(
                id: "secret-leak-probe",
                source: "zsh \(secret)",
                summary: "zsh 想要进行更改 \(secret) 请输入密码以允许此操作"
            ))
        await settle()
        clock.advance(by: 10)
        controller.disable(reason: .manual)

        #expect(controller.history.count == 1)
        let event = try #require(controller.history[0].events.first)
        #expect(!event.source.contains(secret))
        #expect(!event.summary.contains(secret))
        #expect(!(event.detail ?? "").contains(secret))

        let rawJSON = try String(contentsOf: historyURL, encoding: .utf8)
        #expect(!rawJSON.contains(secret))

        let reloaded = historyStore.load()
        #expect(reloaded == controller.history)

        // 新建控制器加载历史保持往返一致且默认关闭
        let restarted = UnattendedAuthController(
            driver: FakeUnattendedAuthDriver(),
            passwordStore: passwordStore,
            passwordVerifier: verifier,
            historyStore: historyStore,
            clock: { clock.now() }
        )
        restarted.activate()
        #expect(!restarted.isEnabled)
        #expect(restarted.history == controller.history)
    }

    @Test("模块停用立即停止运行中会话、取消监听并拒绝继续开启")
    func deactivateStopsActiveSessionAndMonitoring() {
        let clock = MutableTestClock(Self.baseDate)
        let driver = FakeUnattendedAuthDriver()
        let controller = makeReadyController(driver: driver, clock: clock)

        #expect(controller.enable(deadlineChoice: .durationMinutes(20)))
        #expect(controller.isEnabled)
        #expect(driver.isMonitoring)

        controller.deactivate()
        #expect(!controller.isEnabled)
        #expect(controller.deadline == nil)
        #expect(!driver.isMonitoring)
        #expect(driver.stopMonitoringCount == 1)
        #expect(controller.history.first?.stopReason == .pluginDisabled)

        #expect(!controller.enable(deadlineChoice: .none))
        #expect(!controller.isEnabled)
        #expect(!driver.isMonitoring)
    }

    @Test("系统授权宿主识别涵盖 macOS 27.3 实测 Bundle ID 与进程名")
    func systemAuthHostMatchingCoversVerifiedHosts() {
        #expect(
            SystemUnattendedAuthDriver.matchesAuthHost(
                bundleIdentifier: "com.apple.SecurityAgent", processNames: ["SecurityAgent"]))
        #expect(
            SystemUnattendedAuthDriver.matchesAuthHost(
                bundleIdentifier: "com.apple.coreservices.uiagent", processNames: []))
        #expect(
            SystemUnattendedAuthDriver.matchesAuthHost(
                bundleIdentifier: "com.apple.CoreServicesUIAgent", processNames: []))
        #expect(
            SystemUnattendedAuthDriver.matchesAuthHost(
                bundleIdentifier: nil, processNames: ["CoreServicesUIAgent"]))
        #expect(
            SystemUnattendedAuthDriver.matchesAuthHost(
                bundleIdentifier: nil, processNames: ["coreautha"]))
        #expect(
            SystemUnattendedAuthDriver.matchesAuthHost(
                bundleIdentifier: "com.apple.LocalAuthentication.UIAgent", processNames: ["coreautha"]))
        #expect(
            !SystemUnattendedAuthDriver.matchesAuthHost(
                bundleIdentifier: "com.apple.finder", processNames: ["Finder"]))
        #expect(
            SystemUnattendedAuthDriver.matchesEmbeddedAuthService(
                bundleIdentifier: "com.apple.LocalAuthenticationRemoteService", processNames: []))
        #expect(
            SystemUnattendedAuthDriver.matchesEmbeddedAuthService(
                bundleIdentifier: "com.apple.AuthenticationServices.Helper", processNames: []))
        #expect(
            SystemUnattendedAuthDriver.matchesEmbeddedAuthService(
                bundleIdentifier: "com.apple.AuthenticationServicesCore.AuthenticationServicesAgent",
                processNames: []))
        #expect(
            SystemUnattendedAuthDriver.matchesEmbeddedAuthService(
                bundleIdentifier: "com.apple.AuthKitUI.AKAuthorizationRemoteViewService", processNames: []))
        #expect(
            !SystemUnattendedAuthDriver.matchesEmbeddedAuthService(
                bundleIdentifier: "com.apple.Safari", processNames: ["Safari"]))
        #expect(
            !SystemUnattendedAuthDriver.matchesEmbeddedAuthService(
                bundleIdentifier: "com.citrolabs.ego.lite", processNames: ["ego lite"]))
        #expect(SystemUnattendedAuthDriver.matchesPrivacyAuthHost(bundleIdentifier: "com.apple.systempreferences"))
        #expect(
            SystemUnattendedAuthDriver.matchesPrivacyAuthHost(
                bundleIdentifier: "com.apple.settings.PrivacySecurity.extension"))
        #expect(!SystemUnattendedAuthDriver.matchesPrivacyAuthHost(bundleIdentifier: "com.apple.finder"))
        #expect(
            SystemUnattendedAuthDriver.matchesAppPermissionHost(
                bundleIdentifier: "com.apple.UserNotificationCenter", processNames: []))
        #expect(
            SystemUnattendedAuthDriver.matchesAppPermissionHost(
                bundleIdentifier: "com.apple.tcc.AuthorizationPromptService", processNames: []))
        #expect(
            SystemUnattendedAuthDriver.matchesAppPermissionHost(
                bundleIdentifier: nil, processNames: ["UserNotificationCenter"]))
        #expect(
            !SystemUnattendedAuthDriver.matchesAppPermissionHost(
                bundleIdentifier: "com.apple.finder", processNames: ["Finder"]))
        #expect(!SystemUnattendedAuthDriver.isVerifiedAppleProcess(pid: -1))
        #expect(!SystemUnattendedAuthDriver.isVerifiedAppleProcess(pid: 0))
        #expect(!SystemUnattendedAuthDriver.isVerifiedAppleProcess(pid: getpid()))
    }

    @Test("不同弹窗可以有相同文案，同一弹窗或同一输入框的重复回调仅处理一次")
    func dialogIdentityIgnoresPromptText() {
        // AX 应用代理仅用作稳定、可比较的 CF 对象，测试不访问对应进程的界面。
        let firstWindow = AXUIElementCreateApplication(101)
        let secondWindow = AXUIElementCreateApplication(102)
        let firstControl = AXUIElementCreateApplication(103)
        let secondControl = AXUIElementCreateApplication(104)
        let first = SystemUnattendedAuthDriver.DialogIdentity(window: firstWindow, control: firstControl)
        #expect(first.matches(.init(window: AXUIElementCreateApplication(101), control: nil)))
        #expect(first.matches(.init(window: secondWindow, control: AXUIElementCreateApplication(103))))
        #expect(!first.matches(.init(window: secondWindow, control: secondControl)))
        #expect(!first.matches(.init(window: secondWindow, control: nil)))
        #expect(!first.matches(.init(window: firstWindow, control: secondControl, usesSharedWindow: true)))
    }

    @Test("完全磁盘访问和文件与文件夹解锁提示均识别为隐私与安全授权")
    func privacySettingsUnlockPrompt() {
        #expect(
            UnattendedAuthAX.matchesPrivacySettingsAuthorization(texts: [
                "Remove “python3.11” from Full Disk Access? “隐私与安全”正在尝试解锁系统设置。"
            ]))
        #expect(
            UnattendedAuthAX.matchesPrivacySettingsAuthorization(texts: [
                "“隐私与安全”正在尝试 change Files & Folders settings。"
            ]))
        #expect(
            UnattendedAuthAX.matchesPrivacySettingsAuthorization(texts: [
                "“隐私与安全”正在尝试change Files & Folders settings。"
            ]))
        #expect(
            UnattendedAuthAX.matchesPrivacySettingsAuthorization(texts: [
                "Privacy & Security is trying to unlock System Settings."
            ]))
        #expect(
            !UnattendedAuthAX.matchesPrivacySettingsAuthorization(texts: [
                "Another pane is trying to unlock System Settings."
            ]))
        #expect(
            !UnattendedAuthAX.matchesPrivacySettingsAuthorization(texts: [
                "输入密码以使用通行密钥。"
            ]))
    }

    @Test("保护审阅只匹配已知系统控件，并独立受保护开关和已有弹窗开关控制")
    func protectionReviewAndOptIn() {
        let reviewItems = [
            "Read, Change, Delete, and Export All Your Data", "View Hidden and Recently Deleted Photos",
            "View History and Browse As You", "Control Your Mac, Apps, and Settings", "Read and Monitor Everything",
        ]
        let buttons = ["Allow System & App Protection Override", "取消"] + reviewItems.map { "OK，\($0)" }
        #expect(UnattendedAuthAX.matchesProtectionDialog(texts: reviewItems, buttonTitles: buttons))
        #expect(!UnattendedAuthAX.matchesProtectionDialog(texts: Array(reviewItems.dropLast()), buttonTitles: buttons))
        #expect(!UnattendedAuthAX.matchesProtectionDialog(texts: reviewItems, buttonTitles: ["Allow", "Cancel"]))
        #expect(
            UnattendedAuthAX.protectionAction(title: "OK，Read and Monitor Everything")
                == .acknowledge("Read and Monitor Everything"))
        #expect(UnattendedAuthAX.protectionAction(title: "OK，Grant administrator access") == nil)
        #expect(
            UnattendedAuthAX.matchesProtectionDialog(
                texts: [
                    "Choose Apps for “Sample.app” to Control",
                    "Your privacy changes if you override system protections.",
                ],
                buttonTitles: ["Override System Protections", "取消", "选取App"]))

        var preferences = UnattendedAuthPreferences(approvePrivacySettings: false, approveExistingDialogs: false)
        #expect(preferences.manualConfirmationReason(for: .systemProtectionOverride, isExisting: false) != nil)
        preferences.approveSystemProtectionOverride = true
        #expect(preferences.manualConfirmationReason(for: .systemProtectionOverride, isExisting: false) == nil)
        #expect(preferences.manualConfirmationReason(for: .systemProtectionOverride, isExisting: true) != nil)
        #expect(preferences.manualConfirmationReason(for: .privacySettings, isExisting: false) != nil)
        #expect(UnattendedAuthPreferences(approveSystemProtectionOverride: true).optionsSummaryText == "全部")
    }

    @Test("保护覆盖默认交回本人，运行中只处理明确开启时的新请求")
    func protectionRequestsRespectLiveSelection() async {
        let driver = FakeUnattendedAuthDriver()
        driver.defaultApprovalResult = .approved(detail: "系统审阅弹窗已关闭")
        let controller = UnattendedAuthController(
            driver: driver,
            passwordStore: InMemoryUnattendedPasswordStore(initialPassword: "sample-password"),
            passwordVerifier: MutablePasswordVerifier(expected: "sample-password"),
            historyStore: .inMemory,
            preferences: UnattendedAuthPreferences()
        )
        controller.activate()
        #expect(controller.enable(deadlineChoice: .none))
        func emit(_ id: String) {
            driver.emitDialog(
                DetectedAuthDialog(
                    id: id, source: "系统与应用保护覆盖", summary: "系统审阅请求",
                    category: .systemProtectionOverride, hasPasswordField: false))
        }

        emit("default-off")
        #expect(controller.currentSession?.events.first?.outcome == .leftForUser)
        controller.updatePreferences { $0.approveSystemProtectionOverride = true }
        emit("turned-off-before-submission")
        controller.updatePreferences { $0.approveSystemProtectionOverride = false }
        await settle()
        #expect(driver.approvalCalls.isEmpty)
        #expect(controller.currentSession?.events.count == 2)

        controller.updatePreferences { $0.approveSystemProtectionOverride = true }
        emit("explicit-opt-in")
        await settle()
        #expect(driver.approvalCalls.map(\.id) == ["explicit-opt-in"])
        #expect(controller.currentSession?.events.first?.outcome == .approved)
    }

    @Test(
        "相机扩展提示与直接录屏请求保留本人确认",
        arguments: [
            (
                ["“Remio Host”想使用新相机扩展", "你可以在“登录项与扩展”中启用此扩展。"],
                ["打开系统设置", "好"],
                "请在系统设置的登录项与扩展中启用相机扩展"
            ),
            (
                ["“Remio Host”正在请求绕过系统无痕浏览窗口选择器，直接访问屏幕和音频。"],
                ["打开系统设置", "允许"],
                "直接访问屏幕与音频需由本人确认"
            ),
            (
                ["Allow Example to bypass the system private window picker and directly access the screen and audio."],
                ["Don’t Allow", "Allow"],
                "直接访问屏幕与音频需由本人确认"
            ),
        ])
    func sensitivePermissionPromptsRemainManual(texts: [String], titles: [String], reason: String) {
        #expect(SystemUnattendedAuthDriver.manualAppPermissionReason(texts: texts, buttonTitles: titles) == reason)
        #expect(!SystemUnattendedAuthDriver.matchesAppPermissionPrompt(texts: texts, buttonTitles: titles))
        #expect(SystemUnattendedAuthDriver.manualAppPermissionReason(texts: ["普通系统提示"], buttonTitles: titles) == nil)
    }

    @Test("软件权限许可弹窗正反文案识别与请求方提取准确")
    func appPermissionPromptMatchingAndRequesterExtraction() {
        #expect(
            SystemUnattendedAuthDriver.matchesAppPermissionPrompt(
                texts: [
                    "允许“ChatGPT.app”访问提醒事项？",
                    "Allow access so that ChatGPT can read and update your reminders when you ask.",
                ],
                buttonTitles: ["不允许", "允许"]
            ))
        #expect(
            SystemUnattendedAuthDriver.matchesAppPermissionPrompt(
                texts: ["“终端”想访问“桌面”文件夹中的文件。"],
                buttonTitles: ["不允许", "好"]
            ))
        #expect(
            SystemUnattendedAuthDriver.matchesAppPermissionPrompt(
                texts: ["允许“PhotosTest”访问照片图库？"],
                buttonTitles: ["不允许", "选择照片", "允许完全访问"]
            ))
        #expect(
            SystemUnattendedAuthDriver.matchesAppPermissionPrompt(
                texts: ["Allow “ChatGPT.app” to access your reminders?"],
                buttonTitles: ["Don’t Allow", "Allow"]
            ))

        // 负向用例：单按钮系统提示、重启确认框与 Gatekeeper 恶意软件拦截弹窗绝不误匹配
        #expect(
            !SystemUnattendedAuthDriver.matchesAppPermissionPrompt(
                texts: ["磁盘未正常推出"],
                buttonTitles: ["好"]
            ))
        #expect(
            !SystemUnattendedAuthDriver.matchesAppPermissionPrompt(
                texts: ["确定要立即重新启动电脑吗？"],
                buttonTitles: ["取消", "重新启动"]
            ))
        #expect(
            !SystemUnattendedAuthDriver.matchesAppPermissionPrompt(
                texts: ["“BadApp.app”包含恶意软件，无法打开。"],
                buttonTitles: ["移到废纸篓", "好"]
            ))
        #expect(
            !SystemUnattendedAuthDriver.matchesAppPermissionPrompt(
                texts: ["“Unknown.app” cannot be verified because it may contain malware."],
                buttonTitles: ["Move to Trash", "OK"]
            ))

        #expect(
            UnattendedAuthSanitizer.extractRequester(
                from: "允许“ChatGPT.app”访问提醒事项？", fallback: "UserNotificationCenter") == "ChatGPT.app")
        #expect(
            UnattendedAuthSanitizer.extractRequester(
                from: "Allow “ChatGPT.app” to access your reminders?", fallback: "UserNotificationCenter")
                == "ChatGPT.app")
        #expect(
            UnattendedAuthSanitizer.extractRequester(
                from: "“终端”想访问“桌面”文件夹中的文件。", fallback: "UserNotificationCenter") == "终端")
    }

    @Test("窗口存在性三态分类对 AX 报错返回未知而不误报已关闭")
    func windowPresenceTriStateClassification() {
        #expect(
            SystemUnattendedAuthDriver.classifyWindowPresence(
                processTerminated: true,
                windowsError: .cannotComplete,
                matchesWindowsOrSheets: false,
                focusedError: .cannotComplete,
                matchesFocused: false,
                mainError: .cannotComplete,
                matchesMain: false) == .absent)
        #expect(
            SystemUnattendedAuthDriver.classifyWindowPresence(
                processTerminated: false,
                windowsError: .success,
                matchesWindowsOrSheets: true,
                focusedError: .noValue,
                matchesFocused: false,
                mainError: .noValue,
                matchesMain: false) == .present)
        #expect(
            SystemUnattendedAuthDriver.classifyWindowPresence(
                processTerminated: false,
                windowsError: .success,
                matchesWindowsOrSheets: false,
                focusedError: .noValue,
                matchesFocused: false,
                mainError: .attributeUnsupported,
                matchesMain: false) == .absent)
        #expect(
            SystemUnattendedAuthDriver.classifyWindowPresence(
                processTerminated: false,
                windowsError: .apiDisabled,
                matchesWindowsOrSheets: false,
                focusedError: .noValue,
                matchesFocused: false,
                mainError: .noValue,
                matchesMain: false) == .unknown)
        #expect(
            SystemUnattendedAuthDriver.classifyWindowPresence(
                processTerminated: false,
                windowsError: .success,
                matchesWindowsOrSheets: false,
                focusedError: .cannotComplete,
                matchesFocused: false,
                mainError: .noValue,
                matchesMain: false) == .unknown)
    }

    @Test("在途批准返回时若已越过截止时间则立即停用且不再写入当前会话")
    func inFlightApprovalCrossingDeadlineStopsCleanly() async {
        let clock = MutableTestClock(Self.baseDate)
        let driver = FakeUnattendedAuthDriver()
        let controller = makeReadyController(driver: driver, clock: clock)
        #expect(controller.enable(deadlineChoice: .durationMinutes(5)))

        var continuation: CheckedContinuation<AuthDialogApprovalResult, Never>?
        driver.approveHandler = { _, _ in
            await withCheckedContinuation { continuation = $0 }
        }
        driver.emitDialog(DetectedAuthDialog(id: "cross-deadline", source: "zsh", summary: "zsh 想要进行更改"))
        for _ in 0..<100 where continuation == nil { await Task.yield() }
        #expect(continuation != nil)

        clock.advance(by: 6 * 60)
        continuation?.resume(returning: .blocked(reason: "超时未提交"))
        continuation = nil
        await settle()

        #expect(!controller.isEnabled)
        #expect(!driver.isMonitoring)
        #expect(controller.history.first?.stopReason == .deadlineReached)
        #expect(controller.history.first?.events.isEmpty == true)
    }

    @Test("密码错误文本识别涵盖中英文无效密码提示")
    func passwordRejectedTextMatchesEnglishInvalidPrompt() {
        #expect(SystemUnattendedAuthDriver.isPasswordRejectedText("对不起，你输入了无效的密码。"))
        #expect(SystemUnattendedAuthDriver.isPasswordRejectedText("Sorry, you entered an invalid password."))
        #expect(SystemUnattendedAuthDriver.isPasswordRejectedText("Password is incorrect, try again."))
        #expect(!SystemUnattendedAuthDriver.isPasswordRejectedText("请输入密码以允许此操作。"))
    }

    @Test("重启、关机或异常退出后自动续用原到期时间，离线到期自动关闭", arguments: [true, false])
    func restartKeepsAbsoluteDeadline(cleanExit: Bool) async throws {
        let clock = MutableTestClock(Self.baseDate)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = PreferencesStore(url: directory.appending(path: "settings.json"))
        let history = UnattendedAuthHistoryStore(url: directory.appending(path: "history.json"))
        func launch() throws -> (UnattendedAuthController, FakeUnattendedAuthDriver) {
            let driver = FakeUnattendedAuthDriver()
            let controller = UnattendedAuthController(
                driver: driver,
                passwordStore: InMemoryUnattendedPasswordStore(initialPassword: "preview"),
                passwordVerifier: FixedPasswordVerifier(), historyStore: history,
                preferences: try settings.load().unattendedAuth,
                persist: { preferences in
                    var next = try settings.load()
                    next.unattendedAuth = preferences
                    try settings.save(next)
                }, clock: { clock.now() })
            controller.activate()
            return (controller, driver)
        }
        let (first, _) = try launch()
        #expect(first.enable(deadlineChoice: .durationMinutes(30)))
        let original = try #require(first.deadline)
        if cleanExit { first.terminate() }
        clock.advance(by: 12 * 60)
        let (second, secondDriver) = try launch()
        await waitForStart(second)
        #expect(second.isEnabled && secondDriver.isMonitoring)
        #expect(secondDriver.startMonitoringCount == 1)
        #expect(second.deadline == original)
        #expect(second.preferredDeadlineChoice == .durationMinutes(30))
        second.terminate()
        clock.advance(by: 18 * 60)
        let (expired, expiredDriver) = try launch()
        await waitForStart(expired)
        #expect(!expired.isEnabled && !expired.isStarting && !expired.hasPendingAutoResume)
        #expect(!expiredDriver.isMonitoring && expiredDriver.startMonitoringCount == 0)
        #expect(expired.statusBannerMessage == "上次授权已到达截止时间。")
        #expect(try settings.load().unattendedAuth.offerRestoreOnLaunch == false)
        first.terminate()
        expired.terminate()
    }

    @Test("退出前刚过截止时按原时刻结案")
    func expiresWhileTerminating() {
        let clock = MutableTestClock(Self.baseDate)
        let controller = UnattendedAuthController(
            driver: FakeUnattendedAuthDriver(),
            passwordStore: InMemoryUnattendedPasswordStore(initialPassword: "preview"),
            passwordVerifier: FixedPasswordVerifier(), historyStore: .inMemory, clock: { clock.now() })
        controller.activate()
        #expect(controller.enable(deadlineChoice: .durationMinutes(1)))
        clock.advance(by: 65)
        controller.terminate()
        #expect(controller.history.first?.stopReason == .deadlineReached)
        #expect(controller.history.first?.endedAt == Self.baseDate.addingTimeInterval(60))
        #expect(controller.preferences.offerRestoreOnLaunch == false)
    }

    @Test("新会话期限写盘失败时停止监听并提示错误")
    func persistenceFailureStopsMonitoring() {
        let driver = FakeUnattendedAuthDriver()
        let controller = UnattendedAuthController(
            driver: driver, passwordStore: InMemoryUnattendedPasswordStore(initialPassword: "preview"),
            passwordVerifier: FixedPasswordVerifier(), historyStore: .inMemory,
            persist: { _ in throw CocoaError(.fileWriteNoPermission) })
        controller.activate()
        #expect(!controller.enable(deadlineChoice: .durationMinutes(30)))
        #expect(!controller.isEnabled && !driver.isMonitoring)
        #expect(controller.errorMessage?.hasPrefix("无法保存选项") == true)
        controller.terminate()
    }

    @Test("重开后恢复已选的截止条件；兼容旧设置并按边界决定是否自动续用")
    func deadlineChoiceSurvivesRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = PreferencesStore(url: directory.appending(path: "settings.json"))
        let history = UnattendedAuthHistoryStore(url: directory.appending(path: "history.json"))
        let store = InMemoryUnattendedPasswordStore(initialPassword: "preview")
        func launch() throws -> (UnattendedAuthController, FakeUnattendedAuthDriver) {
            let driver = FakeUnattendedAuthDriver()
            let controller = UnattendedAuthController(
                driver: driver, passwordStore: store, passwordVerifier: FixedPasswordVerifier(),
                historyStore: history, preferences: try settings.load().unattendedAuth,
                persist: { choice in
                    var next = try settings.load()
                    next.unattendedAuth = choice
                    try settings.save(next)
                })
            controller.activate()
            return (controller, driver)
        }
        let (initial, _) = try launch()
        #expect(initial.preferredDeadlineChoice == .durationMinutes(30))
        for choice: UnattendedAuthDeadlineChoice in [.none, .durationMinutes(47), .specificDate(Self.baseDate)] {
            initial.updatePreferences { $0.deadlineChoice = choice }
            let (next, nextDriver) = try launch()
            await waitForStart(next)
            #expect(next.preferredDeadlineChoice == choice)
            #expect(!next.isEnabled && !next.isStarting && !next.hasPendingAutoResume)
            #expect(!nextDriver.isMonitoring)
            next.terminate()
        }
        // 旧设置（仅有时长、无 lastSessionLimit）无法确认原截止时间，保持关闭不自动恢复。
        var legacyDurationOnly = Preferences()
        legacyDurationOnly.unattendedAuth.offerRestoreOnLaunch = true
        legacyDurationOnly.unattendedAuth.deadlineChoice = .durationMinutes(30)
        try settings.save(legacyDurationOnly)
        let (legacySkipped, legacySkippedDriver) = try launch()
        await waitForStart(legacySkipped)
        #expect(!legacySkipped.isEnabled && !legacySkipped.hasPendingAutoResume && !legacySkippedDriver.isMonitoring)
        legacySkipped.terminate()

        // 升级前旧记录明确显示无期限且因应用退出结束：自动续用无期限会话。
        try settings.save(Preferences())
        try history.save([
            UnattendedAuthSessionRecord(
                startedAt: Self.baseDate, endedAt: Self.baseDate.addingTimeInterval(60),
                deadline: nil, stopReason: .appTerminated)
        ])
        let (migrated, migratedDriver) = try launch()
        await waitForStart(migrated)
        #expect(migrated.preferredDeadlineChoice == .none && migrated.isEnabled && migrated.deadline == nil)
        #expect(migratedDriver.isMonitoring && migratedDriver.startMonitoringCount == 1)

        // 模拟异常退出后重开：不设截止也自动续用。
        let (interrupted, interruptedDriver) = try launch()
        await waitForStart(interrupted)
        #expect(interrupted.isEnabled && interrupted.deadline == nil && interruptedDriver.isMonitoring)

        // 正常退出后重开：自动续用且保留无期限与菜单栏标题。
        migrated.terminate()
        interrupted.terminate()
        let (afterQuit, afterQuitDriver) = try launch()
        await waitForStart(afterQuit)
        #expect(afterQuit.isEnabled && afterQuit.deadline == nil && afterQuit.preferredDeadlineChoice == .none)
        #expect(afterQuit.menuBarTitle == "无人值守" && afterQuitDriver.isMonitoring)

        // 手动关闭后重开：不得自动续用。
        afterQuit.disable()
        let (afterManualOff, afterManualOffDriver) = try launch()
        await waitForStart(afterManualOff)
        #expect(!afterManualOff.isEnabled && !afterManualOff.hasPendingAutoResume)
        #expect(afterManualOff.preferredDeadlineChoice == .none && !afterManualOffDriver.isMonitoring)
        afterManualOff.terminate()
        initial.terminate()
    }

    @Test("主动关闭、保持关闭、到期、密码失效或删除、模块停用后下次启动不得自动恢复")
    func explicitStopOrCredentialLossPreventsAutoResume() async throws {
        enum StopCase: CaseIterable {
            case manual, keepClosed, pluginDisabled, passwordDeleted, passwordInvalid, missingOnLaunch
        }
        for stopCase in StopCase.allCases {
            let clock = MutableTestClock(Self.baseDate)
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let settings = PreferencesStore(url: directory.appending(path: "settings.json"))
            let history = UnattendedAuthHistoryStore(url: directory.appending(path: "history.json"))
            let store = InMemoryUnattendedPasswordStore(initialPassword: "Admin#2026")
            let verifier = MutablePasswordVerifier(expected: "Admin#2026")
            func launch(driver: FakeUnattendedAuthDriver = FakeUnattendedAuthDriver()) throws
                -> (UnattendedAuthController, FakeUnattendedAuthDriver)
            {
                let controller = UnattendedAuthController(
                    driver: driver, passwordStore: store, passwordVerifier: verifier, historyStore: history,
                    preferences: try settings.load().unattendedAuth,
                    persist: { prefs in
                        var next = try settings.load()
                        next.unattendedAuth = prefs
                        try settings.save(next)
                    },
                    clock: { clock.now() })
                controller.activate()
                return (controller, driver)
            }

            let (first, _) = try launch()
            #expect(first.enable(deadlineChoice: .none))
            switch stopCase {
            case .manual:
                first.disable(reason: .manual)
            case .keepClosed:
                first.terminate()
                let blockedDriver = FakeUnattendedAuthDriver()
                blockedDriver.trusted = false
                let (waiting, _) = try launch(driver: blockedDriver)
                #expect(waiting.hasPendingAutoResume)
                waiting.keepSessionClosed()
                #expect(!waiting.hasPendingAutoResume)
                waiting.terminate()
            case .pluginDisabled:
                first.deactivate()
            case .passwordDeleted:
                first.deletePassword()
            case .passwordInvalid:
                first.terminate()
                verifier.setExpected("Changed#2026")
                let (invalidLaunch, invalidDriver) = try launch()
                await waitForStart(invalidLaunch)
                #expect(!invalidLaunch.isEnabled && invalidLaunch.passwordInvalidated)
                #expect(!invalidLaunch.hasPendingAutoResume && !invalidDriver.isMonitoring)
                invalidLaunch.terminate()
                // 即使之后密码恢复一致，之前失效已清掉续用意图，下次启动仍不得自动恢复。
                verifier.setExpected("Admin#2026")
            case .missingOnLaunch:
                first.terminate()
                try store.deletePassword()
                let (missingLaunch, missingDriver) = try launch()
                await waitForStart(missingLaunch)
                #expect(!missingLaunch.isEnabled && !missingLaunch.hasSavedPassword)
                #expect(!missingLaunch.hasPendingAutoResume && !missingDriver.isMonitoring)
                missingLaunch.terminate()
                try store.savePassword("Admin#2026")
            }

            let (next, nextDriver) = try launch()
            await waitForStart(next)
            #expect(!next.isEnabled && !next.isStarting && !next.hasPendingAutoResume)
            #expect(!nextDriver.isMonitoring && nextDriver.startMonitoringCount == 0)
            first.terminate()
            next.terminate()
        }
    }

    @Test("辅助功能、钥匙串、密码核验或监听暂不可用时保留意愿且不自动弹窗授权，就绪后自动续用")
    func transientUnavailabilityPreservesIntentAndRetriesOnNextCheck() async throws {
        let clock = MutableTestClock(Self.baseDate)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = PreferencesStore(url: directory.appending(path: "settings.json"))
        let history = UnattendedAuthHistoryStore(url: directory.appending(path: "history.json"))
        let store = FlakyPasswordStore(password: "Admin#2026")
        let verifier = MutablePasswordVerifier(expected: "Admin#2026")

        func makeController(driver: FakeUnattendedAuthDriver) throws -> UnattendedAuthController {
            UnattendedAuthController(
                driver: driver, passwordStore: store, passwordVerifier: verifier, historyStore: history,
                preferences: try settings.load().unattendedAuth,
                persist: { prefs in
                    var next = try settings.load()
                    next.unattendedAuth = prefs
                    try settings.save(next)
                },
                clock: { clock.now() })
        }

        let first = try makeController(driver: FakeUnattendedAuthDriver())
        first.activate()
        #expect(first.enable(deadlineChoice: .durationMinutes(30)))
        let original = try #require(first.deadline)
        first.terminate()

        clock.advance(by: 5 * 60)
        let driver = FakeUnattendedAuthDriver()
        driver.trusted = false
        let resumed = try makeController(driver: driver)
        resumed.activate()
        await waitForStart(resumed)
        // 1. 辅助功能暂未授权：不自动打开系统授权，保留待恢复意图与状态。
        #expect(!resumed.isEnabled && resumed.hasPendingAutoResume)
        #expect(resumed.summaryStatusText == "等待恢复")
        #expect(driver.requestAccessibilityTrustCount == 0 && driver.openAccessibilitySettingsCount == 0)
        #expect(!driver.isMonitoring)

        // 2. 辅助功能就绪，但钥匙串暂不可读：不清除续用意图。
        driver.trusted = true
        store.setTransientError("钥匙串暂时不可访问")
        resumed.refresh()
        await waitForStart(resumed)
        #expect(!resumed.isEnabled && resumed.hasPendingAutoResume)
        #expect(resumed.errorMessage == "钥匙串暂时不可访问")
        #expect(try settings.load().unattendedAuth.offerRestoreOnLaunch == true)

        // 3. 钥匙串恢复，但 OpenDirectory 核验暂不可用：不清除续用意图。
        store.setTransientError(nil)
        verifier.setUnavailable("目录服务暂不可用")
        resumed.refresh()
        await waitForStart(resumed)
        #expect(!resumed.isEnabled && resumed.hasPendingAutoResume)
        #expect(resumed.errorMessage == "目录服务暂不可用")

        // 4. 核验恢复，但监听启动瞬时失败：不清除续用意图。
        verifier.setExpected("Admin#2026")
        driver.startMonitoringError = CocoaError(.fileReadUnknown)
        resumed.refresh()
        await waitForStart(resumed)
        #expect(!resumed.isEnabled && resumed.hasPendingAutoResume)
        #expect(resumed.errorMessage?.hasPrefix("无法启动授权监听") == true)

        // 5. 条件全部恢复，再次刷新自动续用并保持原绝对截止时刻。
        driver.startMonitoringError = nil
        resumed.refresh()
        await waitForStart(resumed)
        #expect(resumed.isEnabled && !resumed.hasPendingAutoResume && !resumed.isResuming)
        #expect(resumed.deadline == original && resumed.errorMessage == nil)
        #expect(driver.isMonitoring && driver.startMonitoringCount == 1)
        #expect(driver.requestAccessibilityTrustCount == 0 && driver.openAccessibilitySettingsCount == 0)
        resumed.terminate()
    }

    @Test("自动续用并发刷新只启动一次；验证期间可保持关闭、退出保意图或到期自动放弃")
    func autoResumeDeduplicatesAndHandlesInFlightTransitions() async throws {
        final class CountingSlowVerifier: UnattendedAuthPasswordVerifier, @unchecked Sendable {
            private let lock = NSLock()
            private var _calls = 0
            var calls: Int { lock.withLock { _calls } }
            let entered = AsyncStream<Void>.makeStream()
            let finished = AsyncStream<Void>.makeStream()
            let release = DispatchSemaphore(value: 0)
            func verifyPassword(_ password: String) -> UnattendedAuthPasswordVerification {
                lock.withLock { _calls += 1 }
                entered.continuation.yield(())
                defer { finished.continuation.yield(()) }
                guard release.wait(timeout: .now() + 5) == .success else { return .unavailable("等待超时") }
                return .valid
            }
        }

        enum InFlightMode: CaseIterable { case completeWithDuplicateRefreshes, keepClosed, terminate, expireInFlight }
        for mode in InFlightMode.allCases {
            let clock = MutableTestClock(Self.baseDate)
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let settings = PreferencesStore(url: directory.appending(path: "settings.json"))
            let store = InMemoryUnattendedPasswordStore(initialPassword: "preview")
            let original = Self.baseDate.addingTimeInterval(15 * 60)
            var initialPrefs = Preferences()
            initialPrefs.unattendedAuth.offerRestoreOnLaunch = true
            initialPrefs.unattendedAuth.lastSessionLimit = .init(deadline: original)
            initialPrefs.unattendedAuth.deadlineChoice = .durationMinutes(15)
            try settings.save(initialPrefs)

            let verifier = CountingSlowVerifier()
            let driver = FakeUnattendedAuthDriver()
            let controller = UnattendedAuthController(
                driver: driver, passwordStore: store, passwordVerifier: verifier, historyStore: .inMemory,
                preferences: try settings.load().unattendedAuth,
                persist: { prefs in
                    var next = try settings.load()
                    next.unattendedAuth = prefs
                    try settings.save(next)
                },
                clock: { clock.now() })
            controller.activate()
            #expect(controller.isStarting && controller.isResuming && !controller.isEnabled)
            #expect(controller.summaryStatusText == "正在恢复")
            #expect(controller.summaryValueText == "恢复中")

            var entered = verifier.entered.stream.makeAsyncIterator()
            _ = await entered.next()

            // 验证在途时重复刷新和面板显现不得发起第二次验证或重复监听。
            controller.refresh()
            controller.panelDidChangeVisibility(true)
            controller.activate()

            switch mode {
            case .completeWithDuplicateRefreshes:
                verifier.release.signal()
                var finished = verifier.finished.stream.makeAsyncIterator()
                _ = await finished.next()
                await waitForStart(controller)
                controller.refresh()
                #expect(controller.isEnabled && !controller.isResuming && controller.deadline == original)
                #expect(verifier.calls == 1 && driver.startMonitoringCount == 1)
                controller.terminate()
            case .keepClosed:
                controller.keepSessionClosed()
                #expect(!controller.isStarting && !controller.isResuming && !controller.hasPendingAutoResume)
                verifier.release.signal()
                var finished = verifier.finished.stream.makeAsyncIterator()
                _ = await finished.next()
                try await Task.sleep(for: .milliseconds(20))
                #expect(!controller.isEnabled && !driver.isMonitoring && driver.startMonitoringCount == 0)
                #expect(try settings.load().unattendedAuth.offerRestoreOnLaunch == false)
                controller.terminate()
            case .terminate:
                controller.terminate()
                verifier.release.signal()
                var finished = verifier.finished.stream.makeAsyncIterator()
                _ = await finished.next()
                try await Task.sleep(for: .milliseconds(20))
                #expect(!controller.isEnabled && !driver.isMonitoring && driver.startMonitoringCount == 0)
                #expect(try settings.load().unattendedAuth.offerRestoreOnLaunch == true)
                #expect(try settings.load().unattendedAuth.lastSessionLimit?.deadline == original)
            case .expireInFlight:
                clock.advance(by: 16 * 60)
                verifier.release.signal()
                var finished = verifier.finished.stream.makeAsyncIterator()
                _ = await finished.next()
                await waitForStart(controller)
                #expect(!controller.isEnabled && !controller.hasPendingAutoResume)
                #expect(!driver.isMonitoring && driver.startMonitoringCount == 0)
                #expect(controller.statusBannerMessage == "上次授权已到达截止时间。")
                #expect(try settings.load().unattendedAuth.offerRestoreOnLaunch == false)
                controller.terminate()
            }
        }
    }

    @Test("辅助功能暂缺恢复后无需手动 refresh 自动续用，且不触发系统授权弹窗、仅监听一次")
    func autoResumeRecoversFromMissingAccessibilityWithoutRefresh() async throws {
        let clock = MutableTestClock(Self.baseDate)
        let sleeper = VirtualClockSleeper(clock: clock)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = PreferencesStore(url: directory.appending(path: "settings.json"))
        let original = Self.baseDate.addingTimeInterval(30 * 60)
        var initialPrefs = Preferences()
        initialPrefs.unattendedAuth.offerRestoreOnLaunch = true
        initialPrefs.unattendedAuth.lastSessionLimit = .init(deadline: original)
        initialPrefs.unattendedAuth.deadlineChoice = .durationMinutes(30)
        try settings.save(initialPrefs)

        let driver = FakeUnattendedAuthDriver()
        driver.trusted = false
        let controller = UnattendedAuthController(
            driver: driver,
            passwordStore: InMemoryUnattendedPasswordStore(initialPassword: "Admin#2026"),
            passwordVerifier: FixedPasswordVerifier(expected: "Admin#2026"),
            historyStore: .inMemory,
            preferences: try settings.load().unattendedAuth,
            persist: { prefs in
                var next = try settings.load()
                next.unattendedAuth = prefs
                try settings.save(next)
            },
            clock: { clock.now() },
            sleep: { try await sleeper.sleep($0) }
        )

        controller.activate()
        await sleeper.waitUntilScheduled(seconds: 2)
        #expect(!controller.isEnabled && controller.hasPendingAutoResume)
        #expect(driver.requestAccessibilityTrustCount == 0 && driver.openAccessibilitySettingsCount == 0)
        #expect(sleeper.pendingDurationsSeconds.contains(2))
        #expect(sleeper.pendingDurationsSeconds.contains(1800))

        // 授予权限后不调用 refresh，仅推进 2 秒退避窗口即自动续用。
        driver.trusted = true
        await sleeper.advance(bySeconds: 2)
        await waitForStart(controller)

        #expect(controller.isEnabled && !controller.hasPendingAutoResume && !controller.isResuming)
        #expect(controller.deadline == original && controller.errorMessage == nil)
        #expect(driver.isMonitoring && driver.startMonitoringCount == 1)
        #expect(driver.requestAccessibilityTrustCount == 0 && driver.openAccessibilitySettingsCount == 0)

        // 开启后继续推进时间，不得重复启动监听或残留退避重试。
        await sleeper.advance(bySeconds: 30)
        #expect(driver.startMonitoringCount == 1)
        controller.terminate()
    }

    @Test("钥匙串与凭据核验暂缺按 2/5/10/30 秒退避并封顶 30 秒，恢复后自动续用且只监听一次")
    func autoResumeBackoffScheduleAndCapWithoutRefresh() async throws {
        let clock = MutableTestClock(Self.baseDate)
        let sleeper = VirtualClockSleeper(clock: clock)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = PreferencesStore(url: directory.appending(path: "settings.json"))
        let original = Self.baseDate.addingTimeInterval(60 * 60)
        var initialPrefs = Preferences()
        initialPrefs.unattendedAuth.offerRestoreOnLaunch = true
        initialPrefs.unattendedAuth.lastSessionLimit = .init(deadline: original)
        initialPrefs.unattendedAuth.deadlineChoice = .durationMinutes(60)
        try settings.save(initialPrefs)

        let store = FlakyPasswordStore(password: "Admin#2026")
        store.setTransientError("钥匙串暂时锁定")
        let verifier = MutablePasswordVerifier(expected: "Admin#2026")
        let driver = FakeUnattendedAuthDriver()
        let controller = UnattendedAuthController(
            driver: driver,
            passwordStore: store,
            passwordVerifier: verifier,
            historyStore: .inMemory,
            preferences: try settings.load().unattendedAuth,
            persist: { prefs in
                var next = try settings.load()
                next.unattendedAuth = prefs
                try settings.save(next)
            },
            clock: { clock.now() },
            sleep: { try await sleeper.sleep($0) }
        )

        controller.activate()
        await waitForStart(controller)
        await sleeper.waitUntilScheduled(seconds: 2)
        // 第 1 次暂缺（钥匙串）-> 2 秒
        #expect(sleeper.recordedDurationsSeconds.filter { $0 < 3600 } == [2])

        // 第 2 次暂缺（切换为核验暂不可用）-> 5 秒
        store.setTransientError(nil)
        verifier.setUnavailable("目录服务暂不可用")
        await sleeper.advance(bySeconds: 2)
        await waitForStart(controller)
        await sleeper.waitUntilScheduled(seconds: 5)
        #expect(sleeper.recordedDurationsSeconds.filter { $0 < 3600 } == [2, 5])

        // 第 3 次暂缺 -> 10 秒
        await sleeper.advance(bySeconds: 5)
        await waitForStart(controller)
        await sleeper.waitUntilScheduled(seconds: 10)
        #expect(sleeper.recordedDurationsSeconds.filter { $0 < 3600 } == [2, 5, 10])

        // 第 4 次暂缺 -> 30 秒
        await sleeper.advance(bySeconds: 10)
        await waitForStart(controller)
        await sleeper.waitUntilScheduled(seconds: 30)
        #expect(sleeper.recordedDurationsSeconds.filter { $0 < 3600 } == [2, 5, 10, 30])

        // 第 5 次暂缺 -> 封顶 30 秒（不退避成高频）
        await sleeper.advance(bySeconds: 30)
        await waitForStart(controller)
        await sleeper.waitUntilScheduled(seconds: 30)
        #expect(sleeper.recordedDurationsSeconds.filter { $0 < 3600 } == [2, 5, 10, 30, 30])
        #expect(!controller.isEnabled && controller.hasPendingAutoResume && driver.startMonitoringCount == 0)

        // 条件恢复后无需 refresh，下一次 30 秒退避自动开启并只监听一次。
        verifier.setExpected("Admin#2026")
        await sleeper.advance(bySeconds: 30)
        await waitForStart(controller)
        #expect(controller.isEnabled && !controller.hasPendingAutoResume)
        #expect(controller.deadline == original && driver.startMonitoringCount == 1)
        controller.terminate()
    }

    @Test("到期、退出、保持关闭、停用、凭据确认失效与锁屏均取消或停止自动续用重试")
    func autoResumeRetryCancelledOnExpiryExitStopInvalidOrLock() async throws {
        // 1. 到期前停止重试，并在原截止时刻结案
        do {
            let clock = MutableTestClock(Self.baseDate)
            let sleeper = VirtualClockSleeper(clock: clock)
            let original = Self.baseDate.addingTimeInterval(12)
            var prefs = UnattendedAuthPreferences()
            prefs.offerRestoreOnLaunch = true
            prefs.lastSessionLimit = .init(deadline: original)
            let driver = FakeUnattendedAuthDriver()
            driver.trusted = false
            let controller = UnattendedAuthController(
                driver: driver,
                passwordStore: InMemoryUnattendedPasswordStore(initialPassword: "Admin#2026"),
                passwordVerifier: FixedPasswordVerifier(expected: "Admin#2026"),
                historyStore: .inMemory,
                preferences: prefs,
                persist: { prefs = $0 },
                clock: { clock.now() },
                sleep: { try await sleeper.sleep($0) }
            )
            controller.activate()
            await sleeper.waitUntilScheduled(seconds: 2)
            // t=2 失败后计划 5 秒（t=7）；t=7 失败后下次 10 秒越过 t=12，不再发起重试。
            await sleeper.advance(bySeconds: 2)
            await sleeper.waitUntilScheduled(seconds: 5)
            await sleeper.advance(bySeconds: 5)
            await settle()
            #expect(sleeper.pendingDurationsSeconds == [12])

            await sleeper.advance(bySeconds: 5)
            await settle()
            #expect(!controller.isEnabled && !controller.hasPendingAutoResume)
            #expect(prefs.offerRestoreOnLaunch == false && sleeper.pendingCount == 0)
            #expect(controller.statusBannerMessage == "上次授权已到达截止时间。")
            controller.terminate()
        }

        // 2. 退出、保持关闭、停用、凭据确认失效均立即取消在途退避任务
        enum CancelTrigger: CaseIterable { case terminate, keepClosed, deactivate, passwordInvalid }
        for trigger in CancelTrigger.allCases {
            let clock = MutableTestClock(Self.baseDate)
            let sleeper = VirtualClockSleeper(clock: clock)
            var prefs = UnattendedAuthPreferences()
            prefs.offerRestoreOnLaunch = true
            prefs.lastSessionLimit = .init(deadline: nil)
            let driver = FakeUnattendedAuthDriver()
            let verifier = MutablePasswordVerifier(unavailableReason: "目录服务暂不可用")
            let controller = UnattendedAuthController(
                driver: driver,
                passwordStore: InMemoryUnattendedPasswordStore(initialPassword: "Admin#2026"),
                passwordVerifier: verifier,
                historyStore: .inMemory,
                preferences: prefs,
                persist: { prefs = $0 },
                clock: { clock.now() },
                sleep: { try await sleeper.sleep($0) }
            )
            controller.activate()
            await waitForStart(controller)
            await sleeper.waitUntilScheduled(seconds: 2)
            #expect(sleeper.pendingCount == 1)

            switch trigger {
            case .terminate:
                controller.terminate()
                await settle()
                #expect(sleeper.pendingCount == 0 && prefs.offerRestoreOnLaunch == true)
            case .keepClosed:
                controller.keepSessionClosed()
                await settle()
                #expect(sleeper.pendingCount == 0 && prefs.offerRestoreOnLaunch == false)
                controller.terminate()
            case .deactivate:
                controller.deactivate()
                await settle()
                #expect(sleeper.pendingCount == 0 && prefs.offerRestoreOnLaunch == false)
            case .passwordInvalid:
                verifier.setExpected("Changed#2026")
                await sleeper.advance(bySeconds: 2)
                await waitForStart(controller)
                await settle()
                #expect(controller.passwordInvalidated && !controller.hasPendingAutoResume)
                #expect(prefs.offerRestoreOnLaunch == false && sleeper.pendingCount == 0)
                controller.terminate()
            }
            #expect(!driver.isMonitoring && driver.startMonitoringCount == 0)
        }

        // 3. 锁屏启动后保留低频锁屏检查（期间不读钥匙串/不核验/不监听），解锁后无需通知或 refresh 最迟 30 秒内自动开启
        do {
            let clock = MutableTestClock(Self.baseDate)
            let sleeper = VirtualClockSleeper(clock: clock)
            let original = Self.baseDate.addingTimeInterval(600)
            var prefs = UnattendedAuthPreferences()
            prefs.offerRestoreOnLaunch = true
            prefs.lastSessionLimit = .init(deadline: original)
            let store = FlakyPasswordStore(password: "Admin#2026")
            let verifier = MutablePasswordVerifier(expected: "Admin#2026")
            let driver = FakeUnattendedAuthDriver()
            driver.locked = true
            let controller = UnattendedAuthController(
                driver: driver,
                passwordStore: store,
                passwordVerifier: verifier,
                historyStore: .inMemory,
                preferences: prefs,
                persist: { prefs = $0 },
                clock: { clock.now() },
                sleep: { try await sleeper.sleep($0) }
            )
            controller.activate()
            await sleeper.waitUntilScheduled(seconds: 2)
            for delay in [2, 5, 10, 30] {
                await sleeper.advance(bySeconds: TimeInterval(delay))
            }
            await sleeper.waitUntilScheduled(seconds: 30)
            #expect(sleeper.recordedDurationsSeconds.filter { $0 < 600 } == [2, 5, 10, 30, 30])
            #expect(!controller.isEnabled && controller.hasPendingAutoResume)
            #expect(store.loadPasswordCount == 0 && verifier.verifyCount == 0 && driver.startMonitoringCount == 0)

            // 解锁但不发送通知、也不调用 refresh：下一次 30 秒检查内自动续用且只监听一次。
            driver.locked = false
            await sleeper.advance(bySeconds: 30)
            await waitForStart(controller)
            #expect(controller.isEnabled && !controller.hasPendingAutoResume)
            #expect(controller.deadline == original)
            #expect(store.loadPasswordCount == 1 && verifier.verifyCount == 1 && driver.startMonitoringCount == 1)
            controller.terminate()
        }

        // 4. 锁屏等待期间若收到解锁通知则立即恢复；若一直锁屏至原截止时刻则取消重试并清理意图
        do {
            let clock = MutableTestClock(Self.baseDate)
            let sleeper = VirtualClockSleeper(clock: clock)
            var prefs = UnattendedAuthPreferences()
            prefs.offerRestoreOnLaunch = true
            prefs.lastSessionLimit = .init(deadline: nil)
            let driver = FakeUnattendedAuthDriver()
            driver.locked = true
            let controller = UnattendedAuthController(
                driver: driver,
                passwordStore: InMemoryUnattendedPasswordStore(initialPassword: "Admin#2026"),
                passwordVerifier: FixedPasswordVerifier(expected: "Admin#2026"),
                historyStore: .inMemory,
                preferences: prefs,
                persist: { prefs = $0 },
                clock: { clock.now() },
                sleep: { try await sleeper.sleep($0) }
            )
            controller.activate()
            await sleeper.waitUntilScheduled(seconds: 2)
            driver.locked = false
            controller.handleScreenLockChanged(false)
            await waitForStart(controller)
            #expect(controller.isEnabled && driver.isMonitoring && driver.startMonitoringCount == 1)
            controller.terminate()
        }
        do {
            let clock = MutableTestClock(Self.baseDate)
            let sleeper = VirtualClockSleeper(clock: clock)
            let original = Self.baseDate.addingTimeInterval(12)
            var prefs = UnattendedAuthPreferences()
            prefs.offerRestoreOnLaunch = true
            prefs.lastSessionLimit = .init(deadline: original)
            let store = FlakyPasswordStore(password: "Admin#2026")
            let driver = FakeUnattendedAuthDriver()
            driver.locked = true
            let controller = UnattendedAuthController(
                driver: driver,
                passwordStore: store,
                passwordVerifier: FixedPasswordVerifier(expected: "Admin#2026"),
                historyStore: .inMemory,
                preferences: prefs,
                persist: { prefs = $0 },
                clock: { clock.now() },
                sleep: { try await sleeper.sleep($0) }
            )
            controller.activate()
            await sleeper.waitUntilScheduled(seconds: 2)
            await sleeper.waitUntilScheduled(seconds: 12)
            await sleeper.advance(bySeconds: 2)
            await sleeper.waitUntilScheduled(seconds: 5)
            await sleeper.advance(bySeconds: 5)
            await settle()
            #expect(sleeper.pendingDurationsSeconds == [12])
            await sleeper.advance(bySeconds: 5)
            await settle()
            #expect(!controller.isEnabled && !controller.hasPendingAutoResume)
            #expect(prefs.offerRestoreOnLaunch == false && sleeper.pendingCount == 0)
            #expect(store.loadPasswordCount == 0 && driver.startMonitoringCount == 0)
            #expect(controller.statusBannerMessage == "上次授权已到达截止时间。")
            controller.terminate()
        }
    }

    @Test("本机凭据慢读期间可取消或退出；迟到结果不能开启会话")
    func cancelPendingStart() async throws {
        final class SlowVerifier: UnattendedAuthPasswordVerifier, @unchecked Sendable {
            let entered = AsyncStream<Void>.makeStream()
            let finished = AsyncStream<Void>.makeStream()
            let release = DispatchSemaphore(value: 0)
            func verifyPassword(_ password: String) -> UnattendedAuthPasswordVerification {
                #expect(!Thread.isMainThread)
                entered.continuation.yield(())
                defer { finished.continuation.yield(()) }
                guard release.wait(timeout: .now() + 5) == .success else { return .unavailable("等待超时") }
                return .valid
            }
        }
        for terminate in [false, true] {
            let verifier = SlowVerifier()
            let driver = FakeUnattendedAuthDriver()
            let controller = UnattendedAuthController(
                driver: driver, passwordStore: InMemoryUnattendedPasswordStore(initialPassword: "preview"),
                passwordVerifier: verifier, historyStore: .inMemory)
            controller.activate()
            controller.requestEnable(deadlineChoice: .none)
            #expect(controller.isStarting && !controller.isEnabled)
            var entered = verifier.entered.stream.makeAsyncIterator()
            _ = await entered.next()
            if terminate { controller.terminate() } else { controller.cancelStart() }
            #expect(!controller.isStarting && !driver.isMonitoring)
            verifier.release.signal()
            var finished = verifier.finished.stream.makeAsyncIterator()
            _ = await finished.next()
            try await Task.sleep(for: .milliseconds(20))
            #expect(!controller.isEnabled && !driver.isMonitoring)
        }
    }

    private func makeReadyController(
        driver: FakeUnattendedAuthDriver,
        passwordStore: InMemoryUnattendedPasswordStore = InMemoryUnattendedPasswordStore(initialPassword: "Admin#2026"),
        verifier: MutablePasswordVerifier = MutablePasswordVerifier(expected: "Admin#2026"),
        historyStore: UnattendedAuthHistoryStore = .inMemory,
        clock: MutableTestClock = MutableTestClock(baseDate),
        sleeper: TestSleeper? = nil
    ) -> UnattendedAuthController {
        let sleepClosure: @Sendable (Duration) async throws -> Void =
            if let sleeper {
                { try await sleeper.sleep($0) }
            } else {
                { try await Task.sleep(for: $0) }
            }
        let controller = UnattendedAuthController(
            driver: driver,
            passwordStore: passwordStore,
            passwordVerifier: verifier,
            historyStore: historyStore,
            clock: { clock.now() },
            sleep: sleepClosure
        )
        controller.activate()
        return controller
    }

    private func settle() async {
        for _ in 0..<30 { await Task.yield() }
    }

    private func waitForStart(_ controller: UnattendedAuthController) async {
        for _ in 0..<500 where controller.isStarting {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

private final class FlakyPasswordStore: UnattendedAuthPasswordStore, @unchecked Sendable {
    private struct Failure: LocalizedError {
        let errorDescription: String?
    }
    private let lock = NSLock()
    private var stored: String?
    private var transientError: String?
    private var _loadPasswordCount = 0

    init(password: String?) {
        stored = password
    }

    var loadPasswordCount: Int {
        lock.withLock { _loadPasswordCount }
    }

    func setTransientError(_ message: String?) {
        lock.withLock { transientError = message }
    }

    func hasPassword() -> Bool {
        lock.withLock { transientError == nil && stored != nil }
    }

    func loadPassword() throws -> String? {
        try lock.withLock {
            _loadPasswordCount += 1
            if let transientError { throw Failure(errorDescription: transientError) }
            return stored
        }
    }

    func savePassword(_ password: String) throws {
        lock.withLock { stored = password }
    }

    func deletePassword() throws {
        lock.withLock { stored = nil }
    }
}

private final class MutableTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ initial: Date) {
        self.current = initial
    }

    func now() -> Date {
        lock.withLock { current }
    }

    func advance(by interval: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(interval) }
    }
}

private final class VirtualClockSleeper: @unchecked Sendable {
    private struct Waiter {
        let wakeAt: Date
        let durationSeconds: Int
        let continuation: CheckedContinuation<Void, any Error>
    }

    private let lock = NSLock()
    private let clock: MutableTestClock
    private var waiters: [UUID: Waiter] = [:]
    private var recorded: [Int] = []

    init(clock: MutableTestClock) {
        self.clock = clock
    }

    var pendingCount: Int {
        lock.withLock { waiters.count }
    }

    var pendingDurationsSeconds: [Int] {
        lock.withLock { waiters.values.map(\.durationSeconds).sorted() }
    }

    var recordedDurationsSeconds: [Int] {
        lock.withLock { recorded }
    }

    func sleep(_ duration: Duration) async throws {
        let components = duration.components
        let secondsDouble = Double(components.seconds) + Double(components.attoseconds) / 1e18
        let secondsInt = Int(secondsDouble.rounded())
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let shouldCancel = lock.withLock { () -> Bool in
                    if Task.isCancelled { return true }
                    recorded.append(secondsInt)
                    waiters[id] = Waiter(
                        wakeAt: clock.now().addingTimeInterval(secondsDouble),
                        durationSeconds: secondsInt,
                        continuation: continuation
                    )
                    return false
                }
                if shouldCancel {
                    continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            let waiter = lock.withLock { waiters.removeValue(forKey: id) }
            waiter?.continuation.resume(throwing: CancellationError())
        }
    }

    @MainActor
    func waitUntilScheduled(seconds: Int) async {
        for _ in 0..<400 {
            if lock.withLock({ waiters.values.contains(where: { $0.durationSeconds == seconds }) }) {
                return
            }
            await Task.yield()
        }
    }

    @MainActor
    func advance(bySeconds seconds: TimeInterval) async {
        clock.advance(by: seconds)
        let now = clock.now()
        let due = lock.withLock { () -> [CheckedContinuation<Void, any Error>] in
            let expiredIDs = waiters.compactMap { $0.value.wakeAt <= now ? $0.key : nil }
            return expiredIDs.compactMap { waiters.removeValue(forKey: $0)?.continuation }
        }
        for continuation in due {
            continuation.resume()
        }
        for _ in 0..<60 { await Task.yield() }
    }
}

private final class TestSleeper: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: CheckedContinuation<Void, any Error>] = [:]

    func sleep(_ duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let shouldCancel = lock.withLock { () -> Bool in
                    if Task.isCancelled { return true }
                    continuations[id] = continuation
                    return false
                }
                if shouldCancel {
                    continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            let continuation = lock.withLock { continuations.removeValue(forKey: id) }
            continuation?.resume(throwing: CancellationError())
        }
    }

    @MainActor
    func tick() async {
        for _ in 0..<200 {
            if lock.withLock({ !continuations.isEmpty }) { break }
            await Task.yield()
        }
        let pending = lock.withLock { () -> [CheckedContinuation<Void, any Error>] in
            let values = Array(continuations.values)
            continuations.removeAll()
            return values
        }
        for continuation in pending {
            continuation.resume()
        }
        for _ in 0..<50 { await Task.yield() }
    }
}

private final class MutablePasswordVerifier: UnattendedAuthPasswordVerifier, @unchecked Sendable {
    private let lock = NSLock()
    private var expected: String?
    private var unavailableReason: String?
    private var _verifyCount = 0

    init(expected: String? = nil, unavailableReason: String? = nil) {
        self.expected = expected
        self.unavailableReason = unavailableReason
    }

    var verifyCount: Int {
        lock.withLock { _verifyCount }
    }

    func setExpected(_ value: String?) {
        lock.withLock {
            expected = value
            unavailableReason = nil
        }
    }

    func setUnavailable(_ reason: String) {
        lock.withLock { unavailableReason = reason }
    }

    func verifyPassword(_ password: String) -> UnattendedAuthPasswordVerification {
        lock.withLock {
            _verifyCount += 1
            if let unavailableReason { return .unavailable(unavailableReason) }
            guard !password.isEmpty else { return .invalid }
            guard let expected else { return .valid }
            return password == expected ? .valid : .invalid
        }
    }
}

@MainActor
private final class FakeUnattendedAuthDriver: UnattendedAuthSystemDriver {
    struct ApprovalCall: Equatable {
        let id: String
        let password: String
    }

    let isPreview = false
    var trusted = true
    var locked = false
    var isMonitoring = false
    var startMonitoringCount = 0
    var stopMonitoringCount = 0
    var requestAccessibilityTrustCount = 0
    var openAccessibilitySettingsCount = 0
    var startMonitoringError: (any Error)?
    var existingDialogChecks = 0
    var existingDialogs: [DetectedAuthDialog] = []
    var approvalCalls: [ApprovalCall] = []
    var releasedDialogIDs: [String] = []

    private var onDialog: (@MainActor (DetectedAuthDialog) -> Void)?
    private var onScreenLockChanged: (@MainActor (Bool) -> Void)?
    private var onWake: (@MainActor () -> Void)?

    var approveHandler: (@MainActor (String, String) async -> AuthDialogApprovalResult)?
    var defaultApprovalResult: AuthDialogApprovalResult = .approved(detail: "已提交授权且弹窗已关闭")

    func isAccessibilityTrusted() -> Bool { trusted }
    func requestAccessibilityTrust() {
        requestAccessibilityTrustCount += 1
        trusted = true
    }
    func openAccessibilitySettings() {
        openAccessibilitySettingsCount += 1
    }
    func isScreenCurrentlyLocked() -> Bool { locked }

    func startMonitoring(
        onDialog: @escaping @MainActor (DetectedAuthDialog) -> Void,
        onScreenLockChanged: @escaping @MainActor (Bool) -> Void,
        onWake: @escaping @MainActor () -> Void
    ) throws {
        if let startMonitoringError { throw startMonitoringError }
        isMonitoring = true
        startMonitoringCount += 1
        self.onDialog = onDialog
        self.onScreenLockChanged = onScreenLockChanged
        self.onWake = onWake
    }

    func checkExistingDialogs() {
        existingDialogChecks += 1
        for dialog in existingDialogs { onDialog?(dialog) }
    }

    func stopMonitoring() {
        isMonitoring = false
        stopMonitoringCount += 1
        onDialog = nil
        onScreenLockChanged = nil
        onWake = nil
    }

    func releaseDialog(id: String) {
        releasedDialogIDs.append(id)
    }

    func approveDialog(id: String, password: String) async -> AuthDialogApprovalResult {
        approvalCalls.append(ApprovalCall(id: id, password: password))
        if let approveHandler {
            return await approveHandler(id, password)
        }
        return defaultApprovalResult
    }

    func emitDialog(_ dialog: DetectedAuthDialog) {
        onDialog?(dialog)
    }

    func emitScreenLockChanged(_ newLocked: Bool) {
        locked = newLocked
        onScreenLockChanged?(newLocked)
    }

    func emitWake() {
        onWake?()
    }
}

@Test("Apple Watch 管理员请求仅接受明确并列的密码选项")
func appleWatchPasswordChoices() {
    for prompt in [
        "使用 Apple Watch 批准或输入密码以继续使用“sfltool”。",
        "使用Apple Watch批准或输入你的密码", "使用 Apple Watch 核准或輸入密碼",
        "Use your Apple Watch to approve or enter your password to continue.",
        "Approve with Apple Watch or enter your password.",
    ] {
        #expect(UnattendedAuthAX.watchChoice([prompt]) == .passwordOffered)
    }
    #expect(UnattendedAuthAX.watchChoice(["使用 Apple Watch", "批准或输入密码"]) == .passwordOffered)
    for prompt in ["使用 Apple Watch 批准", "Double-click your Apple Watch side button", "Apple Watch 无法使用"] {
        #expect(UnattendedAuthAX.watchChoice([prompt]) == .manual)
    }
    #expect(UnattendedAuthAX.watchChoice(["输入密码以继续。"]) == .ordinary)
    #expect(UnattendedAuthAX.watchChoice(["使用触控 ID 或输入密码"]) == .ordinary)
}

@MainActor
@Test("Apple Watch 并列弹窗等待按钮就绪，不重复输入和提交，结果取自实际关闭复核")
func appleWatchPasswordWaitsForReadiness() async {
    var writes = 0
    var presses = 0
    var checks = 0
    let result = await SystemUnattendedAuthDriver.performWatchPasswordChoice(
        validate: { nil },
        writeOnce: {
            writes += 1
            return true
        },
        buttonReady: {
            checks += 1
            return checks == 3
        },
        pressOnce: {
            presses += 1
            return true
        },
        verify: { .blocked(reason: "仍在等待本人确认") }, wait: { _ in })
    #expect(checks == 3 && writes == 1 && presses == 1)
    #expect(result == .blocked(reason: "仍在等待本人确认"))
}

@MainActor
@Test("Apple Watch 已处理、窗口变化、按钮未启用或取消时不触发提交", arguments: [0, 1, 2, 3])
func appleWatchPasswordStopsSafely(_ scenario: Int) async {
    var writes = 0
    var waits = 0
    let result = await SystemUnattendedAuthDriver.performWatchPasswordChoice(
        validate: {
            if scenario == 0 { return .leftForUser(reason: "手表已处理") }
            if scenario == 1 && writes == 1 { return .leftForUser(reason: "窗口已更换") }
            return nil
        },
        writeOnce: {
            writes += 1
            return true
        },
        buttonReady: { scenario != 2 },
        pressOnce: {
            Issue.record("不能提交")
            return false
        },
        verify: {
            Issue.record("不能记为批准")
            return .approved(detail: nil)
        },
        wait: { _ in
            waits += 1
            if scenario == 3 { throw CancellationError() }
        })
    #expect(writes == (scenario == 0 || scenario == 3 ? 0 : 1))
    #expect(waits == [1, 2, 9, 1][scenario])
    guard case .leftForUser = result else {
        Issue.record("未提交的窗口只能记为交回本人")
        return
    }
}
