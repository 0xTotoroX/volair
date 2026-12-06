// [INPUT]: 独立连接器契约、Volair 内置应用和当前用户的共享安装位置。
// [OUTPUT]: 选取经过验签且不低于运行服务的连接器，交由 macOS 打开。
// [POS]: 待办页显式连接或升级动作，不负责安装、授权或管理后台。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import Foundation
import Security
import VorsmateCore

struct TasksConnectorSetup: Sendable {
    private let embeddedURL: URL
    private let installedURL: URL

    init(hostBundleURL: URL, homeDirectory: URL) {
        let name = RemindersConnectorContract.appName
        embeddedURL = hostBundleURL.appending(path: "Contents/Helpers").appending(path: name)
        installedURL = homeDirectory.appending(path: RemindersConnectorContract.supportPath)
            .appending(path: "service").appending(path: name)
    }

    var installedBuild: Int? { Self.bundleBuild(at: installedURL) }

    func applicationURL(serviceBuild: Int?) -> URL? {
        let installedBuild = Self.verifiedBuild(at: installedURL)
        let embeddedBuild = Self.verifiedBuild(at: embeddedURL)
        let buildFloor = max(serviceBuild ?? 0, self.installedBuild ?? 0)
        return
            switch RemindersConnectorContract.setupSource(
                installedBuild: installedBuild, embeddedBuild: embeddedBuild, serviceBuild: buildFloor)
        {
        case .installed: installedURL
        case .embedded: embeddedURL
        case nil: nil
        }
    }

    private static func bundleBuild(at url: URL) -> Int? {
        let infoURL = url.appending(path: "Contents/Info.plist")
        guard let info = try? NSDictionary(contentsOf: infoURL, error: ()),
            info["CFBundleIdentifier"] as? String == RemindersConnectorContract.bundleIdentifier,
            let version = info["CFBundleVersion"] as? String,
            let build = Int(version), build > 0
        else { return nil }
        return build
    }

    private static func verifiedBuild(at url: URL) -> Int? {
        guard let build = bundleBuild(at: url), build >= RemindersConnectorContract.minimumSetupBuild else {
            return nil
        }
        let identifier = RemindersConnectorContract.bundleIdentifier
        let rule = "anchor apple generic and identifier \"\(identifier)\""
        var requirement: SecRequirement?
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
            SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
            let code, let requirement,
            SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
        else { return nil }
        return build
    }
}
