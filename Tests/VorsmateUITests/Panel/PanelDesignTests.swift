// [INPUT]: 单色图标、额度、模拟风扇、温度区间、天气图层和离散报价。
// [OUTPUT]: 覆盖共用图标的镂空、旋转边界、悬停动画绘制、首尾归位、低余量、无效数据、转速变化、静态雨雪、重复与缺失样本的图形边界。
// [POS]: 面板读数映射测试，不接入真实设备或服务。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import Testing
import VorsmateCore

@testable import Vorsmate

@MainActor
@Suite("面板图形读数")
struct PanelDesignTests {
    @Test("交互只改变笔画，所有图标首尾归位且始终留在固定列内")
    func glyphBounds() {
        _ = NSApplication.shared
        for kind in PanelGlyphKind.allCases {
            let side = ceil(18 * kind.scale)
            let host = NSHostingView(
                rootView: PanelGlyph(kind: kind, progress: 0).frame(width: side, height: side))
            let resting = host.fittingSize
            host.rootView = PanelGlyph(kind: kind, progress: 0.5).frame(width: side, height: side)
            #expect(host.fittingSize == resting)
            #expect(resting.width <= PanelRowContent.iconWidth)
            #expect(resting.height <= PanelControlMetrics.height)
        }
        for delay in [0.0, 0.12, 0.28, 0.30] {
            #expect(PanelGlyph.pulse(0, delay: delay) == 0)
            #expect(PanelGlyph.pulse(1, delay: delay) == 0)
            #expect(PanelGlyph.pulse(delay + 0.34, delay: delay) > 0.99)
        }
    }

    @Test("每个插件的悬停画面都与静止画面不同，收尾不残留笔画")
    func pluginIconFrames() throws {
        _ = NSApplication.shared
        let symbols = Set(PluginID.allCases.map(\.symbol))
        #expect(symbols.count == PluginID.allCases.count)
        for id in PluginID.allCases where id != .fan {
            if id != .githubContributions { #expect(PanelGlyphKind(symbol: id.symbol) != nil) }
            let icon = PanelModuleIcon(
                symbol: id.symbol, size: 14)
            func pixels(_ progress: Double) throws -> [UInt8] {
                let renderer = ImageRenderer(
                    content: icon.artwork(progress: progress)
                        .frame(width: 20, height: 20).foregroundStyle(.black).background(.white))
                renderer.scale = 2
                let image = try #require(renderer.cgImage)
                let data = try #require(image.dataProvider?.data)
                return Array(UnsafeBufferPointer(start: CFDataGetBytePtr(data), count: CFDataGetLength(data)))
            }
            let first = try pixels(0)
            let middle = try pixels(0.46)
            let last = try pixels(1)
            func delta(_ other: [UInt8]) -> Int {
                zip(first, other).reduce(0) { result, pair in result + abs(Int(pair.0) - Int(pair.1)) }
            }
            #expect(delta(middle) > 1200, "\(id.title) 的悬停动作不可辨认")
            #expect(delta(last) < 600, "\(id.title) 未回到初始位置")
        }
    }

    @Test("三种入口尺寸下，Agent 额度柱心和柱间保留透明背景，悬停不填实")
    func quotaOutline() throws {
        _ = NSApplication.shared
        for size: CGFloat in [14, 16, 18] {
            let icon = PanelModuleIcon(symbol: PluginID.agentQuota.symbol, size: size)
            for progress in [0.0, 0.34, 0.49, 0.64, 1.0] {
                let renderer = ImageRenderer(content: icon.artwork(progress: progress).foregroundStyle(.black))
                renderer.scale = 2
                let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
                func alpha(_ x: CGFloat) throws -> CGFloat {
                    let pixel = try #require(
                        bitmap.colorAt(
                            x: Int(x * CGFloat(bitmap.pixelsWide) / 20), y: Int(0.7 * CGFloat(bitmap.pixelsHigh))))
                    return pixel.alphaComponent
                }
                for center: CGFloat in [3.6, 10, 16.4] {
                    #expect(try alpha(center) < 0.15)
                    #expect(try alpha(center - 1.8) > 0.65)
                    #expect(try alpha(center + 1.8) > 0.65)
                }
                #expect(try alpha(6.8) < 0.25)
                #expect(try alpha(13.2) < 0.25)
            }
        }
    }

