// [INPUT]: 可控的清理执行替身。
// [OUTPUT]: 单次提交、重复拦截与界面回执验证。
// [POS]: 不触碰真实缓存的界面模型测试。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Testing

@testable import Vorsmate

@Suite("清理系统垃圾入口")
@MainActor
struct MoleCleanupModelTests {
    @Test("首次点按立即提交，忙碌时忽略重复点按")
    func singleTap() async {
        let counter = Counter()
        let model = MoleCleanupModel {
            await counter.record()
            return "已清理 428 MB"
        }
        model.activate()
        model.clean()
        model.clean()
        #expect(model.busy)
        for _ in 0..<100 where model.busy { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(await counter.calls == 1)
        #expect(model.status == "已清理 428 MB")
    }

    private actor Counter {
        private(set) var calls = 0
        func record() { calls += 1 }
    }
}
