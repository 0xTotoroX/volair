// [INPUT]: AppKit 生命周期、PanelView 按内容与实际视口校准的面板尺寸、AppModel、BrandIcon、PanelDismissal 与 PanelAutomation。
// [OUTPUT]: 原生菜单栏、按屏幕落点独立打开的固定模块、开发实例交接、截图、遥控器和自动化交互保护、按首屏内容定高的独立预览、按需图床、本机命令和只读 JSON 检查。
// [POS]: 可执行入口，.app 由 scripts/build.sh 打包。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import Combine
import SwiftUI
import VorsmateCore
import VorsmateFan

@main
@MainActor
enum VorsmateMain {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "image-host" {
            exit(ImageHostCLI.run(Array(CommandLine.arguments.dropFirst(2))))
        }
        if let status = AppCLI.runIfRequested(CommandLine.arguments.dropFirst()) {
            exit(status)
        }
        if CommandLine.arguments.dropFirst().first == "--development-fan-helper" {
            DevelopmentFanHelper.run()
        }
        if CommandLine.arguments.dropFirst().first == "--development-stop" {
            exit(DevelopmentBuild.stopForReload())
        }
        if CommandLine.arguments.dropFirst().first == "--computer-use-panel" {
            PanelAutomation.send(CommandLine.arguments.dropFirst(2))
            return
        }
        if CommandLine.arguments.contains("--inspect") {
            inspect()
            return
        }
        let app = NSApplication.shared
        let previewOptions = PreviewOptions(arguments: CommandLine.arguments)
        if previewOptions.dark {
            app.appearance = NSAppearance(named: .darkAqua)
        } else if previewOptions.light {
            app.appearance = NSAppearance(named: .aqua)
        }
        let delegate = AppDelegate(previewOptions: previewOptions)
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    private static func inspect() {
        struct Report: Encodable {
            let channels: [String: Snapshot]
            let fans: FanSnapshot?
            let errors: [String: String]
        }
        var channels: [String: Snapshot] = [:]
        var errors: [String: String] = [:]
        for channel in Channel.allCases {
            do { channels[channel.rawValue] = try AppModel.driver(for: channel).read() } catch {
                errors[channel.rawValue] = error.localizedDescription
            }
        }
        var fans: FanSnapshot?
        do { fans = try SMCFanDriver().read() } catch { errors["fans"] = error.localizedDescription }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(Report(channels: channels, fans: fans, errors: errors)) {
            print(String(decoding: data, as: UTF8.self))
        }
        if !errors.isEmpty { exit(1) }
    }
}

@MainActor
private enum DevelopmentBuild {
    static let enabled = Bundle.main.object(forInfoDictionaryKey: "VorsmateDevelopmentBuild") as? Bool == true

