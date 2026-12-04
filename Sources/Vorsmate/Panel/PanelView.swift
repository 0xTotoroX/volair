// [INPUT]: AppModel、BrandIcon、PluginCategory、各功能分区与主线程内的 SwiftUI 设置提交。
// [OUTPUT]: 顶部分类切换栏、可直接拖动的模块列表、单项展开与模块顺序管理。
// [POS]: 日常管理主界面，提供固定分类栏、插件原地弹性展开和面板级设置导航。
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
    private enum SettingsPage: Hashable {
        case modules, shortcuts
    }
    private enum ScrollPage: Hashable {
        case category(PluginCategory)
        case settings(SettingsPage)
    }
    @State private var settingsPage: SettingsPage?
    @State private var contentHeight: CGFloat = 360
    @State private var overviewHeaderHeight: CGFloat = 100
    private struct ScrollMeasurement: Equatable {
        var height: CGFloat
        var section: PluginID?
    }
    @State private var scrollMeasurements: [ScrollPage: ScrollMeasurement] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        let order = model.orderedOverviewPlugins
        let enabledCategories = Set(order.map(\.defaultCategory))
        let categories = PluginCategory.allCases.filter(enabledCategories.contains)
        let category = activeCategory(in: categories)
        return Group {
            if !model.panelVisible {
                Color.clear.frame(height: min(contentHeight, maximumHeight))
            } else {
                overviewScroll(order: order, categories: categories, category: category)
                    .background {
                        if settingsPage == nil, categories.count > 1 {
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
            if let expandedSection, !enabled.contains(expandedSection) { self.expandedSection = nil }
        }
        .onChange(of: model.panelVisible) { _, visible in
            if !visible {
                expandedSection = nil
                settingsPage = nil
            }
        }
    }

    private func overviewScroll(order: [PluginID], categories: [PluginCategory], category: PluginCategory) -> some View
    {
        let page: ScrollPage =
            if let settingsPage {
                .settings(settingsPage)
            } else { .category(category) }
        let showsOverview = page == .category(category)
        let measuredSection = showsOverview ? expandedSection : nil
        let viewport = max(1, maximumHeight - (showsOverview ? overviewHeaderHeight : 0))
        let scrollHeight = min(scrollMeasurements[page]?.height ?? viewport, viewport)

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
                            ShortcutSettingsView(model: model, protectInteraction: protectInteraction) {
                                settingsPage = nil
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: ScrollMeasurement.self) {
                        ScrollMeasurement(height: ceil($0.size.height), section: measuredSection)
                    } action: { measurement in
                        let previous = scrollMeasurements[page]
                        let animate =
                            showsOverview && !reduceMotion && previous != nil
                            && previous?.section != measurement.section
                        withAnimation(animate ? PanelMotion.disclosure : nil) {
                            scrollMeasurements[page] = measurement
                        }
                    }
                }
                .id(page)
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .modifier(PanelScrollViewport(height: scrollHeight))
                .task(id: expandedSection) {
                    guard showsOverview, let section = expandedSection else { return }
                    await Task.yield()
                    guard !Task.isCancelled, expandedSection == section else { return }
                    withAnimation(reduceMotion ? nil : PanelMotion.disclosure) {
                        scrollProxy.scrollTo(section, anchor: .top)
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
                        Text("暂无可显示的模块")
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
                    guard model.panelVisible, model.orderedOverviewPlugins == order else { return }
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
                        .scaleEffect(isSelected && !reduceMotion ? 1.08 : 1)
                        .animation(reduceMotion ? nil : PanelMotion.selection, value: isSelected)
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
                protectInteraction: protectInteraction))
    }

    private func expansion(for section: PluginID) -> Binding<Bool> {
        Binding(
            get: { expandedSection == section },
            set: { open in
                guard open || expandedSection == section else { return }
                withAnimation(reduceMotion ? nil : PanelMotion.disclosure) {
                    expandedSection = open ? section : nil
                }
            })
    }

}

// 把当前动画帧的高度交给 AppKit；普通 frame 会先报告最终布局高度。
private struct PanelScrollViewport: AnimatableModifier {
    var height: CGFloat
    nonisolated var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func body(content: Content) -> some View {
        content.frame(width: 386, height: max(1, height))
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
