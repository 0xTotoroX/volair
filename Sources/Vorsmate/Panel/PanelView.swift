// [INPUT]: AppModel、BrandIcon、PluginCategory、各功能分区与主线程内的 SwiftUI 设置提交。
// [OUTPUT]: 顶部分类切换栏、按分类呈现的模块列表、单项展开与模块顺序管理。
// [POS]: 日常管理主界面，按信息／工具／系统组织模块并协调详情导航。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import ServiceManagement
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct PanelView: View {
    @ObservedObject var model: AppModel
    let maximumHeight: CGFloat
    var protectInteraction: (Bool) -> Void
    var onHeightChange: (CGFloat) -> Void
    @AppStorage("vorsmate.panel.selectedCategory") private var selectedCategoryRaw = PluginCategory.information.rawValue
    @State private var previewCategoryOverride: PluginCategory?
    @State private var expandedSection: PluginID?
    @State private var remotePage = RemotePanelPage.home
    @State private var remoteAppID: String?
    @State private var remoteGesture = RemoteGesture.single
    @State private var showingTypelessRecovery = false
    @State private var showingPluginManager = false
    @State private var contentHeight: CGFloat = 360

    init(
        model: AppModel,
        maximumHeight: CGFloat,
        protectInteraction: @escaping (Bool) -> Void,
        onHeightChange: @escaping (CGFloat) -> Void
    ) {
        self.model = model
        self.maximumHeight = maximumHeight
        self.protectInteraction = protectInteraction
        self.onHeightChange = onHeightChange
        _expandedSection = State(initialValue: model.previewOptions.initialSection)
        _previewCategoryOverride = State(initialValue: model.previewOptions.initialCategory)
    }

    private func activeCategory(in visibleCategories: [PluginCategory]) -> PluginCategory {
        if let previewCategoryOverride, visibleCategories.contains(previewCategoryOverride) {
            return previewCategoryOverride
        }
        if let saved = PluginCategory(savedValue: selectedCategoryRaw), visibleCategories.contains(saved) {
            return saved
        }
        return visibleCategories.first ?? .information
    }

    var body: some View {
        let order = model.orderedEnabledPlugins
        let enabledCategories = Set(order.map(\.defaultCategory))
        let categories = PluginCategory.allCases.filter(enabledCategories.contains)
        let category = activeCategory(in: categories)
        return Group {
            if !model.panelVisible {
                Color.clear.frame(height: min(contentHeight, maximumHeight))
            } else if expandedSection == .quickShutdown {
                QuickShutdownView(
                    controller: model.shutdown,
                    maximumHeight: maximumHeight,
                    protectInteraction: protectInteraction
                ) {
                    expandedSection = nil
                }
                .background(
                    GeometryReader { geometry in
                        Color.clear.preference(key: PanelHeightKey.self, value: geometry.size.height)
                    })
            } else if expandedSection == .unattendedAuth {
                UnattendedAuthView(
                    controller: model.unattendedAuth,
                    maximumHeight: maximumHeight,
                    protectInteraction: protectInteraction
                ) {
                    expandedSection = nil
                }
                .background(
                    GeometryReader { geometry in
                        Color.clear.preference(key: PanelHeightKey.self, value: geometry.size.height)
                    })
            } else if expandedSection == .tasks {
                TasksDetailView(
                    model: model.tasks,
                    maximumHeight: maximumHeight,
                    protectInteraction: protectInteraction
                ) {
                    expandedSection = nil
                }
                .background(
                    GeometryReader { geometry in
                        Color.clear.preference(key: PanelHeightKey.self, value: geometry.size.height)
                    })
            } else {
                overviewScroll(order: order, categories: categories, category: category)
                    .background {
                        if !showingPluginManager, !showingTypelessRecovery,
                            remotePage == .home, categories.count > 1
                        {
                            CategoryScrollReceiver { step in
                                guard let current = categories.firstIndex(of: category),
                                    categories.indices.contains(current + step)
                                else { return }
                                selectCategory(categories[current + step])
                            }
                        }
                    }
            }
        }
        .frame(width: 386)
        .modifier(PanelMaterial())
        .onPreferenceChange(PanelHeightKey.self) { measured in
            guard measured > 0 else { return }
            let height = ceil(measured)
            if contentHeight != height { contentHeight = height }
            onHeightChange(min(height, maximumHeight))
        }
        .onChange(of: order) { _, enabled in
            if !enabled.contains(.remote) { remotePage = .home }
            if let expandedSection, !enabled.contains(expandedSection) { self.expandedSection = nil }
        }
        .onChange(of: model.panelVisible) { _, visible in
            if !visible {
                expandedSection = nil
                remotePage = .home
                remoteGesture = .single
                showingTypelessRecovery = false
                showingPluginManager = false
                remoteAppID = nil
            }
        }
        .onChange(of: remotePage == .home) { _, home in
            if home { model.remote.endEditing() } else { model.remote.beginEditing() }
        }
    }

    private func overviewScroll(order: [PluginID], categories: [PluginCategory], category: PluginCategory) -> some View
    {
        ScrollViewReader { scrollProxy in
            ScrollView {
                Group {
                    if showingPluginManager {
                        PluginOrderManagerView(model: model) {
                            showingPluginManager = false
                        }
                    } else if showingTypelessRecovery {
                        TypelessRecoveryPanel(model: model.typelessRecovery, preview: model.preview) {
                            showingTypelessRecovery = false
                        }
                    } else if remotePage == .home {
                        content(order: order, categories: categories, category: category)
                    } else {
                        RemotePanel(
                            plugin: model.remote, page: $remotePage, gesture: $remoteGesture, appID: $remoteAppID,
                            protectInteraction: protectInteraction,
                            onOpenTypeless: {
                                expandedSection = nil
                                model.typelessRecovery.refresh()
                                showingTypelessRecovery = true
                            })
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { geometry in
                        Color.clear.preference(key: PanelHeightKey.self, value: geometry.size.height)
                    })
            }
            .id(showingPluginManager ? -2 : (showingTypelessRecovery ? -1 : remotePage.scrollID))
            .scrollIndicators(.never)
            .scrollDisabled(contentHeight <= maximumHeight)
            .frame(width: 386, height: min(contentHeight, maximumHeight))
            .fixedSize()
            .onChange(of: expandedSection) { _, section in
                guard let section,
                    section != .quickShutdown,
                    section != .unattendedAuth,
                    section != .tasks,
                    remotePage == .home,
                    !showingTypelessRecovery,
                    !showingPluginManager
                else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(35))
                    withAnimation(.snappy(duration: 0.2)) {
                        scrollProxy.scrollTo(section, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func content(order: [PluginID], categories: [PluginCategory], category: PluginCategory) -> some View {
        let categoryPlugins = category.orderedPlugins(in: order)

        return VStack(spacing: 0) {
            ZStack {
                Image(nsImage: BrandIcon.panelMark)
                    .resizable()
                    .scaledToFit()
                    .frame(width: BrandIcon.panelMarkSize, height: BrandIcon.panelMarkSize)
                    .accessibilityLabel("Vorsmate")

                HStack(spacing: 8) {
                    Spacer()
                    if model.preview {
                        Text("预览").font(.caption).foregroundStyle(.secondary)
                    }
                    Menu {
                        Button("功能模块…") {
                            expandedSection = nil
                            showingPluginManager = true
                        }
                        .accessibilityIdentifier("plugins.order")

                        if model.canManageLogin || (!model.preview && !model.development) || model.preview {
                            Divider()
                        }
                        if model.canManageLogin {
                            Toggle("登录时启动", isOn: Binding(get: { model.loginEnabled }, set: { model.setLogin($0) }))
                        }
                        if !model.preview && !model.development {
                            UpdateMenuItem(model: model.updates)
                        }
                        if model.preview {
                            Button("Typeless 诊断与恢复") {
                                expandedSection = nil
                                model.typelessRecovery.refresh()
                                showingTypelessRecovery = true
                            }.accessibilityIdentifier("typeless.open")
                        }

                        Divider()
                        Button("关于 Vorsmate") {
                            NSApp.orderFrontStandardAboutPanel(options: [
                                .applicationName: "Vorsmate",
                                .applicationVersion: Bundle.main.object(
                                    forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                            ])
                        }
                        Button("退出 Vorsmate") { NSApp.terminate(nil) }.keyboardShortcut("q")
                        if model.maintenance {
                            Button("停用风扇助手") { model.fan.uninstallHelper() }.disabled(model.fan.busy)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("更多")
                    .accessibilityIdentifier("settings")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.top, 7)
            .padding(.bottom, 3)

            if categories.count > 1 {
                categoryBar(categories, selected: category)
            }

            if let message = model.configurationError ?? model.loginMessage {
                PanelInlineNotice(text: message, isError: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }
            if model.loginMessage != nil {
                Button("打开登录项设置") { SMAppService.openSystemSettingsLoginItems() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }

            if categoryPlugins.isEmpty {
                PanelSectionCard {
                    VStack(spacing: 10) {
                        Text("当前暂无已启用模块")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button("功能模块…") {
                            expandedSection = nil
                            showingPluginManager = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .padding(.horizontal, 14)
                }
                .padding(.horizontal, 16)
            } else {
                let isSystem = category == .system
                let boundary = isSystem ? systemGroupBoundary(in: categoryPlugins) : nil
                let rows = VStack(spacing: 0) {
                    ForEach(Array(categoryPlugins.enumerated()), id: \.element) { index, id in
                        if isSystem ? id == boundary : index > 0 {
                            Divider().padding(.horizontal, 14)
                        }
                        pluginView(id).id(id)
                    }
                }
                Group {
                    if isSystem {
                        rows.environment(\.panelRowHorizontalPadding, 14)
                    } else {
                        PanelSectionCard { rows }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.bottom, 12)
    }

    private func systemGroupBoundary(in plugins: [PluginID]) -> PluginID? {
        // 手动排序可以交错两组；只有可见模块能分成完整的两组时才画线。
        let boundaries = zip(plugins, plugins.dropFirst()).filter { previous, next in
            (previous.channel == nil) != (next.channel == nil)
        }
        return boundaries.count == 1 ? boundaries.first?.1 : nil
    }

    private func selectCategory(_ category: PluginCategory) {
        if model.preview {
            previewCategoryOverride = category
        } else {
            selectedCategoryRaw = category.rawValue
        }
        expandedSection = nil
    }

    private func categoryBar(_ visibleCategories: [PluginCategory], selected: PluginCategory) -> some View {
        HStack(spacing: 3) {
            ForEach(visibleCategories) { category in
                let isSelected = category == selected
                let indicator = isSelected ? .none : model.categoryIndicator(for: category)
                Button {
                    selectCategory(category)
                } label: {
                    Image(systemName: category.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.11) : Color.clear)
                        )
                        .overlay {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1.5)
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if indicator != .none {
                                Circle()
                                    .fill(indicator == .error ? Color.red : Color.accentColor)
                                    .frame(width: 5, height: 5)
                                    .padding(.top, 5)
                                    .padding(.trailing, 8)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(category.title)
                .accessibilityLabel(category.title)
                .accessibilityIdentifier("panel.category.\(category.rawValue)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func pluginView(_ id: PluginID) -> AnyView? {
        model.panelPlugin(id)?.row(
            PanelPluginRegistration.RowContext(
                expanded: expansion(for: id), panelVisible: model.panelVisible,
                configurationAvailable: model.configurationError == nil,
                protectInteraction: protectInteraction,
                openDetail: {
                    if id == .remote {
                        expandedSection = nil
                        remotePage = .overview
                    } else {
                        expandedSection = id
                    }
                }))
    }

    private func expansion(for section: PluginID) -> Binding<Bool> {
        Binding(get: { expandedSection == section }, set: { expandedSection = $0 ? section : nil })
    }

}

private struct PanelHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct PanelMaterial: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            // NSPopover 自带系统玻璃；不再覆盖普通模糊材质。
            content
        } else {
            content.background(.regularMaterial)
        }
    }
}
