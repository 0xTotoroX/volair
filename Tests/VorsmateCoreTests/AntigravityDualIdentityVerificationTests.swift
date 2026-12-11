// [INPUT]: 离线伪造的桌面 AX 树、可配置遍历预算、顺序可控的双端读数替身，以及 opt-in 环境变量 `VOLAIR_VERIFY_ANTIGRAVITY_EMAIL`。
// [OUTPUT]: 桌面 Settings 侧栏精确匹配、预算截断/AX 读取失败拒收、多窗口/多候选/设置缺失/错邮箱/前后读数变化回归测试，与可重复运行的实机核验入口。
// [POS]: VorsmateCoreTests 双端切号身份核验回归与实机集成测试；常规 `swift test` 无需权限或真实客户端。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import ApplicationServices
import Foundation
import Testing
import VorsmateCore

@testable import VorsmateSystem

private struct FakeAXNode: AntigravityDesktopAXNode {
    let roleValue: String?
    let titleValue: String?
    let domClasses: [String]
    let childNodes: [FakeAXNode]
    let roleError: Error?
    let titleError: Error?
    let domClassListError: Error?
    let childrenError: Error?

    init(
        role: String?,
        title: String? = nil,
        domClassList: [String] = [],
        children: [FakeAXNode] = [],
        roleError: Error? = nil,
        titleError: Error? = nil,
        domClassListError: Error? = nil,
        childrenError: Error? = nil
    ) {
        self.roleValue = role
        self.titleValue = title
        self.domClasses = domClassList
        self.childNodes = children
        self.roleError = roleError
        self.titleError = titleError
        self.domClassListError = domClassListError
        self.childrenError = childrenError
    }

    func role() throws -> String? {
        if let roleError { throw roleError }
        return roleValue
    }

    func title() throws -> String? {
        if let titleError { throw titleError }
        return titleValue
    }

    func domClassList() throws -> [String] {
        if let domClassListError { throw domClassListError }
        return domClasses
    }

    func children() throws -> [FakeAXNode] {
        if let childrenError { throw childrenError }
        return childNodes
    }
}

private func makeSettingsWindow(
    sidebarChildren: [FakeAXNode],
    dialogContentChildren: [FakeAXNode] = [],
    outerWindowChildren: [FakeAXNode] = []
) -> FakeAXNode {
    let sidebar = FakeAXNode(role: "AXGroup", children: sidebarChildren)
    let content = FakeAXNode(role: "AXGroup", children: dialogContentChildren)
    let dialog = FakeAXNode(
        role: "AXGroup",
        domClassList: ["agy-dialog", "settings-dialog"],
        children: [FakeAXNode(role: "AXGroup", children: [sidebar, content])])
    let backdrop = FakeAXNode(
        role: "AXGroup",
        domClassList: ["settings-modal-backdrop"],
        children: [dialog])
    let webArea = FakeAXNode(role: "AXWebArea", children: outerWindowChildren + [backdrop])
    return FakeAXNode(role: "AXWindow", children: [webArea])
}

private final class StepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []

    func append(_ event: String) {
        lock.withLock { items.append(event) }
    }

    func snapshot() -> [String] {
        lock.withLock { items }
    }
}

private final class SequenceIdentityDriver: AntigravityDesktopIdentityDriver, AntigravityCLIIdentityDriver,
    @unchecked Sendable
{
    private let lock = NSLock()
    private let label: String
    private let fallbackError: Error
    private let recorder: StepRecorder?
    private var responses: [Result<String, Error>]
    private var count = 0

    init(
        label: String,
        responses: [Result<String, Error>],
        fallbackError: Error,
        recorder: StepRecorder? = nil
    ) {
        self.label = label
        self.responses = responses
        self.fallbackError = fallbackError
        self.recorder = recorder
    }

    var callCount: Int {
        lock.withLock { count }
    }

    func readAuthenticatedEmail() async throws -> String {
        let (index, next): (Int, Result<String, Error>) = lock.withLock {
            count += 1
            let response = responses.isEmpty ? .failure(fallbackError) : responses.removeFirst()
            return (count, response)
        }
        recorder?.append("\(label)#\(index)")
        return try next.get()
    }
}

