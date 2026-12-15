// [INPUT]: 系统更新公开文案、模拟进程归属及原生按钮操作替身。
// [OUTPUT]: 今晚更新的匹配边界、提交前复核、取消和受阻回归测试。
// [POS]: 无人值守隔离测试，不访问钥匙串或真实更新窗口。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Testing
import VorsmateCore

@testable import VorsmateSystem

@Suite("无人值守 · 计划今晚更新")
@MainActor
struct UnattendedSoftwareUpdateTests {
    @Test("仅接受经过验签的系统设置、更新扩展和同一弹层的具名确认按钮")
    func scheduledUpdateOnly() {
        func matches(
            _ texts: [String] = ["输入密码计划今晚更新软件。"],
            buttons: [String] = ["好", "取消"],
            host: String? = "com.apple.systempreferences",
            field: String? = "com.apple.Software-Update-Settings.extension",
            signed: Bool = true, sameHost: Bool = true, fields: Int = 1
        ) -> Bool {
            SoftwareUpdateAuthorization.matches(
                texts: texts, buttons: buttons, hostID: host,
                fieldID: field, signed: signed, sameButtonHost: sameHost, fieldCount: fields)
        }
        #expect(matches())
        #expect(
            matches(
                ["Enter your password to schedule the software update for tonight."],
                buttons: ["Cancel", "OK"]))
        #expect(!matches(["输入密码安装软件更新。"]))
        #expect(!matches(["输入密码以移除后台安全改进。"]))
        #expect(!matches(["输入密码计划今晚更新软件。", "其他请求"]))
        #expect(!matches(["Enter your password to install the software update."]))
        #expect(!matches(buttons: ["好"]))
        #expect(!matches(buttons: ["取消", "好", "好"]))
        #expect(!matches(buttons: ["继续", "取消"]))
        #expect(!matches(host: "com.apple.finder"))
        #expect(!matches(field: nil))
        #expect(!matches(field: "com.apple.Software-Update-Settings.extension.fake"))
        #expect(!matches(signed: false))
        #expect(!matches(sameHost: false))
        #expect(!matches(fields: 0))
        #expect(!matches(fields: 2))
        #expect(
            !SystemUnattendedAuthDriver.matchesEmbeddedAuthService(
                bundleIdentifier: SoftwareUpdateAuthorization.extensionID,
                processNames: ["SoftwareUpdateSettingsExtension"]))
    }

    @Test("更新授权继续服从密码与通行密钥和已弹出请求的开关")
    func preferences() {
        var prefs = UnattendedAuthPreferences()
        #expect(prefs.manualConfirmationReason(for: .credentialAndAppAuth, isExisting: true) == nil)
        prefs.approveExistingDialogs = false
        #expect(prefs.manualConfirmationReason(for: .credentialAndAppAuth, isExisting: true) != nil)
        #expect(prefs.manualConfirmationReason(for: .credentialAndAppAuth, isExisting: false) == nil)
        prefs.approveCredentialAndAppAuth = false
        #expect(prefs.manualConfirmationReason(for: .credentialAndAppAuth, isExisting: false) != nil)
    }

    @Test("只写入和提交一次，等待按钮就绪，沿用关闭复核的真实结果", arguments: [true, false])
    func delayedButton(closed: Bool) async {
        var steps: [String] = []
        let outcome: AuthDialogApprovalResult = closed ? .approved(detail: nil) : .blocked(reason: "仍在")
        let result = await SoftwareUpdateAuthorization.submit(
            validate: {
                steps.append("check")
                return nil
            },
            writeOnce: {
                steps.append("write")
                return true
            },
            ready: { steps.count >= 4 },
            pressOnce: {
                steps.append("press")
                return true
            },
            verify: {
                steps.append("verify")
                return outcome
            },
            wait: {})
        #expect(steps == ["check", "write", "check", "check", "press", "verify"])
        #expect(result == outcome)
    }

    enum Failure: CaseIterable { case beforeWrite, changed, cancelled, refused, disabled, pressFailed }

    @Test("无效请求、控件变化、取消、写入受阻、按钮禁用和按下失败均不补发", arguments: Failure.allCases)
    func failClosed(_ failure: Failure) async {
        var writes = 0
        var presses = 0
        let result = await SoftwareUpdateAuthorization.submit(
            validate: {
                if failure == .beforeWrite || (failure == .changed && writes > 0) {
                    return .leftForUser(reason: "条件已变化")
                }
                return nil
            },
            writeOnce: {
                writes += 1
                return failure != .refused
            },
            ready: { failure != .disabled },
            pressOnce: {
                presses += 1
                return false
            },
            verify: {
                Issue.record("未提交时不应复核关闭")
                return .approved(detail: nil)
            },
            wait: { if failure == .cancelled { throw CancellationError() } })
        #expect(writes == (failure == .beforeWrite ? 0 : 1))
        #expect(presses == (failure == .pressFailed ? 1 : 0))
        if case .approved = result { Issue.record("不应记为已批准") }
    }
}
