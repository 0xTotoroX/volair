// [INPUT]: `com.google.antigravity` 只读 AX 树（或离线假节点）与 `AntigravityCLIIdentityDriver`。
// [OUTPUT]: 「桌面（前）→ 新开普通 agy → 桌面（后）」三步双端身份核验器。
// [POS]: 仅限 VorsmateCoreTests 的双端切号验收测试驱动，不触发按键、激活应用、正文扫描、登录或切号。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import ApplicationServices
import Foundation
import VorsmateCore
import VorsmateSystem

enum AntigravityDualIdentityVerificationError: LocalizedError, Equatable, Sendable {
    case invalidExpectedEmail
    case desktopBeforeFailed(AntigravityDesktopIdentityError)
    case desktopBeforeMismatch(actual: String, expected: String)
    case cliFailed(AntigravityCLIIdentityError)
    case cliMismatch(actual: String, expected: String)
    case desktopAfterFailed(AntigravityDesktopIdentityError)
    case desktopChangedDuringVerification(before: String, after: String, expected: String)

    var errorDescription: String? {
        switch self {
        case .invalidExpectedEmail:
            "预期邮箱格式无效，请通过 \(AntigravityDualIdentityVerifier.expectedEmailEnvKey) 提供完整合法邮箱"
        case .desktopBeforeFailed(let error):
            "首次读取桌面设置身份失败：\(error.localizedDescription)"
        case .desktopBeforeMismatch(let actual, let expected):
            "首次读取桌面设置邮箱不匹配（实际：\(actual)，预期：\(expected)）"
        case .cliFailed(let error):
            "读取新开普通 agy 邮箱失败：\(error.localizedDescription)"
        case .cliMismatch(let actual, let expected):
            "新开普通 agy 邮箱不匹配（实际：\(actual)，预期：\(expected)）"
        case .desktopAfterFailed(let error):
            "复核读取桌面设置身份失败：\(error.localizedDescription)"
        case .desktopChangedDuringVerification(let before, let after, let expected):
            "复核期间桌面设置邮箱发生变化（前：\(before)，后：\(after)，预期：\(expected)）"
        }
    }
}

struct AntigravityDualIdentityVerificationResult: Equatable, Sendable {
    let expectedEmail: String
    let desktopBefore: String
    let cli: String
    let desktopAfter: String
}

struct AntigravityDualIdentityVerifier: Sendable {
    static let expectedEmailEnvKey = "VOLAIR_VERIFY_ANTIGRAVITY_EMAIL"

    private let desktopReader: any AntigravityDesktopIdentityDriver
    private let cliReader: any AntigravityCLIIdentityDriver

    init(
        desktopReader: any AntigravityDesktopIdentityDriver = LiveAntigravityDesktopIdentityReader(),
        cliReader: any AntigravityCLIIdentityDriver = AntigravityCLIIdentityClient()
    ) {
        self.desktopReader = desktopReader
        self.cliReader = cliReader
    }

    static func rawExpectedEmail(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        guard let raw = environment[expectedEmailEnvKey] else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func hasOptInEnvironmentVariable(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        rawExpectedEmail(environment: environment) != nil
    }

    /// 严格按顺序执行三次无缓存真实读取：桌面设置（前）→ 新开普通 `agy` → 桌面设置（后），三者全部等于预期邮箱才通过。
    func verify(expectedEmail rawExpectedEmail: String) async throws -> AntigravityDualIdentityVerificationResult {
        let expected = AntigravityOfficialOrigin.normalizeEmail(rawExpectedEmail)
        guard AntigravityOfficialOrigin.isValidEmail(expected) else {
            throw AntigravityDualIdentityVerificationError.invalidExpectedEmail
        }

        let desktopBefore: String
        do {
            desktopBefore = AntigravityOfficialOrigin.normalizeEmail(try await desktopReader.readAuthenticatedEmail())
        } catch let error as AntigravityDesktopIdentityError {
            throw AntigravityDualIdentityVerificationError.desktopBeforeFailed(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AntigravityDualIdentityVerificationError.desktopBeforeFailed(.axReadFailed(-1))
        }
        guard desktopBefore == expected else {
            throw AntigravityDualIdentityVerificationError.desktopBeforeMismatch(
                actual: desktopBefore, expected: expected)
        }

        let cliEmail: String
        do {
            cliEmail = AntigravityOfficialOrigin.normalizeEmail(try await cliReader.readAuthenticatedEmail())
        } catch let error as AntigravityCLIIdentityError {
            throw AntigravityDualIdentityVerificationError.cliFailed(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AntigravityDualIdentityVerificationError.cliFailed(.unavailable)
        }
        guard cliEmail == expected else {
            throw AntigravityDualIdentityVerificationError.cliMismatch(actual: cliEmail, expected: expected)
        }

        let desktopAfter: String
        do {
            desktopAfter = AntigravityOfficialOrigin.normalizeEmail(try await desktopReader.readAuthenticatedEmail())
        } catch let error as AntigravityDesktopIdentityError {
            throw AntigravityDualIdentityVerificationError.desktopAfterFailed(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AntigravityDualIdentityVerificationError.desktopAfterFailed(.axReadFailed(-1))
        }
        guard desktopAfter == desktopBefore, desktopAfter == expected else {
            throw AntigravityDualIdentityVerificationError.desktopChangedDuringVerification(
                before: desktopBefore, after: desktopAfter, expected: expected)
        }

        return AntigravityDualIdentityVerificationResult(
            expectedEmail: expected,
            desktopBefore: desktopBefore,
            cli: cliEmail,
            desktopAfter: desktopAfter)
    }
}
