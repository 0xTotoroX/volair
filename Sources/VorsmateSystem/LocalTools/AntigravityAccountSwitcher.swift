// [INPUT]: `agy` 官方登录写入的本机共享钥匙串、Volair 保存的各账号官方登录、Antigravity 桌面进程与语言服务。
// [OUTPUT]: 不重新授权即可同时切换 Antigravity 桌面与新开 CLI 的账号，并独立核对两端实际邮箱。
// [POS]: Volair 的 Antigravity 账号切换器；只复用每个账号已完成的一次官方登录，不操作浏览器账号选择器。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Darwin
import Foundation
import Security
import VorsmateCore

package struct AntigravitySharedLogin: Equatable, Sendable {
    package let email: String
    package let rawJSON: Data

    package var encodedKeychainValue: String {
        AntigravitySharedLoginCodec.encode(self)
    }

    package init(email: String, rawJSON: Data) {
        self.email = AntigravityOfficialOrigin.normalizeEmail(email)
        self.rawJSON = rawJSON
    }
}

package enum AntigravitySharedLoginCodec {
    package static let keychainService = "gemini"
    package static let keychainAccount = "antigravity"
    package static let keychainPrefix = "go-keyring-base64:"

    package static func decode(_ raw: String) throws -> AntigravitySharedLogin? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let data: Data
        if trimmed.hasPrefix(keychainPrefix) {
            guard let decoded = Data(base64Encoded: String(trimmed.dropFirst(keychainPrefix.count))) else {
                throw AntigravityAccountSwitchError.malformedSharedLogin
            }
            data = decoded
        } else {
            data = Data(trimmed.utf8)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let rawEmail = object["id_token_email"] as? String,
            let account = AntigravityAccount(email: rawEmail)
        else {
            throw AntigravityAccountSwitchError.malformedSharedLogin
        }
        guard let token = object["token"] as? [String: Any],
            let refresh = token["refresh_token"] as? String,
            !refresh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw AntigravityAccountSwitchError.incompleteSharedLogin
        }
        return AntigravitySharedLogin(email: account.email, rawJSON: data)
    }

    package static func encode(_ login: AntigravitySharedLogin) -> String {
        keychainPrefix + login.rawJSON.base64EncodedString()
    }
}

package enum AntigravityAccountSwitchError: LocalizedError, Equatable, Sendable {
    case unavailable
    case malformedSharedLogin
    case incompleteSharedLogin
    case keychainUnavailable
    case keychainWriteFailed
    case keychainVerificationFailed
    case missingStoredLogin(String)
    case storedLoginMismatch(actual: String, expected: String)
    case appStorageUnreadable
    case tokenWriteFailed
    case desktopServiceUnavailable
    case desktopReloadCoolingDown(seconds: Int)
    case desktopReloadFailed
    case cliVerificationFailed(String)
    case cliMismatch(actual: String, expected: String)

    package var errorDescription: String? {
        switch self {
        case .unavailable:
            "Antigravity 账号切换器未配置"
        case .malformedSharedLogin:
            "Antigravity 共享登录格式无效，请重新添加该账号"
        case .incompleteSharedLogin:
            "Antigravity 共享登录缺少刷新凭据，请重新添加该账号"
        case .keychainUnavailable:
            "无法读取 macOS 钥匙串中的 Antigravity 登录"
        case .keychainWriteFailed:
            "写入 Antigravity 共享钥匙串失败，原登录已保留"
        case .keychainVerificationFailed:
            "共享钥匙串未确认目标账号，切换已停止"
        case .missingStoredLogin(let email):
            "缺少 \(email) 的切换凭据，请点「添加」完成该账号的一次官方登录"
        case .storedLoginMismatch(let actual, let expected):
            "保存的登录属于 \(actual)，与目标 \(expected) 不符"
        case .appStorageUnreadable:
            "Antigravity 桌面状态文件格式无效，未改写"
        case .tokenWriteFailed:
            "写入 Antigravity CLI 登录缓存失败"
        case .desktopServiceUnavailable:
            "Antigravity 桌面语言服务尚未就绪，请稍后重试"
        case .desktopReloadCoolingDown(let seconds):
            "为避免桌面端黑屏保护，请 \(seconds) 秒后再切换"
        case .desktopReloadFailed:
            "Antigravity 桌面重载失败，请稍后重试"
        case .cliVerificationFailed(let reason):
            "新开 agy 未确认目标账号：\(reason)"
        case .cliMismatch(let actual, let expected):
            "新开 agy 返回 \(actual)，目标为 \(expected)"
        }
    }
}

