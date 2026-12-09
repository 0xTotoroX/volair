// [INPUT]: 内存预览选项、模块生命周期和不可调用的 CLI 读取替身。
// [OUTPUT]: 模块预览、刷新、打开入口及停用的隔离回归。
// [POS]: 测试 Volair 预览，不启动 CLI 或桌面应用。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Testing

@testable import Vorsmate

@MainActor
@Test("Antigravity 预览刷新只用样例，停用清除读数")
func antigravityPreviewDoesNotRunCLI() {
    let model = AntigravityModel(preview: true, preloadPreviewSnapshot: false) {
        Issue.record("预览调用了真实读数入口")
        return .init(groups: [])
    }
    model.refresh()
    #expect(model.snapshot == nil)
    model.activate()
    model.refresh()
    let sample = model.snapshot
    #expect(sample?.groups.count == 2)
    #expect(model.readAt == nil)
    model.openAntigravity()
    #expect(model.snapshot == sample)
    model.deactivate()
    model.refresh()
    #expect(model.snapshot == nil)
    #expect(!model.refreshing)
}
