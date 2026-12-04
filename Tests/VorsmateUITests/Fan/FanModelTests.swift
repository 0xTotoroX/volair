import Combine
// [INPUT]: 纯内存风扇驱动和保存回调，不接触 SMC、系统授权或真实助手。
// [OUTPUT]: 四项选择的旧配置兼容、跨实例恢复、睡眠 / 唤醒、停用竞态与安静轮询回归。
// [POS]: FanModel 的真实生命周期测试；硬件规则另由 FanTests 覆盖。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import ServiceManagement
import Testing
import VorsmateCore
import VorsmateFan

@testable import Vorsmate

@Suite("风扇模型恢复")
@MainActor
struct FanModelTests {
    @Test("四项并列选择保存原有配置格式，均衡与增强能直接切换")
    func parallelChoices() async throws {
        var saved: [Int: FanProfile] = [:]
        let driver = FanMock()
        let model = FanModel(preview: true, driver: driver, persist: { saved = $0 })
        model.activate()
        await model.waitForOperations()
        for choice in [FanControlChoice.custom, .balanced, .enhanced, .automatic] {
            model.configure(id: 0, profile: choice.profile(rpm: 2800))
            await model.waitForOperations()
            let decoded = try JSONDecoder().decode(
                [Int: FanProfile].self, from: JSONEncoder().encode(saved))
            let profile = decoded[0] ?? FanProfile()
            #expect(FanControlChoice(profile: profile) == choice)
            #expect(model.snapshot.profiles == decoded)
            switch choice {
            case .automatic: #expect(decoded.isEmpty)
            case .balanced: #expect(profile == FanCurvePreset.balanced.profile)
            case .enhanced: #expect(profile == FanCurvePreset.cooling.profile)
            case .custom: #expect(profile == FanProfile(mode: .fixed, rpm: 2800))
            }
        }
        model.stop()
        await model.waitForOperations()
        let legacyCurve = FanProfile(mode: .curve, rampStart: 55, fullSpeed: 80)
        var legacySaves = 0
        let restored = FanModel(
            preview: true, savedProfiles: [0: legacyCurve], driver: driver,
            persist: { _ in legacySaves += 1 })
        restored.activate()
        await restored.waitForOperations()
        #expect(FanControlChoice(profile: restored.snapshot.profiles[0] ?? FanProfile()) == .custom)
        #expect(restored.snapshot.profiles[0] == legacyCurve)
        #expect(restored.savedProfiles[0] == legacyCurve)
        #expect(legacySaves == 0)
        restored.stop()
        await restored.waitForOperations()
    }
    @Test(
        "固定和两档增强保存，跨实例与唤醒自动恢复",
        arguments: [
            FanProfile(mode: .fixed, rpm: 2800), FanCurvePreset.balanced.profile, FanCurvePreset.cooling.profile,
        ])
    func restoration(profile: FanProfile) async {
        var saved: [Int: FanProfile] = [:]
        let driver = FanMock()
        let first = FanModel(preview: true, driver: driver, persist: { saved = $0 })
        first.activate()
        await first.waitForOperations()
        first.configure(id: 0, profile: profile)
        await first.waitForOperations()
        #expect(saved == [0: profile])
        first.stop()
        await first.waitForOperations()
        #expect(driver.snapshot.profiles.isEmpty)
        let second = FanModel(preview: true, savedProfiles: saved, driver: driver, persist: { saved = $0 })
        second.activate()
        await second.waitForOperations()
        #expect(second.snapshot.profiles == [0: profile])
        #expect(second.polling)
        second.willSleep()
        await second.waitForOperations()
        #expect(driver.snapshot.profiles.isEmpty)
        #expect(saved == [0: profile])
        #expect(!second.polling)
        second.didWake()
        await second.waitForOperations()
        #expect(driver.snapshot.profiles == [0: profile])
        second.configure(id: 0, profile: FanProfile())
        await second.waitForOperations()
        #expect(saved.isEmpty)
        #expect(!second.polling)
        second.stop()
        await second.waitForOperations()
    }
    @Test("冷启动时先等待助手应答，连接或硬件读数恢复才应用已存档位", arguments: [true, false])
    func coldStart(unavailableReading: Bool) async {
        let driver = FanMock()
        let profile = FanCurvePreset.cooling.profile
        let model = FanModel(preview: true, savedProfiles: [0: profile], driver: driver)
        driver.failStatus = true
        if unavailableReading { driver.statusFailure = .remote("暂时没有读数") }
        model.activate()
        await model.waitForOperations()
        model.refresh()
        await model.waitForOperations()
        #expect(driver.actions == [.status, .status])
        #expect(model.savedProfiles[0] == profile)
        #expect(!model.controlConfirmed)
        driver.failStatus = false
        model.refresh()
        await model.waitForOperations()
        model.refresh()
        await model.waitForOperations()
        #expect(driver.actions.suffix(3) == [.status, .configure, .status])
        #expect(model.controlConfirmed)
        #expect(model.error == nil)
        #expect(model.snapshot.profiles[0] == profile)
        model.stop()
        await model.waitForOperations()
    }

