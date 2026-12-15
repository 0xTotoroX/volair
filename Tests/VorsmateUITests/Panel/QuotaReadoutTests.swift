// [INPUT]: 虚构的读取时间、账号、额度、失败和重试场景。
// [OUTPUT]: 核对两种额度视图的无身份初次查询、时效文案、时间边界、辅助功能和固定行高。
// [POS]: 原生额度反馈的离线回归，不连接真实账号。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import Testing
import VorsmateSystem

@testable import Vorsmate

@MainActor
@Suite("额度读数的时效")
struct QuotaReadoutTests {
    @Test("首次读取失败不能把失败时间当作成功时间")
    func missing() async throws {
        let feed = AgentQuotaFeed()
        await feed.refresh(.codex, identify: { nil }, read: { _ in [] })
        let result = try #require(feed.readings[.codex])
        #expect(result.lastSuccess == nil)
        let failed = QuotaReadout(readAt: result.lastSuccess, pending: false, failed: result.failed)
        #expect(failed.title() == "暂不可用")
        #expect(QuotaReadout(readAt: nil, pending: false, failed: false).title() == "未读取")
        #expect(QuotaReadout(readAt: nil, pending: true, failed: true).title() == "读取中")
    }

    @Test("跨天保留日期，跨年不把上年的记录误认成今天")
    func calendarDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 28800))
        func date(_ year: Int, _ day: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: year, month: 12, day: day, hour: 8, minute: 5)))
        }
        let now = try date(2026, 13)
        let old = try date(2026, 12)
        let lastYear = try date(2025, 13)
        #expect(QuotaReadout.current(now).title(now: now, calendar: calendar) == "读取于 08:05")
        #expect(QuotaReadout.recorded(old).title(now: now, calendar: calendar) == "上次 12/12 08:05")
        #expect(QuotaReadout.failed(lastYear).title(now: now, calendar: calendar) == "更新失败 · 上次 2025/12/13")
    }

    @Test("相同的 84% 可以分清本次成功与更新失败，重试后清掉故障")
    func sameReading() throws {
        let flag = "--preview-antigravity-failure"
        #expect(!PreviewOptions(arguments: [flag]).antigravityFailure)
        let model = AppModel(previewOptions: PreviewOptions(arguments: ["--preview", flag]))
        defer { model.stop() }
        let accounts = model.antigravity.webAccounts
        let fresh = try #require(accounts.first)
        var previous = try #require(accounts.last)
        let date = try #require(previous.readAt)
        for account in [fresh, previous] {
            #expect(AntigravityQuotaPool.gemini.readings(in: account.groups).outer?.remainingFraction == 0.84)
        }
        #expect(fresh.readout.hasCurrentReading)
        #expect(previous.readout == .failed(date))
        #expect(!previous.readout.hasCurrentReading)
        #expect(previous.readout.spokenTitle.contains("更新失败"))
        previous.refreshing = true
        #expect(previous.readout == .loading(date))
        #expect(previous.readout.spokenTitle.contains("正在刷新"))
        #expect(!previous.readout.hasCurrentReading)
        model.antigravity.activate()
        model.antigravity.refreshWebAccount(email: previous.email)
        #expect(model.antigravity.webAccounts.last?.readout.hasCurrentReading == true)
    }

    @Test("正常、历史、等待和异常状态都能放在一行，不挤走账号操作", arguments: [false, true])
    func inlineGeometry(reduceMotion: Bool) {
        _ = NSApplication.shared
        let old = Date.now.addingTimeInterval(-2 * 86400)
        let states: [QuotaReadout] = [
            .unread, .loading(nil), .failed(nil), .current(.now), .recorded(old), .loading(old), .failed(old),
        ]
        for state in states {
            let size = NSHostingView(
                rootView: QuotaReadoutLabel(state: state, reduceMotion: reduceMotion)
            ).fittingSize
            #expect(size.height <= 17)
            // 302 点的账号行需要给邮箱、操作按钮与间距留下足够空间。
            #expect(size.width <= 160)
        }
    }
}
