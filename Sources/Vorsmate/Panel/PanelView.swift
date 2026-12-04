// [INPUT]: AppModel、BrandIcon、PluginCategory、各功能分区与主线程内的 SwiftUI 设置提交。
// [OUTPUT]: 顶部分类切换栏、可直接拖动的模块列表、单项展开与模块顺序管理。
// [POS]: 日常管理主界面，提供固定分类栏、分类内容滚动和详情导航。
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
    private enum SettingsPage: Hashable {
        case modules, shortcuts
    }
    private enum ScrollPage: Hashable {
        case category(PluginCategory)
        case settings(SettingsPage)
        case typelessRecovery
        case remote(Int)
    }
    @State private var settingsPage: SettingsPage?
    @State private var contentHeight: CGFloat = 360
    @State private var overviewHeaderHeight: CGFloat = 100
    @State private var scrollContentHeight: CGFloat = 260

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
        _settingsPage = State(initialValue: model.previewOptions.pluginManager ? .modules : nil)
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
            } else {
                overviewScroll(order: order, categories: categories, category: category)
                    .background {
                        if settingsPage == nil, !showingTypelessRecovery,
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
                settingsPage = nil
                remoteAppID = nil
            }
        }
    }

    private func overviewScroll(order: [PluginID], categories: [PluginCategory], category: PluginCategory) -> some View
    {
        let page: ScrollPage =
            if showingTypelessRecovery { .typelessRecovery } else if remotePage != .home {
                .remote(remotePage.scrollID)
            } else if let settingsPage { .settings(settingsPage) } else { .category(category) }
        let showsOverview = page == .category(category)
        let viewport = max(1, maximumHeight - (showsOverview ? overviewHeaderHeight : 0))

        return VStack(spacing: 0) {
            if showsOverview {
                overviewHeader(categories: categories, category: category)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) {
                        ceil($0.size.height)
                    } action: {
                        overviewHeaderHeight = $0
                    }
            }
            ScrollViewReader { scrollProxy in
                ScrollView {
                    Group {
                        switch page {
                        case .category(let category):
                            categoryContent(order: order, category: category)
                        case .settings(.modules):
                            PluginOrderManagerView(model: model) { settingsPage = nil }
                        case .settings(.shortcuts):
                            ShortcutSettingsView(
                                model: model, protectInteraction: protectInteraction,
                                openRemoteKeys: {
                                    remoteAppID = nil
                                    remotePage = .overview
                                }
                            ) {
                                settingsPage = nil
                            }
                        case .typelessRecovery:
                            TypelessRecoveryPanel(model: model.typelessRecovery, preview: model.preview) {
                                showingTypelessRecovery = false
                            }
                        case .remote:
                            RemotePanel(
                                plugin: model.remote, page: $remotePage, gesture: $remoteGesture, appID: $remoteAppID,
                                model: model, protectInteraction: protectInteraction,
                                backTitle: settingsPage == .shortcuts ? "快捷键" : "Vorsmate",
                                onOpenTypeless: {
                                    expandedSection = nil
                                    model.typelessRecovery.refresh()
                                    showingTypelessRecovery = true
                                })
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) {
                        ceil($0.size.height)
                    } action: {
                        scrollContentHeight = $0
                    }
                }
                .id(page)
                .scrollIndicators(.never)
                .scrollDisabled(scrollContentHeight <= viewport)
                .frame(width: 386, height: min(scrollContentHeight, viewport))
                .onChange(of: expandedSection) { _, section in
                    guard showsOverview, let section, section != .quickShutdown, section != .unattendedAuth else {
                        return
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(35))
                        withAnimation(.snappy(duration: 0.2)) {
                            scrollProxy.scrollTo(section, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .background(
            GeometryReader { geometry in
                Color.clear.preference(key: PanelHeightKey.self, value: geometry.size.height)
            })
    }

    private func overviewHeader(categories: [PluginCategory], category: PluginCategory) -> some View {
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
                            settingsPage = .modules
                        }
                        .accessibilityIdentifier("plugins.order")
                        Button("快捷键…") {
                            expandedSection = nil
                            settingsPage = .shortcuts
                        }
                        .accessibilityIdentifier("shortcuts.open")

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

        }
    }

    private func categoryContent(order: [PluginID], category: PluginCategory) -> some View {
        let categoryPlugins = category.orderedPlugins(in: order)
        return VStack(spacing: 0) {
            if let message = model.configurationError ?? model.loginMessage {
                PanelInlineNotice(text: message, isError: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }
            if model.loginMessage != nil {
                Button("打开登录项设置") { SMAppService.openSystemSettingsLoginItems() }
                    .buttonStyle(PanelCommandButtonStyle())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }

            if category == .tasks {
                pluginView(.tasks)
                    .padding(.horizontal, 16)
            } else if categoryPlugins.isEmpty {
                PanelSectionCard {
                    VStack(spacing: 10) {
                        Text("当前暂无已启用模块")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button("功能模块…") {
                            expandedSection = nil
                            settingsPage = .modules
                        }
                        .buttonStyle(PanelCommandButtonStyle())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .padding(.horizontal, 14)
                }
                .padding(.horizontal, 16)
            } else {
                let movable = categoryPlugins.filter(category.canReorder)
                let rows = PluginReorderList(plugins: categoryPlugins, movable: movable) { source, offset in
                    guard model.panelVisible, model.orderedEnabledPlugins == order else { return }
                    model.movePlugin(source, in: category, by: offset, visibleOnly: true)
                } row: { id in
                    pluginView(id)
                }
                .id(category)
                PanelSectionCard { rows }
                    .padding(.horizontal, 16)
            }
        }
        .padding(.bottom, 12)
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
        let tabs = HStack(spacing: 3) {
            ForEach(visibleCategories) { category in
                let isSelected = category == selected
                let hasError = !isSelected && model.categoryIndicator(for: category) == .error
                let status = hasError ? "有功能需要处理" : ""
                Button {
                    selectCategory(category)
                } label: {
                    Image(systemName: category.symbol)
                        .font(.system(size: 15, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .overlay(alignment: .topTrailing) {
                            if hasError {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 5, height: 5)
                                    .padding(.top, 5)
                                    .padding(.trailing, 8)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(status.isEmpty ? category.title : "\(category.title) · \(status)")
                .accessibilityLabel(category.title)
                .accessibilityValue(category == .tasks ? model.tasks.summaryValue ?? model.tasks.summaryStatus : status)
                .accessibilityIdentifier("panel.category.\(category.rawValue)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        return PanelSectionCard(cornerRadius: 11) {
            tabs.padding(3)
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
                openDetail: { expandedSection = id },
                openRemotePreset: { appID in
                    expandedSection = nil
                    remoteAppID = appID
                    remotePage = .overview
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