    enum ReconnectScenario: CaseIterable {
        case automatic, alreadyApplied, staleOwner, expiredLease, externalControl, timesOutAgain, fixed
    }

    @Test("恢复请求断连后核对真实档位，曲线最多补试一次", arguments: ReconnectScenario.allCases)
    func interruptedRestore(_ scenario: ReconnectScenario) async {
        let driver = FanMock()
        driver.snapshot.fans = [
            FanReading(id: 0, actualRPM: 1800, targetRPM: 1800, minimumRPM: 1000, maximumRPM: 5000, hardwareMode: 0)
        ]
        driver.configureTimeouts = scenario == .timesOutAgain ? 2 : 1
        let profile = scenario == .fixed ? FanProfile(mode: .fixed) : FanCurvePreset.cooling.profile
        let model = FanModel(preview: true, savedProfiles: [0: profile], driver: driver)
        model.activate()
        await model.waitForOperations()
        #expect(!model.controlConfirmed)
        if scenario == .externalControl { driver.snapshot.fans[0].hardwareMode = 1 }
        if scenario == .alreadyApplied || scenario == .staleOwner {
            driver.snapshot.profiles[0] = profile
            driver.snapshot.ownedByRequestingConnection = scenario == .alreadyApplied
        }
        if scenario == .staleOwner {
            model.refresh()
            await model.waitForOperations()
            #expect(!model.controlConfirmed)
            driver.snapshot.profiles = [:]
        }
        if scenario == .expiredLease { driver.snapshot.message = FanRuntime.leaseExpiredMessage }
        for _ in 0..<3 {
            model.refresh()
            await model.waitForOperations()
        }
        let retried = [.automatic, .timesOutAgain, .staleOwner, .expiredLease].contains(scenario)
        let applied = [.automatic, .alreadyApplied, .staleOwner, .expiredLease].contains(scenario)
        #expect(driver.actions.filter { $0 == .configure }.count == (retried ? 2 : 1))
        #expect(model.snapshot.profiles[0] == (applied ? profile : nil))
        #expect((model.error == nil) == applied)
        model.stop()
        await model.waitForOperations()
    }

    @Test("多风扇恢复中断时，已写入固定转速的风扇提示重新确认")
    func disconnectReleasesOtherFans() async {
        let driver = FanMock()
        driver.timeoutID = 1
        driver.configureTimeouts = 1
        driver.snapshot.fans = [
            FanReading(id: 1, actualRPM: 1800, targetRPM: 1800, minimumRPM: 1000, maximumRPM: 5000, hardwareMode: 0)
        ]
        let model = FanModel(
            preview: true, savedProfiles: [0: FanProfile(mode: .fixed), 1: FanCurvePreset.cooling.profile],
            driver: driver)
        model.activate()
        await model.waitForOperations()
        driver.snapshot.profiles.removeAll()
        model.refresh()
        await model.waitForOperations()
        #expect(model.snapshot.profiles[0] == nil)
        #expect(model.snapshot.profiles[1] == FanCurvePreset.cooling.profile)
        #expect(model.error?.contains("风扇 1") == true)
        model.stop()
        await model.waitForOperations()
    }

