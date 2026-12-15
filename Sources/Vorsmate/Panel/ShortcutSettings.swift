// [INPUT]: 截图和窗口拖动偏好、Typeless 检查模型与面板交互保护回调。
// [OUTPUT]: 支持遥控器选择的快捷键页查看、录入与 Typeless 检查入口。
// [POS]: 复用现有热键注册和听写诊断。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import SwiftUI
import VorsmateCore

struct ShortcutSettingsView: View {
    @ObservedObject var model: AppModel
    let protectInteraction: (Bool) -> Void
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Button(action: back) { Label("Volair", systemImage: "chevron.left") }
                    .buttonStyle(PanelBorderlessButtonStyle())
                    .accessibilityIdentifier("shortcuts.back")
                    .panelTarget("shortcuts.back", action: back)
                Text("快捷键").font(.title2.weight(.semibold))
            }
            .padding(.horizontal, 20)

            PanelSectionCard {
                VStack(alignment: .leading, spacing: 12) {
                    ScreenshotShortcutSettings(model: model.translation, protectInteraction: protectInteraction)
                    HStack {
                        Text("窗口拖动").font(.callout)
                        Spacer(minLength: 8)
                        PanelChoiceMenu(title: "窗口拖动触发键", current: "设置") {
                            Picker(
                                "触发键",
                                selection: Binding(
                                    get: { model.windowDrag.modifier }, set: { model.setWindowDragModifier($0) })
                            ) {
                                ForEach(WindowDragModifier.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        }
                        .accessibilityIdentifier("windowDrag.modifier")
                        .panelChoices("windowDrag.modifier") {
                            ForEach(WindowDragModifier.allCases, id: \.self) { modifier in
                                RemoteOption((model.windowDrag.modifier == modifier ? "✓ " : "") + modifier.title) {
                                    model.setWindowDragModifier(modifier)
                                }
                            }
                        }
                    }
                    TypelessShortcutSettings(model: model.typelessRecovery)
                }
                .padding(14)
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 14)
    }
}

struct ScreenshotShortcutSettings: View {
    @ObservedObject var model: TranslationModel
    let protectInteraction: (Bool) -> Void
    @State private var recordingShortcut = false
    @State private var recordingMessage: String?

    private func cancel() {
        recordingMessage = nil
        recordingShortcut = false
    }
    private func record() {
        recordingMessage = nil
        recordingShortcut = true
    }
    private func clear() {
        recordingMessage = nil
        var next = model.preferences
        next.screenshotShortcut.enabled = false
        model.updatePreferences(next)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("截图")
                    .font(.callout)
                Spacer(minLength: 8)
                if recordingShortcut {
                    TranslationShortcutRecorder(
                        onCapture: { captured in
                            recordingMessage = nil
                            recordingShortcut = false
                            var next = model.preferences
                            next.screenshotShortcut = captured
                            model.updatePreferences(next)
                        },
                        onInvalid: { message in
                            recordingMessage = message
                        },
                        onCancel: {
                            recordingMessage = nil
                            recordingShortcut = false
                        }
                    )
                    .frame(width: 112, height: 24)
                    .background(
                        Color.accentColor.opacity(0.12),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1)
                    )

                    Button("取消", action: cancel)
                        .buttonStyle(PanelCommandButtonStyle())
                        .panelTarget("screenshot.cancel", action: cancel)
                } else {
                    let shortcut = model.preferences.screenshotShortcut
                    PanelChoiceMenu(title: "截图快捷键", current: "设置") {
                        Text(shortcut.displayTitle)
                        Button("录入", action: record)
                        if shortcut.enabled && shortcut.isValid { Button("清除", action: clear) }
                    }
                    .accessibilityIdentifier("translate.screenshotShortcut.edit")
                    .panelChoices("screenshot.edit") {
                        RemoteOption("录入", action: record)
                        if shortcut.enabled && shortcut.isValid { RemoteOption("清除", action: clear) }
                    }
                }
            }

            if let message = recordingMessage ?? model.hotKeyConflict {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onChange(of: recordingShortcut) { _, recording in protectInteraction(recording) }
        .onDisappear {
            if recordingShortcut { protectInteraction(false) }
        }
    }
}

private struct TranslationShortcutRecorder: NSViewRepresentable {
    let onCapture: (TranslationShortcut) -> Void
    let onInvalid: (String) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> RecorderField {
        let field = RecorderField(labelWithString: "请按下组合键")
        field.alignment = .center
        field.font = .systemFont(ofSize: 12)
        field.onCapture = onCapture
        field.onInvalid = onInvalid
        field.onCancel = onCancel
        return field
    }

    func updateNSView(_ nsView: RecorderField, context: Context) {
        nsView.onCapture = onCapture
        nsView.onInvalid = onInvalid
        nsView.onCancel = onCancel
    }

    final class RecorderField: NSTextField {
        var onCapture: ((TranslationShortcut) -> Void)?
        var onInvalid: ((String) -> Void)?
        var onCancel: (() -> Void)?

        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                DispatchQueue.main.async { [weak self, weak window] in
                    if let self { window?.makeFirstResponder(self) }
                }
            }
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self, event.type == .keyDown else {
                return super.performKeyEquivalent(with: event)
            }
            keyDown(with: event)
            return true
        }

        override func keyDown(with event: NSEvent) {
            guard !event.isARepeat else { return }
            let relevantFlags = event.modifierFlags.intersection([.command, .option, .shift, .control])
            if event.keyCode == 53 && relevantFlags.isEmpty {
                onCancel?()
                return
            }
            let special: [UInt16: String] = [
                36: "回车", 48: "Tab", 49: "空格", 51: "退格",
                123: "←", 124: "→", 125: "↓", 126: "↑",
                122: "F1", 120: "F2", 99: "F3", 118: "F4",
                96: "F5", 97: "F6", 98: "F7", 100: "F8",
                101: "F9", 109: "F10", 103: "F11", 111: "F12",
            ]
            let rawChar = event.charactersIgnoringModifiers?.uppercased() ?? ""
            let label = special[event.keyCode] ?? rawChar
            guard
                let shortcut = TranslationShortcut.from(
                    keyCode: event.keyCode, appKitModifierFlagsRaw: relevantFlags.rawValue, label: label)
            else {
                onInvalid?("请包含 ⌘ / ⌥ / ⌃ / ⇧ 修饰键")
                return
            }
            onCapture?(shortcut)
        }
    }
}
