// [INPUT]: 用户显式开关和 macOS 电源管理断言。
// [OUTPUT]: 当前防锁屏状态与可见的启停失败。
// [POS]: 仅在当前应用会话中保持空闲显示器亮屏；退出或停用时释放。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Combine
import CoreGraphics
import Foundation
import IOKit.pwr_mgt

@MainActor
public final class KeepAwakeController: ObservableObject {
    @Published public private(set) var isEnabled = false
    @Published public private(set) var error: String?

    private let preview: Bool
    private var displayAssertion: IOPMAssertionID = 0
    private var activityAssertion: IOPMAssertionID = 0
    private var activityTask: Task<Void, Never>?

    public init(preview: Bool = false) {
        self.preview = preview
    }

    public func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        if preview {
            isEnabled = enabled
            return
        }
        if enabled {
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Vorsmate Keep Awake" as CFString,
                &displayAssertion
            )
            guard result == kIOReturnSuccess else {
                error = "macOS 未能保持屏幕唤醒（\(result)）"
                return
            }
            error = nil
            isEnabled = true
            renewIdleActivity()
            activityTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    self?.renewIdleActivity()
                }
            }
        } else {
            activityTask?.cancel()
            activityTask = nil
            releaseActivity()
            let result = IOPMAssertionRelease(displayAssertion)
            guard result == kIOReturnSuccess else {
                error = "macOS 未能撤销保持唤醒（\(result)）"
                return
            }
            displayAssertion = 0
            error = nil
            isEnabled = false
        }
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
        error = result == kIOReturnSuccess ? nil : "macOS 未能刷新空闲计时（\(result)）"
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
