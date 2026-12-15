// [INPUT]: 两个虚构的本机账号和可控的额度回包。
// [OUTPUT]: 验证身份隔离、刷新竞争和双列额度的周期、零值与缺项归属。
// [POS]: 信息页额度的账号隔离回归，不操作真实登录。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import Testing
import VorsmateSystem

@testable import Vorsmate

@MainActor
@Suite("信息页额度归属")
struct AgentQuotaOwnershipTests {
    @Test("同一帧关面板又重开，已展开的来源必须重新读取")
    func rapidReopen() async throws {
        _ = NSApplication.shared
        let model = AppModel(previewOptions: .init(arguments: ["--preview", "--preview-agent-quota"]))
        model.panelVisible = true
        let panel = PanelView(
            model: model, maximumHeight: 760, protectInteraction: { _ in }, onHeightChange: { _ in })
        let host = NSHostingController(rootView: panel)
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        defer {
            window.close()
            model.stop()
        }
        window.setContentSize(NSSize(width: 386, height: 760))
        func readAll() async throws -> Bool {
            for _ in 0..<50 {
                host.view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(16))
                if model.agentQuotaFeed.readings.count == AgentQuotaSource.allCases.count { return true }
            }
            return false
        }
        let opened = try await readAll()
        try #require(opened)
        model.panelVisible = false
        #expect(model.agentQuotaFeed.readings.isEmpty)
        model.panelVisible = true
        let reopened = try await readAll()
        #expect(reopened)
    }

    @Test("工具页切换账号时信息页立即失效，查询失败也不能显示上一账号的读数")
    func switchThenFail() async throws {
        let model = AppModel(previewOptions: .init(arguments: ["--preview", "--preview-antigravity"]))
        defer { model.stop() }
        let tool = model.antigravity
        tool.activate()
        let feed = model.agentQuotaFeed
        await feed.refresh(
            .antigravity, identify: { tool.currentCLIEmail },
            read: { _ in AgentQuotaSource.antigravity.preview })
        #expect(feed.readings[.antigravity]?.limits.isEmpty == false)
        tool.switchAccount(email: "beta@example.com")
        #expect(feed.readings[.antigravity] == nil)
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        while tool.switchingEmail != nil && clock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(tool.currentCLIEmail == "beta@example.com")
        await feed.refresh(.antigravity, identify: { tool.currentCLIEmail }, read: { _ in [] })
        #expect(feed.readings[.antigravity]?.limits.isEmpty == true)
        #expect(feed.readings[.antigravity]?.lastSuccess == nil)
    }

    @Test("隐藏再展开先核验身份，只允许同一账号回退旧读数")
    func sameOwnerOrUnknown() async throws {
        let feed = AgentQuotaFeed()
        let a = "a@example.com"
        await feed.refresh(.antigravity, identify: { a }, read: { _ in AgentQuotaSource.antigravity.preview })
        let last = try #require(feed.readings[.antigravity]?.lastSuccess)
        feed.hide()
        #expect(feed.readings.isEmpty)
        await feed.refresh(
            .antigravity, identify: { a },
            read: { owner in
                #expect(owner == a && feed.readings[.antigravity]?.owner == a)
                return []
            })
        #expect(feed.readings[.antigravity]?.lastSuccess == last)
        #expect(feed.readings[.antigravity]?.failed == true)
        await feed.refresh(
            .antigravity, identify: { nil },
            read: { _ in
                Issue.record("身份不明时不能查账号额度")
                return []
            })
        #expect(feed.readings[.antigravity]?.lastSuccess == nil)
        #expect(feed.pending.isEmpty)
    }

    @Test("应用外切号：B 查询失败时不能显示 A，其他来源不受影响")
    func externalChange() async {
        let feed = AgentQuotaFeed()
        await feed.refresh(.codex) { _ in AgentQuotaSource.codex.preview }
        await feed.refresh(
            .antigravity, identify: { "a@example.com" }, read: { _ in AgentQuotaSource.antigravity.preview })
        await feed.refresh(
            .antigravity, identify: { "b@example.com" },
            read: { _ in
                #expect(feed.readings[.antigravity] == nil)
                return []
            })
        #expect(feed.readings[.antigravity]?.limits.isEmpty == true)
        #expect(feed.readings[.antigravity]?.lastSuccess == nil)
        #expect(feed.readings[.codex]?.limits == AgentQuotaSource.codex.preview)
        await feed.refresh(.codex) { _ in [] }
        #expect(feed.readings[.codex]?.lastSuccess == nil)
    }

    @Test("返回前换号，即使旧请求成功也要丢弃", arguments: [true, false])
    func changedDuringQuery(success: Bool) async {
        let feed = AgentQuotaFeed()
        var active = "a@example.com"
        await feed.refresh(.antigravity, identify: { active }, read: { _ in AgentQuotaSource.antigravity.preview })
        await feed.refresh(
            .antigravity, identify: { active },
            read: { _ in
                active = "b@example.com"
                return success ? AgentQuotaSource.antigravity.preview : []
            })
        #expect(feed.readings[.antigravity]?.limits.isEmpty == true)
        #expect(feed.readings[.antigravity]?.owner == nil)
    }

    @Test("切换进行中暂停查询，旧回包无法覆盖后来的账号")
    func lateResponse() async {
        let feed = AgentQuotaFeed()
        let limits = AgentQuotaSource.antigravity.preview
        await feed.refresh(
            .antigravity, identify: { "a@example.com" },
            read: { _ in
                feed.antigravityLoginChanged(changing: true)
                await feed.refresh(
                    .antigravity, identify: { "a@example.com" },
                    read: { _ in
                        Issue.record("切换中不能发布任一账号的额度")
                        return limits
                    })
                feed.antigravityLoginChanged(changing: false)
                await feed.refresh(.antigravity, identify: { "b@example.com" }, read: { _ in Array(limits.prefix(1)) })
                return limits
            })
        #expect(feed.readings[.antigravity]?.owner == "b@example.com")
        #expect(feed.readings[.antigravity]?.limits.count == 1)
        #expect(feed.pending.isEmpty)
    }

    @Test("并行采样必须和前后两次登录核对都一致")
    func verifiedSampling() async {
        let feed = AgentQuotaFeed()
        let owner = "a@example.com"
        var count = 0
        await feed.refreshAntigravity(
            identify: {
                count += 1
                return owner
            },
            query: { (owner, AgentQuotaSource.antigravity.preview) })
        #expect(count == 2)
        #expect(feed.readings[.antigravity]?.owner == owner)
        await feed.refreshAntigravity(
            identify: {
                count += 1
                return count == 3 ? owner : "b@example.com"
            },
            query: { (owner, AgentQuotaSource.antigravity.preview) })
        #expect(count == 4)
        #expect(feed.readings[.antigravity]?.lastSuccess == nil)
        #expect(feed.pending.isEmpty)
    }

    @Test("同帧额度归属不符时不复用同邮箱缓存")
    func conflictingProof() async {
        let feed = AgentQuotaFeed()
        let owner = "current@example.com"
        await feed.refresh(.antigravity, identify: { owner }, read: { _ in AgentQuotaSource.antigravity.preview })
        await feed.refreshAntigravity(
            identify: { owner }, query: { ("other@example.com", AgentQuotaSource.antigravity.preview) })
        #expect(feed.readings[.antigravity]?.limits.isEmpty == true)
        #expect(feed.readings[.antigravity]?.lastSuccess == nil)
        await feed.refresh(.antigravity, identify: { owner }, read: { _ in [] })
        #expect(feed.readings[.antigravity]?.lastSuccess == nil)
    }

    @Test("第二个请求完成后，旧查询与旧身份核对都不能覆盖结果")
    func delayedIdentity() async {
        let feed = AgentQuotaFeed()
        let data = AgentQuotaSource.antigravity.preview
        await feed.refresh(
            .antigravity,
            identify: {
                await feed.refresh(.antigravity, identify: { "b@example.com" }, read: { _ in data })
                return "a@example.com"
            },
            read: { _ in
                Issue.record("旧身份返回时更新已完成，不应继续请求")
                return []
            })
        #expect(feed.readings[.antigravity]?.owner == "b@example.com")
        await feed.refresh(
            .antigravity, identify: { "b@example.com" },
            read: { _ in
                feed.hide()
                return data
            })
        #expect(feed.readings.isEmpty)
        #expect(feed.pending.isEmpty)
    }

    @Test("双列按模型与真实周期匹配，空位和耗尽可分辨")
    func pair() throws {
        let values = AgentQuotaSource.antigravity.preview
        let pair = try #require(QuotaComparison(limits: [values[1], values[0], values[3]]))
        #expect(pair.windows == ["5h", "7d"])
        #expect(pair.reading(group: pair.left, window: "7d")?.remaining == 0)
        #expect(pair.reading(group: pair.right, window: "5h") == nil)
        #expect(pair.reading(group: pair.right, window: "7d")?.remaining == 9)
        #expect(QuotaComparison(limits: [values[0], values[1]]) == nil)
        #expect(QuotaComparison(limits: AgentQuotaSource.codex.preview) == nil)
    }
}
