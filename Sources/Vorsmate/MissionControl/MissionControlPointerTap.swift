// [INPUT]: Quartz 鼠标事件、当前关闭按钮位置及主线程回调。
// [OUTPUT]: 配对鼠标按下、拖动与松手，只派发确认过的关闭按钮点按。
// [POS]: 调度中心鼠标输入线程，窗口查询与 AppKit 留在主线程。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
// 全局回调只读取已显示的按钮并配对鼠标事件。窗口查询和 AppKit 不进入输入线程。
import CoreGraphics
import Foundation
import os

struct MissionControlPress: Sendable {
    let target: MissionControlThumbnail
    let point: CGPoint
}

struct MissionControlClickState: Sendable {
    var badge: MissionControlThumbnail?
    var ignoreRepeatAt: CGPoint?
    private var pressed: MissionControlThumbnail?
    private var ownsPress = false

    mutating func consume(_ type: CGEventType, at point: CGPoint, clicks: Int64) -> (Bool, MissionControlPress?) {
        switch type {
        case .leftMouseDown:
            if clicks == 1 { ignoreRepeatAt = nil }
            pressed = badge.flatMap { $0.buttonContains(point) ? $0 : nil }
            let repeated =
                clicks > 1
                && ignoreRepeatAt.map { hypot(point.x - $0.x, point.y - $0.y) < 6 } == true
            ownsPress = pressed != nil || repeated
            return (ownsPress, nil)
        case .leftMouseDragged:
            return (ownsPress, nil)
        case .leftMouseUp:
            defer {
                pressed = nil
                ownsPress = false
            }
            guard ownsPress else { return (false, nil) }
            guard clicks == 1, let pressed, pressed.representsSameWindow(as: badge),
                pressed.buttonContains(point), badge?.buttonContains(point) == true
            else { return (true, nil) }
            ignoreRepeatAt = point
            return (true, MissionControlPress(target: pressed, point: point))
        default:
            return (false, nil)
        }
    }
}

final class MissionControlPointerTap {
    private let worker: Worker

    init?(
        state: OSAllocatedUnfairLock<MissionControlClickState>, moved: DispatchSourceUserDataAdd,
        close: @escaping @Sendable (MissionControlPress) -> Void,
        reset: @escaping @Sendable () -> Void
    ) {
        worker = Worker(state: state, moved: moved, close: close, reset: reset)
        guard worker.start() else { return nil }
    }

    deinit { worker.stop() }

    private final class Worker: @unchecked Sendable {
        let state: OSAllocatedUnfairLock<MissionControlClickState>
        let moved: DispatchSourceUserDataAdd
        let close: @Sendable (MissionControlPress) -> Void
        let reset: @Sendable () -> Void
        private let ready = DispatchSemaphore(value: 0)
        private var loop: CFRunLoop?
        private var port: CFMachPort?

        init(
            state: OSAllocatedUnfairLock<MissionControlClickState>, moved: DispatchSourceUserDataAdd,
            close: @escaping @Sendable (MissionControlPress) -> Void, reset: @escaping @Sendable () -> Void
        ) {
            self.state = state
            self.moved = moved
            self.close = close
            self.reset = reset
        }

        func start() -> Bool {
            let thread = Thread { [self] in
                let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .mouseMoved]
                let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
                guard
                    let tap = CGEvent.tapCreate(
                        tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                        eventsOfInterest: mask,
                        callback: { _, type, event, context in
                            guard let context else { return Unmanaged.passUnretained(event) }
                            let worker = Unmanaged<Worker>.fromOpaque(context).takeUnretainedValue()
                            return worker.handle(type, event) ? nil : Unmanaged.passUnretained(event)
                        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
                    let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
                else {
                    ready.signal()
                    return
                }
                let runLoop = CFRunLoopGetCurrent()!
                CFRunLoopAddSource(runLoop, source, .commonModes)
                CGEvent.tapEnable(tap: tap, enable: true)
                guard CGEvent.tapIsEnabled(tap: tap) else {
                    CFMachPortInvalidate(tap)
                    ready.signal()
                    return
                }
                loop = runLoop
                port = tap
                ready.signal()
                CFRunLoopRun()
                CFMachPortInvalidate(tap)
            }
            thread.name = "Vorsmate.MissionControlInput"
            thread.qualityOfService = .userInteractive
            thread.start()
            ready.wait()
            return port != nil
        }

        func stop() {
            guard let loop, let port else { return }
            CGEvent.tapEnable(tap: port, enable: false)
            CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { CFRunLoopStop(CFRunLoopGetCurrent()) }
            CFRunLoopWakeUp(loop)
        }

        private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                state.withLock { $0 = MissionControlClickState() }
                if let port { CGEvent.tapEnable(tap: port, enable: true) }
                reset()
                return false
            }
            if type == .mouseMoved {
                moved.add(data: 1)
                return false
            }
            let point = event.location
            let clicks = event.getIntegerValueField(.mouseEventClickState)
            let (consumed, press) = state.withLock { $0.consume(type, at: point, clicks: clicks) }
            if let press { close(press) }
            return consumed
        }
    }
}
