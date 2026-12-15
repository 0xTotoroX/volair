// [INPUT]: NSPopover、菜单栏按钮、鼠标位置与本应用的原生菜单跟踪通知。
// [OUTPUT]: 键盘、遥控器、菜单和受保护编辑期间保持面板；编辑结束后等待真实指针移动再恢复悬停收起。
// [POS]: 只管理面板显隐，不停止设备管理或风扇续期；关闭后移除全部观察者。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import OSLog

@MainActor
final class PanelDismissal: NSObject {
    var suspended = false {
        didSet { updateBehavior() }
    }
    var behavior: NSPopover.Behavior {
        suspended || !menus.isEmpty ? .applicationDefined : .transient
    }
    private weak var popover: NSPopover?
    private weak var anchor: NSView?
    private var timer: Timer?
    private var keyboardMonitor: Any?
    private var menus: [ObjectIdentifier: UUID] = [:]
    private var outsideSince: TimeInterval?
    private var lastPointer = NSPoint.zero
    private var keyboardActive = false
    private var editingEndPointer: NSPoint?
    private var pointerEntered = false
    private let logger = Logger(subsystem: "app.vorsmate.mac", category: "Panel")

    func start(popover: NSPopover, anchor: NSView) {
        stop()
        self.popover = popover
        self.anchor = anchor
        updateBehavior()
        lastPointer = NSEvent.mouseLocation
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(menuBegan(_:)), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(
            self, selector: #selector(menuEnded(_:)), name: NSMenu.didEndTrackingNotification, object: nil)
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                self?.navigationActivity()
            }
            return event
        }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPointer() }
        }
        // 菜单结束后由同一个计时器恢复检查。
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        checkPointer()
    }

    var trackingMenu: Bool { !menus.isEmpty }

    func navigationActivity() {
        keyboardActive = true
        lastPointer = NSEvent.mouseLocation
        outsideSince = nil
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        NotificationCenter.default.removeObserver(self)
        if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }
        keyboardMonitor = nil
        menus.removeAll()
        updateBehavior()
        keyboardActive = false
        editingEndPointer = nil
        pointerEntered = false
        popover = nil
        anchor = nil
    }

    func resumeOutsideDismissal() {
        // 后台打开时物理指针可能从未进入面板。结束保持后仍需检测它是否在面板外。
        guard popover?.isShown == true else { return }
        pointerEntered = true
        outsideSince = nil
        editingEndPointer = nil
    }

    func waitForPointerAfterEditing() {
        guard popover?.isShown == true else { return }
        // 编辑区收起会改变窗口大小，静止的指针不能被当作主动移出。
        editingEndPointer = NSEvent.mouseLocation
    }

    @objc private func menuBegan(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu else { return }
        menus[ObjectIdentifier(menu)] = UUID()
        updateBehavior()
    }

    @objc private func menuEnded(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu else { return }
        let id = ObjectIdentifier(menu)
        guard let session = menus[id] else { return }
        // 菜单结束通知可能先于选中动作。回到普通事件循环后再交回弹层的自动关闭。
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.menus[id] == session else { return }
                self.menus.removeValue(forKey: id)
                self.updateBehavior()
            }
        }
    }

    private func updateBehavior() {
        outsideSince = nil
        if let popover, popover.behavior != behavior { popover.behavior = behavior }
    }

    private func checkPointer() {
        guard !suspended, let popover, popover.isShown, let window = popover.contentViewController?.view.window else {
            return
        }
        let pointer = NSEvent.mouseLocation
        if let editingEndPointer, hypot(pointer.x - editingEndPointer.x, pointer.y - editingEndPointer.y) > 2 {
            self.editingEndPointer = nil
        }
        if hypot(pointer.x - lastPointer.x, pointer.y - lastPointer.y) > 2 {
            keyboardActive = false
            lastPointer = pointer
        }
        var regions = [window.frame]
        if let anchor, let anchorWindow = anchor.window {
            regions.append(anchorWindow.convertToScreen(anchor.convert(anchor.bounds, to: nil)))
        }
        let inside = regions.contains { $0.insetBy(dx: -6, dy: -6).contains(pointer) }
        if inside { pointerEntered = true }
        // 键盘或开发入口打开时，鼠标可能从未进入面板；不要抢走键盘操作。
        guard pointerEntered else { return }
        guard !inside, !keyboardActive, editingEndPointer == nil, NSEvent.pressedMouseButtons == 0 else {
            outsideSince = nil
            return
        }
        // 跟踪通知报告根菜单。悬停子菜单或跨过菜单间隙时仍应保留面板。
        guard menus.isEmpty else {
            outsideSince = nil
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if outsideSince == nil { outsideSince = now }
        guard now - (outsideSince ?? now) >= 0.5 else { return }
        logger.info("Pointer left the panel; dismissing")
        stop()
        popover.performClose(nil)
    }
}
