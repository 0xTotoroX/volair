// [INPUT]: 主菜单图标、状态文字和用户固定的有序插件。
// [OUTPUT]: 主菜单与右侧固定入口各自的屏幕点击区和悬停图形，点击统一交给原生状态按钮。
// [POS]: 保持海鸥和快捷入口相邻，宿主负责弹层和插件路由。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import VorsmateCore

@MainActor
final class MenuBarStrip: NSView {
    private let main = NSButton()
    private(set) var ids: [PluginID] = []
    private(set) var icons: [MenuPinIcon] = []
    private let step: CGFloat = 28

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.height]
        main.isBordered = false
        main.setAccessibilityElement(false)
        main.focusRingType = .none
        addSubview(main)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // 菜单栏可能由系统进程代为呈现，事件的窗口、局部坐标和命中的子视图都不一定对应实际点击。
    // 让系统按钮接收整排点击，使用图标在当前屏幕的实际位置区分各自的入口。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func pin(atScreenPoint point: NSPoint) -> PluginID? {
        guard let window else { return nil }
        for icon in icons {
            let rect = window.convertToScreen(icon.convert(icon.bounds, to: nil))
            // 系统也把按钮与屏幕顶边之间的窄空隙算作菜单栏点击。
            if rect.insetBy(dx: 0, dy: -4).contains(point) { return icon.id }
        }
        return nil
    }

    func install(on button: NSStatusBarButton) {
        // 清空图像会让 AppKit 将首个固定入口的实际可点击高度压到 9 点。
        // 用等高透明模板保留原生状态栏按钮的尺寸，图标和文字交给子视图。
        let cellSize = NSSize(width: BrandIcon.template.size.width, height: 22)
        let sizingImage = NSImage(size: cellSize, flipped: false) { _ in true }
        sizingImage.isTemplate = true
        button.image = sizingImage
        button.imagePosition = .imageOnly
        button.title = ""
        frame.size.height = button.bounds.height
        button.addSubview(self)
    }

    func configure(
        ids: [PluginID], image: NSImage, title: String, font: NSFont?, height: CGFloat
    ) {
        if self.ids != ids {
            self.ids = ids
            for icon in icons { icon.removeFromSuperview() }
            icons = ids.map { id in
                let icon = MenuPinIcon(id: id)
                icon.toolTip = id.title
                addSubview(icon)
                return icon
            }
        }

        main.image = image
        main.font = font
        main.title = title
        main.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        let width: CGFloat = title.isEmpty ? 32 : ceil(main.fittingSize.width) + 10
        frame = NSRect(x: 0, y: 0, width: width + step * CGFloat(ids.count), height: height)
        main.frame = NSRect(x: 0, y: 0, width: width, height: height)
        main.autoresizingMask = [.height]
        for (index, icon) in icons.enumerated() {
            icon.frame = NSRect(x: width + CGFloat(index) * step, y: 0, width: step, height: height)
            icon.autoresizingMask = [.height]
        }
    }

    func rect(for id: PluginID?) -> NSRect {
        guard let id, let icon = icons.first(where: { $0.id == id }) else { return main.frame }
        return icon.frame
    }
}

// 只绘制和处理悬停，不分发点击。
@MainActor
final class MenuPinIcon: NSView {
    private struct Face: View {
        let id: PluginID
        var hoverStart: Date?
        var body: some View {
            PanelModuleIcon(
                symbol: id.symbol, size: 16
            )
            .environment(\.panelIconHoverStart, hoverStart)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    let id: PluginID
    private let face: NSHostingView<Face>
    var hovering: Bool { face.rootView.hoverStart != nil }

    init(id: PluginID) {
        self.id = id
        face = NSHostingView(rootView: Face(id: id))
        super.init(frame: .zero)
        setAccessibilityElement(false)
        face.sizingOptions = []
        face.frame = bounds
        face.autoresizingMask = [.width, .height]
        face.setAccessibilityElement(false)
        addSubview(face)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self,
                userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        if !hovering { face.rootView.hoverStart = .now }
    }
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if hovering { face.rootView.hoverStart = nil }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil && hovering { face.rootView.hoverStart = nil }
    }
}
