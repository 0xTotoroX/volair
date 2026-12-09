// [INPUT]: 长活动记录的内存预览与两个不同高度的原生窗口。
// [OUTPUT]: 弹窗高于或低于建议高度时，列表都贴合窗口底边并保留滚动空间。
// [POS]: 面板布局回归测试。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import Testing

@testable import Vorsmate

@MainActor
@Test("长活动记录的滚动区跟随实际窗口底边")
func historyViewportFillsWindow() async throws {
    _ = NSApplication.shared
    let options = PreviewOptions(arguments: [
        "--preview", "--preview-unattended-detail", "--preview-unattended-active", "--preview-long-list",
    ])
    let model = AppModel(previewOptions: options)
    defer { model.stop() }
    model.panelVisible = true
    let panel = PanelView(model: model, maximumHeight: 760, protectInteraction: { _ in }, onHeightChange: { _, _ in })
    let host = NSHostingController(rootView: panel)
    host.sizingOptions = []
    let window = NSWindow(contentViewController: host)
    window.isReleasedWhenClosed = false
    defer { window.close() }

    func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    for height: CGFloat in [900, 480] {
        window.setContentSize(NSSize(width: 386, height: height))
        host.view.layoutSubtreeIfNeeded()
        await Task.yield()
        host.view.layoutSubtreeIfNeeded()
        let scroll = try #require(scrollView(in: host.view))
        let rect = host.view.convert(scroll.bounds, from: scroll)
        let gap = host.view.isFlipped ? host.view.bounds.maxY - rect.maxY : rect.minY - host.view.bounds.minY
        #expect(abs(host.view.bounds.height - height) <= 1)
        #expect(abs(gap) <= 1)
        let document = try #require(scroll.documentView)
        #expect(document.bounds.height > scroll.contentView.bounds.height)
    }
}
