// [INPUT]: 临时偏好域、测试模式宿主、原生状态按钮与面板。
// [OUTPUT]: 核对本机保存、显示策略、屏幕坐标命中、悬停与全目录待办等固定页切换，不依赖事件窗口。
// [POS]: 不访问真实配置、设备和授权，不执行电源操作。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import Testing
import VorsmateCore

@testable import Vorsmate

@Suite("菜单栏固定和显示策略")
struct MenuBarPinsTests {
    @Test("旧配置保持始终显示，固定选择独立持久化，顺序跟随功能模块")
    func persistence() throws {
        let suite = "Volair-Pins-Test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var preferences = MenuBarPreferences(defaults: defaults)
        #expect(preferences.pins.isEmpty && preferences.unattended == .always)
        preferences.setPin(.tasks, pinned: true, defaults: defaults)
        preferences.setPin(.time, pinned: true, defaults: defaults)
        preferences.setPin(.agentQuota, pinned: true, defaults: defaults)
        preferences.setDisplay(.issuesOnly, defaults: defaults)
        let loaded = MenuBarPreferences(defaults: defaults)
        #expect(loaded == preferences)
        #expect(loaded.visible(in: [.tasks, .agentQuota, .time, .audioInput]) == [.agentQuota, .time, .tasks])
        #expect(loaded.visible(in: [.time, .tasks]) == [.time, .tasks])
        #expect(loaded.visible(in: [.time, .agentQuota, .tasks]) == [.time, .agentQuota, .tasks])
        preferences.setPin(.agentQuota, pinned: false, defaults: defaults)
        #expect(MenuBarPreferences(defaults: defaults).pins == [.time, .tasks])
        defaults.set(["time", "future", "time"], forKey: MenuBarPreferences.pinsKey)
        defaults.set("future", forKey: MenuBarPreferences.displayKey)
        let legacy = MenuBarPreferences(defaults: defaults)
        #expect(legacy.pins == [.time] && legacy.unattended == .always)
    }

