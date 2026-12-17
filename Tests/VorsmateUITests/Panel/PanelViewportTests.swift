// [INPUT]: 长活动记录、信息页的内存预览与不同高度的原生窗口。
// [OUTPUT]: 弹窗高于或低于建议高度时，列表都贴合窗口底边并保留滚动空间，切换详情只提交目标高度，旧尺寸晚到后恢复实际窗口。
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
    let panel = PanelView(model: model, maximumHeight: 760, protectInteraction: { _ in }, onHeightChange: { _ in })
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

@MainActor
@Test("天气摘要加载和读数等高，展开后标题保持原高")
func panelPlaceholderMatchesReading() {
    _ = NSApplication.shared
    func size(loading: Bool, expanded: Bool) -> CGSize {
        let row = PanelSummaryRow(
            title: "天气", symbol: "cloud.sun", status: loading ? "正在获取" : "19°C · 多云",
            loadingWidth: loading ? 88 : nil
        )
        .frame(width: 326)
        .environment(\.panelModuleExpanded, expanded)
        return NSHostingView(rootView: row).fittingSize
    }
    for expanded in [false, true] {
        let pending = size(loading: true, expanded: expanded)
        let complete = size(loading: false, expanded: expanded)
        #expect(abs(pending.height - complete.height) <= 1)
        #expect(complete.width == 326)
        #expect(complete.height >= 48)
    }
}

@MainActor
@Test("从长详情切换为短详情只提交实际目标高度")
func panelSwitchCommitsFinalHeight() async throws {
    _ = NSApplication.shared
    let options = PreviewOptions(arguments: ["--preview", "--preview-information", "--preview-agent-quota"])
    let model = AppModel(previewOptions: options)
    defer { model.stop() }
    model.panelVisible = true
    var heights: [CGFloat] = []
    let panel = PanelView(
        model: model, maximumHeight: 760, protectInteraction: { _ in },
        onHeightChange: { heights.append($0) })
    let host = NSHostingController(rootView: panel)
    host.sizingOptions = []
    let window = NSWindow(contentViewController: host)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.setContentSize(NSSize(width: 386, height: 760))

    func settleLayout() async throws {
        for _ in 0..<24 {
            host.view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(16))
        }
    }
    try await settleLayout()
    let initial = try #require(heights.last)
    heights.removeAll()
    model.statusDestination.send(.weather)
    try await settleLayout()
    let weather = try #require(heights.last)
    #expect(heights == [weather])
    #expect(weather < initial)
    heights.removeAll()
    model.statusDestination.send(.time)
    try await settleLayout()
    let time = try #require(heights.last)
    #expect(heights == [time])
    #expect(time > weather)
}

@MainActor
@Test("信息页收起后，窗口回到上一页高度时只纠正一次")
func panelRecoversFromStaleFrame() async throws {
    _ = NSApplication.shared
    let options = PreviewOptions(arguments: [
        "--preview", "--preview-popover", "--preview-information", "--preview-agent-quota",
        "--preview-github-contributions", "--preview-long-list",
    ])
    let model = AppModel(previewOptions: options)
    defer { model.stop() }
    model.panelVisible = true
    let window = NSWindow()
    window.isReleasedWhenClosed = false
    defer { window.close() }
    var requests: [CGFloat] = []
    let panel = PanelView(
        model: model, maximumHeight: 760, protectInteraction: { _ in },
        onHeightChange: { [weak window] height in
            requests.append(height)
            window?.setContentSize(NSSize(width: 386, height: height))
        })
    let host = NSHostingController(rootView: panel)
    host.sizingOptions = []
    window.contentViewController = host
    window.setContentSize(NSSize(width: 386, height: 360))

    func settleLayout() async throws {
        for _ in 0..<16 {
            host.view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(16))
        }
    }
    try await settleLayout()
    model.statusDestination.send(.audioInput)
    try await settleLayout()
    let previous = host.view.bounds.size
    model.statusDestination.send(.agentQuota)
    try await settleLayout()
    model.remote.panelKeys.send(.back)
    try await settleLayout()
    let compact = host.view.bounds.size
    try #require(previous.height > compact.height + 200)
    try #require(requests.last == compact.height)

    // 模拟系统在短页已排好后重新应用旧尺寸。此时内容和目标高度都没有变化。
    requests.removeAll()
    window.setContentSize(previous)
    try await settleLayout()
    #expect(host.view.bounds.size == compact)
    #expect(requests == [compact.height])
}