package protocol AntigravitySharedLoginAccess: Sendable {
    func read() async throws -> AntigravitySharedLogin?
    func write(_ login: AntigravitySharedLogin) async throws
    func remove() async throws
}

package protocol AntigravityLoginVault: Sendable {
    func read(email: String) async throws -> AntigravitySharedLogin?
    func save(_ login: AntigravitySharedLogin) async throws
    func remove(email: String) async throws
}

package struct AntigravityDesktopReloadOutcome: Equatable, Sendable {
    package let desktopRunning: Bool
    package let reloaded: Bool
    package let reason: String?

    package init(desktopRunning: Bool, reloaded: Bool, reason: String? = nil) {
        self.desktopRunning = desktopRunning
        self.reloaded = reloaded
        self.reason = reason
    }
}

package protocol AntigravityDesktopReloading: Sendable {
    func preflight() async throws -> Bool
    func reload() async throws -> AntigravityDesktopReloadOutcome
}

package enum AntigravityDesktopSwitchStatus: Equatable, Sendable {
    case verified(email: String)
    case notRunning
    case unverified(reason: String)
}

package struct AntigravityAccountSwitchOutcome: Equatable, Sendable {
    package let email: String
    package let cliEmail: String
    package let desktop: AntigravityDesktopSwitchStatus

    package init(email: String, cliEmail: String, desktop: AntigravityDesktopSwitchStatus) {
        self.email = email
        self.cliEmail = cliEmail
        self.desktop = desktop
    }
}

package struct AntigravitySharedLoginClient: AntigravitySharedLoginAccess {
    typealias Run = @Sendable (URL, [String], TimeInterval?, Data?) async throws -> LocalToolResult
    typealias WriteLargeItem = @Sendable (Data) throws -> Void

    private static let securityURL = URL(fileURLWithPath: "/usr/bin/security")
    private static let languageServerPath =
        "/Applications/Antigravity.app/Contents/Resources/bin/language_server"
    private static let interactiveLineLimit = 4_096

    private let run: Run
    private let writeLargeItem: WriteLargeItem

    package init() {
        self.init(run: { executable, arguments, timeout, input in
            try await LocalToolProcess.run(executable, arguments, environment: nil, timeout: timeout, input: input)
        })
    }

    init(run: @escaping Run, writeLargeItem: WriteLargeItem? = nil) {
        self.run = run
        self.writeLargeItem = writeLargeItem ?? Self.writeUsingSecurityFramework
    }

    package func read() async throws -> AntigravitySharedLogin? {
        let result = try await run(
            Self.securityURL,
            [
                "find-generic-password", "-s", AntigravitySharedLoginCodec.keychainService,
                "-a", AntigravitySharedLoginCodec.keychainAccount, "-w",
            ],
            10, nil)
        if result.status == 44 { return nil }
        guard result.status == 0 else { throw AntigravityAccountSwitchError.keychainUnavailable }
        return try AntigravitySharedLoginCodec.decode(result.output)
    }

    package func write(_ login: AntigravitySharedLogin) async throws {
        let existing: AntigravitySharedLogin?
        do {
            existing = try await read()
        } catch {
            throw AntigravityAccountSwitchError.keychainUnavailable
        }
        var command = [
            "add-generic-password", "-U", "-s", AntigravitySharedLoginCodec.keychainService,
            "-a", AntigravitySharedLoginCodec.keychainAccount,
        ]
        if existing == nil {
            command += ["-T", "\"\"", "-T", Self.languageServerPath]
        }
        let value = login.encodedKeychainValue
        command += ["-w", value]
        // security -i 逐行读取命令，Base64 载荷不含空格或分隔符。
        let input = Data((command.joined(separator: " ") + "\n").utf8)
        if input.count < Self.interactiveLineLimit {
            let result = try await run(Self.securityURL, ["-q", "-i"], 10, input)
            guard result.status == 0 else { throw AntigravityAccountSwitchError.keychainWriteFailed }
        } else {
            try writeLargeItem(Data(value.utf8))
        }
        guard let readBack = try await read(),
            readBack.encodedKeychainValue == value
        else {
            throw AntigravityAccountSwitchError.keychainVerificationFailed
        }
    }

    package func remove() async throws {
        let result = try await run(
            Self.securityURL,
            [
                "delete-generic-password", "-s", AntigravitySharedLoginCodec.keychainService,
                "-a", AntigravitySharedLoginCodec.keychainAccount,
            ],
            10, nil)
        guard result.status == 0 || result.status == 44 else {
            throw AntigravityAccountSwitchError.keychainWriteFailed
        }
    }

    private static func writeUsingSecurityFramework(_ data: Data) throws {
        var defaultKeychain: SecKeychain?
        guard SecKeychainCopyDefault(&defaultKeychain) == errSecSuccess, let defaultKeychain else {
            throw AntigravityAccountSwitchError.keychainUnavailable
        }
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AntigravitySharedLoginCodec.keychainService,
            kSecAttrAccount as String: AntigravitySharedLoginCodec.keychainAccount,
        ]
        var query = identity
        query[kSecMatchSearchList as String] = [defaultKeychain]
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw AntigravityAccountSwitchError.keychainWriteFailed }

        let trustedApplications: [SecTrustedApplication] = try [securityURL.path, languageServerPath].map { path in
            var application: SecTrustedApplication?
            guard SecTrustedApplicationCreateFromPath(path, &application) == errSecSuccess, let application else {
                throw AntigravityAccountSwitchError.keychainWriteFailed
            }
            return application
        }
        var access: SecAccess?
        guard SecAccessCreate("Antigravity" as CFString, trustedApplications as CFArray, &access) == errSecSuccess,
            let access
        else { throw AntigravityAccountSwitchError.keychainWriteFailed }

        var item = identity
        item[kSecUseKeychain as String] = defaultKeychain
        item[kSecAttrAccess as String] = access
        item[kSecValueData as String] = data
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
            throw AntigravityAccountSwitchError.keychainWriteFailed
        }
    }
}