@Test("桌面 Settings 提取器仅采信唯一上下文中的直接兄弟账号按钮邮箱并忽略别处邮箱")
func desktopExtractorReadsUniqueSidebarAccountButton() throws {
    let window = makeSettingsWindow(
        sidebarChildren: [
            FakeAXNode(role: "AXHeading", title: "Settings"),
            FakeAXNode(role: "AXButton", title: "General"),
            FakeAXNode(role: "AXButton", title: "Models"),
            FakeAXNode(
                role: "AXStaticText",
                title: "Static decoy@example.com",
                // 终叶角色不得被展开或扫描正文。
                childrenError: AntigravityDesktopIdentityError.axReadFailed(AXError.cannotComplete.rawValue)),
            FakeAXNode(
                role: "AXGroup",
                children: [FakeAXNode(role: "AXButton", title: "Nested nested@example.com")]),
            FakeAXNode(role: "AXButton", title: "Totoro User Alice.Target+1@Example.COM"),
        ],
        dialogContentChildren: [
            FakeAXNode(role: "AXButton", title: "Content content@example.com"),
            FakeAXNode(role: "AXStaticText", title: "Signed in as other@example.com"),
        ],
        outerWindowChildren: [
            FakeAXNode(
                role: "AXGroup",
                children: [
                    FakeAXNode(role: "AXHeading", title: "Settings"),
                    FakeAXNode(role: "AXButton", title: "MainWindow outside@example.com"),
                ])
        ])

    let email = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: [window])
    #expect(email == "alice.target+1@example.com")
}

@Test("桌面 Settings 提取器拒绝设置未打开、缺少节点、别处邮箱与非法标题格式")
func desktopExtractorRejectsMissingSettingsAndWrongContext() {
    #expect(throws: AntigravityDesktopIdentityError.noDesktopWindow) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: [FakeAXNode]())
    }

    let closedWindow = FakeAXNode(
        role: "AXWindow",
        children: [
            FakeAXNode(
                role: "AXWebArea",
                children: [
                    FakeAXNode(
                        role: "AXGroup",
                        children: [
                            FakeAXNode(role: "AXHeading", title: "Settings"),
                            FakeAXNode(role: "AXButton", title: "Totoro user@example.com"),
                        ])
                ])
        ])
    #expect(throws: AntigravityDesktopIdentityError.settingsNotOpen) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: [closedWindow])
    }

    let missingDialogWindow = FakeAXNode(
        role: "AXWindow",
        children: [
            FakeAXNode(
                role: "AXGroup",
                domClassList: ["settings-modal-backdrop"],
                children: [
                    FakeAXNode(
                        role: "AXGroup",
                        children: [
                            FakeAXNode(role: "AXHeading", title: "Settings"),
                            FakeAXNode(role: "AXButton", title: "Totoro user@example.com"),
                        ])
                ])
        ])
    #expect(throws: AntigravityDesktopIdentityError.settingsDialogMissing) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: [missingDialogWindow])
    }

    let missingHeadingWindow = makeSettingsWindow(sidebarChildren: [
        FakeAXNode(role: "AXHeading", title: "Account"),
        FakeAXNode(role: "AXButton", title: "Totoro user@example.com"),
    ])
    #expect(throws: AntigravityDesktopIdentityError.settingsHeadingMissing) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: [missingHeadingWindow])
    }

    let elsewhereOnlyWindow = makeSettingsWindow(
        sidebarChildren: [
            FakeAXNode(role: "AXHeading", title: "Settings"),
            FakeAXNode(role: "AXButton", title: "General"),
            FakeAXNode(role: "AXStaticText", title: "Totoro static@example.com"),
            FakeAXNode(
                role: "AXGroup",
                children: [FakeAXNode(role: "AXButton", title: "Totoro nested@example.com")]),
        ],
        dialogContentChildren: [
            FakeAXNode(role: "AXButton", title: "Totoro content@example.com")
        ])
    #expect(throws: AntigravityDesktopIdentityError.accountButtonMissing) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: [elsewhereOnlyWindow])
    }

    let badFormatWindow = makeSettingsWindow(sidebarChildren: [
        FakeAXNode(role: "AXHeading", title: "Settings"),
        FakeAXNode(role: "AXButton", title: "Totoro\nnewline@example.com"),
        FakeAXNode(role: "AXButton", title: "bare@example.com"),
        FakeAXNode(role: "AXButton", title: "Totoro trailing@example.com extra"),
    ])
    #expect(throws: AntigravityDesktopIdentityError.accountButtonMissing) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: [badFormatWindow])
    }
}

