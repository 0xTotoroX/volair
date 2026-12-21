// [INPUT]: TranslationModel 状态、PanelSummaryRow、双引擎与预设配置及键盘录制回调。
// [OUTPUT]: 总览先收起面板的「截图」按钮，以及沿标题起线展开的翻译设置。
// [POS]: PanelView 内可选的截图模块；编辑接口参数时保护弹层。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import AppKit
import SwiftUI
import VorsmateCore

struct TranslationSectionView: View {
    @ObservedObject var model: TranslationModel
    @Binding var expanded: Bool
    var protectInteraction: (Bool) -> Void

    private enum EditingField: Hashable {
        case baseURL
        case model
        case apiKey
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var apiKeyInput = ""
    @FocusState private var editingField: EditingField?
    @Environment(\.panelRowHorizontalPadding) private var horizontalPadding

    private var status: String {
        model.busy && !model.panelBusy || model.statusText == "待命" ? "" : model.statusText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelActionSummaryRow(
                title: PluginID.translate.title,
                symbol: PluginID.translate.symbol,
                status: status,
                value: nil,
                pending: model.showsPanelActivity,
                summaryIdentifier: "translate.expand",
                accessibilityLabel: "截图设置",
                accessibilityValue: expanded ? "已展开" : "已收起",
                open: { expanded.toggle() }
            ) {
                if model.needsScreenCapturePermission {
                    Button("录屏设置") { model.openScreenCaptureSettings() }
                        .accessibilityIdentifier("translate.openScreenCaptureSettings")
                } else {
                    Button("截图") { model.triggerScreenshot(fromPanel: true) }
                        .disabled(model.panelBusy)
                        .accessibilityIdentifier("translate.screenshot")
                }
            }

            if expanded {
                settingsGroup
                    .padding(.horizontal, horizontalPadding)
                    .padding(.bottom, 12)
                    .onDisappear { stopAllEditing() }
            }

            if let conflict = model.hotKeyConflict {
                PanelInlineNotice(text: conflict, isError: true)
                    .padding(.leading, horizontalPadding + PanelRowContent.titleInset)
                    .padding(.trailing, horizontalPadding)
                    .padding(.bottom, 12)
                    .accessibilityIdentifier("translate.conflict")
            } else if model.feedbackIsError, let message = model.feedbackMessage {
                PanelInlineNotice(text: message, isError: true)
                    .padding(.leading, horizontalPadding + PanelRowContent.titleInset)
                    .padding(.trailing, horizontalPadding)
                    .padding(.bottom, 12)
                    .accessibilityIdentifier("translate.error")
            }
        }
        .onChange(of: expanded) { _, isExpanded in
            if !isExpanded { stopAllEditing() }
        }
        .onChange(of: editingField) { _, _ in
            syncInteractionProtection()
        }
        .onChange(of: model.preferences.apiConfig.baseURL) { _, _ in
            apiKeyInput = ""
        }
    }

    private var settingsGroup: some View {
        PanelInlineCard(verticalPadding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                engineRow
                    .padding(.vertical, 8)

                targetLanguageRow
                    .padding(.vertical, 8)
            }
        }
    }

    private var engineRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("翻译引擎")
                    .font(.callout)
                Spacer(minLength: 8)
                PanelChoiceMenu(title: "翻译引擎", current: model.preferences.engine.title) {
                    Picker(
                        "翻译引擎",
                        selection: Binding(
                            get: { model.preferences.engine },
                            set: { model.switchEngine($0) })
                    ) {
                        ForEach(TranslationEngine.allCases) { engine in
                            Text(engine.title).tag(engine)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .accessibilityIdentifier("translate.engine")
            }
            .panelDisclosureFirstRow(.translate)

            if model.preferences.engine == .openAICompatible {
                openAIConfigFields.transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : PanelMotion.disclosure, value: model.preferences.engine)
    }

    private var openAIConfigFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(OpenAIProviderPreset.allCases) { preset in
                    let isSelected = model.preferences.apiConfig == preset.config
                    Button(preset.title) {
                        model.applyProviderPreset(preset)
                    }
                    .buttonStyle(PanelCommandButtonStyle(tint: isSelected ? .accentColor : nil))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("translate.preset.\(preset.rawValue)")
                }
                Spacer(minLength: 0)
            }

            TextField(
                "接口地址（例如 https://api.deepseek.com）",
                text: Binding(
                    get: { model.preferences.apiConfig.baseURL },
                    set: { value in
                        var next = model.preferences
                        next.apiConfig.baseURL = value
                        model.updatePreferences(next)
                    })
            )
            .textFieldStyle(.roundedBorder)
            .font(.caption)
            .focused($editingField, equals: .baseURL)
            .accessibilityIdentifier("translate.api.baseURL")

            TextField(
                "模型名称（例如 deepseek-chat）",
                text: Binding(
                    get: { model.preferences.apiConfig.model },
                    set: { value in
                        var next = model.preferences
                        next.apiConfig.model = value
                        model.updatePreferences(next)
                    })
            )
            .textFieldStyle(.roundedBorder)
            .font(.caption)
            .focused($editingField, equals: .model)
            .accessibilityIdentifier("translate.api.model")

            HStack(spacing: 6) {
                SecureField(
                    model.hasAPIKey
                        ? "输入新 API Key 覆盖"
                        : (model.apiKeyRequired ? "输入 API Key" : "可选（本地服务无需密钥）"),
                    text: $apiKeyInput
                )
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .focused($editingField, equals: .apiKey)
                .accessibilityIdentifier("translate.api.key")

                Button("保存") {
                    if model.saveAPIKey(apiKeyInput) {
                        apiKeyInput = ""
                        editingField = nil
                    }
                }
                .buttonStyle(PanelCommandButtonStyle())
                .disabled(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("translate.api.saveKey")

                if model.hasAPIKey {
                    Button("清除") {
                        model.deleteAPIKey()
                        apiKeyInput = ""
                        editingField = nil
                    }
                    .buttonStyle(PanelCommandButtonStyle())
                    .accessibilityIdentifier("translate.api.deleteKey")
                }
            }

            HStack(spacing: 6) {
                Text("钥匙串状态")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                let keyStatusText =
                    model.hasAPIKey
                    ? "已存钥匙串"
                    : (model.apiKeyRequired ? "未配置" : "本地免密钥")
                let keyStatusColor: Color =
                    (model.hasAPIKey || !model.apiKeyRequired) ? .secondary : .orange
                Text(keyStatusText)
                    .font(.caption)
                    .foregroundStyle(keyStatusColor)
                    .accessibilityIdentifier("translate.api.keyStatus")
            }
        }
    }

    private var targetLanguageRow: some View {
        HStack(spacing: 8) {
            Text("目标语言")
                .font(.callout)
            Spacer(minLength: 8)
            PanelChoiceMenu(title: "目标语言", current: model.preferences.targetLanguage.title) {
                Picker(
                    "目标语言",
                    selection: Binding(
                        get: { model.preferences.targetLanguage },
                        set: { model.switchTargetLanguage($0) })
                ) {
                    ForEach(TranslationTargetLanguage.allCases) { target in
                        Text(target.title).tag(target)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .accessibilityIdentifier("translate.targetLanguage")
        }
    }

    private func syncInteractionProtection() {
        protectInteraction(editingField != nil)
    }

    private func stopAllEditing() {
        editingField = nil
        apiKeyInput = ""
        protectInteraction(false)
    }
}