    @Test("仅异常时常开不占位置，临期和异常保留，其他模块不受影响")
    func display() {
        let now = Date(timeIntervalSince1970: 1_234_567)
        let issues = UnattendedDisplay.issuesOnly
        #expect(!issues.showsTitle(deadline: nil, now: now))
        #expect(!issues.showsTitle(deadline: now.addingTimeInterval(301), now: now))
        #expect(issues.showsTitle(deadline: now.addingTimeInterval(300), now: now))
        #expect(UnattendedDisplay.always.showsTitle(deadline: nil, now: now))
        #expect(!UnattendedDisplay.panelOnly.showsTitle(deadline: now, now: now))
        let failure = StatusCue.failure("需要辅助功能权限", section: .unattendedAuth)
        let power = StatusCue.failure("测试电源提示", section: .quickShutdown)
        #expect(issues.filter(failure) == failure)
        #expect(UnattendedDisplay.panelOnly.filter(failure) == nil)
        for mode in UnattendedDisplay.allCases { #expect(mode.filter(power) == power) }
    }

    @MainActor @Test("主图标右侧按屏幕坐标独立定位，处理偏移、负坐标、标题变长和重排")
    func strip() throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 940, height: 50), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let button = NSStatusBarButton(frame: .init(x: 12, y: 6, width: 900, height: 24))
        window.contentView?.addSubview(button)
        let strip = MenuBarStrip(frame: .zero)
        strip.install(on: button)
        for x: CGFloat in [300, -966] {
            window.setFrameOrigin(.init(x: x, y: 155))
            for pins in [[.unattendedAuth], PluginID.allCases, [.tasks, .time], []] {
                strip.configure(
                    ids: pins, image: BrandIcon.template, title: pins.count == 2 ? "无人值守" : "",
                    font: .systemFont(ofSize: 13), height: 24)
                func hit(_ x: CGFloat, _ y: CGFloat = 12) -> PluginID? {
                    let point = window.convertPoint(toScreen: button.convert(NSPoint(x: x, y: y), to: nil))
                    return strip.pin(atScreenPoint: point)
                }
                var edge = strip.rect(for: nil).maxX
                #expect(hit(edge - 1) == nil)
                for id in pins {
                    let rect = strip.rect(for: id)
                    #expect(rect.minX == edge)
                    #expect(hit(rect.minX + 1) == id && hit(rect.midX) == id && hit(rect.maxX - 1) == id)
                    #expect(hit(rect.midX, 26) == id)
                    #expect(hit(rect.midX, 42) == nil)
                    edge = rect.maxX
                }
                #expect(hit(edge + 2) == nil)
            }
        }
    }

    @MainActor @Test("停用、取消固定与关闭收起直达页，预览不改系统偏好或无人值守开关")
    func routing() {
        _ = NSApplication.shared
        let model = AppModel(
            previewOptions: PreviewOptions(arguments: ["--preview", "--preview-unattended-active", "--preview-tasks"]))
        defer { model.stop() }
        let before = model.enabledPlugins
        let enabled = model.unattendedAuth.isEnabled
        model.setUnattendedDisplay(.issuesOnly)
        #expect(model.unattendedAuth.isEnabled == enabled)
        model.setPin(.unattendedAuth, pinned: true)
        model.setPin(.tasks, pinned: true)
        #expect(model.enabledPlugins == before)
        #expect(model.visiblePins == [.tasks, .unattendedAuth])
        model.showPin(.quickShutdown)
        #expect(model.pinnedPanel == nil)
        model.panelVisible = true
        model.showPin(.tasks)
        #expect(model.pinnedPanel == .tasks)
        model.setPlugin(.tasks, enabled: false)
        #expect(model.pinnedPanel == nil && model.visiblePins == [.unattendedAuth])
        model.setPlugin(.tasks, enabled: true)
        #expect(model.visiblePins == [.tasks, .unattendedAuth])
        model.showPin(.tasks)
        model.setPin(.tasks, pinned: false)
        #expect(model.pinnedPanel == nil && model.enabledPlugins == before)
        model.showPin(.unattendedAuth)
        #expect(model.pinnedPanel == .unattendedAuth && model.unattendedAuth.isEnabled == enabled)
        model.panelVisible = false
        #expect(model.pinnedPanel == nil)
    }

    @MainActor @Test("连续从长页进入短页时只采用当前固定模块的高度，返回总览恢复原页")
    func layout() async throws {
        _ = NSApplication.shared
        let model = AppModel(
            previewOptions: PreviewOptions(arguments: [
                "--preview", "--preview-information", "--preview-tasks", "--preview-agent-quota",
                "--preview-antigravity",
            ]))
        defer { model.stop() }
        for id in [PluginID.tasks, .time, .antigravity] { model.setPin(id, pinned: true) }
        model.panelVisible = true
        var heights: [CGFloat] = []
        let view = PanelView(
            model: model, maximumHeight: 760, protectInteraction: { _ in }, onHeightChange: { heights.append($0) })
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 386, height: 760))
        func settle() async throws -> CGFloat {
            for _ in 0..<12 {
                host.view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(16))
            }
            return try #require(heights.last)
        }
        let original = try await settle()
        // 全群组的待办页比时间页长，按长页 → 短页切换并验证实际回读。
        model.showPin(.tasks)
        let tasks = try await settle()
        model.showPin(.time)
        let time = try await settle()
        #expect(tasks > time)
        #expect(original > time)
        model.showPin(.antigravity)
        let accounts = try await settle()
        #expect(time != accounts && tasks != accounts && accounts < original)
        model.showPin(.tasks)
        #expect(try await settle() == tasks)
        model.showPin(nil)
        #expect(try await settle() == original)
    }

    @MainActor @Test("原生按钮接收整排点击，关闭状态点右侧图标时只进入固定模块")
    func nativeButton() throws {
        _ = NSApplication.shared
        let model = AppModel(previewOptions: PreviewOptions(arguments: ["--preview", "--preview-unattended-active"]))
        defer { model.stop() }
        model.setPin(.unattendedAuth, pinned: true)
        let window = NSWindow(
            contentRect: .init(x: 340, y: 110, width: 60, height: 22), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = try #require(window.contentView)
        let button = NSStatusBarButton(frame: root.bounds)
        root.addSubview(button)
        let strip = MenuBarStrip(frame: .zero)
        strip.configure(ids: model.visiblePins, image: BrandIcon.template, title: "", font: nil, height: 22)
        strip.install(on: button)
        let rect = strip.rect(for: .unattendedAuth)
        #expect(try #require(button.image).size.height == 22)
        #expect(rect.height == button.bounds.height)
        let center = strip.convert(NSPoint(x: rect.midX, y: rect.midY), to: root.superview)
        #expect(root.hitTest(center) === button)
        let point = window.convertPoint(toScreen: strip.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil))
        let id = try #require(strip.pin(atScreenPoint: point))
        #expect(!model.panelVisible && model.pinnedPanel == nil)
        let enabled = model.unattendedAuth.isEnabled
        model.showPin(id)
        model.panelVisible = true
        #expect(model.pinnedPanel == .unattendedAuth)
        #expect(model.unattendedAuth.isEnabled == enabled)
        model.panelVisible = false
        #expect(model.pinnedPanel == nil)
    }

    @MainActor @Test("菜单栏图钉悬停只影响自身，退出或移除按钮立即复位")
    func pinHover() throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 100, height: 24), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let strip = MenuBarStrip(frame: .zero)
        window.contentView?.addSubview(strip)
        strip.configure(ids: [.fan, .unattendedAuth], image: BrandIcon.template, title: "", font: nil, height: 24)
        let one = strip.icons[0]
        let two = strip.icons[1]
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(
                NSEvent.enterExitEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        }
        #expect(!one.hovering && !two.hovering)
        one.mouseEntered(with: try event(.mouseEntered))
        #expect(one.hovering && !two.hovering)
        one.mouseExited(with: try event(.mouseExited))
        #expect(!one.hovering && !two.hovering)
        two.mouseEntered(with: try event(.mouseEntered))
        #expect(!one.hovering && two.hovering)
        strip.configure(ids: [], image: BrandIcon.template, title: "", font: nil, height: 24)
        #expect(!two.hovering)
    }
}
