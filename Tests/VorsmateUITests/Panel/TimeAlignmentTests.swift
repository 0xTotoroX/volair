// [INPUT]: 固定公历日期、含夏令时或非整点偏移的时区与拖动位置。
// [OUTPUT]: 确认同一游标位置在两地是真正的同一时刻，越界和换日不会滑入另一天。
// [POS]: 信息页时刻带的纯几何与时区回归，不依赖本机时间。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing
import VorsmateCore

@testable import Vorsmate

@MainActor
@Suite("双时区共用游标")
struct TimeAlignmentTests {
    @Test("跳过与重复的钟点分别占用 23 和 25 小时的实际日长", arguments: [true, false])
    func dst(spring: Bool) throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let date = try #require(
            ISO8601DateFormatter().date(from: spring ? "2026-03-08T16:00:00Z" : "2026-11-01T17:00:00Z"))
        let day = LocalDayTimeline(at: date, timeZone: zone)
        let ticks = ClockBand(day: day, zone: zone).ticks
        #expect(ticks.count == (spring ? 23 : 25))
        #expect(ticks.filter { $0.hour == 1 }.count == (spring ? 1 : 2))
        #expect(ticks.filter { $0.hour == 2 }.count == (spring ? 0 : 1))
        #expect(ticks.map(\.position) == ticks.map(\.position).sorted())
        #expect(ticks.first?.position == 0)
        #expect(TimeAlignmentStrip.minute(at: -4, width: 260, lastMinute: day.lastMinute) == 0)
        #expect(TimeAlignmentStrip.minute(at: 301, width: 260, lastMinute: day.lastMinute) == day.lastMinute)
        for tick in ticks {
            let x = 4 + tick.position * 252
            let min = TimeAlignmentStrip.minute(at: x, width: 260, lastMinute: day.lastMinute)
            let time = TimeComparison(at: day.instant(at: min), localTimeZone: zone)
            #expect(time.local.hour == tick.hour && time.local.minute == 0)
        }
    }

    @Test("半小时与四十五分钟时区的刻度不能吸附到本地整点", arguments: ["Asia/Kathmandu", "Asia/Kolkata"])
    func fractionalOffset(name: String) throws {
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        let zone = try #require(TimeZone(identifier: name))
        let day = LocalDayTimeline(at: Date(timeIntervalSince1970: 1_780_000_000), timeZone: utc)
        let ticks = ClockBand(day: day, zone: zone).ticks
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        #expect(ticks.count == 24)
        for tick in ticks {
            let instant = day.instant(at: tick.position * day.lastMinute)
            #expect(calendar.component(.hour, from: instant) == tick.hour)
            #expect(calendar.component(.minute, from: instant) == 0)
        }
    }
}
