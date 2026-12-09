// [INPUT]: 可控的清理执行替身。
// [OUTPUT]: 单次提交、重复拦截、面板与菜单栏进度和回执验证。
// [POS]: 不触碰真实缓存的界面模型测试。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Foundation
import Testing

@testable import Vorsmate

@Suite("清理系统垃圾入口")
@MainActor
struct MoleCleanupModelTests {
    @Test("直接点按显示菜单栏进度和结果，忙碌时忽略重复点按", arguments: [false, true])
    func singleTap(fails: Bool) async {
        let counter = Counter()
        let feedback = StatusFeedback()
        let model = MoleCleanupModel(feedback: feedback) {
            await counter.record()
            if fails { throw CocoaError(.fileWriteNoPermission) }
            return "已清理 428 MB"
        }
        model.activate()
        model.clean()
        model.clean()
        #expect(model.busy)
        #expect(feedback.progress?.text == "正在清理")
        for _ in 0..<100 where feedback.receipt == nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(await counter.calls == 1)
        #expect(!model.busy && model.failed == fails)
        #expect(feedback.progress == nil)
        #expect(feedback.receipt?.text == model.status)
        #expect(feedback.receipt?.isFailure == fails)
        if !fails { #expect(model.status == "已清理 428 MB") }
    }

    private actor Counter {
        private(set) var calls = 0
        func record() { calls += 1 }
    }
}
