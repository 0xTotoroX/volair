// [INPUT]: 只读诊断和可替换的 Typeless 应用操作。
// [OUTPUT]: 快捷键页的遥控器选择、检查摘要、诊断日志和按需恢复。
// [POS]: 检查仅保存只读快照，恢复仍要明确确认；预览只使用内存。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateSystem

@MainActor
final class TypelessRecoveryModel: ObservableObject {
    enum Phase: Equatable {
        case idle, confirming, exiting, opening
        case finished(String)
        case failed(String)
    }

    @Published private(set) var snapshot: TypelessDiagnosis?
    @Published private(set) var phase: Phase = .idle
    private let read: @MainActor () -> TypelessDiagnosis
    private let save: @MainActor (TypelessDiagnosis) throws -> Void
    private let target: @MainActor () throws -> TypelessRestartTarget
    private let exitTimeout: Duration

    var busy: Bool { phase == .exiting || phase == .opening }

    init(
        read: @escaping @MainActor () -> TypelessDiagnosis,
        save: @escaping @MainActor (TypelessDiagnosis) throws -> Void,
        target: @escaping @MainActor () throws -> TypelessRestartTarget, exitTimeout: Duration = .seconds(15)
    ) {
        self.read = read
        self.save = save
        self.target = target
        self.exitTimeout = exitTimeout
    }

    func check() {
        recordDiagnosis(then: .idle)
    }

    func prepare() {
        recordDiagnosis(then: .confirming)
    }

    private func recordDiagnosis(then next: Phase) {
        guard !busy, phase != .confirming else { return }
        let current = read()
        snapshot = current
        do {
            try save(current)
            phase = next
        } catch {
            phase = .failed("无法保存诊断。\(error.localizedDescription)")
        }
    }

    func cancelConfirmation() {
        if phase == .confirming { phase = .idle }
    }

    func confirm() async {
        guard phase == .confirming else { return }
        phase = .exiting
        do {
            try Task.checkCancellation()
            let app = try target()
            guard app.requestExit() else {
                phase = .failed("Typeless 未接受退出请求。请检查是否仍在录音或转写。")
                return
            }
            let deadline = ContinuousClock.now.advanced(by: exitTimeout)
            var exited = app.hasExited()
            while !exited && ContinuousClock.now < deadline {
                try await Task.sleep(until: min(ContinuousClock.now.advanced(by: .milliseconds(100)), deadline))
                exited = ContinuousClock.now < deadline && app.hasExited()
            }
            guard exited else {
                snapshot = read()
                phase = .failed("等待 Typeless 退出超时，已停止重新打开。设置已保留。")
                return
            }
            try Task.checkCancellation()
            phase = .opening
            try await app.open()
            snapshot = read()
            phase = .finished("Typeless 已打开")
        } catch is CancellationError {
            phase = .idle
        } catch {
            snapshot = read()
            phase = .failed(error.localizedDescription)
        }
    }

    static func preview(remoteFault: Bool, timesOut: Bool) -> TypelessRecoveryModel {
        var reopened = false
        return TypelessRecoveryModel(
            read: {
                TypelessDiagnosis(
                    running: true, listener: remoteFault || reopened ? .enabled : .disabled,
                    modifiers: remoteFault || reopened ? [] : ["左 Control", "Fn"], remoteConnection: .connected,
                    remoteTakeover: remoteFault ? .inactive : .active)
            },
            save: { _ in },
            target: {
                TypelessRestartTarget(requestExit: { true }, hasExited: { !timesOut }, open: { reopened = true })
            },
            exitTimeout: .seconds(1))
    }
}

struct TypelessShortcutSettings: View {
    @ObservedObject var model: TypelessRecoveryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Typeless").font(.callout)
                Spacer(minLength: 8)
                if !model.busy && model.phase != .confirming {
                    Button("检查", action: model.check)
                        .buttonStyle(PanelCommandButtonStyle())
                        .accessibilityIdentifier("typeless.check")
                        .panelTarget("typeless.check", action: model.check)
                }
            }
            feedback
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear(perform: model.cancelConfirmation)
    }

    @ViewBuilder private var feedback: some View {
        switch model.phase {
        case .idle:
            if let snapshot = model.snapshot {
                HStack(spacing: 8) {
                    Text(snapshot.summary).font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("typeless.summary")
                    Spacer(minLength: 0)
                    if snapshot.suggestsReopening {
                        Button("重新打开…", action: model.prepare)
                            .buttonStyle(PanelCommandButtonStyle())
                            .accessibilityIdentifier("typeless.prepare")
                            .panelTarget("typeless.prepare", action: model.prepare)
                    }
                }
            }
        case .confirming:
            Text("请确认录音和转写已结束。").font(.callout)
            HStack {
                Button("取消", action: model.cancelConfirmation)
                    .buttonStyle(PanelCommandButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("typeless.cancel")
                    .panelTarget("typeless.cancel", row: "typeless.choice", action: model.cancelConfirmation)
                Spacer()
                Button("确认重新打开") { Task { await model.confirm() } }
                    .buttonStyle(PanelCommandButtonStyle(tint: .accentColor))
                    .accessibilityIdentifier("typeless.confirm")
                    .panelTarget("typeless.confirm", row: "typeless.choice", primary: false) {
                        Task { await model.confirm() }
                    }
            }
        case .exiting, .opening:
            ProgressView(model.phase == .exiting ? "正在等待 Typeless 退出" : "正在打开 Typeless")
                .controlSize(.small)
                .accessibilityIdentifier("typeless.progress")
        case .finished(let message):
            PanelInlineNotice(text: message, symbol: "checkmark.circle")
                .accessibilityIdentifier("typeless.result")
        case .failed(let message):
            PanelInlineNotice(text: message, symbol: "exclamationmark.circle", isError: true)
                .accessibilityIdentifier("typeless.error")
        }
    }
}