    @Test("自动隐藏停轮询，显示立即刷新，停用不受唤醒影响")
    func idle() async {
        let driver = FanMock()
        let model = FanModel(preview: true, driver: driver)
        model.activate()
        await model.waitForOperations()
        #expect(!model.polling)
        let count = driver.actions.count
        model.setPanelVisible(true)
        await model.waitForOperations()
        #expect(model.polling)
        #expect(driver.actions.count > count)
        model.setPanelVisible(false)
        #expect(!model.polling)
        model.stop()
        await model.waitForOperations()
        let stopped = driver.actions.count
        model.didWake()
        model.refresh()
        await model.waitForOperations()
        #expect(driver.actions.count == stopped)
        model.activate()
        await model.waitForOperations()
        model.stop()
        await model.waitForOperations()
    }
    @Test("未授权或有其他工具时不恢复调速", arguments: [true, false])
    func unavailable(competitor: Bool) async {
        let driver = FanMock()
        driver.helperStatus = competitor ? .enabled : .notRegistered
        driver.competingApp = competitor ? "Other Fan App" : nil
        let model = FanModel(preview: false, savedProfiles: [0: FanProfile(mode: .fixed)], driver: driver)
        model.activate()
        await model.waitForOperations()
        #expect(!driver.actions.contains(.configure))
        #expect(model.savedProfiles.count == 1)
        model.stop()
        await model.waitForOperations()
    }
    @Test("配置在途时停用，迟到结果不覆盖状态，释放晚于配置；重新激活仍可恢复")
    func lateConfiguration() async {
        let driver = FanMock()
        let model = FanModel(preview: true, driver: driver)
        model.activate()
        await model.waitForOperations()
        driver.hold = true
        model.configure(id: 0, profile: FanProfile(mode: .fixed))
        for _ in 0..<30 { await Task.yield() }
        model.stop()
        model.activate()
        driver.resume()
        await model.waitForOperations()
        #expect(driver.actions.suffix(4) == [.configure, .release, .status, .configure])
        #expect(model.snapshot.profiles[0]?.mode == .fixed)
        model.stop()
        await model.waitForOperations()
    }
    @Test("一个已保存风扇失效不阻止其他风扇恢复，等待助手时显示待确认")
    func multipleFans() async {
        let driver = FanMock()
        driver.rejectedID = 0
        let saved = [0: FanProfile(mode: .fixed), 1: FanCurvePreset.balanced.profile]
        let model = FanModel(preview: true, savedProfiles: saved, driver: driver)
        model.activate()
        #expect(!model.controlConfirmed)
        await model.waitForOperations()
        #expect(model.snapshot.profiles[1] == saved[1])
        #expect(model.error != nil)
        #expect(model.savedProfiles == saved)
        model.stop()
        await model.waitForOperations()
    }
    @Test("写盘失败回滚内存与硬件档位；命令失败不写盘")
    func persistenceAndCommandFailure() async {
        let driver = FanMock()
        let model = FanModel(preview: true, driver: driver, persist: { _ in throw CocoaError(.fileWriteUnknown) })
        model.activate()
        await model.waitForOperations()
        model.configure(id: 0, profile: FanProfile(mode: .fixed))
        await model.waitForOperations()
        #expect(model.savedProfiles.isEmpty)
        #expect(driver.snapshot.profiles.isEmpty)
        let savedError = model.error
        #expect(savedError != nil)
        driver.failStatus = true
        model.refresh()
        await model.waitForOperations()
        #expect(model.error == FanFailure.connectionTimeout.localizedDescription)
        driver.failStatus = false
        model.refresh()
        await model.waitForOperations()
        #expect(model.controlConfirmed)
        #expect(model.error == savedError)
        model.stop()
        await model.waitForOperations()

        var persistCount = 0
        let rejectingDriver = FanMock()
        rejectingDriver.rejectedID = 0
        let rejectingModel = FanModel(preview: true, driver: rejectingDriver, persist: { _ in persistCount += 1 })
        rejectingModel.activate()
        await rejectingModel.waitForOperations()
        rejectingModel.configure(id: 0, profile: FanProfile(mode: .fixed))
        await rejectingModel.waitForOperations()
        #expect(persistCount == 0)
        #expect(rejectingModel.savedProfiles.isEmpty)
        #expect(rejectingModel.error != nil)
        rejectingModel.stop()
        await rejectingModel.waitForOperations()
    }

