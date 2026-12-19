// [INPUT]: 内存绑定、可控日期与本机临时目录中的测试状态。
// [OUTPUT]: 覆盖过期撤销、解析失败、恢复、绑定排序、逐来源悬停与窄面板展示。
// [POS]: 自定义信息的状态和原生组件验收，不依赖外部程序。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import Testing
import VorsmateCore

@testable import Vorsmate

@Suite("自定义信息")
@MainActor
struct WidgetSectionTests {
    @Test func staleAndFailure() throws {
        let json = """
            {"version":1,"title":"同步","summary":{"text":"今日已完成","tone":"ok"},
            "updatedAt":"2025-04-01T00:00:00+08:00","expiresAt":"2025-04-02T00:00:00+08:00","items":[]}
            """
        let value = try WidgetSnapshot(data: Data(json.utf8))
        let start = value.updatedAt
        let expiry = try #require(value.expiresAt)
        var reading = WidgetReading()
        reading.receive(.success(value), now: start)
        #expect(reading.current && reading.tone == .ok)
        reading.receive(.failure(WidgetProblem("格式有误")), now: start)
        #expect(!reading.current && reading.tone == .warning && reading.summary == "格式有误")
        reading.receive(.success(value), now: start)
        #expect(reading.current && reading.tone == .ok)
        reading.receive(.success(value), now: expiry)
        #expect(!reading.current && reading.expired && reading.tone != .ok)
        #expect(!reading.summary.contains("已完成") && reading.summary.contains("过期"))
    }

    @Test func bindings() throws {
        _ = NSApplication.shared
        let model = AppModel(previewOptions: .init(arguments: ["--preview"]))
        #expect(!model.enabledPlugins.contains(.widgets))
        model.setPlugin(.widgets, enabled: true)
        let a = WidgetSource(path: "/tmp/a.json")
        let b = WidgetSource(path: "/tmp/b.json")
        try model.updateWidgetSources([a, b])
        model.setPlugin(.widgets, enabled: false)
        #expect(model.widgetSources == [a, b])
        model.setPlugin(.widgets, enabled: true)
        try model.updateWidgetSources([b, a])
        #expect(model.widgetSources.first == b)
        try model.updateWidgetSources([])
        #expect(model.widgetSources.isEmpty)
        model.setPlugin(.widgets, enabled: false)
    }

    @Test("悬停只影响鼠标所在来源，跨行与离开后原图标复位")
    func hoverPerSource() async throws {
        _ = NSApplication.shared
        var hidden = WidgetSource(path: "/tmp/hidden.json")
        hidden.enabled = false
        let sources = [WidgetSource(path: "/tmp/a.json"), hidden, WidgetSource(path: "/tmp/b.json")]
        // 与主面板、固定面板一样保留外层跟踪。用未读取状态隔离文件和时间变化。
        let root = WidgetSection(
            sources: sources, visible: false, expanded: .constant(false), protectInteraction: { _ in }, save: { _ in }
        )
        .panelIconHoverRegion().frame(width: 360).background(.white)
        .environment(\.colorScheme, .light)
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = host.view
        window.setContentSize(host.sizeThatFits(in: .init(width: 360, height: 480)))
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(140))
        let size = view.bounds.size
        try #require(size.width == 360 && size.height > 60)
        func trackers(_ node: NSView) -> [IconTrackingView] {
            if let item = node as? IconTrackingView { return [item] }
            return node.subviews.flatMap(trackers)
        }
        func move(to point: NSPoint) {
            for tracker in trackers(view) {
                #expect(tracker.hitTest(.zero) == nil)
                tracker.hover?(tracker.bounds.contains(tracker.convert(point, from: view)))
            }
        }
        func icons() async throws -> [Data] {
            try await Task.sleep(for: .milliseconds(100))
            view.layoutSubtreeIfNeeded()
            return try (0...1).map { index in
                let rect = NSRect(x: 0, y: CGFloat(index) * size.height / 2, width: 46, height: size.height / 2)
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: rect))
                view.cacheDisplay(in: rect, to: bitmap)
                return Data(bytes: try #require(bitmap.bitmapData), count: bitmap.bytesPerRow * bitmap.pixelsHigh)
            }
        }
        let idle = try await icons()
        move(to: NSPoint(x: 330, y: size.height * 0.25))
        let first = try await icons()
        #expect(first[0] != idle[0])
        #expect(first[1] == idle[1])
        move(to: NSPoint(x: 40, y: size.height * 0.75))
        let second = try await icons()
        #expect(second[0] == idle[0])
        #expect(second[1] != idle[1])
        move(to: NSPoint(x: -10, y: -10))
        #expect(try await icons() == idle)
        #expect(view.bounds.size == size)
    }

    @Test func narrowLayout() throws {
        _ = NSApplication.shared
        let label = String(repeating: "长", count: 40)
        let items: [WidgetSnapshot.Item] = [
            .row(label, label, .ok), .text(label + label), .progress(label, 0, 100, "项"),
        ]
        for scheme in [ColorScheme.light, .dark] {
            let view = VStack {
                ForEach(items.indices, id: \.self) { WidgetItemView(item: items[$0]) }
            }.frame(width: 300).environment(\.colorScheme, scheme)
            let host = NSHostingView(rootView: view)
            #expect(host.fittingSize.width == 300)
            #expect(host.fittingSize.height > 50 && host.fittingSize.height < 200)
        }
    }
}
