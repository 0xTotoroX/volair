// [INPUT]: 用户点按、废纸篓策略、可选的自定义项目目录和 Mole 执行器。
// [OUTPUT]: 工具分类中的两个清理动作、执行中状态与最终空间回执。
// [POS]: 仅手动提交清理，收起面板不打断已提交的动作；测试模式使用内存。
import AppKit
import SwiftUI
import VorsmateCore
import VorsmateSystem

@MainActor
final class MoleCleanupModel: ObservableObject, VorsmatePlugin {
    let id = PluginID.moleCleanup
    let preview: Bool
    @Published private(set) var keepTrash: Bool?
    @Published private(set) var roots: [String]
    @Published private(set) var busy = false
    @Published private(set) var failed = false
    @Published private(set) var status = ""
    private var active = false
    private let persist: (Bool?, [String]) throws -> Void
    private let execute: @Sendable (MoleCleanupAction) async throws -> String

    init(
        preview: Bool, keepTrash: Bool?, roots: [String],
        persist: @escaping (Bool?, [String]) throws -> Void,
        execute: (@Sendable (MoleCleanupAction) async throws -> String)? = nil
    ) {
        self.preview = preview
        self.keepTrash = keepTrash
        self.roots = roots
        self.persist = persist
        if let execute {
            self.execute = execute
        } else if preview {
            self.execute = { action in
                try await Task.sleep(for: .milliseconds(250))
                switch action {
                case .system: return "已清理 428 MB"
                case .projects: return "约释放 1.2 GB"
                }
            }
        } else {
            self.execute = MoleCleanupClient().clean
        }
    }

    var registration: PanelPluginRegistration {
        PanelPluginRegistration(
            plugin: self, changes: objectWillChange,
            indicator: { self.failed ? .error : (self.busy ? .active : .none) },
            row: { context in
                MoleCleanupSection(
                    model: self, expanded: context.expanded, protectInteraction: context.protectInteraction
                )
                .disabled(!context.configurationAvailable)
            })
    }

    func reload(keepTrash: Bool?, roots: [String]) {
        self.keepTrash = keepTrash
        self.roots = roots
    }

    func activate() { active = true }
    func deactivate() { active = false }
    func refresh() {}
    func panelDidChangeVisibility(_ visible: Bool) {}

    @discardableResult
    func configure(keepTrash: Bool?, roots: [String]) -> Bool {
        guard active, !busy else { return false }
        do {
            try persist(keepTrash, roots)
            self.keepTrash = keepTrash
            self.roots = roots
            failed = false
            status = ""
            return true
        } catch {
            status = "未能保存清理设置"
            failed = true
            return false
        }
    }

    func cleanSystem() {
        guard let keepTrash else { return }
        submit(.system(keepTrash: keepTrash), status: "正在清理系统垃圾")
    }

    func cleanProjects() {
        submit(.projects(roots), status: "正在清理构建产物")
    }

    private func submit(_ action: MoleCleanupAction, status: String) {
        guard active, !busy else { return }
        busy = true
        failed = false
        self.status = status
        Task {
            defer { busy = false }
            do { self.status = try await execute(action) } catch {
                self.status = (error as? MoleCleanupError ?? .failed).localizedDescription
                failed = true
            }
        }
    }
}

struct MoleCleanupSection: View {
    @ObservedObject var model: MoleCleanupModel
    @Binding var expanded: Bool
    let protectInteraction: (Bool) -> Void
    @State private var choosingTrash = false
    @Environment(\.panelRowHorizontalPadding) private var padding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                expanded.toggle()
            } label: {
                PanelSummaryRow(
                    title: model.id.title, symbol: model.id.symbol,
                    status: model.failed ? "清理失败" : model.busy ? model.status : "",
                    statusColor: model.failed ? .red : .secondary,
                    value: model.busy || model.failed ? "" : model.status,
                    navigation: .disclosure(expanded: expanded), pending: model.busy)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.id.title)
            .accessibilityValue(model.status)
            .accessibilityIdentifier("mole.expand")

            if expanded {
                PanelInlineCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Button("清理系统垃圾") {
                                if model.keepTrash == nil { choosingTrash = true } else { model.cleanSystem() }
                            }
                            .accessibilityIdentifier("mole.system")
                            Button("清理旧构建产物", action: model.cleanProjects)
                                .accessibilityIdentifier("mole.projects")
                            Spacer(minLength: 0)
                            Menu {
                                Button("保留废纸篓") { model.configure(keepTrash: true, roots: model.roots) }
                                Button("允许清空废纸篓") { model.configure(keepTrash: false, roots: model.roots) }
                                Divider()
                                Button("更改项目目录…", action: selectRoots)
                                if !model.roots.isEmpty {
                                    Button("恢复自动识别项目目录") { model.configure(keepTrash: model.keepTrash, roots: []) }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .accessibilityLabel("清理设置")
                        }
                        if choosingTrash && model.keepTrash == nil {
                            Text("系统清理时如何处理废纸篓？此选择会记住。").font(.callout)
                            HStack {
                                Button("保留并清理") { chooseTrash(true) }
                                Button("允许清空并清理") { chooseTrash(false) }
                            }
                        }
                        if model.failed { PanelInlineNotice(text: model.status, isError: true) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(model.busy)
                }
                .padding(.horizontal, padding)
                .padding(.bottom, 12)
            }
        }
    }

    private func chooseTrash(_ keep: Bool) {
        if model.configure(keepTrash: keep, roots: model.roots) {
            choosingTrash = false
            model.cleanSystem()
        }
    }

    private func selectRoots() {
        let paths: [String]
        if model.preview {
            paths = ["/示例/项目"]
        } else {
            protectInteraction(true)
            defer { protectInteraction(false) }
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = true
            panel.message = "只清理所选目录中的旧构建产物，之后沿用此范围。"
            panel.prompt = "保存目录"
            let first =
                model.roots.first { FileManager.default.fileExists(atPath: $0) }
                ?? MoleCleanupClient.standardProjectRoots().first
            panel.directoryURL =
                first.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
            guard panel.runModal() == .OK else { return }
            paths = panel.urls.map { $0.standardizedFileURL.resolvingSymlinksInPath().path }
        }
        model.configure(keepTrash: model.keepTrash, roots: paths)
    }
}