@Test("桌面 Settings 提取器拒绝多窗口与多候选")
func desktopExtractorRejectsMultipleWindowsAndMultipleCandidates() {
    let validWindow = makeSettingsWindow(sidebarChildren: [
        FakeAXNode(role: "AXHeading", title: "Settings"),
        FakeAXNode(role: "AXButton", title: "Totoro a@example.com"),
    ])
    let emptyWindow = FakeAXNode(role: "AXWindow")

    #expect(throws: AntigravityDesktopIdentityError.multipleDesktopWindows(2)) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: [validWindow, emptyWindow])
    }

    let multiCandidatesWindow = makeSettingsWindow(sidebarChildren: [
        FakeAXNode(role: "AXHeading", title: "Settings"),
        FakeAXNode(role: "AXButton", title: "First a@example.com"),
        FakeAXNode(role: "AXButton", title: "Second b@example.com"),
    ])
    #expect(throws: AntigravityDesktopIdentityError.multipleAccountCandidates(2)) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: [multiCandidatesWindow])
    }

    let duplicateHeadingWindow = makeSettingsWindow(
        sidebarChildren: [
            FakeAXNode(role: "AXHeading", title: "Settings"),
            FakeAXNode(role: "AXButton", title: "Totoro a@example.com"),
        ],
        dialogContentChildren: [
            FakeAXNode(role: "AXHeading", title: "Settings")
        ])
    #expect(throws: AntigravityDesktopIdentityError.ambiguousSettingsHeading(2)) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: [duplicateHeadingWindow])
    }
}

