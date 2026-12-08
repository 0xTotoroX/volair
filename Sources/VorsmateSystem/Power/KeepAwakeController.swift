// [INPUT]: 已保存的开关、保存回调、插件生命周期与 macOS 电源管理断言。
// [OUTPUT]: 防锁屏偏好、实际亮屏状态及保存或启停失败。
// [POS]: 启动时恢复已保存的开关；退出或停用时只释放电源请求。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Combine
import CoreGraphics
import Foundation
import IOKit.pwr_mgt

@MainActor
public final class KeepAwakeController: ObservableObject {
    @Published public private(set) var preferredEnabled: Bool
    @Published public private(set) var isEnabled = false
    @Published private var preferenceError: String?
    @Published private var assertionError: String?
    public var error: String? { preferenceError ?? assertionError }

    private let preview: Bool
    private let persist: (Bool) throws -> Void
    private var active = false
    private var displayAssertion: IOPMAssertionID = 0
    private var activityAssertion: IOPMAssertionID = 0
    private var activityTask: Task<Void, Never>?

    public init(
        preview: Bool = false, preferredEnabled: Bool = false, persist: @escaping (Bool) throws -> Void = { _ in }
    ) {
        self.preview = preview
        self.preferredEnabled = preferredEnabled
        self.persist = persist
    }

    public func activate() {
        active = true
        applyPreference()
    }

    public func deactivate() {
        active = false
        applyPreference()
    }

    public func reloadPreference(_ enabled: Bool) {
        preferredEnabled = enabled
        preferenceError = nil
        applyPreference()
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool) -> Bool {
        if enabled != preferredEnabled {
            do {
                try persist(enabled)
            } catch {
                preferenceError = "无法保存防锁屏：\(error.localizedDescription)"
                return false
            }
            preferredEnabled = enabled
        }
        preferenceError = nil
        applyPreference()
        return isEnabled == enabled
    }

    private func applyPreference() {
        let enabled = active && preferredEnabled
        if preview {
            isEnabled = enabled
        } else if enabled {
            startKeepingAwake()
        } else {
            stopKeepingAwake()
        }
    }

    private func startKeepingAwake() {
        if !isEnabled {
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Vorsmate Keep Awake" as CFString,
                &displayAssertion
            )
            guard result == kIOReturnSuccess else {
                assertionError = "macOS 未能保持屏幕唤醒（\(result)）"
                return
            }
            isEnabled = true
        }
        guard activityTask == nil else { return }
        assertionError = nil
        renewIdleActivity()
        activityTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                self?.renewIdleActivity()
            }
        }
    }

    private func stopKeepingAwake() {
        activityTask?.cancel()
        activityTask = nil
        releaseActivity()
        assertionError = nil
        guard isEnabled else { return }
        let result = IOPMAssertionRelease(displayAssertion)
        guard result == kIOReturnSuccess || result == kIOReturnNotFound else {
            assertionError = "macOS 未能撤销保持唤醒（\(result)）"
            return
        }
        displayAssertion = 0
        isEnabled = false
    }

    private func renewIdleActivity() {
        // 已锁屏、登录窗口或切换到其他用户时，停止声明交互活动。
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
            session[kCGSessionOnConsoleKey as String] as? Bool == true,
            session[kCGSessionLoginDoneKey as String] as? Bool == true,
            session["CGSSessionScreenIsLocked"] as? Bool != true
        else {
            releaseActivity()
            return
        }
        let result = IOPMAssertionDeclareUserActivity(
            "Vorsmate Keep Awake" as CFString, kIOPMUserActiveLocal, &activityAssertion)
        assertionError = result == kIOReturnSuccess ? nil : "macOS 未能刷新空闲计时（\(result)）"
    }

    private func releaseActivity() {
        guard activityAssertion != 0 else { return }
        _ = IOPMAssertionRelease(activityAssertion)
        activityAssertion = 0
    }

    deinit {
        activityTask?.cancel()
        if activityAssertion != 0 { _ = IOPMAssertionRelease(activityAssertion) }
        if displayAssertion != 0 { _ = IOPMAssertionRelease(displayAssertion) }
    }
}
