// [INPUT]: 遥控器活动、已提交的模块操作与控制器回读。
// [OUTPUT]: 菜单栏的收音、短时回执、仍在处理的操作，以及对应的面板入口。
// [POS]: 仅在主线程、内存中持有状态；可见性独立于总览面板。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import Combine
import Foundation
import VorsmateCore

struct StatusCue: Equatable {
    let text: String
    let symbol: String
    let section: PluginID
    let isFailure: Bool
    let title: String?

    init(_ text: String, symbol: String, section: PluginID, title: String? = nil, isFailure: Bool = false) {
        self.text = text
        self.symbol = symbol
        self.section = section
        self.isFailure = isFailure
        self.title = title
    }

    static func failure(_ text: String, section: PluginID) -> Self {
        .init(text, symbol: "exclamationmark.triangle", section: section, isFailure: true)
    }
}

struct StatusPresentation: Equatable {
    let title: String?
    let symbol: String?
    let description: String
    let destination: PluginID?
    let panelOpeningDestination: PluginID?
    let feedbackText: String?

    init(
        power: StatusCue?, unattended: StatusCue?, voice: StatusCue?, receipt: StatusCue?, issue: StatusCue?,
        progress: StatusCue?, appName: String
    ) {
        let primary = voice ?? receipt ?? issue ?? progress
        title = power?.title ?? unattended?.title ?? primary?.title
        symbol = power == nil ? primary?.symbol : power?.symbol
        let hints = [power, unattended, voice, receipt, issue, progress].compactMap { $0?.text }
        description = hints.isEmpty ? appName : hints.joined(separator: "。")
        destination = power?.section ?? primary?.section ?? unattended?.section
        panelOpeningDestination = power?.section
        feedbackText = primary?.text
    }
}

@MainActor
final class StatusFeedback: ObservableObject {
    @Published var recording = false
    @Published private(set) var receipt: StatusCue?
    @Published private(set) var progress: StatusCue?
    private var expiry: Task<Void, Never>?
    private var observations: [PluginID: Observation] = [:]

    private struct Observation {
        let id: UUID
        let started: ContinuousClock.Instant
        let cue: StatusCue
        let updates: AnyCancellable
        let timeout: Task<Void, Never>?
    }

    var voice: StatusCue? {
        recording ? StatusCue("遥控器麦克风正在收音", symbol: "mic.fill", section: .remote) : nil
    }

    func show(_ cue: StatusCue) {
        // 快速操作的成功回执不能立即盖掉尚未读完的失败。
        if receipt?.isFailure == true, !cue.isFailure { return }
        expiry?.cancel()
        receipt = cue
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(cue.isFailure ? 3500 : 1500)) } catch { return }
            self?.receipt = nil
        }
    }

    func clear(_ section: PluginID) {
        if receipt?.section == section {
            expiry?.cancel()
            receipt = nil
        }
        if let observation = observations.removeValue(forKey: section) {
            observation.timeout?.cancel()
            updateProgress()
        }
    }

    func clearDisabled(_ disabled: Set<PluginID>) {
        for section in disabled { clear(section) }
    }

    func watch(
        _ cue: StatusCue, changes: ObservableObjectPublisher, timeout: Duration? = nil,
        check: @escaping @MainActor (_ timedOut: Bool) -> StatusCue?
    ) {
        clear(cue.section)
        if let result = check(false) {
            show(result)
            return
        }
        let id = UUID()
        let updates = changes.receive(on: DispatchQueue.main).sink { [weak self] in
            guard let self, self.observations[cue.section]?.id == id, let result = check(false) else { return }
            self.clear(cue.section)
            self.show(result)
        }
        let timer = timeout.map { duration in
            Task { [weak self] in
                do { try await Task.sleep(for: duration) } catch { return }
                guard let self, self.observations[cue.section]?.id == id else { return }
                self.clear(cue.section)
                if let result = check(true) { self.show(result) }
            }
        }
        observations[cue.section] = Observation(
            id: id, started: .now, cue: cue, updates: updates, timeout: timer)
        updateProgress()
    }

    private func updateProgress() {
        let current = observations.values.max { $0.started < $1.started }?.cue
        if progress != current { progress = current }
    }
}