package struct AntigravityAccountLoginStore: AntigravityLoginVault {
    let service: String

    package init() { service = "app.volair.antigravity-login" }
    init(service: String) { self.service = service }

    private func query(_ email: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: email,
        ]
    }

    package func read(email: String) async throws -> AntigravitySharedLogin? {
        var query = query(email)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw AntigravityAccountSwitchError.keychainUnavailable
        }
        guard let login = try AntigravitySharedLoginCodec.decode(String(decoding: data, as: UTF8.self)) else {
            throw AntigravityAccountSwitchError.missingStoredLogin(email)
        }
        guard login.email == AntigravityOfficialOrigin.normalizeEmail(email) else {
            throw AntigravityAccountSwitchError.storedLoginMismatch(actual: login.email, expected: email)
        }
        return login
    }

    package func save(_ login: AntigravitySharedLogin) async throws {
        let query = query(login.email)
        let data = login.rawJSON
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            item[kSecAttrLabel as String] = "Volair · Antigravity · " + login.email
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else {
                throw AntigravityAccountSwitchError.keychainWriteFailed
            }
        } else if status != errSecSuccess {
            throw AntigravityAccountSwitchError.keychainWriteFailed
        }
    }

    package func remove(email: String) async throws {
        let status = SecItemDelete(query(AntigravityOfficialOrigin.normalizeEmail(email)) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AntigravityAccountSwitchError.keychainWriteFailed
        }
    }
}

package enum AntigravitySwitchFiles {
    package static func read(_ url: URL, fileManager: FileManager = .default) throws -> Data? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    package static func write(_ data: Data, to url: URL, fileManager: FileManager = .default) throws {
        let directory = url.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let temporary = directory.appending(path: ".volair-\(UUID().uuidString)")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { try? fileManager.removeItem(at: temporary) }

        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
        guard rename(temporary.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    package static func remove(_ url: URL, fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: url)
    }

    package static func updatingLastLogin(_ data: Data, email: String) throws -> Data {
        guard var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AntigravityAccountSwitchError.appStorageUnreadable
        }
        object["agy.onboarding.lastLoginUsername"] = email
        if object["jetski.onboarding.lastLoginUsername"] != nil {
            object["jetski.onboarding.lastLoginUsername"] = email
        }
        do {
            return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        } catch {
            throw AntigravityAccountSwitchError.appStorageUnreadable
        }
    }

    package static func tokenFileData(from login: AntigravitySharedLogin) -> Data {
        var data = login.rawJSON
        data.append(0x0A)
        return data
    }
}