    static func stopForReload() -> Int32 {
        guard enabled, CommandLine.arguments.count == 2, let bundleID = Bundle.main.bundleIdentifier else {
            fputs("此命令只用于重载 Volair 开发版。\n", stderr)
            return 2
        }
        let bundlePath = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter {
            !$0.isTerminated && $0.processIdentifier != ownPID
        }
        guard running.allSatisfy({ $0.bundleURL?.resolvingSymlinksInPath().path == bundlePath }) else {
            fputs("请先通过菜单退出正在运行的其他 Volair，再启动开发版。\n", stderr)
            return 1
        }
        guard let instance = running.first else { return 0 }
        guard running.count == 1 else {
            fputs("发现多个开发实例，请先退出后再运行重载。\n", stderr)
            return 1
        }
        _ = instance.terminate()
        let deadline = ProcessInfo.processInfo.systemUptime + 15
        while !instance.isTerminated && ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        guard instance.isTerminated else {
            fputs("开发版尚未退出，已保留当前构建。\n", stderr)
            return 1
        }
        return 0
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let previewOptions: PreviewOptions
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private let strip = MenuBarStrip(frame: .zero)
    private var model: AppModel?
    private var previewWindow: NSWindow?
    private let initialPanelSize = NSSize(width: 386, height: 360)
    private let dismissal = PanelDismissal()
    private var panelEditing = false
    private var capturingPanel = false
    private var defaultStatusFont: NSFont?
    private var statusItemActivity: AnyCancellable?
    private var unattendedFeedback: AnyCancellable?
    private var statusPresentation: StatusPresentation?
    private var statusSymbols: [String: NSImage] = [:]
    private let cli = AppCLI()
    private lazy var panelAutomation = PanelAutomation { [weak self] in
        self?.automationDidChange()
    }

    init(previewOptions: PreviewOptions) {
        self.previewOptions = previewOptions
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let preview = previewOptions.enabled
        if !preview, let bundle = Bundle.main.bundleIdentifier,
            NSRunningApplication.runningApplications(withBundleIdentifier: bundle).count > 1
        {
            NSApp.terminate(nil)
            return
        }
        installStandardMenus()
        let model = AppModel(previewOptions: previewOptions, development: DevelopmentBuild.enabled)
        model.translation.onPrepareScreenshot = { [weak self] includePanel in
            guard let self, self.popover.isShown else { return nil }
            guard includePanel, let window = self.popover.contentViewController?.view.window else {
                self.popover.performClose(nil)
                return nil
            }
            self.capturingPanel = true
            self.updateDismissalBehavior()
            return TranslationModel.PanelCapture(frame: window.frame) { [weak self] captured in
                guard let self, self.capturingPanel else { return }
                self.capturingPanel = false
                self.updateDismissalBehavior()
                if captured { self.popover.performClose(nil) }
            }
        }
        self.model = model
        cli.start(model: model)
        let maximumHeight = min(760, max(320, (NSScreen.main?.visibleFrame.height ?? 800) - 72))
        let view = PanelView(
            model: model, maximumHeight: maximumHeight,
            remoteActivity: { [weak self] in
                guard let self, !self.dismissal.trackingMenu else { return false }
                self.dismissal.navigationActivity()
                return true
            },
            protectInteraction: { [weak self] active in
                guard let self else { return }
                if self.panelEditing && !active && !self.panelAutomation.isActive {
                    self.dismissal.waitForPointerAfterEditing()
                }
                self.panelEditing = active
                self.updateDismissalBehavior()
            },
            onHeightChange: { [weak self] height in self?.resizePanel(to: height) })
        let host = NSHostingController(rootView: view)
        // 面板按可滚动视口定高，宿主不能再按整份活动记录调整弹窗。
        host.sizingOptions = []
        if preview && !previewOptions.popover {
            let window = NSWindow(contentViewController: host)
            window.title = "Volair 预览"
            window.delegate = self
            window.styleMask = [.titled, .closable, .miniaturizable]
            previewWindow = window
            window.setContentSize(initialPanelSize)
            // 预览窗口就绪后才测量内容，避免初始尺寸覆盖已经提交的详情高度。
            model.panelVisible = true
            window.center()
            window.makeKeyAndOrderFront(nil)
            // 打开面板时不自动聚焦第一个按钮；Tab 仍可进入正常键盘导航。
            window.makeFirstResponder(nil)
            model.panelDidShow()
            NSApp.activate(ignoringOtherApps: true)
            if previewOptions.translationWindow {
                model.translation.openPreviewSampleSticker()
            }
            return
        }
        let badge = preview ? "预览" : nil
        item = NSStatusBar.system.statusItem(
            withLength: badge != nil ? NSStatusItem.variableLength : NSStatusItem.squareLength)
        item?.button?.image = BrandIcon.template
        item?.button?.target = self
        item?.button?.action = #selector(statusItemClicked(_:))
        item?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        defaultStatusFont = item?.button?.font
        statusItemActivity = Publishers.MergeMany([
            model.unattendedAuth.objectWillChange, model.shutdown.objectWillChange,
            model.statusFeedback.objectWillChange, model.remote.objectWillChange, model.plugins.objectWillChange,
            model.translation.objectWillChange, model.objectWillChange,
        ])
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.updateStatusItem() }
        unattendedFeedback = model.unattendedAuth.$statusBannerMessage.dropFirst().removeDuplicates().compactMap { $0 }
            .sink { [weak model] message in
                model?.statusFeedback.show(
                    StatusCue(message, symbol: "shield.slash", section: .unattendedAuth, title: "无人值守已关闭"))
            }
        applyPreviewStatus(to: model)
        updateStatusItem()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = host
        popover.contentSize = initialPanelSize
        panelAutomation.start()
        if CommandLine.arguments.contains("--show") { showPanel() }
    }
    private func installStandardMenus() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Volair")
        appMenu.addItem(withTitle: "退出 Volair", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        mainMenu.addItem(appItem)
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        mainMenu.addItem(editItem)
        editItem.submenu = editMenu

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        mainMenu.addItem(windowItem)
        windowItem.submenu = windowMenu
        NSApp.mainMenu = mainMenu
    }
    private func updateDismissalBehavior() {
        dismissal.suspended = capturingPanel || panelEditing || panelAutomation.isActive
    }
    private func automationDidChange() {
        updateDismissalBehavior()
        if panelAutomation.isActive {
            if !popover.isShown { showPanel(makeKey: false) }
        } else {
            dismissal.resumeOutsideDismissal()
        }
    }
    private func resizePanel(to height: CGFloat) {
        let size = NSSize(width: initialPanelSize.width, height: height)
        if let window = previewWindow {
            guard let content = window.contentView, abs(content.bounds.height - height) > 0.5 else { return }
            var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
            frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
            window.setFrame(frame, display: true)
            return
        }
        guard abs(popover.contentSize.height - height) > 0.5 else { return }
        let previous = popover.animates
        // 开关弹层仍遵循系统偏好，内容切换直接采用新尺寸。
        popover.animates = false
        popover.contentSize = size
        popover.animates = previous
    }
    private func applyPreviewStatus(to model: AppModel) {
        let options = model.previewOptions
        if options.statusRecording { model.statusFeedback.recording = true }
        if options.statusPower { model.shutdown.start(.restart) }
    }

