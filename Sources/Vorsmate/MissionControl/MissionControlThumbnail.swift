// [INPUT]: 调度中心中鼠标的 Quartz 坐标、缩略图和所属应用的辅助功能窗口。
// [OUTPUT]: 对应可见窗口的编号、缩略图位置及该窗口自己的关闭按钮。
// [POS]: 系统适配边界。无法精确对应时不提供关闭操作。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import ApplicationServices

struct MissionControlThumbnail: Equatable, Sendable {
    let number: CGWindowID
    let pid: pid_t
    let frame: CGRect

    func representsSameWindow(as other: Self?) -> Bool {
        number == other?.number && pid == other?.pid
    }

    var buttonFrame: CGRect {
        let side: CGFloat = 24
        return CGRect(x: frame.minX.rounded() + 2, y: frame.minY.rounded() + 2, width: side, height: side)
    }

    func buttonContains(_ point: CGPoint) -> Bool {
        hypot(point.x - buttonFrame.midX, point.y - buttonFrame.midY) <= buttonFrame.width / 2
    }
}

@MainActor
protocol MissionControlWindowActions {
    func thumbnail(at point: CGPoint) -> MissionControlThumbnail?
    func canClose(_ tile: MissionControlThumbnail) -> Bool
    func pressClose(on tile: MissionControlThumbnail) -> Bool
}

@MainActor
final class MissionControlWindows: MissionControlWindowActions {
    private let systemID: String
    private var provider: NSRunningApplication?
    private var root: AXUIElement?

    init() {
        if #available(macOS 27, *) {
            systemID = "com.apple.WindowManager"
        } else {
            systemID = "com.apple.dock"
        }
    }

    func thumbnail(at point: CGPoint) -> MissionControlThumbnail? {
        if provider?.isTerminated != false {
            provider = NSRunningApplication.runningApplications(withBundleIdentifier: systemID).first
            root = provider.map { AXUIElementCreateApplication($0.processIdentifier) }
        }
        let read = AccessibilityRead(seconds: 0.08)
        var hit: AXUIElement?
        guard let root, read.prepare(root),
            AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success,
            let hit, read.attribute(kAXRoleAttribute, hit) as? String == kAXButtonRole,
            let parent = read.element(kAXParentAttribute, hit),
            let group = read.attribute(kAXIdentifierAttribute, parent) as? String,
            group == "mc.display" || group == "mc.windows",
            let number = (read.attribute("wid", hit) as? NSNumber)?.uint32Value, number != 0,
            let value = read.attribute("AXFrame", hit), CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &frame), frame.contains(point),
            frame.width >= 28, frame.height >= 28,
            let row = (CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]])?.first,
            row[kCGWindowNumber as String] as? UInt32 == number,
            row[kCGWindowIsOnscreen as String] as? Bool == true,
            let pid = row[kCGWindowOwnerPID as String] as? pid_t, pid != getpid()
        else { return nil }
        return MissionControlThumbnail(number: number, pid: pid, frame: frame)
    }

    // AX 没有公开的窗口编号读取函数。系统不再提供此符号时保留普通点击。
    private typealias ReadWindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private static let readWindowID: ReadWindowID? = dlsym(
        UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow"
    )
    .map { unsafeBitCast($0, to: ReadWindowID.self) }

    func canClose(_ tile: MissionControlThumbnail) -> Bool {
        closeButton(for: tile, read: AccessibilityRead(seconds: 0.16)) != nil
    }

    func pressClose(on tile: MissionControlThumbnail) -> Bool {
        let read = AccessibilityRead(seconds: 0.25)
        guard let button = closeButton(for: tile, read: read), read.prepare(button, limit: 0.12) else { return false }
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    private func closeButton(for tile: MissionControlThumbnail, read: AccessibilityRead) -> AXUIElement? {
        let app = AXUIElementCreateApplication(tile.pid)
        guard let readID = Self.readWindowID, let windows = read.attribute(kAXWindowsAttribute, app) as? [AXUIElement]
        else { return nil }
        for window in windows {
            var number: CGWindowID = 0
            guard read.prepare(window) else { return nil }
            guard readID(window, &number) == .success, number == tile.number else { continue }
            if let button = read.element(kAXCloseButtonAttribute, window),
                read.attribute(kAXEnabledAttribute, button) as? Bool == true
            {
                return button
            }
            guard read.attribute(kAXIdentifierAttribute, window) as? String == "open-panel" else { return nil }
            if let cancel = read.element(kAXCancelButtonAttribute, window),
                read.attribute(kAXEnabledAttribute, cancel) as? Bool == true
            {
                return cancel
            }
            // AppKit 的独立打开面板把 CancelButton 放在远程内容的分栏下。
            // 只沿当前面板的容器查找，忽略文件列表与其他窗口。
            return filePanelCancel(in: window, depth: 0, read: read)
        }
        return nil
    }

    private func filePanelCancel(in container: AXUIElement, depth: Int, read: AccessibilityRead) -> AXUIElement? {
        guard depth < 3, let children = read.attribute(kAXChildrenAttribute, container) as? [AXUIElement] else {
            return nil
        }
        let groups = children.prefix(32)
        for child in groups where read.attribute(kAXIdentifierAttribute, child) as? String == "CancelButton" {
            if read.attribute(kAXRoleAttribute, child) as? String == kAXButtonRole,
                read.attribute(kAXEnabledAttribute, child) as? Bool == true
            {
                return child
            }
        }
        for child in groups {
            let role = read.attribute(kAXRoleAttribute, child) as? String
            if role == kAXSplitGroupRole || role == kAXGroupRole,
                let button = filePanelCancel(in: child, depth: depth + 1, read: read)
            {
                return button
            }
        }
        return nil
    }

}

// AX 超时仅作用于设置过的那个对象。遍历子控件时共同消耗本次查询的时间。
private struct AccessibilityRead {
    let deadline: TimeInterval

    init(seconds: TimeInterval) {
        deadline = ProcessInfo.processInfo.systemUptime + seconds
    }

    func prepare(_ source: AXUIElement, limit: TimeInterval = 0.06) -> Bool {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { return false }
        return AXUIElementSetMessagingTimeout(source, Float(min(limit, remaining))) == .success
    }

    func element(_ key: String, _ source: AXUIElement) -> AXUIElement? {
        guard let value = attribute(key, source), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func attribute(_ key: String, _ source: AXUIElement) -> CFTypeRef? {
        guard prepare(source) else { return nil }
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(source, key as CFString, &value) == .success ? value : nil
    }
}