@Test("遍历预算截断或子树 AX 读取失败时即使已见首个候选也不得误报唯一")
func desktopExtractorRejectsTruncatedSubtreeAndAXReadFailure() throws {
    let firstBackdrop = FakeAXNode(
        role: "AXGroup",
        domClassList: ["settings-modal-backdrop"],
        children: [
            FakeAXNode(
                role: "AXGroup",
                domClassList: ["agy-dialog"],
                children: [
                    FakeAXNode(role: "AXHeading", title: "Settings"),
                    FakeAXNode(role: "AXButton", title: "Totoro first@example.com"),
                ])
        ])
    let hiddenSecondBackdrop = FakeAXNode(
        role: "AXGroup",
        domClassList: ["settings-modal-backdrop"],
        children: [
            FakeAXNode(
                role: "AXGroup",
                domClassList: ["agy-dialog"],
                children: [
                    FakeAXNode(role: "AXHeading", title: "Settings"),
                    FakeAXNode(role: "AXButton", title: "Totoro second@example.com"),
                ])
        ])

    // 1. 深度预算截断：先命中第一候选，但第二候选藏在深度边界外，必须报验证不完整。
    let deepWindow = FakeAXNode(
        role: "AXWindow",
        children: [
            FakeAXNode(
                role: "AXWebArea",
                children: [
                    firstBackdrop,
                    FakeAXNode(
                        role: "AXGroup",
                        children: [
                            FakeAXNode(role: "AXGroup", children: [hiddenSecondBackdrop])
                        ]),
                ])
        ])
    #expect(throws: AntigravityDesktopIdentityError.incompleteTraversal) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(
            fromWindows: [deepWindow],
            budget: .init(maxDepth: 2, maxVisitedNodes: 100))
    }

    // 2. 节点预算截断：在 agy-dialog 内先命中第一个 Settings 侧栏，第二个 Settings 侧栏落在节点边界外，必须拒收。
    let dialogNodeBudgetWindow = FakeAXNode(
        role: "AXWindow",
        children: [
            FakeAXNode(
                role: "AXGroup",
                domClassList: ["settings-modal-backdrop"],
                children: [
                    FakeAXNode(
                        role: "AXGroup",
                        domClassList: ["agy-dialog"],
                        children: [
                            FakeAXNode(
                                role: "AXGroup",
                                children: [
                                    FakeAXNode(role: "AXHeading", title: "Settings"),
                                    FakeAXNode(role: "AXButton", title: "Totoro first@example.com"),
                                ]),
                            FakeAXNode(role: "AXGroup"),
                            FakeAXNode(
                                role: "AXGroup",
                                children: [
                                    FakeAXNode(role: "AXHeading", title: "Settings"),
                                    FakeAXNode(role: "AXButton", title: "Totoro second@example.com"),
                                ]),
                        ])
                ])
        ])
    #expect(throws: AntigravityDesktopIdentityError.incompleteTraversal) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(
            fromWindows: [dialogNodeBudgetWindow],
            budget: .init(maxDepth: 10, maxVisitedNodes: 3))
    }

    // 3. 完整检查到边界深度且仅剩终叶子节点时，正常通过。
    let exactBoundaryWindow = FakeAXNode(
        role: "AXWindow",
        children: [
            FakeAXNode(
                role: "AXGroup",
                domClassList: ["settings-modal-backdrop"],
                children: [
                    FakeAXNode(
                        role: "AXGroup",
                        domClassList: ["agy-dialog"],
                        children: [
                            FakeAXNode(
                                role: "AXGroup",
                                children: [
                                    FakeAXNode(role: "AXHeading", title: "Settings"),
                                    FakeAXNode(role: "AXButton", title: "Totoro exact@example.com"),
                                ])
                        ])
                ])
        ])
    let exactEmail = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(
        fromWindows: [exactBoundaryWindow],
        budget: .init(maxDepth: 1, maxVisitedNodes: 2))
    #expect(exactEmail == "exact@example.com")

    // 4. 兄弟子树发生 cannotComplete / invalidUIElement 实际 AX 错误，不得当成普通叶子跳过。
    let cannotComplete = AntigravityDesktopIdentityError.axReadFailed(AXError.cannotComplete.rawValue)
    let brokenSiblingWindow = FakeAXNode(
        role: "AXWindow",
        children: [
            FakeAXNode(
                role: "AXWebArea",
                children: [
                    firstBackdrop,
                    FakeAXNode(role: "AXGroup", childrenError: cannotComplete),
                ])
        ])
    #expect(throws: cannotComplete) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(fromWindows: [brokenSiblingWindow])
    }

    let invalidElement = AntigravityDesktopIdentityError.axReadFailed(AXError.invalidUIElement.rawValue)
    let brokenSidebarButtonWindow = makeSettingsWindow(sidebarChildren: [
        FakeAXNode(role: "AXHeading", title: "Settings"),
        FakeAXNode(role: "AXButton", title: "Totoro first@example.com"),
        FakeAXNode(role: "AXButton", titleError: invalidElement),
    ])
    #expect(throws: invalidElement) {
        _ = try AntigravityDesktopIdentityExtractor.extractAuthenticatedEmail(
            fromWindows: [brokenSidebarButtonWindow])
    }
}

