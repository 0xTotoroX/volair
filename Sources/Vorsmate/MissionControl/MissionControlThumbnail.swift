// [INPUT]: 调度中心中鼠标的 Quartz 坐标、缩略图和所属应用的辅助功能窗口。
// [OUTPUT]: 对应可见窗口的编号、缩略图位置及该窗口自己的关闭按钮。
// [POS]: 系统适配边界。无法精确对应时不提供关闭操作。
import AppKit
import ApplicationServices

struct MissionControlThumbnail: Equatable {
    let number: CGWindowID
    let pid: pid_t
    let frame: CGRect

    var buttonFrame: CGRect {
        let side: CGFloat = 24
        return CGRect(x: frame.minX + 2, y: frame.minY + 2, width: side, height: side)
    }

    func buttonContains(_ point: CGPoint) -> Bool {
        hypot(point.x - buttonFrame.midX, point.y - buttonFrame.midY) <= buttonFrame.width / 2
    }
}

@MainActor
final class MissionControlWindows {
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
            if let root { AXUIElementSetMessagingTimeout(root, 0.05) }
        }
        var hit: AXUIElement?
        guard let root,
            AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success,
            let hit, attribute(kAXRoleAttribute, hit) as? String == kAXButtonRole,
            let parent = element(kAXParentAttribute, hit),
            let group = attribute(kAXIdentifierAttribute, parent) as? String,
            group == "mc.display" || group == "mc.windows",
            let number = (attribute("wid", hit) as? NSNumber)?.uint32Value, number != 0,
            let value = attribute("AXFrame", hit), CFGetTypeID(value) == AXValueGetTypeID()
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

    func closeButton(for tile: MissionControlThumbnail) -> AXUIElement? {
        let app = AXUIElementCreateApplication(tile.pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let readID = Self.readWindowID, let windows = attribute(kAXWindowsAttribute, app) as? [AXUIElement]
        else { return nil }
        for window in windows {
            var number: CGWindowID = 0
            guard readID(window, &number) == .success, number == tile.number else { continue }
            guard let button = element(kAXCloseButtonAttribute, window),
                attribute(kAXEnabledAttribute, button) as? Bool == true
            else { return nil }
            return button
        }
        return nil
    }

    private func element(_ key: String, _ source: AXUIElement) -> AXUIElement? {
        guard let value = attribute(key, source), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func attribute(_ key: String, _ source: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(source, key as CFString, &value) == .success ? value : nil
    }
}
