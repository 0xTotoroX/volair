// [INPUT]: 本机网盘连接器、面板生命周期及可替换的 Finder／浏览器入口。
// [OUTPUT]: 查看挂载状态、按需启停，以及分别打开 OpenList 首页和 rclone 管理页。
// [POS]: 用户发起的后台工作完成后回读状态；关闭面板不会中断在途操作。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import VorsmateCore
import VorsmateSystem

@MainActor
final class OpenListModel: ObservableObject, VorsmatePlugin {
    enum Action {
        case refresh, start, stop, web, site

        var progress: String {
            switch self {
            case .refresh: "正在读取状态"
            case .start: "正在开启"
            case .stop: "正在关闭"
            case .web: "正在打开 rclone 管理"
            case .site: "正在打开 OpenList"
            }
        }
    }

    let id = PluginID.openList
    @Published private(set) var status: OpenListStatus?
    @Published private(set) var pending: Action?
    @Published private(set) var error: OpenListError?
    @Published private(set) var feedback: String?
    private let client: any OpenListClientProtocol
    private let showURL: (URL) -> Bool
    private let openMounts: () -> Bool
    private let openConfiguration: () -> Void
    private var active = false

    init(
        client: any OpenListClientProtocol, showURL: @escaping (URL) -> Bool,
        openMounts: @escaping () -> Bool, openConfiguration: @escaping () -> Void
    ) {
        self.client = client
        self.showURL = showURL
        self.openMounts = openMounts
        self.openConfiguration = openConfiguration
    }

    convenience init(client: any OpenListClientProtocol = OpenListClient()) {
        self.init(
            client: client, showURL: { NSWorkspace.shared.open($0) },
            openMounts: {
                let home = FileManager.default.homeDirectoryForCurrentUser
                let entry = home.appending(path: "网盘")
                let folder =
                    FileManager.default.fileExists(atPath: entry.path)
                    ? entry : home.appending(path: "OpenListMounts")
                return NSWorkspace.shared.open(folder)
            },
            openConfiguration: {
                let folder = OpenListClient.connectorDirectory
                do {
                    try FileManager.default.createDirectory(
                        at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    _ = NSWorkspace.shared.open(folder)
                } catch {
                    NSWorkspace.shared.activateFileViewerSelecting([folder.deletingLastPathComponent()])
                }
            })
    }

    static func preview() -> OpenListModel {
        OpenListModel(
            client: PreviewOpenListClient(), showURL: { _ in true }, openMounts: { true }, openConfiguration: {})
    }

    var registration: PanelPluginRegistration {
        PanelPluginRegistration(
            plugin: self, changes: objectWillChange, indicator: { self.indicator },
            row: { OpenListSection(model: self, expanded: $0.expanded) })
    }

    var indicator: PanelPluginIndicator {
        if let pending, pending != .refresh { return .active }
        return error == nil || error == .missingConnector ? .none : .error
    }

    var summary: String {
        if let pending { return pending.progress }
        if error == .missingConnector { return "未配置" }
        if let error { return status == nil || error == .unavailable ? "暂不可用" : "操作未完成" }
        guard let status else { return "按需开启" }
        if status.mounted > 0 { return "已挂载" }
        return status.connectionLoaded ? "连接已开启" : "已关闭"
    }

    func activate() { active = true }
    func deactivate() { active = false }
    func panelDidChangeVisibility(_ visible: Bool) {
        if visible { perform(.refresh) }
    }

    func settings() { openConfiguration() }

    func perform(_ action: Action) {
        guard active, pending == nil else { return }
        pending = action
        if action != .refresh { feedback = nil }
        error = nil
        Task { [weak self] in
            guard let self else { return }
            defer { pending = nil }
            do {
                switch action {
                case .refresh: status = try await client.status()
                case .start:
                    try await client.start()
                    feedback = openMounts() ? "网盘已开启。" : "网盘已开启，请在 Finder 中打开。"
                case .stop:
                    try await client.stop()
                    feedback = "网盘和专用连接已关闭。"
                case .web, .site:
                    let name = action == .site ? "OpenList" : "rclone 管理"
                    let url = try await (action == .site ? client.siteURL() : client.webInterface())
                    guard showURL(url) else { throw OpenListError.operationRejected("无法打开 \(name)。") }
                    feedback = "已打开 \(name)。"
                }
            } catch {
                self.error = error as? OpenListError ?? .unavailable
                if action == .refresh { status = nil }
            }
            if action != .refresh { status = try? await client.status() }
        }
    }
}

private actor PreviewOpenListClient: OpenListClientProtocol {
    private var mounted = false
    private var connected = false

    func status() -> OpenListStatus {
        OpenListStatus(mounted: mounted ? 4 : 0, total: 4, connectionLoaded: connected)
    }
    func start() {
        mounted = true
        connected = true
    }
    func stop() {
        mounted = false
        connected = false
    }
    func webInterface() -> URL {
        connected = true
        return URL(string: "http://127.0.0.1:5580/login")!
    }
    func siteURL() -> URL {
        connected = true
        return URL(string: "http://127.0.0.1:15244/")!
    }
}

struct OpenListSection: View {
    @ObservedObject var model: OpenListModel
    @Binding var expanded: Bool
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let volumes = model.status.map { "\($0.mounted) / \($0.total) 卷" }
            let notice = model.pending != nil || model.error != nil ? model.summary : ""
            PanelActionSummaryRow(
                title: model.id.title, symbol: model.id.symbol, status: notice,
                statusColor: model.indicator == .error ? .red : .secondary,
                value: volumes, pending: model.pending != nil,
                summaryIdentifier: "openList.expand",
                accessibilityValue: [notice, volumes, expanded ? "已展开" : "已收起"].compactMap { $0 }
                    .filter { !$0.isEmpty }
                    .joined(separator: "，"),
                open: { expanded.toggle() }
            ) {
                if let status = model.status, model.error != .missingConnector {
                    let opened = status.connectionLoaded || status.mounted > 0
                    Button(opened ? "关闭" : "打开") { model.perform(opened ? .stop : .start) }
                        .accessibilityLabel(opened ? "关闭网盘" : "打开网盘")
                        .accessibilityIdentifier(opened ? "openList.stop" : "openList.start")
                        .disabled(model.pending != nil)
                }
            }

            if expanded {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 8) {
                        if model.error == .missingConnector {
                            Button("配置目录") { model.settings() }
                                .buttonStyle(PanelCommandButtonStyle())
                                .accessibilityIdentifier("openList.settings")
                        } else {
                            PanelChoiceMenu(title: "网盘管理", current: "管理") {
                                Button("OpenList") { model.perform(.site) }
                                    .accessibilityIdentifier("openList.site")
                                Button("rclone 管理") { model.perform(.web) }
                                    .accessibilityIdentifier("openList.web")
                            }
                            .disabled(model.pending != nil)
                        }
                        if let error = model.error {
                            PanelInlineNotice(text: error.localizedDescription, isError: model.indicator == .error)
                        } else if let feedback = model.feedback {
                            Text(feedback).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 12)
            }
        }
    }
}
