// [INPUT]: 模块启停、鼠标左键和调度中心当前命中的缩略图。
// [OUTPUT]: 悬停关闭按钮，以及仅针对同一窗口的原生关闭请求。
// [POS]: 应用主线程持有事件源和悬浮面板，测试模式仅展示就绪状态。
import AppKit
import ApplicationServices
import Combine

@MainActor
final class MissionControlCloseMonitor: ObservableObject {
    enum Status {
        case inactive, ready, permissionRequired, unavailable
    }

    @Published private(set) var status = Status.inactive
    private let currentPointer: () -> CGPoint?
    private let preview: Bool
    private let windows = MissionControlWindows()
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var sampling: DispatchSourceTimer?
    private var scheduledAt = DispatchTime.distantFuture
    private var lastSample = DispatchTime(uptimeNanoseconds: 0)
    private var overThumbnail = false
    private var closing: Task<Void, Never>?
    private var panel: MissionControlCloseBadge?
    private var unavailable: MissionControlThumbnail?
    private(set) var visible: MissionControlThumbnail?
    private var pressed: MissionControlThumbnail?
    private var suppressMouseUp = false
    private var lastClick: CGPoint?
    private var retryAfter = Date.distantPast
    private var enabled = false

    init(preview: Bool, currentPointer: @escaping () -> CGPoint? = { CGEvent(source: nil)?.location }) {
        self.currentPointer = currentPointer
        self.preview = preview
    }

    func start() {
        enabled = true
        refresh()
    }

    func refresh() {
        guard enabled else { return }
        if preview {
            status = .ready
            return
        }
        guard AXIsProcessTrusted() else {
            detach()
            if status != .permissionRequired { status = .permissionRequired }
            return
        }
        guard port == nil else { return }
        let mask = [CGEventType.leftMouseDown, .leftMouseUp, .mouseMoved].reduce(CGEventMask(0)) {
            $0 | (1 << $1.rawValue)
        }
        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<MissionControlCloseMonitor>.fromOpaque(context).takeUnretainedValue()
                let point = event.location
                let clicks = event.getIntegerValueField(.mouseEventClickState)
                let consumed = MainActor.assumeIsolated {
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        monitor.resetGesture()
                        if let port = monitor.port { CGEvent.tapEnable(tap: port, enable: true) }
                        return false
                    }
                    return monitor.consume(type, at: point, clickCount: clicks)
                }
                return consumed ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            status = .unavailable
            return
        }
        port = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        status = .ready
        let timer = DispatchSource.makeTimerSource(queue: .main)
        sampling = timer
        timer.setEventHandler { [weak self] in
            guard let self, self.enabled else { return }
            self.scheduledAt = .distantFuture
            self.lastSample = .now()
            self.overThumbnail = self.samplePointer()
            // 静止时也跟随调度中心重排；桌面空闲时降低唤醒频率。
            self.scheduleSample(at: .now() + .milliseconds(self.overThumbnail ? 32 : 180))
        }
        scheduleSample(at: .now())
        timer.resume()
    }

    private func scheduleSample(at deadline: DispatchTime) {
        guard let sampling, deadline < scheduledAt else { return }
        scheduledAt = deadline
        sampling.schedule(deadline: deadline, leeway: .milliseconds(1))
    }

    private func samplePointer() -> Bool {
        guard let point = currentPointer() else {
            clearBadge()
            return false
        }
        return sample(at: point)
    }

    @discardableResult
    func sample(at point: CGPoint) -> Bool {
        guard enabled, !preview, status == .ready else { return false }
        let tile = windows.thumbnail(at: point)
        if let lastClick {
            if tile != nil && hypot(point.x - lastClick.x, point.y - lastClick.y) < 6 { return true }
            self.lastClick = nil
        }
        guard let tile else {
            clearBadge()
            return false
        }
        if !tile.representsSameWindow(as: visible) {
            if visible != nil { clearBadge() }
            if tile.representsSameWindow(as: unavailable), Date() < retryAfter { return true }
            guard windows.closeButton(for: tile) != nil else {
                unavailable = tile
                retryAfter = Date().addingTimeInterval(0.15)
                return true
            }
            unavailable = nil
        }
        if visible?.buttonFrame != tile.buttonFrame {
            // 调度中心会对已存在的 NSPanel 做位置过渡，哪怕 setFrame 禁用了动画。
            // 直接在目标位置呈现新标记，避免合成器将它从上一个窗口滑过来。
            panel?.orderOut(nil)
            let badge = MissionControlCloseBadge(at: tile.buttonFrame)
            panel = badge
            badge.orderFrontRegardless()
        }
        visible = tile
        return true
    }

    func consume(_ type: CGEventType, at point: CGPoint, clickCount: Int64) -> Bool {
        switch type {
        case .mouseMoved:
            // 连续移动只唤醒一次，辅助功能查询留到事件回调返回之后。
            let soonest = lastSample + .milliseconds(overThumbnail ? 12 : 40)
            scheduleSample(at: max(.now(), soonest))
            return false
        case .leftMouseDown:
            pressed = nil
            suppressMouseUp = false
            if clickCount > 1, let lastClick, hypot(point.x - lastClick.x, point.y - lastClick.y) < 6,
                windows.thumbnail(at: point) != nil
            {
                suppressMouseUp = true
                return true
            }
            guard let visible, confirmedHit(visible, at: point) else {
                return false
            }
            pressed = visible
            return true
        case .leftMouseUp:
            if suppressMouseUp {
                suppressMouseUp = false
                return true
            }
            guard let target = pressed else { return false }
            pressed = nil
            guard clickCount == 1, target.representsSameWindow(as: visible), target.buttonContains(point) else {
                return true
            }
            clearBadge()
            lastClick = point
            closing = Task { [weak self] in
                guard !Task.isCancelled, let self, self.confirmedHit(target, at: point),
                    let button = self.windows.closeButton(for: target)
                else { return }
                AXUIElementSetMessagingTimeout(button, 0.15)
                _ = AXUIElementPerformAction(button, kAXPressAction as CFString)
            }
            return true
        default:
            return false
        }
    }

    private func confirmedHit(_ target: MissionControlThumbnail, at point: CGPoint) -> Bool {
        guard target.buttonContains(point), let current = windows.thumbnail(at: point) else { return false }
        return current.representsSameWindow(as: target) && current.buttonContains(point)
    }

    func openSettings() {
        guard enabled, !preview else { return }
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func stop() {
        enabled = false
        detach()
        status = .inactive
    }

    private func clearBadge() {
        panel?.orderOut(nil)
        panel = nil
        visible = nil
        unavailable = nil
    }

    private func resetGesture() {
        closing?.cancel()
        closing = nil
        pressed = nil
        suppressMouseUp = false
        lastClick = nil
        clearBadge()
    }

    private func detach() {
        sampling?.cancel()
        sampling = nil
        scheduledAt = .distantFuture
        overThumbnail = false
        resetGesture()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        port = nil
        source = nil
        panel = nil
    }
}
