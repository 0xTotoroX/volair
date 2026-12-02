import Testing
import VorsmateSystem

@testable import Vorsmate

@Suite("构建产物清理入口")
@MainActor
struct MoleCleanupModelTests {
    @Test("首次点按直接提交自动范围，已有自定义目录优先")
    func submitWithoutConfiguration() async {
        for roots in [[], ["/example/Projects"]] {
            let model = MoleCleanupModel(
                preview: false, keepTrash: nil, roots: roots,
                persist: { _, _ in Issue.record("点按清理不应更改目录设置") },
                execute: { action in
                    guard case .projects(let received) = action else {
                        Issue.record("应提交构建清理")
                        return ""
                    }
                    #expect(received == roots)
                    return "本次清理 0 KB"
                })
            model.activate()
            model.cleanProjects()
            #expect(model.busy)
            for _ in 0..<100 where model.busy { try? await Task.sleep(for: .milliseconds(5)) }
            #expect(model.status == "本次清理 0 KB")
        }
    }
}
