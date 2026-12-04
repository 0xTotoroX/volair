// [INPUT]: 模块启停、鼠标左键和调度中心当前命中的缩略图。
// [OUTPUT]: 悬停关闭按钮，以及仅针对同一窗口的原生关闭请求。
// [POS]: 主线程核对窗口与呈现按钮，独立输入线程配对点击。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import ApplicationServices
import Combine
import os

@MainActor
final class MissionControlCloseMonitor: ObservableObject {
    enum Status {
        case inactive, ready, permissionRequired, unavailable
    }

    @Published private(set) var status = Status.inactive
    private let currentPointer: () -> CGPoint?
    private let preview: Bool
    private let windows: any MissionControlWindowActions
    private let permissionGranted: () -> Bool
    private var permissionCheck: Task<Void, Never>?
    private var input = OSAllocatedUnfairLock(initialState: MissionControlClickState())
    private var tap: MissionControlPointerTap?
    private var movement: DispatchSourceUserDataAdd?
    private var generation = 0
    private var sampling: DispatchSourceTimer?
    private var scheduledAt = DispatchTime.distantFuture
    private var lastSample = DispatchTime(uptimeNanoseconds: 0)
    private var overThumbnail = false
    private var panel: MissionControlCloseBadge?
    private var unavailable: MissionControlThumbnail?
    private(set) var visible: MissionControlThumbnail?
    private var lastClick: MissionControlPress?
    private var retrySameWindowAfter = DispatchTime.now()
    private var retryAfter = Date.distantPast
    private var enabled = false

    init(
        preview: Bool, currentPointer: @escaping () -> CGPoint? = { CGEvent(source: nil)?.location },
        permissionGranted: @escaping () -> Bool = { AXIsProcessTrusted() },
        windows: any MissionControlWindowActions = MissionControlWindows()
    ) {
        self.windows = windows
        self.permissionGranted = permissionGranted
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
        guard permissionGranted() else {
            if tap != nil { detach() }
            if status != .permissionRequired { status = .permissionRequired }
            if permissionCheck == nil {
                permissionCheck = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(500))
                        guard !Task.isCancelled, let self, self.enabled else { return }
                        if self.permissionGranted() {
                            self.refresh()
                            return
                        }
                    }
                }
            }
            return
        }
        permissionCheck?.cancel()
        permissionCheck = nil
        guard tap == nil else { return }
        input = OSAllocatedUnfairLock(initialState: MissionControlClickState())
        let session = generation
        let moved = DispatchSource.makeUserDataAddSource(queue: .main)
        moved.setEventHandler { [weak self] in
            guard let self, self.generation == session else { return }
            self.pointerMoved()
        }
        moved.resume()
        tap = MissionControlPointerTap(
            state: input, moved: moved,
            close: { [weak self] press in
                DispatchQueue.main.async {
                    guard let self, self.generation == session else { return }
                    self.close(press)
                }
            },
            reset: { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.generation == session else { return }
                    self.lastClick = nil
                    self.clearBadge()
                }
            })
        guard tap != nil else {
            moved.cancel()
            status = .unavailable
            return
        }
        movement = moved
        status = .ready
        let timer = DispatchSource.makeTimerSource(queue: .main)
        sampling = timer
        timer.setEventHandler { [weak self] in
            guard let self, self.enabled, self.generation == session else { return }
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
            if let tile, hypot(point.x - lastClick.point.x, point.y - lastClick.point.y) < 6,
                !tile.representsSameWindow(as: lastClick.target) || DispatchTime.now() < retrySameWindowAfter
            {
                return true
            }
            input.withLock { $0.ignoreRepeatAt = nil }
            self.lastClick = nil
        }
        guard let tile else {
            clearBadge()
            return false
        }
        if !tile.representsSameWindow(as: visible) || visible?.buttonFrame != tile.buttonFrame {
            if visible != nil { clearBadge() }
            if tile == unavailable, Date() < retryAfter { return true }
            let center = CGPoint(x: tile.buttonFrame.midX, y: tile.buttonFrame.midY)
            guard confirmedHit(tile, at: center), windows.canClose(tile) else {
                unavailable = tile
                retryAfter = Date().addingTimeInterval(0.15)
                return true
            }
            unavailable = nil
            // 调度中心会对已存在的 NSPanel 做位置过渡，哪怕 setFrame 禁用了动画。
            // 直接在目标位置呈现新标记，避免合成器将它从上一个窗口滑过来。
            let badge = MissionControlCloseBadge(at: tile.buttonFrame)
            panel = badge
            input.withLock { $0.badge = tile }
            badge.orderFrontRegardless()
        }
        visible = tile
        return true
    }

    private func pointerMoved() {
        let soonest = lastSample + .milliseconds(overThumbnail ? 12 : 40)
        scheduleSample(at: max(.now(), soonest))
    }

    private func close(_ press: MissionControlPress) {
        guard enabled, !preview, press.target.representsSameWindow(as: visible) else { return }
        clearBadge()
        if confirmedHit(press.target, at: press.point), windows.pressClose(on: press.target) {
            lastClick = press
            retrySameWindowAfter = .now() + .milliseconds(500)
            input.withLock { $0.ignoreRepeatAt = press.point }
        }
        // 拒绝、超时或重排只触发重新取样。绝不自动重发关闭请求。
        scheduleSample(at: .now())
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
        permissionCheck?.cancel()
        permissionCheck = nil
        detach()
        status = .inactive
    }

    private func clearBadge() {
        panel?.orderOut(nil)
        input.withLock { $0.badge = nil }
        panel = nil
        visible = nil
        unavailable = nil
    }

    private func detach() {
        generation &+= 1
        tap = nil
        movement?.cancel()
        movement = nil
        sampling?.cancel()
        sampling = nil
        scheduledAt = .distantFuture
        overThumbnail = false
        lastClick = nil
        input.withLock { $0 = MissionControlClickState() }
        clearBadge()
    }
}