    @Test("高温保护清除固定转速后从 savedProfiles 移除并持久化，唤醒不再恢复")
    func safetyClearedFixedFanIsRemovedFromSavedProfiles() async {
        var persisted: [Int: FanProfile] = [
            0: FanProfile(mode: .fixed, rpm: 3200),
            1: FanCurvePreset.balanced.profile,
        ]
        let driver = FanMock()
        let model = FanModel(preview: true, savedProfiles: persisted, driver: driver, persist: { persisted = $0 })
        model.activate()
        await model.waitForOperations()

        driver.snapshot.profiles.removeValue(forKey: 0)
        driver.snapshot.safetyClearedFixedFanIDs = [0]
        driver.snapshot.safetyPause = .systemPressure
        model.refresh()
        await model.waitForOperations()

        #expect(model.savedProfiles[0] == nil)
        #expect(model.savedProfiles[1] == FanCurvePreset.balanced.profile)
        #expect(persisted[0] == nil)
        #expect(persisted[1] == FanCurvePreset.balanced.profile)

        driver.snapshot.safetyClearedFixedFanIDs = []
        driver.snapshot.safetyPause = nil
        model.willSleep()
        await model.waitForOperations()
        model.didWake()
        await model.waitForOperations()
        #expect(driver.snapshot.profiles[0] == nil)
        #expect(driver.snapshot.profiles[1] == FanCurvePreset.balanced.profile)
        model.stop()
        await model.waitForOperations()
    }
    @Test("后台读数刷新不进入操作状态，重复刷新去重且不写配置")
    func quietRefresh() async {
        let driver = FanMock()
        var saves = 0
        let model = FanModel(preview: true, driver: driver, persist: { _ in saves += 1 })
        model.activate()
        await model.waitForOperations()
        var states: [Bool] = []
        let observation = model.$busy.dropFirst().sink { states.append($0) }
        for temperature in [79.0, 80.0, 81.0] {
            driver.snapshot.temperature = temperature
            driver.holdStatus = true
            let previous = driver.actions.count
            model.refresh()
            model.refresh()
            for _ in 0..<30 { await Task.yield() }
            #expect(driver.actions.count == previous + 1)
            #expect(!model.busy)
            #expect(model.controlConfirmed)
            #expect(states.isEmpty)
            driver.resumeStatus()
            await model.waitForOperations()
            #expect(model.snapshot.temperature == temperature)
            #expect(states.isEmpty)
        }
        #expect(saves == 0)
        observation.cancel()
        model.stop()
        await model.waitForOperations()
    }
    @Test("首次和后台回读超时后，助手重新应答即清除提示", arguments: [true, false])
    func clearsExpiredStatusError(onStartup: Bool) async {
        let driver = FanMock()
        let model = FanModel(preview: true, driver: driver)
        driver.failStatus = onStartup
        model.activate()
        await model.waitForOperations()
        if !onStartup {
            driver.failStatus = true
            model.refresh()
            await model.waitForOperations()
        }

        #expect(!model.controlConfirmed)
        #expect(model.error == FanFailure.connectionTimeout.localizedDescription)

        driver.failStatus = false
        model.refresh()
        await model.waitForOperations()
        #expect(model.controlConfirmed)
        #expect(model.error == nil)

        model.stop()
        await model.waitForOperations()
    }

