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
    private var sampling: Task<Void, Never>?
    private var closing: Task<Void, Never>?
    private var panel: NSPanel?
    private var sampled: MissionControlThumbnail?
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
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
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
        sampling = Task { [weak self] in
            while !Task.isCancelled {
                let active = self?.samplePointer() == true
                try? await Task.sleep(for: .milliseconds(active ? 75 : 280))
            }
        }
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
        // 系统重新排列缩略图时，连续两次位置一致才重新展示。
        if sampled != tile {
            clearBadge()
            sampled = tile
            retryAfter = .distantPast
        } else if let tile, visible == nil, Date() >= retryAfter {
            if windows.closeButton(for: tile) != nil {
                let badge = panel ?? MissionControlCloseBadge()
                panel = badge
                let rect = tile.buttonFrame
                badge.setFrameTopLeftPoint(
                    CGPoint(x: rect.minX, y: CGDisplayBounds(CGMainDisplayID()).height - rect.minY))
                badge.orderFrontRegardless()
                visible = tile
            } else {
                retryAfter = Date().addingTimeInterval(0.5)
            }
        }
        return tile != nil
    }

    func consume(_ type: CGEventType, at point: CGPoint, clickCount: Int64) -> Bool {
        switch type {
        case .leftMouseDown:
            pressed = nil
            suppressMouseUp = false
            if clickCount > 1, let lastClick, hypot(point.x - lastClick.x, point.y - lastClick.y) < 6,
                windows.thumbnail(at: point) != nil
            {
                suppressMouseUp = true
                return true
            }
            guard let visible, visible.buttonContains(point), windows.thumbnail(at: point) == visible else {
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
            guard clickCount == 1, visible == target, target.buttonContains(point) else { return true }
            clearBadge()
            lastClick = point
            closing = Task { [weak self] in
                guard !Task.isCancelled, let self, self.windows.thumbnail(at: point) == target,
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
        if visible != nil { panel?.orderOut(nil) }
        visible = nil
        sampled = nil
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
        resetGesture()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        port = nil
        source = nil
        panel = nil
    }
}