@Test("双端核验按 桌面(前) → 新开普通 agy → 桌面(后) 无缓存顺序执行且三读一致才通过")
func dualVerifierExecutesUncachedThreeStepOrderAndMatches() async throws {
    let recorder = StepRecorder()
    let desktop = SequenceIdentityDriver(
        label: "desktop",
        responses: [.success("Target@Example.com"), .success("target@example.com")],
        fallbackError: AntigravityDesktopIdentityError.settingsNotOpen,
        recorder: recorder)
    let cli = SequenceIdentityDriver(
        label: "cli",
        responses: [.success("target@example.com")],
        fallbackError: AntigravityCLIIdentityError.notAuthenticated,
        recorder: recorder)
    let verifier = AntigravityDualIdentityVerifier(desktopReader: desktop, cliReader: cli)

    let result = try await verifier.verify(expectedEmail: "  TARGET@example.com ")
    #expect(
        result
            == AntigravityDualIdentityVerificationResult(
                expectedEmail: "target@example.com",
                desktopBefore: "target@example.com",
                cli: "target@example.com",
                desktopAfter: "target@example.com"))
    #expect(recorder.snapshot() == ["desktop#1", "cli#1", "desktop#2"])
}

@Test("双端核验明确拒绝非法目标邮箱、设置缺失、错邮箱与前后读数变化")
func dualVerifierRejectsMismatchMissingSettingsCliFailureAndChangedDesktop() async {
    func makePair(
        desktopResponses: [Result<String, Error>],
        cliResponses: [Result<String, Error>]
    ) -> (SequenceIdentityDriver, SequenceIdentityDriver, AntigravityDualIdentityVerifier) {
        let desktop = SequenceIdentityDriver(
            label: "desktop",
            responses: desktopResponses,
            fallbackError: AntigravityDesktopIdentityError.settingsNotOpen)
        let cli = SequenceIdentityDriver(
            label: "cli",
            responses: cliResponses,
            fallbackError: AntigravityCLIIdentityError.notAuthenticated)
        return (desktop, cli, AntigravityDualIdentityVerifier(desktopReader: desktop, cliReader: cli))
    }

    do {
        let (desktop, cli, verifier) = makePair(
            desktopResponses: [.success("target@example.com")],
            cliResponses: [.success("target@example.com")])
        await #expect(throws: AntigravityDualIdentityVerificationError.invalidExpectedEmail) {
            _ = try await verifier.verify(expectedEmail: "not-an-email")
        }
        #expect(desktop.callCount == 0 && cli.callCount == 0)
    }

    do {
        let (desktop, cli, verifier) = makePair(
            desktopResponses: [.failure(AntigravityDesktopIdentityError.settingsNotOpen)],
            cliResponses: [.success("target@example.com")])
        await #expect(throws: AntigravityDualIdentityVerificationError.desktopBeforeFailed(.settingsNotOpen)) {
            _ = try await verifier.verify(expectedEmail: "target@example.com")
        }
        #expect(desktop.callCount == 1 && cli.callCount == 0)
    }

    do {
        let (desktop, cli, verifier) = makePair(
            desktopResponses: [.success("old@example.com")],
            cliResponses: [.success("target@example.com")])
        await #expect(
            throws: AntigravityDualIdentityVerificationError.desktopBeforeMismatch(
                actual: "old@example.com", expected: "target@example.com")
        ) {
            _ = try await verifier.verify(expectedEmail: "target@example.com")
        }
        #expect(desktop.callCount == 1 && cli.callCount == 0)
    }

    do {
        let (desktop, cli, verifier) = makePair(
            desktopResponses: [.success("target@example.com"), .success("target@example.com")],
            cliResponses: [.success("other@example.com")])
        await #expect(
            throws: AntigravityDualIdentityVerificationError.cliMismatch(
                actual: "other@example.com", expected: "target@example.com")
        ) {
            _ = try await verifier.verify(expectedEmail: "target@example.com")
        }
        #expect(desktop.callCount == 1 && cli.callCount == 1)
    }

    do {
        let (desktop, cli, verifier) = makePair(
            desktopResponses: [.success("target@example.com"), .success("target@example.com")],
            cliResponses: [.failure(AntigravityCLIIdentityError.notAuthenticated)])
        await #expect(throws: AntigravityDualIdentityVerificationError.cliFailed(.notAuthenticated)) {
            _ = try await verifier.verify(expectedEmail: "target@example.com")
        }
        #expect(desktop.callCount == 1 && cli.callCount == 1)
    }

    do {
        let (desktop, cli, verifier) = makePair(
            desktopResponses: [.success("target@example.com"), .success("drifted@example.com")],
            cliResponses: [.success("target@example.com")])
        await #expect(
            throws: AntigravityDualIdentityVerificationError.desktopChangedDuringVerification(
                before: "target@example.com", after: "drifted@example.com", expected: "target@example.com")
        ) {
            _ = try await verifier.verify(expectedEmail: "target@example.com")
        }
        #expect(desktop.callCount == 2 && cli.callCount == 1)
    }

    do {
        let (desktop, cli, verifier) = makePair(
            desktopResponses: [
                .success("target@example.com"),
                .failure(AntigravityDesktopIdentityError.settingsNotOpen),
            ],
            cliResponses: [.success("target@example.com")])
        await #expect(throws: AntigravityDualIdentityVerificationError.desktopAfterFailed(.settingsNotOpen)) {
            _ = try await verifier.verify(expectedEmail: "target@example.com")
        }
        #expect(desktop.callCount == 2 && cli.callCount == 1)
    }
}