package struct AntigravityDesktopRestartState: Equatable, Sendable {
    package let restartCount: Int
    package let lastRestart: Date?
    package let gaveUp: Bool

    package init(restartCount: Int, lastRestart: Date?, gaveUp: Bool) {
        self.restartCount = restartCount
        self.lastRestart = lastRestart
        self.gaveUp = gaveUp
    }
}

package enum AntigravityDesktopRestartLog {
    package static let reloadWindow: TimeInterval = 65
    package static let maximumReloads = 2

    package static func parse(_ text: String, now: Date = .now) -> AntigravityDesktopRestartState {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"

        var restartCount = 0
        var lastRestart: Date?
        var gaveUp = false
        for line in text.split(whereSeparator: \.isNewline).suffix(120) {
            let line = String(line)
            let stamp: Date? = {
                guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { return nil }
                return formatter.date(from: String(line[line.index(after: line.startIndex)..<close]))
            }()
            if line.contains("Starting app (") && line.contains("with dynamic port") {
                restartCount = 0
                lastRestart = nil
                gaveUp = false
            } else if line.contains("Attempting restart ") {
                let pattern = #"Attempting restart (\d+)/(\d+)"#
                if let match = line.range(of: pattern, options: .regularExpression) {
                    let numbers = line[match].split(separator: " ").last?.split(separator: "/") ?? []
                    if numbers.count == 2, let count = Int(numbers[0]) {
                        restartCount = count
                        lastRestart = stamp ?? now
                        gaveUp = false
                    }
                }
            } else if line.contains("Language server crashed 3 times in a row. Giving up.") {
                gaveUp = true
                lastRestart = stamp ?? now
            }
        }
        if let lastRestart, now.timeIntervalSince(lastRestart) > 62, !gaveUp {
            restartCount = 0
            return AntigravityDesktopRestartState(restartCount: 0, lastRestart: nil, gaveUp: false)
        }
        return AntigravityDesktopRestartState(
            restartCount: restartCount, lastRestart: lastRestart, gaveUp: gaveUp)
    }

    package static func cooldownSeconds(
        _ state: AntigravityDesktopRestartState, now: Date = .now
    ) -> Int? {
        guard !state.gaveUp, state.restartCount >= maximumReloads, let last = state.lastRestart else {
            return nil
        }
        let elapsed = now.timeIntervalSince(last)
        guard elapsed < 62 else { return nil }
        return max(5, Int(ceil(62 - elapsed)))
    }
}