    @Test("风扇四片叶与轴心镂空，旋转时不裁边")
    func fanOutline() throws {
        _ = NSApplication.shared
        for side: CGFloat in [14, 16, 18] {
            let bounds = CGRect(x: 0, y: 0, width: side, height: side)
            let view = PanelRotor.RotorView(frame: bounds)
            view.layoutSubtreeIfNeeded()
            let layer = try #require(view.layer?.sublayers?.first as? CAShapeLayer)
            #expect(layer.fillColor == nil)
            #expect(layer.strokeColor != nil)
            let outline = try #require(layer.path).copy(
                strokingWithWidth: layer.lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 1)
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            #expect(!outline.contains(center))
            #expect(outline.contains(CGPoint(x: center.x + side * 0.103, y: center.y)))
            for quarter in 0..<4 {
                let angle = CGFloat(quarter) * .pi / 2
                let hole = CGPoint(x: side * 0.085, y: -side * 0.27).applying(.init(rotationAngle: angle))
                #expect(!outline.contains(CGPoint(x: center.x + hole.x, y: center.y + hole.y)))
            }
            for degree in stride(from: 0, to: 90, by: 5) {
                var rotate = CGAffineTransform(translationX: center.x, y: center.y).rotated(
                    by: CGFloat(degree) * .pi / 180
                ).translatedBy(x: -center.x, y: -center.y)
                let frame = try #require(outline.copy(using: &rotate)).boundingBoxOfPath
                #expect(bounds.contains(frame))
            }
        }
    }

    @Test("有实测转速时默认也不转，悬停才启用合成动画，移开及时撤销")
    func fanOnlyWhileHovering() throws {
        _ = NSApplication.shared
        let normal = PanelRotor.hoverSpeed(measured: 0.65, hovering: false, reduceMotion: false)
        #expect(normal == 0)
        #expect(PanelRotor.hoverSpeed(measured: 0.65, hovering: true, reduceMotion: true) == 0)
        #expect(PanelRotor.hoverSpeed(measured: 0, hovering: true, reduceMotion: false) > 0)
        let view = PanelRotor.RotorView(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
        let layer = try #require(view.layer?.sublayers?.first)
        view.update(speed: normal)
        #expect(layer.animation(forKey: "rotation") == nil)
        view.update(speed: PanelRotor.hoverSpeed(measured: 0.65, hovering: true, reduceMotion: false))
        #expect(layer.animation(forKey: "rotation") != nil)
        view.update(speed: normal)
        #expect(layer.animation(forKey: "rotation") == nil)
        view.update(speed: 0.4)
        PanelRotor.dismantleNSView(view, coordinator: ())
        #expect(layer.animation(forKey: "rotation") == nil)
    }

    @Test("鼠标从标题移至另一插件的右侧操作时，只后一行响应，移开后全部静止")
    func crossingRows() async throws {
        _ = NSApplication.shared
        let root = VStack(spacing: 0) {
            ForEach([PluginID.agentQuota, .antigravity], id: \.self) { id in
                PanelActionSummaryRow(title: id.title, symbol: id.symbol, status: "", value: nil, open: {}) {
                    Button("操作") {}
                }
                .panelIconHoverRegion()
            }
        }
        .environment(\.panelModuleExpanded, true)
        .frame(width: 360)
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 360, height: 96))
        host.view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(70))
        func trackingViews(_ view: NSView) -> [IconTrackingView] {
            if let track = view as? IconTrackingView { return [track] }
            return view.subviews.flatMap(trackingViews)
        }
        let views = trackingViews(host.view)
        try #require(views.count == 2)
        func at(_ point: NSPoint) throws -> IconTrackingView {
            try #require(views.first { $0.bounds.contains($0.convert(point, from: nil)) })
        }
        let first = try at(.init(x: 40, y: 72))
        let second = try at(.init(x: 330, y: 24))
        #expect(first !== second)
        #expect(first.hitTest(.zero) == nil)
        #expect(try at(.init(x: 331, y: 72)) === first)
        for view in views {
            #expect(
                view.trackingAreas.contains {
                    $0.options.contains([.activeAlways, .mouseEnteredAndExited, .inVisibleRect])
                })
        }
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(
                NSEvent.enterExitEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 1,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        }
        func image() async throws -> Data {
            try await Task.sleep(for: .milliseconds(90))
            let v = host.view
            v.layoutSubtreeIfNeeded()
            let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
            v.cacheDisplay(in: v.bounds, to: rep)
            // 只比较实际像素，避免编码时间等 PNG 元数据产生误报。
            return Data(bytes: try #require(rep.bitmapData), count: rep.bytesPerRow * rep.pixelsHigh)
        }
        let idle = try await image()
        #expect(try await image() == idle)
        first.mouseEntered(with: try event(.mouseEntered))
        let a = try await image()
        first.mouseExited(with: try event(.mouseExited))
        second.mouseEntered(with: try event(.mouseEntered))
        let b = try await image()
        second.mouseExited(with: try event(.mouseExited))
        let stopped = try await image()
        #expect(a != idle && b != idle && a != b)
        #expect(stopped == idle)
    }

    @Test("额度由红过渡到琥珀再到绿，深浅外观在分界点均连续")
    func quotaScale() {
        for dark in [true, false] {
            func rgb(_ value: Double) -> SIMD3<Double> { PanelPalette.quotaRGB(fraction: value, dark: dark) }
            #expect(rgb(0).x > rgb(0).y)
            #expect(rgb(0.28).x > rgb(0.28).y && rgb(0.28).y > rgb(0.28).z)
            #expect(rgb(0.50).y > rgb(0.50).x)
            #expect(rgb(1).y > rgb(1).z && rgb(1).y > rgb(1).x)
            for i in 1...1000 {
                let current = rgb(Double(i) / 1000)
                let previous = rgb(Double(i - 1) / 1000)
                #expect(abs(current.x - previous.x) < 0.005)
                #expect(abs(current.y - previous.y) < 0.005)
                #expect(abs(current.z - previous.z) < 0.005)
            }
        }
    }

    @Test("额度仅在低余量强调数字，缺失不当作耗尽")
    func quotaColor() {
        #expect(PanelPalette.quotaText(fraction: nil) == Color.secondary)
        #expect(PanelPalette.quotaText(fraction: 0) == Color.red)
        #expect(PanelPalette.quotaText(fraction: 0.1) == Color.red)
        #expect(PanelPalette.quotaText(fraction: 0.101) == Color.primary)
        #expect(PanelPalette.quotaText(fraction: 1) == Color.primary)
    }

    @Test("叶片跟随实测比例，忽略目标档位、零速和无效范围")
    func fanSpeed() {
        func fan(_ actual: Double, _ maximum: Double = 5000) -> FanReading {
            FanReading(id: 0, actualRPM: actual, targetRPM: 4200, minimumRPM: 500, maximumRPM: maximum, hardwareMode: 0)
        }
        #expect(PanelRotor.speed(for: []) == 0)
        #expect(PanelRotor.speed(for: [fan(0), fan(.nan), fan(2000, 0)]) == 0)
        let fast = PanelRotor.speed(for: [fan(2000, 2500)])
        #expect(PanelRotor.speed(for: [fan(3000), fan(2000, 2500)]) == fast)
        #expect(PanelRotor.speed(for: [fan(3000)]) < fast)
        #expect(PanelRotor.speed(for: [fan(5500)]) == PanelRotor.speed(for: [fan(5000)]))
    }

    @Test("速度切换时延续原角度")
    func fanAngle() {
        var phase = PanelRotor.Phase(start: 0)
        phase.rebase(at: 5, previousSpeed: 0.25)
        #expect(phase.rotation(at: 5, speed: 0.5) == 0.25)
        #expect(phase.rotation(at: 6, speed: 0.5) == 0.75)
    }

    @Test("零度有位置，越界、无效范围及缺值不显示温标")
    func weatherRange() {
        #expect(TemperatureRange.fraction(0, low: -4, high: 12) == 0.25)
        #expect(TemperatureRange.fraction(1, low: 1, high: 1) == nil)
        #expect(TemperatureRange.fraction(5, low: -1, high: 4) == nil)
        #expect(TemperatureRange.fraction(.nan, low: 0, high: 2) == nil)
    }

    @Test("减少动效保留相同的云雨雪图层，立即停止合成动画")
    func weatherMotion() throws {
        _ = NSApplication.shared
        let view = WeatherLayers.SkyView(frame: CGRect(x: 0, y: 0, width: 166, height: 86))
        for snow in [false, true] {
            let moving = WeatherLayers(night: true, rain: !snow, snow: snow, moving: true)
            view.render(moving)
            let layers = try #require(view.layer?.sublayers)
            #expect(layers.count == 4)
            #expect(layers.allSatisfy { $0.animationKeys()?.count == 1 })
            view.render(moving)
            #expect(view.layer?.sublayers?.first === layers.first)
            view.render(WeatherLayers(night: true, rain: !snow, snow: snow, moving: false))
            let still = try #require(view.layer?.sublayers)
            #expect(still.count == layers.count)
            #expect(still.allSatisfy { $0.animationKeys()?.isEmpty != false })
        }
    }

    @Test("报价图只连接至少三条有效且有变化的样本")
    func trend() {
        #expect(MarketTrend(samples: [1, 2]) == nil)
        #expect(MarketTrend(samples: [2, 2, 2]) == nil)
        #expect(MarketTrend(samples: [2, .nan, 3]) == nil)
        #expect(MarketTrend(samples: [2, 4, 3])?.points == [0, 1, 0.5])
    }
}
