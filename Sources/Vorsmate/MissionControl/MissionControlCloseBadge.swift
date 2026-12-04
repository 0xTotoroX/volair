// [INPUT]: 调度中心关闭按钮的屏幕位置。
// [OUTPUT]: 不接收焦点和鼠标事件的圆形关闭标记。
// [POS]: 只负责绘制，命中和实际关闭由模块监听器统一处理。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit

@MainActor
final class MissionControlCloseBadge: NSPanel {
    init(at quartzFrame: CGRect) {
        let rect = CGRect(
            x: quartzFrame.minX, y: CGDisplayBounds(CGMainDisplayID()).height - quartzFrame.maxY,
            width: quartzFrame.width, height: quartzFrame.height)
        super.init(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        animationBehavior = .none
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        contentView = Mark()
    }

    private final class Mark: NSView {
        override func draw(_ dirtyRect: NSRect) {
            let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            NSColor(white: 0.98, alpha: 1).setFill()
            circle.fill()
            NSColor(white: 0.12, alpha: 0.45).setStroke()
            circle.lineWidth = 1
            circle.stroke()
            let cross = NSBezierPath()
            cross.move(to: NSPoint(x: 8.5, y: 8.5))
            cross.line(to: NSPoint(x: 15.5, y: 15.5))
            cross.move(to: NSPoint(x: 8.5, y: 15.5))
            cross.line(to: NSPoint(x: 15.5, y: 8.5))
            cross.lineWidth = 1.8
            cross.lineCapStyle = .round
            NSColor(white: 0.22, alpha: 1).setStroke()
            cross.stroke()
        }
    }
}
