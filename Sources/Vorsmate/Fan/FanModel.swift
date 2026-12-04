// [INPUT]: 可替换风扇驱动、已存档位、保存回调与工作区睡眠 / 唤醒事件。
// [OUTPUT]: 助手就绪后恢复保存档位、睡眠与关机前释放 / 唤醒或失败恢复、安静读数刷新及独立的回读错误与手动处理状态。
// [POS]: 界面与助手的装配；串行请求和代次检查阻止迟到回读与停用后接管。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import Combine
import ServiceManagement
import VorsmateCore
import VorsmateFan

@MainActor
final class FanModel: ObservableObject {
    @Published private(set) var snapshot = FanSnapshot()
    @Published private var operationError: String?
    @Published private var statusReadError: String?
    @Published private(set) var busy = false
    @Published private var helperStatus = SMAppService.Status.notRegistered
    var helperEnabled: Bool { helperStatus == .enabled }
    var needsApproval: Bool { helperStatus == .requiresApproval }
    @Published private(set) var controlConfirmed = true
    private(set) var savedProfiles: [Int: FanProfile]
    let preview: Bool
    let signed = FanServiceIdentity.teamID() != nil
    private let driver: any FanModelDriver
    private let persist: ([Int: FanProfile]) throws -> Void
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private enum RestoreAttempt: Equatable {
        case initial
        case afterDisconnect(checksRemaining: Int)
    }
    private var pendingRestores: [Int: RestoreAttempt] = [:]
    private var operation: Task<Void, Never>?
    private var revision = 0
    private var active = false
    private var sleeping = false
    private var releasingForShutdown = false
    private var panelVisible = false
    private var refreshing = false
    var error: String? { statusReadError ?? operationError }
    var polling: Bool { timer != nil }
    var competingApp: String? { driver.competingApp }