    @Test("状态读取在途仍接受手动切档，旧回读不覆盖新选择")
    func configureDuringRefresh() async {
        let driver = FanMock()
        let model = FanModel(preview: true, savedProfiles: [0: FanCurvePreset.balanced.profile], driver: driver)
        model.activate()
        await model.waitForOperations()
        driver.holdStatus = true
        model.refresh()
        for _ in 0..<30 { await Task.yield() }
        #expect(!model.busy)
        model.configure(id: 0, profile: FanCurvePreset.cooling.profile)
        #expect(model.busy)
        #expect(model.savedProfiles[0] == FanCurvePreset.cooling.profile)
        driver.resumeStatus()
        await model.waitForOperations()
        #expect(driver.actions.suffix(2) == [.status, .configure])
        #expect(model.snapshot.profiles[0] == FanCurvePreset.cooling.profile)
        #expect(!model.busy)
        model.stop()
        await model.waitForOperations()
    }
    @Test("读取中停用与重新激活不会遗留刷新标记或接受迟到状态")
    func stopDuringRefresh() async {
        let driver = FanMock()
        let model = FanModel(preview: true, driver: driver)
        model.activate()
        await model.waitForOperations()
        driver.holdStatus = true
        model.refresh()
        for _ in 0..<30 { await Task.yield() }
        model.stop()
        model.activate()
        driver.resumeStatus()
        await model.waitForOperations()
        let count = driver.actions.count
        model.refresh()
        await model.waitForOperations()
        #expect(driver.actions.count == count + 1)
        #expect(!model.busy)
        model.stop()
        await model.waitForOperations()
    }
    @Test("关机前经自有驱动释放风扇并停止轮询，系统动作失败后可恢复档位")
    func releaseForShutdownAndResume() async throws {
        let driver = FanMock()
        let model = FanModel(
            preview: true, savedProfiles: [0: FanCurvePreset.cooling.profile], driver: driver)
        model.activate()
        model.setPanelVisible(true)
        await model.waitForOperations()
        #expect(model.polling)
        #expect(model.snapshot.profiles[0] == FanCurvePreset.cooling.profile)
        try await model.releaseForShutdown()
        #expect(driver.actions.last == .release)
        #expect(model.snapshot.profiles.isEmpty)
        #expect(!model.polling)
        model.resumeAfterShutdownFailure()
        await model.waitForOperations()
        #expect(model.snapshot.profiles[0] == FanCurvePreset.cooling.profile)
        #expect(model.polling)
        model.stop()
        await model.waitForOperations()
    }

    @Test("在途 refresh 期间触发 releaseForShutdown 时阻止 defer 重启轮询")
    func releaseForShutdownPreventsInFlightRefreshFromRestartingPolling() async throws {
        let driver = FanMock()
        let model = FanModel(
            preview: true, savedProfiles: [0: FanCurvePreset.cooling.profile], driver: driver)
        model.activate()
        model.setPanelVisible(true)
        await model.waitForOperations()
        #expect(model.polling)

        driver.holdStatus = true
        model.refresh()
        for _ in 0..<30 { await Task.yield() }

        let releaseTask = Task { @MainActor in
            try await model.releaseForShutdown()
        }
        for _ in 0..<20 { await Task.yield() }
        driver.resumeStatus()
        try await releaseTask.value

        #expect(!model.polling)
        #expect(driver.actions.last == .release)

        model.resumeAfterShutdownFailure()
        await model.waitForOperations()
        #expect(model.polling)
        model.stop()
        await model.waitForOperations()
    }
}

@MainActor
private final class FanMock: FanModelDriver {
    var helperStatus = SMAppService.Status.enabled
    var competingApp: String?
    var actions: [FanCommand.Action] = []
    var snapshot = FanSnapshot()
    var hold = false
    var holdStatus = false
    var failStatus = false
    var statusFailure = FanFailure.connectionTimeout
    var rejectedID: Int?
    var configureTimeouts = 0
    var timeoutID: Int?
    private var continuation: CheckedContinuation<Void, Never>?
    private var statusContinuation: CheckedContinuation<Void, Never>?
    func read() throws -> FanSnapshot { snapshot }
    func request(_ command: FanCommand) async throws -> FanSnapshot {
        actions.append(command.action)
        if command.action == .status, failStatus { throw statusFailure }
        if command.action == .status, holdStatus {
            let reading = snapshot
            await withCheckedContinuation { statusContinuation = $0 }
            return reading
        }
        if command.action == .configure, hold {
            await withCheckedContinuation { continuation = $0 }
        }
        if command.action == .configure, let id = command.fanID, let profile = command.profile {
            if configureTimeouts > 0, timeoutID == nil || timeoutID == id {
                configureTimeouts -= 1
                throw FanFailure.connectionTimeout
            }
            if rejectedID == id { throw FanFailure.unavailable }
            if profile.mode == .system {
                snapshot.profiles.removeValue(forKey: id)
            } else {
                snapshot.profiles[id] = profile
            }
        }
        if command.action == .release { snapshot.profiles = [:] }
        return snapshot
    }
    func resume() {
        hold = false
        continuation?.resume()
        continuation = nil
    }
    func resumeStatus() {
        holdStatus = false
        statusContinuation?.resume()
        statusContinuation = nil
    }
    func invalidate() {}
    func install() throws {}
    func uninstall() async throws {}
}