@Test("CLI 身份客户端离线解析与错误分类")
func cliIdentityClientParsesStatusLineAndClassifiesErrors() async throws {
    let payloadData = Data(#"{"email":"  User@Example.COM ","agent_state":"idle","product":"agy"}"#.utf8)
    let parsed = try #require(AntigravityCLIIdentityClient.parseStatusLinePayload(payloadData))
    #expect(parsed.verifiedEmail == "user@example.com")
    #expect(AntigravityCLIIdentityClient.shellQuote("/tmp/a'b/capture.sh") == "'/tmp/a'\\''b/capture.sh'")

    let missingClient = AntigravityCLIIdentityClient(
        locateExecutable: { nil },
        captureStatusLine: { _, _, _ in nil })
    await #expect(throws: AntigravityCLIIdentityError.missingCLI) {
        _ = try await missingClient.readAuthenticatedEmail()
    }

    let timedOutClient = AntigravityCLIIdentityClient(
        locateExecutable: { URL(fileURLWithPath: "/usr/local/bin/agy") },
        captureStatusLine: { _, _, _ in nil })
    await #expect(throws: AntigravityCLIIdentityError.timedOut) {
        _ = try await timedOutClient.readAuthenticatedEmail()
    }

    let unauthenticatedClient = AntigravityCLIIdentityClient(
        locateExecutable: { URL(fileURLWithPath: "/usr/local/bin/agy") },
        captureStatusLine: { _, _, _ in AntigravityStatusLinePayload(email: "", agentState: "idle", product: "agy") })
    await #expect(throws: AntigravityCLIIdentityError.notAuthenticated) {
        _ = try await unauthenticatedClient.readAuthenticatedEmail()
    }
}

@Test(
    "实机核验：Antigravity 桌面（前）→ 新开普通 agy → 桌面（后）三读一致匹配目标邮箱",
    .enabled(
        if: AntigravityDualIdentityVerifier.hasOptInEnvironmentVariable(),
        "未设置 VOLAIR_VERIFY_ANTIGRAVITY_EMAIL，跳过实机双端身份核验"
    )
)
func verifyAntigravityDualClientIdentityLive() async throws {
    let expectedEmail = try #require(AntigravityDualIdentityVerifier.rawExpectedEmail())
    let verifier = AntigravityDualIdentityVerifier()
    let result = try await verifier.verify(expectedEmail: expectedEmail)
    #expect(result.desktopBefore == result.expectedEmail)
    #expect(result.cli == result.expectedEmail)
    #expect(result.desktopAfter == result.expectedEmail)
}
