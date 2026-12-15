// [INPUT]: 固定读取时刻、服务端时间、相对提示和旧缓存。
// [OUTPUT]: 验证截止时刻、各周期的更新频率、到期语义和未知值。
// [POS]: 纯本机验证，不请求真实额度。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import SwiftUI
import Testing
import VorsmateSystem

@testable import Vorsmate

@Suite("额度重置倒计时")
struct QuotaResetTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("精确时间优先，官网相对时间锚定读取时刻，歧义提示不猜")
    func reset() throws {
        func window(_ hint: String, _ exact: Date? = nil) -> AntigravityQuotaWindowReading {
            .init(name: "5h", remainingFraction: 0, resetHint: hint, resetAt: exact)
        }
        #expect(QuotaReset.deadline(window("Resets in 3 hours", start), readAt: nil) == start)
        #expect(
            QuotaReset.deadline(window("Resets in 3 hours 15 minutes"), readAt: start)
                == start.addingTimeInterval(11700))
        #expect(QuotaReset.deadline(window("距离重置 2天3小时"), readAt: start) == start.addingTimeInterval(183600))
        #expect(QuotaReset.deadline(window("5分钟后重置"), readAt: start) == start.addingTimeInterval(300))
        #expect(QuotaReset.deadline(window("Resets in 2 days"), readAt: nil) == nil)
        for raw in ["Resets in", "5 hours", "Resets in 7pm", "Resets in 5h 1d", "2026-12-17", "Resets in 1h 1h"] {
            #expect(QuotaReset.deadline(window(raw), readAt: start) == nil)
        }
        let old = try JSONDecoder().decode(
            AntigravityQuotaWindowReading.self, from: Data(#"{"name":"7d","remainingFraction":0}"#.utf8))
        #expect(QuotaReset.deadline(old, readAt: start) == nil)
    }

    @Test("倒计时跨日、跨小时、最后一秒和到期")
    func countdown() {
        func label(_ seconds: Double) -> String { QuotaReset.text(until: start.addingTimeInterval(seconds), at: start) }
        #expect(label(203400) == "2天9时")
        #expect(label(8760) == "2时26分")
        #expect(label(3599) == "59分59秒")
        #expect(label(0.1) == "00分01秒")
        #expect(label(0) == "待刷新")
        #expect(label(-10) == "待刷新")
        #expect(QuotaReset.text(until: start.addingTimeInterval(15), at: start, approximate: true) == "1分")
    }

    @Test("按显示精度推进，到期停止，不需要每秒更新全部额度")
    func schedule() {
        func ticks(_ seconds: Double, approximate: Bool = false) -> [Double] {
            QuotaSchedule(deadline: start.addingTimeInterval(seconds), approximate: approximate)
                .entries(from: start, mode: .normal).prefix(4).map { $0.timeIntervalSince(start) }
        }
        #expect(ticks(2.5) == [0, 0.5, 1.5, 2.5])
        #expect(ticks(62, approximate: true) == [0, 2, 62])
        #expect(ticks(3601) == [0, 1, 2, 3])
        #expect(ticks(86401) == [0, 1, 61, 121])
        #expect(ticks(-1) == [0])
    }
}