    init(
        preview: Bool, savedProfiles: [Int: FanProfile] = [:],
        driver: (any FanModelDriver)? = nil,
        persist: @escaping ([Int: FanProfile]) throws -> Void = { _ in }
    ) {
        self.preview = preview
        self.savedProfiles = savedProfiles.filter { $0.value.mode != .system }
        self.persist = persist
        self.driver = driver ?? (preview ? PreviewFanModelDriver() : SystemFanModelDriver())
    }
    func reloadSavedProfiles(_ profiles: [Int: FanProfile]) {
        pendingRestores = pendingRestores.filter { savedProfiles[$0.key] == profiles[$0.key] }
        savedProfiles = profiles.filter { $0.value.mode != .system }
    }
    func activate() {
        guard !active else { return }
        active = true
        sleeping = false
        releasingForShutdown = false
        let center = NSWorkspace.shared.notificationCenter
        for (name, sleep) in [(NSWorkspace.willSleepNotification, true), (NSWorkspace.didWakeNotification, false)] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        if sleep { self?.willSleep() } else { self?.didWake() }
                    }
                })
        }
        restoreSavedProfiles()
    }
    func setPanelVisible(_ visible: Bool) {
        panelVisible = visible
        updatePolling()
        if visible { refresh() }
    }
    private func updatePolling() {
        let needed =
            active && !sleeping && !releasingForShutdown
            && (panelVisible || !savedProfiles.isEmpty || !snapshot.profiles.isEmpty)
        if !needed {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let value = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            RunLoop.main.add(value, forMode: .common)
            timer = value
        }
    }
    private func authorization() {
        let status = driver.helperStatus
        if status != helperStatus { helperStatus = status }
    }
    // 所有请求串行：停止的 release 必须晚于在途 configure，新激活必须晚于 release。
    private func enqueue(_ action: @escaping @MainActor () async -> Void) {
        let previous = operation
        operation = Task {
            await previous?.value
            await action()
        }
    }
    func refresh() {
        guard active, !sleeping, !releasingForShutdown, !busy, !refreshing else { return }
        let wasEnabled = helperEnabled
        authorization()
        if !wasEnabled && helperEnabled {
            restoreSavedProfiles()
            return
        }
        if helperEnabled, !pendingRestores.isEmpty {
            continueRestore()
            return
        }
        // 状态读取不占用界面的操作状态；在途读数去重，手动切档仍可排队。
        refreshing = true
        let token = revision
        enqueue { [weak self] in
            guard let self else { return }
            defer {
                self.refreshing = false
                self.updatePolling()
            }
            guard self.active, !self.sleeping, !self.releasingForShutdown, self.revision == token else { return }
            do {
                if self.helperEnabled {
                    let state = try await self.driver.request(FanCommand(action: .status))
                    guard self.revision == token, !self.releasingForShutdown else { return }
                    self.applySnapshot(state)
                    if self.competingApp != nil, !self.snapshot.profiles.isEmpty {
                        let released = try await self.driver.request(FanCommand(action: .release))
                        guard self.revision == token, !self.releasingForShutdown else { return }
                        self.applySnapshot(released)
                        throw FanFailure.competingTool
                    }
                } else {
                    self.snapshot = try self.driver.read()
                }
                self.controlConfirmed = true
                self.statusReadError = nil
                if self.operationError == FanFailure.competingTool.localizedDescription {
                    self.operationError = nil
                }
            } catch {
                guard self.revision == token, !self.releasingForShutdown else { return }
                self.setReadFailure(error)
                self.controlConfirmed = !self.helperEnabled
                self.readLocal()
            }
        }
    }
    private func setReadFailure(_ error: Error) {
        if let failure = error as? FanFailure, case .competingTool = failure {
            operationError = failure.localizedDescription
        } else {
            statusReadError = error.localizedDescription
        }
    }
    private func readLocal() {
        do {
            var reading = try driver.read()
            if helperEnabled {
                reading.profiles = snapshot.profiles
                reading.safetyPause = snapshot.safetyPause
                reading.safetyClearedFixedFanIDs = snapshot.safetyClearedFixedFanIDs
            }
            snapshot = reading
        } catch { self.statusReadError = error.localizedDescription }
    }
    func configure(id: Int, profile: FanProfile) {
        guard active, !sleeping, !releasingForShutdown, !busy else { return }
        authorization()
        guard competingApp == nil else {
            operationError = FanFailure.competingTool.localizedDescription
            return
        }
        guard helperEnabled else {
            operationError = FanFailure.notAuthorized.localizedDescription
            return
        }
        pendingRestores.removeValue(forKey: id)
        let previousSaved = savedProfiles
        var next = savedProfiles
        if profile.mode == .system { next.removeValue(forKey: id) } else { next[id] = profile }
        savedProfiles = next
        revision &+= 1
        let token = revision
        busy = true
        updatePolling()
        enqueue { [weak self] in
            guard let self, self.active, !self.sleeping, !self.releasingForShutdown, self.revision == token else {
                return
            }
            defer {
                if self.revision == token {
                    self.busy = false
                    self.updatePolling()
                }
            }
            do {
                let state = try await self.driver.request(FanCommand(action: .configure, fanID: id, profile: profile))
                guard self.revision == token, !self.releasingForShutdown else { return }
                var persistTarget = next
                for clearedID in state.safetyClearedFixedFanIDs where persistTarget[clearedID]?.mode == .fixed {
                    persistTarget.removeValue(forKey: clearedID)
                }
                self.savedProfiles = persistTarget
                self.snapshot = state
                self.statusReadError = nil
                do {
                    try self.persist(persistTarget)
                    self.controlConfirmed = true
                    self.operationError = nil
                } catch {
                    self.savedProfiles = previousSaved
                    self.operationError = error.localizedDescription
                    let rollbackProfile = previousSaved[id] ?? FanProfile()
                    if let rolledBack = try? await self.driver.request(
                        FanCommand(action: .configure, fanID: id, profile: rollbackProfile)),
                        self.revision == token
                    {
                        self.snapshot = rolledBack
                    }
                    self.controlConfirmed = true
                }
            } catch {
                guard self.revision == token, !self.releasingForShutdown else { return }
                self.savedProfiles = previousSaved
                self.operationError = self.commandErrorMessage(error)
                self.controlConfirmed = false
                if let state = try? await self.driver.request(FanCommand(action: .status)),
                    self.revision == token, !self.releasingForShutdown
                {
                    self.applySnapshot(state)
                    self.controlConfirmed = true
                    self.statusReadError = nil
                }
            }
        }
    }
    private func restoreSavedProfiles() {
        guard active, !sleeping, !releasingForShutdown else { return }
        authorization()
        pendingRestores = savedProfiles.mapValues { _ in .initial }
        continueRestore()
    }

    private func continueRestore() {
        revision &+= 1
        let token = revision
        controlConfirmed = !helperEnabled
        busy = true
        updatePolling()
        enqueue { [weak self] in
            guard let self, self.active, !self.sleeping, !self.releasingForShutdown, self.revision == token else {
                return
            }
            defer {
                if self.revision == token {
                    self.busy = false
                    self.updatePolling()
                }
            }
            do {
                var failures: [String] = []
                var waitingForReply = false
                if self.helperEnabled {
                    // 先等助手完成首次读数；冷启动连接超时时尚未提交调速。
                    let state = try await self.driver.request(FanCommand(action: .status))
                    guard self.revision == token else { return }
                    self.applySnapshot(state)
                    (failures, waitingForReply) = try await self.applyPendingRestores(token: token)
                    guard self.revision == token else { return }
                } else {
                    self.snapshot = try self.driver.read()
                }
                self.controlConfirmed = !waitingForReply
                self.statusReadError = waitingForReply ? FanFailure.connectionTimeout.localizedDescription : nil
                if !failures.isEmpty {
                    self.operationError = failures.joined(separator: "；")
                } else if self.operationError == FanFailure.competingTool.localizedDescription {
                    self.operationError = nil
                }
            } catch {
                guard self.revision == token, !self.releasingForShutdown else { return }
                if case FanFailure.competingTool = error { self.pendingRestores.removeAll() }
                self.setReadFailure(error)
                self.controlConfirmed = false
                self.readLocal()
            }
        }
    }
    private func applyPendingRestores(token: Int) async throws -> (failures: [String], disconnected: Bool) {
        var failures: [String] = []
        var firstAttemptCurves: [Int] = []
        for (id, attempt) in pendingRestores.sorted(by: { $0.key < $1.key }) {
            pendingRestores.removeValue(forKey: id)
            guard let profile = savedProfiles[id] else { continue }
            guard competingApp == nil else { throw FanFailure.competingTool }
            if case .afterDisconnect(let checksRemaining) = attempt {
                if snapshot.profiles[id] == profile {
                    if snapshot.ownedByRequestingConnection == true { continue }
                    // 助手可能仍在清理旧连接。仅等待，不接管已有的控制者。
                    if checksRemaining > 0 {
                        pendingRestores[id] = .afterDisconnect(checksRemaining: checksRemaining - 1)
                    } else {
                        failures.append("风扇 \(id + 1)：当前连接未确认拥有该曲线。")
                    }
                    continue
                }
                guard snapshot.profiles[id] == nil, snapshot.safetyPause == nil,
                    snapshot.message == nil || snapshot.message == FanRuntime.leaseExpiredMessage,
                    snapshot.fans.first(where: { $0.id == id })?.hardwareMode == 0
                else {
                    failures.append("风扇 \(id + 1)：未恢复已保存的曲线，请检查当前控制状态。")
                    continue
                }
            }
            if attempt == .initial, profile.mode == .curve { firstAttemptCurves.append(id) }
            do {
                let state = try await driver.request(FanCommand(action: .configure, fanID: id, profile: profile))
                guard revision == token else { break }
                applySnapshot(state)
            } catch {
                guard revision == token else { break }
                if Self.connectionFailed(error) {
                    // 断连会释放同一连接已接管的其他风扇。仅复查本轮首次提交的曲线。
                    for curveID in firstAttemptCurves {
                        pendingRestores[curveID] = .afterDisconnect(checksRemaining: 5)
                    }
                    for affected in snapshot.profiles.keys.sorted()
                    where affected != id && savedProfiles[affected] != nil && pendingRestores[affected] == nil {
                        failures.append("风扇 \(affected + 1)：连接中断，请重新确认档位。")
                    }
                    if pendingRestores[id] == nil { failures.append("风扇 \(id + 1)：\(commandErrorMessage(error))") }
                    return (failures, true)
                }
                firstAttemptCurves.removeAll { $0 == id }
                failures.append("风扇 \(id + 1)：\(commandErrorMessage(error))")
            }
        }
        return (failures, !pendingRestores.isEmpty)
    }

    private static func connectionFailed(_ error: Error) -> Bool {
        if case FanFailure.connectionTimeout = error { return true }
        let failure = error as NSError
        return failure.domain == NSCocoaErrorDomain
            && (failure.code == NSXPCConnectionInterrupted || failure.code == NSXPCConnectionInvalid)
    }

    private func commandErrorMessage(_ error: Error) -> String {
        if let failure = error as? FanFailure, case .connectionTimeout = failure {
            return "风扇助手未确认此次调速。"
        }
        return error.localizedDescription
    }

    private func applySnapshot(_ state: FanSnapshot) {
        snapshot = state
        let clearedIDs = state.safetyClearedFixedFanIDs.filter { savedProfiles[$0]?.mode == .fixed }
        guard !clearedIDs.isEmpty else { return }
        var updated = savedProfiles
        for id in clearedIDs {
            updated.removeValue(forKey: id)
        }
        savedProfiles = updated
        do {
            try persist(updated)
        } catch {
            self.operationError = error.localizedDescription
        }
    }
    func willSleep() {
        guard active, !sleeping else { return }
        sleeping = true
        release()
        updatePolling()
    }
    func didWake() {
        guard active, sleeping else { return }
        sleeping = false
        restoreSavedProfiles()
    }
    func release() {
        pendingRestores.removeAll()
        revision &+= 1
        let token = revision
        controlConfirmed = driver.helperStatus != .enabled
        busy = false
        enqueue { [weak self] in
            guard let self else { return }
            do {
                if self.driver.helperStatus == .enabled {
                    let state = try await self.driver.request(FanCommand(action: .release))
                    if self.revision == token {
                        self.snapshot = state
                        self.controlConfirmed = true
                        self.statusReadError = nil
                    }
                }
            } catch { if self.revision == token { self.statusReadError = error.localizedDescription } }
            self.driver.invalidate()
        }
    }
    func releaseForShutdown() async throws {
        pendingRestores.removeAll()
        releasingForShutdown = true
        timer?.invalidate()
        timer = nil
        revision &+= 1
        let token = revision
        busy = false
        await operation?.value
        authorization()
        guard helperEnabled else { return }
        let state = try await driver.request(FanCommand(action: .release))
        if revision == token {
            snapshot = state
            controlConfirmed = true
            operationError = nil
            statusReadError = nil
        }
        driver.invalidate()
    }
    func resumeAfterShutdownFailure() {
        releasingForShutdown = false
        guard active && !sleeping else { return }
        restoreSavedProfiles()
    }
    func stop() {
        guard active else { return }
        active = false
        releasingForShutdown = false
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        release()
        updatePolling()
    }
    func installHelper() {
        do {
            try driver.install()
            restoreSavedProfiles()
        } catch { self.operationError = error.localizedDescription }
    }
    func uninstallHelper() {
        guard !preview, !busy else { return }
        revision &+= 1
        let token = revision
        busy = true
        enqueue { [weak self] in
            guard let self else { return }
            defer { if self.revision == token { self.busy = false } }
            do {
                if self.driver.helperStatus == .enabled {
                    _ = try await self.driver.request(FanCommand(action: .release))
                }
                try await self.driver.uninstall()
                self.driver.invalidate()
                self.authorization()
                self.statusReadError = nil
                self.readLocal()
                self.operationError = nil
            } catch { self.operationError = error.localizedDescription }
        }
    }
    // 测试等待模型队列，不调用真实硬件。
    func waitForOperations() async { await operation?.value }
}
