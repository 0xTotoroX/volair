import CoreGraphics
import Testing

@testable import Vorsmate

struct MissionControlClickTests {
    @Test("按钮被其他窗口盖住后配平拖动和松手，不派发关闭")
    func layoutChangesDuringPress() {
        var input = MissionControlClickState()
        let first = MissionControlThumbnail(number: 7, pid: 42, frame: CGRect(x: 20, y: 30, width: 120, height: 90))
        let second = MissionControlThumbnail(number: 9, pid: 42, frame: first.frame)
        let p = CGPoint(x: first.buttonFrame.midX, y: first.buttonFrame.midY)
        input.badge = first
        #expect(input.consume(.leftMouseDown, at: p, clicks: 1).0)
        input.badge = second
        #expect(input.consume(.leftMouseDragged, at: p, clicks: 1).0)
        let (consumed, close) = input.consume(.leftMouseUp, at: p, clicks: 1)
        #expect(consumed && close == nil)
        #expect(!input.consume(.leftMouseDown, at: .zero, clicks: 1).0)
        #expect(!input.consume(.leftMouseUp, at: p, clicks: 1).0)
        #expect(input.consume(.leftMouseDown, at: p, clicks: 1).0)
        #expect(input.consume(.leftMouseUp, at: p, clicks: 1).1?.target == second)
        input.badge = nil
        #expect(input.consume(.leftMouseDown, at: p, clicks: 2).0)
        #expect(input.consume(.leftMouseUp, at: p, clicks: 2).1 == nil)
    }
}