package struct AntigravityDesktopReloader: AntigravityDesktopReloading {
    typealias ProcessList = @Sendable () async throws -> [(pid: pid_t, command: String)]
    typealias ReadRestartLog = @Sendable () throws -> String
    typealias Kill = @Sendable (pid_t) -> Bool
    typealias Sleep = @Sendable (Duration) async throws -> Void

    private static let desktopExecutable = "/Applications/Antigravity.app/Contents/MacOS/Antigravity"
    private static let languageServer =
        "/Applications/Antigravity.app/Contents/Resources/bin/language_server"

    private let processList: ProcessList
    private let readRestartLog: ReadRestartLog
    private let kill: Kill
    private let sleep: Sleep
    private let now: @Sendable () -> Date

    package init() {
        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Logs/Antigravity/main.log")
        self.init(
            processList: { try await Self.readProcesses() },
            readRestartLog: { (try? String(contentsOf: logURL, encoding: .utf8)) ?? "" },
            kill: { Darwin.kill($0, SIGTERM) == 0 },
            sleep: { try await Task.sleep(for: $0) },
            now: { .now })
    }

    init(
        processList: @escaping ProcessList,
        readRestartLog: @escaping ReadRestartLog,
        kill: @escaping Kill,
        sleep: @escaping Sleep,
        now: @escaping @Sendable () -> Date
    ) {
        self.processList = processList
        self.readRestartLog = readRestartLog
        self.kill = kill
        self.sleep = sleep
        self.now = now
    }

    package func preflight() async throws -> Bool {
        let processes = try await processList()
        let running = processes.contains { $0.command == Self.desktopExecutable }
        guard running else { return false }
        let state = AntigravityDesktopRestartLog.parse(try readRestartLog(), now: now())
        if let seconds = AntigravityDesktopRestartLog.cooldownSeconds(state, now: now()) {
            throw AntigravityAccountSwitchError.desktopReloadCoolingDown(seconds: seconds)
        }
        return true
    }

    package func reload() async throws -> AntigravityDesktopReloadOutcome {
        let running = try await preflight()
        guard running else {
            return AntigravityDesktopReloadOutcome(desktopRunning: false, reloaded: false)
        }
        var processes = try await processList()
        var oldPIDs = Set(processes.filter { $0.command == Self.languageServer }.map(\.pid))
        if oldPIDs.isEmpty {
            for _ in 0..<15 {
                try await sleep(.milliseconds(200))
                processes = try await processList()
                oldPIDs = Set(processes.filter { $0.command == Self.languageServer }.map(\.pid))
                if !oldPIDs.isEmpty { break }
            }
        }
        guard !oldPIDs.isEmpty else {
            throw AntigravityAccountSwitchError.desktopServiceUnavailable
        }
        for pid in oldPIDs where !kill(pid) {
            throw AntigravityAccountSwitchError.desktopReloadFailed
        }
        for _ in 0..<60 {
            try await sleep(.milliseconds(200))
            let fresh = try await processList()
            let newPIDs = Set(
                fresh.filter { $0.command == Self.languageServer && !oldPIDs.contains($0.pid) }.map(\.pid))
            if !newPIDs.isEmpty {
                try await sleep(.milliseconds(400))
                return AntigravityDesktopReloadOutcome(
                    desktopRunning: true, reloaded: true, reason: "桌面端已重载")
            }
        }
        throw AntigravityAccountSwitchError.desktopReloadFailed
    }

    private static func readProcesses() async throws -> [(pid: pid_t, command: String)] {
        let result = try await LocalToolProcess.run(
            URL(fileURLWithPath: "/bin/ps"), ["-axww", "-o", "pid=,comm="], environment: nil, timeout: 5)
        guard result.status == 0 else { throw AntigravityAccountSwitchError.desktopReloadFailed }
        return result.output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count == 2, let pid = pid_t(fields[0]) else { return nil }
            return (pid, String(fields[1]).trimmingCharacters(in: .whitespaces))
        }
    }
}

