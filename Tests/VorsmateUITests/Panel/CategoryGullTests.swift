// [INPUT]: 固定图标坐标、切换时间、GitHub 模块图形和原生测试窗口。
// [OUTPUT]: 覆盖跨分类滑行、折返、飞行避字、落点、挥手区域、单次播放和移出复位。
// [POS]: 顶栏和插件图标的离线回归，不触发外部服务。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import Testing
import VorsmateCore

@testable import Vorsmate

@MainActor @Suite("分类游标与 GitHub 挥手")
struct CategoryGullTests {
    @Test("相邻、远跳、反向在文字上方通过，开始和落地位置精确")
    func landing() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let left = CGPoint(x: 24, y: 15)
        for x: CGFloat in [106, 188, 270] {
            let right = CGPoint(x: x, y: 15)
            for (origin, goal) in [(left, right), (right, left)] {
                let flight = GullFlight(from: origin, to: goal, start: start)
                #expect(flight.position(at: start) == origin)
                #expect(flight.position(progress: 1) == goal)
                #expect(flight.position(at: start.addingTimeInterval(2)) == goal)
                for i in 0...100 {
                    let p = flight.position(progress: Double(i) / 100)
                    #expect((left.x...right.x).contains(p.x))
                    if min(abs(p.x - left.x), abs(p.x - right.x)) > 12 { #expect(p.y <= 3) }
                }
            }
        }
    }

    @Test("连续切换从当前画面改道，途中既不跳回起点也不经过旧终点")
    func redirect() {
        let start = Date()
        let first = GullFlight(from: .init(x: 24, y: 15), to: .init(x: 270, y: 15), start: start)
        let change = start.addingTimeInterval(first.duration * 0.48)
        let here = first.position(at: change)
        let next = GullFlight(from: here, to: first.from, start: change)
        #expect(next.position(at: change) == here)
        #expect(here.x > first.from.x && here.x < first.to.x)
        #expect(next.position(progress: 0.5).x < here.x)
        #expect(next.position(progress: 1) == first.from)
    }

    @Test("三个尺寸只改变触手范围，头部与外圈保持稳定，末帧复原")
    func localizedWave() throws {
        for side: CGFloat in [14, 16, 18] {
            func pixels(_ t: Double) throws -> [UInt8] {
                let renderer = ImageRenderer(
                    content: GitHubWave(progress: t).fill(.black)
                        .frame(width: side, height: side).background(.white))
                renderer.scale = 2
                let rep = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
                return try (0..<rep.pixelsHigh).flatMap { y in
                    try (0..<rep.pixelsWide).map { x in
                        let c = try #require(rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                        return UInt8((c.redComponent * 255).rounded())
                    }
                }
            }
            let resting = try pixels(0)
            #expect(try pixels(1) == resting)
            let n = Int(side * 2)
            for t in [0.25, 0.405, 0.57, 0.698] {
                let frame = try pixels(t)
                let changes = frame.indices.filter { abs(Int(frame[$0]) - Int(resting[$0])) > 6 }
                #expect(changes.count > 10)
                #expect(changes.allSatisfy { $0 % n < n / 2 && $0 / n >= n * 7 / 16 })
            }
        }
    }

    @Test("一次悬停只挥一次，离开立即复位，再次进入可重播")
    func oncePerHover() async throws {
        _ = NSApplication.shared
        let root = PanelModuleIcon(symbol: PluginID.githubContributions.symbol, size: 18)
            .frame(width: 24, height: 24).panelIconHoverRegion().background(.white)
            // 测试背景固定为白色。深色外观下主色也会变白，使每一帧都只剩空白。
            .environment(\.colorScheme, .light)
        let host = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 24, height: 24))
        func tracking(_ view: NSView) -> IconTrackingView? {
            if let target = view as? IconTrackingView { return target }
            return view.subviews.lazy.compactMap { tracking($0) }.first
        }
        func capture(_ ms: Int) async throws -> Data {
            try await Task.sleep(for: .milliseconds(ms))
            let v = host.view
            v.layoutSubtreeIfNeeded()
            let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
            v.cacheDisplay(in: v.bounds, to: rep)
            let data = Data(bytes: try #require(rep.bitmapData), count: rep.bytesPerRow * rep.pixelsHigh)
            #expect(Set(data).count > 1)
            return data
        }
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(
                NSEvent.enterExitEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        }
        host.view.layoutSubtreeIfNeeded()
        let idle = try await capture(80)
        let view = try #require(tracking(host.view))
        view.mouseEntered(with: try event(.mouseEntered))
        let peak = try await capture(310)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { #expect(peak != idle) }
        #expect(try await capture(800) == idle)
        #expect(try await capture(520) == idle)
        view.mouseExited(with: try event(.mouseExited))
        _ = try await capture(50)
        view.mouseEntered(with: try event(.mouseEntered))
        let again = try await capture(245)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { #expect(again != idle) }
        view.mouseExited(with: try event(.mouseExited))
        #expect(try await capture(60) == idle)
    }
}