    private func updateStatusItem() {
        guard let item, let button = item.button, let model else { return }
        let shutdown = model.shutdown
        let unattended = model.unattendedAuth
        let feedback = model.statusFeedback
        let power = shutdown.menuBarTitle.map {
            StatusCue(
                ShutdownStatusFormatter.menuBarTooltip(
                    countdown: shutdown.countdown, action: shutdown.pendingAction,
                    executing: shutdown.executing, submitting: shutdown.submitting) ?? $0,
                symbol: "power", section: .quickShutdown, title: $0)
        }
        let display = model.menuBar.unattended
        let disabled = model.plugins.disabledPlugins
        let showAuth = display != .panelOnly && !disabled.contains(.unattendedAuth)
        let authorization = unattended.menuBarTitle.flatMap { title -> StatusCue? in
            guard showAuth, display.showsTitle(deadline: unattended.deadline, now: unattended.now) else { return nil }
            return StatusCue(
                unattended.fullStatusText, symbol: "checkmark.shield", section: .unattendedAuth, title: title)
        }
        let issue: StatusCue?
        if !disabled.contains(.quickShutdown), let error = shutdown.error {
            issue = .failure(error, section: .quickShutdown)
        } else if showAuth && unattended.isEnabled && !unattended.accessibilityTrusted {
            issue = .failure("无人值守授权暂停：需要辅助功能权限", section: .unattendedAuth)
        } else if showAuth && unattended.passwordInvalidated {
            issue = .failure("无人值守授权的密码已失效", section: .unattendedAuth)
        } else if showAuth && unattended.errorMessage != nil {
            issue = .failure("无人值守授权异常，请在面板查看详情", section: .unattendedAuth)
        } else if model.previewOptions.statusFailure {
            issue = .failure("需要输入监控权限", section: .remote)
        } else if !disabled.contains(.remote), let error = model.remote.issue {
            issue = .failure(error, section: .remote)
        } else if let conflict = model.translation.hotKeyConflict {
            issue = .failure(conflict, section: .translate)
        } else if model.translation.needsScreenCapturePermission {
            issue = .failure("截图需要屏幕录制权限", section: .translate)
        } else {
            issue = nil
        }
        let status = StatusPresentation(
            power: power, unattended: authorization, voice: feedback.voice, receipt: display.filter(feedback.receipt),
            issue: issue, progress: display.filter(feedback.progress), appName: model.preview ? "Volair 预览" : "Volair")
        let pins = model.visiblePins
        let pinsChanged = pins != strip.ids
        if status == statusPresentation && !pinsChanged {
            alignPanelAnchor()
            return
        }
        statusPresentation = status

        let label = [model.preview ? "预览" : nil, status.title].compactMap { $0 }.joined(separator: " · ")
        let length = label.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
        let font: NSFont? =
            label.isEmpty
            ? defaultStatusFont
            : .monospacedDigitSystemFont(
                ofSize: defaultStatusFont?.pointSize ?? NSFont.systemFontSize, weight: .regular)
        let imagePosition: NSControl.ImagePosition = label.isEmpty ? .imageOnly : .imageLeading
        let image = status.symbol.map(statusSymbol) ?? BrandIcon.template
        if pinsChanged {
            button.setAccessibilityCustomActions(
                pins.map { id in
                    NSAccessibilityCustomAction(name: "打开\(id.title)") { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self, self.model?.visiblePins.contains(id) == true else { return false }
                            self.openPin(id)
                            return true
                        }
                    }
                })
        }
        if pins.isEmpty {
            if strip.superview != nil {
                strip.removeFromSuperview()
                strip.configure(ids: [], image: image, title: label, font: font, height: button.bounds.height)
            }
            if item.length != length { item.length = length }
            if button.font != font { button.font = font }
            if button.title != label { button.title = label }
            if button.imagePosition != imagePosition { button.imagePosition = imagePosition }
            if button.image !== image { button.image = image }
        } else {
            strip.configure(ids: pins, image: image, title: label, font: font, height: button.bounds.height)
            if strip.superview == nil { strip.install(on: button) }
            if item.length != strip.frame.width { item.length = strip.frame.width }
        }
        alignPanelAnchor()
        if button.toolTip != status.description { button.toolTip = status.description }
        if button.accessibilityLabel() != status.description { button.setAccessibilityLabel(status.description) }
    }

    private func statusSymbol(_ name: String) -> NSImage {
        if let image = statusSymbols[name] { return image }
        guard
            let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        else { return BrandIcon.template }
        let image = NSImage(size: NSSize(width: 26, height: 18), flipped: false) { rect in
            let target = NSRect(
                x: rect.midX - symbol.size.width / 2, y: rect.midY - symbol.size.height / 2,
                width: symbol.size.width, height: symbol.size.height)
            symbol.draw(in: target)
            return true
        }
        image.isTemplate = true
        statusSymbols[name] = image
        return image
    }

    private func openPin(_ id: PluginID) {
        guard let model, model.visiblePins.contains(id) else { return }
        if popover.isShown && model.pinnedPanel == id {
            popover.performClose(nil)
            return
        }
        model.showPin(id)
        if !popover.isShown { showPanel() }
    }

    private func alignPanelAnchor() {
        guard popover.isShown, let button = item?.button else { return }
        let rect = strip.superview == nil ? button.bounds : strip.rect(for: model?.pinnedPanel)
        guard rect != popover.positioningRect else { return }
        // 与内容定高共用无动画定位，避免切换入口时整窗横移。
        let previous = popover.animates
        popover.animates = false
        popover.positioningRect = rect
        popover.animates = previous
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick =
            event?.type == .rightMouseUp
            || (event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true)
        if !isRightClick, event?.type != .keyDown, event?.type != .keyUp,
            strip.superview === sender, let id = strip.pin(atScreenPoint: NSEvent.mouseLocation)
        {
            openPin(id)
            return
        }
        if isRightClick {
            if statusPresentation?.destination != nil || model?.unattendedAuth.isEnabled == true {
                showStatusMenu(from: sender)
            }
            return
        }
        if popover.isShown && model?.pinnedPanel == nil {
            popover.performClose(nil)
        } else {
            model?.showPin(nil)
            if !popover.isShown { showPanel() }
            if let destination = statusPresentation?.panelOpeningDestination {
                model?.statusDestination.send(destination)
            }
        }
    }
    private func showStatusMenu(from button: NSStatusBarButton) {
        guard let model else { return }
        let hasShutdown = model.shutdown.canCancel
        let hasUnattended = model.unattendedAuth.isEnabled
        if popover.isShown { popover.performClose(nil) }
        let menu = NSMenu()
        menu.autoenablesItems = false
        if hasShutdown, let action = model.shutdown.pendingAction {
            let statusItem = NSMenuItem(
                title: model.shutdown.menuBarTitle ?? model.shutdown.status, action: nil, keyEquivalent: "")
            statusItem.isEnabled = false
            menu.addItem(statusItem)
            let cancelItem = NSMenuItem(
                title: "取消\(action.verb)",
                action: #selector(cancelShutdownFromMenu),
                keyEquivalent: ""
            )
            cancelItem.target = self
            cancelItem.isEnabled = true
            menu.addItem(cancelItem)
        }
        if hasUnattended {
            let statusItem = NSMenuItem(title: model.unattendedAuth.fullStatusText, action: nil, keyEquivalent: "")
            statusItem.isEnabled = false
            menu.addItem(statusItem)
            let disableItem = NSMenuItem(
                title: "关闭无人值守授权",
                action: #selector(disableUnattendedAuthFromMenu),
                keyEquivalent: ""
            )
            disableItem.target = self
            disableItem.isEnabled = true
            menu.addItem(disableItem)
        }
        if let text = statusPresentation?.feedbackText {
            if hasShutdown || hasUnattended { menu.addItem(.separator()) }
            let feedback = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            feedback.isEnabled = false
            menu.addItem(feedback)
        } else if model.shutdown.submitting, let title = model.shutdown.menuBarTitle {
            let progress = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            progress.isEnabled = false
            menu.addItem(progress)
        }
        let openItem = NSMenuItem(
            title: "查看状态",
            action: #selector(openStatusFromMenu),
            keyEquivalent: ""
        )
        openItem.target = self
        openItem.isEnabled = true
        menu.addItem(openItem)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }
    @objc private func cancelShutdownFromMenu() {
        model?.cancelPowerWithFeedback()
    }
    @objc private func disableUnattendedAuthFromMenu() {
        model?.unattendedAuth.disable(reason: .manual)
    }
    @objc private func openStatusFromMenu() {
        if !popover.isShown { showPanel() }
        if let destination = statusPresentation?.destination
            ?? (model?.unattendedAuth.isEnabled == true ? .unattendedAuth : nil)
        {
            model?.statusDestination.send(destination)
        }
    }
    private func showPanel(makeKey: Bool = true) {
        guard let button = item?.button else { return }
        model?.panelVisible = true
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.behavior = dismissal.behavior
        let anchor = strip.superview == nil ? button.bounds : strip.rect(for: model?.pinnedPanel)
        popover.show(relativeTo: anchor, of: button, preferredEdge: .minY)
        if makeKey { popover.contentViewController?.view.window?.makeKey() }
        popover.contentViewController?.view.window?.makeFirstResponder(nil)
        dismissal.start(popover: popover, anchor: button)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        cli.stop()
        panelAutomation.stop()
        dismissal.stop()
        model?.stop()
    }
    func windowWillClose(_ notification: Notification) { model?.panelVisible = false }
    func popoverDidShow(_ notification: Notification) { model?.panelDidShow() }
    func popoverDidClose(_ notification: Notification) {
        capturingPanel = false
        dismissal.stop()
        updateDismissalBehavior()
        panelAutomation.reset()
        model?.panelVisible = false
    }
}