package struct AntigravityAccountSwitcher: Sendable {
    package typealias DesktopRead = @Sendable () async throws -> String
    package typealias CLIRead = @Sendable () async throws -> String

    private let shared: any AntigravitySharedLoginAccess
    private let vault: any AntigravityLoginVault
    private let reloader: any AntigravityDesktopReloading
    private let desktopRead: DesktopRead
    private let cliRead: CLIRead
    private let appStorageURL: URL
    private let cliTokenURL: URL
    private let readFile: @Sendable (URL) throws -> Data?
    private let writeFile: @Sendable (URL, Data) throws -> Void

    package init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.init(
            shared: AntigravitySharedLoginClient(),
            vault: AntigravityAccountLoginStore(),
            reloader: AntigravityDesktopReloader(),
            desktopRead: { try await LiveAntigravityDesktopIdentityReader().readOrOpenSettings() },
            cliRead: { try await AntigravityCLIIdentityClient().readAuthenticatedEmail() },
            appStorageURL: home.appending(path: "Library/Application Support/Antigravity/app_storage.json"),
            cliTokenURL: home.appending(path: ".gemini/antigravity-cli/antigravity-oauth-token"))
    }

    package init(
        shared: any AntigravitySharedLoginAccess,
        vault: any AntigravityLoginVault,
        reloader: any AntigravityDesktopReloading,
        desktopRead: @escaping DesktopRead,
        cliRead: @escaping CLIRead,
        appStorageURL: URL,
        cliTokenURL: URL,
        readFile: (@Sendable (URL) throws -> Data?)? = nil,
        writeFile: (@Sendable (URL, Data) throws -> Void)? = nil
    ) {
        self.shared = shared
        self.vault = vault
        self.reloader = reloader
        self.desktopRead = desktopRead
        self.cliRead = cliRead
        self.appStorageURL = appStorageURL
        self.cliTokenURL = cliTokenURL
        self.readFile = readFile ?? { try AntigravitySwitchFiles.read($0) }
        self.writeFile = writeFile ?? { try AntigravitySwitchFiles.write($1, to: $0) }
    }

    /// 只读取当前共享登录；只有邮箱已在账号列表时才保存切换凭据。
    package func captureCurrent(knownEmails: Set<String>) async -> String? {
        guard let login = try? await shared.read(),
            knownEmails.contains(login.email)
        else {
            return nil
        }
        try? await vault.save(login)
        return login.email
    }

    package func capture(email: String) async throws {
        let target = AntigravityOfficialOrigin.normalizeEmail(email)
        guard let login = try await shared.read() else {
            throw AntigravityAccountSwitchError.missingStoredLogin(target)
        }
        guard login.email == target else {
            throw AntigravityAccountSwitchError.storedLoginMismatch(actual: login.email, expected: target)
        }
        try await vault.save(login)
    }

    package func forget(email: String) async {
        try? await vault.remove(email: AntigravityOfficialOrigin.normalizeEmail(email))
    }

    package func switchAccount(to email: String) async throws -> AntigravityAccountSwitchOutcome {
        let target = AntigravityOfficialOrigin.normalizeEmail(email)
        guard let stored = try await vault.read(email: target) else {
            throw AntigravityAccountSwitchError.missingStoredLogin(target)
        }
        guard stored.email == target else {
            throw AntigravityAccountSwitchError.storedLoginMismatch(actual: stored.email, expected: target)
        }

        let previousShared = try await shared.read()
        let previousToken = try readFile(cliTokenURL)
        let previousAppStorage = try readFile(appStorageURL)
        _ = try await reloader.preflight()

        var wroteToken = false
        var wroteAppStorage = false
        var wroteKeychain = false
        var writesComplete = false
        let reload: AntigravityDesktopReloadOutcome
        do {
            try writeFile(cliTokenURL, AntigravitySwitchFiles.tokenFileData(from: stored))
            wroteToken = true
            if let previousAppStorage {
                let updated = try AntigravitySwitchFiles.updatingLastLogin(previousAppStorage, email: target)
                try writeFile(appStorageURL, updated)
                wroteAppStorage = true
            }
            wroteKeychain = true
            try await shared.write(stored)
            writesComplete = true
            reload = try await reloader.reload()
        } catch {
            // The reload preflight may observe a new cooldown after the initial check and before killing the service.
            if writesComplete {
                guard case .desktopReloadCoolingDown? = error as? AntigravityAccountSwitchError else { throw error }
            }
            if wroteKeychain {
                if let previousShared {
                    try? await shared.write(previousShared)
                } else {
                    try? await shared.remove()
                }
            }
            if wroteAppStorage, let previousAppStorage {
                try? writeFile(appStorageURL, previousAppStorage)
            }
            if wroteToken {
                if let previousToken {
                    try? writeFile(cliTokenURL, previousToken)
                } else {
                    AntigravitySwitchFiles.remove(cliTokenURL)
                }
            }
            throw error
        }

        let cliEmail: String
        do {
            cliEmail = AntigravityOfficialOrigin.normalizeEmail(try await cliRead())
        } catch {
            throw AntigravityAccountSwitchError.cliVerificationFailed(error.localizedDescription)
        }
        guard cliEmail == target else {
            throw AntigravityAccountSwitchError.cliMismatch(actual: cliEmail, expected: target)
        }

        let desktop: AntigravityDesktopSwitchStatus
        if reload.desktopRunning {
            do {
                let actual = AntigravityOfficialOrigin.normalizeEmail(try await desktopRead())
                if actual == target {
                    desktop = .verified(email: actual)
                } else {
                    desktop = .unverified(reason: "桌面设置显示 \(actual)，目标为 \(target)")
                }
            } catch {
                desktop = .unverified(reason: error.localizedDescription)
            }
        } else {
            desktop = .notRunning
        }

        if let refreshed = try? await shared.read(), refreshed.email == target {
            try? await vault.save(refreshed)
        }
        return AntigravityAccountSwitchOutcome(email: target, cliEmail: cliEmail, desktop: desktop)
    }
}
