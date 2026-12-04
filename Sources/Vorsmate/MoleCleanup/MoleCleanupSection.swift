// [INPUT]: 用户点按和可替换的 Mole 系统清理服务。
// [OUTPUT]: 工具页中的一键清理按钮、进行中状态和空间回执。
// [POS]: 收起面板不打断已提交的操作，测试模式只模拟结果。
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

    init(execute: @escaping @Sendable () async throws -> String) {
        self.execute = execute
    }

    convenience init(preview: Bool) {
        if preview {
            self.init {
                try await Task.sleep(for: .milliseconds(250))
                return "已清理 428 MB"
            }
        } else {
            self.init(execute: MoleCleanupClient().clean)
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
                status: model.failed ? "清理失败" : (model.status.isEmpty ? "包含 AI 工具缓存" : model.status),
                statusColor: model.failed ? .red : .secondary,
                value: nil,
                pending: model.busy,
                navigation: nil
            ) {
                Button("清理", action: model.clean)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.busy)
                    .accessibilityLabel(model.id.title)
                    .accessibilityIdentifier("mole.system")
            }
            if model.failed {
                PanelInlineNotice(text: model.status, isError: true)
                    .padding(.horizontal, padding)
                    .padding(.bottom, 12)
            }
        }
    }
}
