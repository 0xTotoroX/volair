// [INPUT]: 用户点按和可替换的 Mole 系统清理服务。
// [OUTPUT]: 一键清理按钮、面板和菜单栏的进行中状态与空间回执。
// [POS]: 收起面板不打断已提交的操作，测试模式只模拟结果。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore
import VorsmateSystem

@MainActor
final class MoleCleanupModel: ObservableObject, VorsmatePlugin {
    let id = PluginID.moleCleanup
    @Published private(set) var busy = false
    @Published private(set) var failed = false
    @Published private(set) var status = ""
    private var active = false
    private let execute: @Sendable () async throws -> String
    private let feedback: StatusFeedback?

    init(feedback: StatusFeedback? = nil, execute: @escaping @Sendable () async throws -> String) {
        self.execute = execute
        self.feedback = feedback
    }

    convenience init(preview: Bool, feedback: StatusFeedback) {
        if preview {
            self.init(feedback: feedback) {
                try await Task.sleep(for: .milliseconds(250))
                return "已清理 428 MB"
            }
        } else {
            self.init(feedback: feedback, execute: MoleCleanupClient().clean)
        }
    }

    var registration: PanelPluginRegistration {
        PanelPluginRegistration(
            plugin: self, changes: objectWillChange,
            indicator: { self.failed ? .error : (self.busy ? .active : .none) },
            row: { _ in MoleCleanupSection(model: self) })
    }

    func activate() { active = true }
    func deactivate() { active = false }

    func clean() {
        guard active, !busy else { return }
        busy = true
        failed = false
        status = "正在清理"
        feedback?.watch(
            StatusCue(status, symbol: "trash", section: id), changes: objectWillChange
        ) { [weak self] _ in
            guard let self, !busy else { return nil }
            return failed ? .failure(status, section: id) : StatusCue(status, symbol: "checkmark", section: id)
        }
        Task {
            defer { busy = false }
            do { status = try await execute() } catch {
                status = (error as? MoleCleanupError ?? .failed).localizedDescription
                failed = true
            }
        }
    }
}

struct MoleCleanupSection: View {
    @ObservedObject var model: MoleCleanupModel
    @Environment(\.panelRowHorizontalPadding) private var padding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: model.id.title,
                symbol: model.id.symbol,
                status: model.failed ? "清理失败" : model.status,
                statusColor: model.failed ? .red : .secondary,
                value: nil,
                pending: model.busy
            ) {
                Button("清理", action: model.clean)
                    .disabled(model.busy)
                    .accessibilityLabel(model.id.title)
                    .accessibilityIdentifier("mole.system")
            }
            if model.failed {
                PanelInlineNotice(text: model.status, isError: true)
                    .padding(.leading, padding + PanelRowContent.titleInset)
                    .padding(.trailing, padding)
                    .padding(.bottom, 12)
            }
        }
    }
}
