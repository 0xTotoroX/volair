// [INPUT]: AppModel、BrandIcon、PluginCategory、各功能分区与主线程内的 SwiftUI 设置提交。
// [OUTPUT]: 分类与插件独立悬停的单行顶栏、独立固定入口、恢复上次的分类和展开项、填满实际弹窗的滚动区，以及按当前内容与实际窗口校正的弹窗高度。
// [POS]: 日常管理主界面，提供由海鸥落在选中图标位的单行分类栏、按内容定高的原地展开、首行定位和遥控器设置导航。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import ServiceManagement
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct PanelView: View {
    @ObservedObject var model: AppModel
    let maximumHeight: CGFloat
    let remoteActivity: () -> Bool
    @StateObject private var navigation = PanelNavigation()
    var protectInteraction: (Bool) -> Void
    var onHeightChange: (CGFloat) -> Void
    @AppStorage("vorsmate.panel.selectedCategory") private var selectedCategoryRaw = PluginCategory.information.rawValue
    @AppStorage("vorsmate.panel.expandedSection") private var expandedSectionRaw = ""
    @State private var previewCategoryOverride: PluginCategory?
    @State private var previewExpandedSection: PluginID?
    private var expandedSection: PluginID? {
        get { model.preview ? previewExpandedSection : PluginID(rawValue: expandedSectionRaw) }
        nonmutating set {
            if model.preview {
                previewExpandedSection = newValue
            } else {
                expandedSectionRaw = newValue?.rawValue ?? ""
            }
        }
    }

    private enum SettingsPage: Hashable, Sendable {
        case menu, modules, shortcuts, cloudSync
    }
    private enum ScrollPage: Hashable, Sendable {
        case category(PluginCategory)
        case pinned(PluginID)
        case settings(SettingsPage)
    }
    @State private var settingsPage: SettingsPage?
    @State private var overviewHeaderHeight: CGFloat = 50
    private struct ScrollMeasurement: Equatable {
        let page: ScrollPage
        let section: PluginID?
        let height: CGFloat
    }
    private struct ContentMeasurement: PreferenceKey {
        static let defaultValue: ScrollMeasurement? = nil

        static func reduce(value: inout ScrollMeasurement?, nextValue: () -> ScrollMeasurement?) {
            if let next = nextValue() { value = next }
        }
    }
    @State private var scrollMeasurement: ScrollMeasurement?
    @State private var actualPanelHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var measuredPanelHeight: CGFloat {
        guard let scrollMeasurement else { return min(360, maximumHeight) }
        let header: CGFloat = if case .category = scrollMeasurement.page { overviewHeaderHeight } else { 0 }
        return min(maximumHeight, scrollMeasurement.height + header)
    }

    init(
        model: AppModel,
        maximumHeight: CGFloat,
        remoteActivity: @escaping () -> Bool = { true },
        protectInteraction: @escaping (Bool) -> Void,
        onHeightChange: @escaping (CGFloat) -> Void
    ) {
        self.model = model
        self.maximumHeight = maximumHeight
        self.remoteActivity = remoteActivity
        self.protectInteraction = protectInteraction
        self.onHeightChange = onHeightChange
        _previewExpandedSection = State(initialValue: model.previewOptions.initialSection)
        _previewCategoryOverride = State(initialValue: model.previewOptions.initialCategory)
        _settingsPage = State(initialValue: model.previewOptions.pluginManager ? .modules : nil)
    }

    private func activeCategory(in visibleCategories: [PluginCategory]) -> PluginCategory {
        if let previewCategoryOverride, visibleCategories.contains(previewCategoryOverride) {
            return previewCategoryOverride
        }
        if !model.preview, let saved = PluginCategory(savedValue: selectedCategoryRaw),
            visibleCategories.contains(saved)
        {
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
                Color.clear.frame(height: measuredPanelHeight)
            } else {
                overviewScroll(order: order, categories: categories, category: category)
                    .background {
                        if settingsPage == nil, model.pinnedPanel == nil, categories.count > 1 {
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
        .frame(maxHeight: .infinity, alignment: .top)
        .modifier(PanelMaterial())
        .onChange(of: order, initial: true) { _, enabled in
            if let expandedSection, !enabled.contains(expandedSection) { self.expandedSection = nil }
        }
        .environment(\.panelNavigation, navigation)
        .environment(\.panelFocus, navigation.focus)
        .environment(\.panelMenu, navigation.menu)
        .onPreferenceChange(PanelTargets.self) { [weak navigation] targets in
            MainActor.assumeIsolated { navigation?.targets = targets }
        }
        .onChange(of: model.panelVisible && model.enabledPlugins.contains(.remote), initial: true) { _, active in
            if !active {
                navigation.focus = nil
                navigation.menu = nil
                if settingsPage == .menu { settingsPage = nil }
            }
        }
        .onChange(of: model.pinnedPanel) { _, id in
            if id != nil { settingsPage = nil }
            navigation.focus = nil
            navigation.menu = nil
        }
        .onChange(of: model.visiblePins) { _, pins in
            if let id = model.pinnedPanel, !pins.contains(id) { model.showPin(nil) }
        }
        .onChange(of: settingsPage) { _, _ in navigation.menu = nil }
        .onChange(of: model.panelVisible) { _, visible in
            if !visible { settingsPage = nil }
        }
        .onReceive(model.remote.panelKeys) { key in
            guard model.panelVisible, NSApp.modalWindow == nil, remoteActivity() else { return }
            if key == .back {
                if let menu = navigation.menu {
                    navigation.focus = menu
                    navigation.menu = nil
                } else if model.pinnedPanel != nil {
                    model.showPin(nil)
                } else if settingsPage != nil {
                    settingsPage = nil
                    navigation.focus = nil
                } else if expandedSection != nil {
                    expandedSection = nil
                } else {
                    navigation.focus = nil
                }
            } else {
                navigation.press(key)
            }
        }
        .onReceive(model.statusDestination) { section in
            model.showPin(nil)
            if model.orderedOverviewPlugins.contains(section) {
                settingsPage = nil
                selectCategory(section.defaultCategory)
                if section != .unattendedAuth { expandedSection = section }
            } else {
                settingsPage = .modules
            }
        }
    }

    private func overviewScroll(order: [PluginID], categories: [PluginCategory], category: PluginCategory) -> some View
    {
        let page: ScrollPage =
            if let id = model.pinnedPanel {
                .pinned(id)
            } else if let settingsPage {
                .settings(settingsPage)
            } else { .category(category) }
        let showsOverview = page == .category(category)
        let measuredSection =
            showsOverview && expandedSection?.defaultCategory == category ? expandedSection : nil
        let headerHeight = showsOverview ? overviewHeaderHeight : 0
        let viewport = max(1, maximumHeight - headerHeight)
        // 切页、展开或收起后只采用新内容的测量值，测量前沿用当前面板高度。
        let measured = scrollMeasurement.flatMap { $0.page == page && $0.section == measuredSection ? $0 : nil }
        let targetHeight = measured.map { min(maximumHeight, headerHeight + $0.height) }
        let revealSection = actualPanelHeight >= maximumHeight - 0.5 ? measured?.section : nil
        let requestedHeight = targetHeight.flatMap { abs($0 - actualPanelHeight) > 0.5 ? $0 : nil }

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
                        case .pinned(let id):
                            pinnedContent(id)
                        case .settings(.menu):
                            remoteMenu
                        case .settings(.modules):
                            PluginOrderManagerView(model: model) { settingsPage = nil }
                        case .settings(.shortcuts):
                            ShortcutSettingsView(model: model, protectInteraction: protectInteraction) {
                                settingsPage = nil
                            }
                        case .settings(.cloudSync):
                            CloudSyncSettings(model: model.cloudSync, protectInteraction: protectInteraction) {
                                settingsPage = nil
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: ContentMeasurement.self,
                                value: ScrollMeasurement(
                                    page: page, section: measuredSection, height: ceil(geometry.size.height)))
                        }
                    }
                }
                .id(page)
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: navigation.focus) { _, focus in
                    if let focus { scrollProxy.scrollTo(PanelTarget.Anchor(id: focus)) }
                }
                .task(id: revealSection) {
                    guard let measured, let section = revealSection, measured.height > viewport else { return }
                    await Task.yield()
                    guard !Task.isCancelled, expandedSection == section else { return }
                    // 视口长到上限后才定位首行，已可见时保持滚动位置。
                    scrollProxy.scrollTo(PanelDisclosureFirstRow(section: section))
                }
            }
        }
        // 在滚动页外接收当前子树的测量，已移除的页面不能再直接改写共享高度。
        .onPreferenceChange(ContentMeasurement.self) { measurement in
            guard let measurement, measurement.page == page, measurement.section == measuredSection else { return }
            scrollMeasurement = measurement
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            actualPanelHeight = $0
        }
        // 实际高度到位后撤销请求。窗口若又回到旧尺寸，即使内容没变也重新提交。
        .onChange(of: requestedHeight, initial: true) { _, height in
            if let height, height > 0, model.panelVisible { onHeightChange(height) }
        }
    }

    private func pinnedContent(_ id: PluginID) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    model.showPin(nil)
                } label: {
                    Label("Volair", systemImage: "chevron.left")
                }
                .buttonStyle(PanelBorderlessButtonStyle())
                .accessibilityIdentifier("pin.back")
                .panelTarget("pin.back") { model.showPin(nil) }
                Spacer()
                if id == .tasks { Text(id.title).font(.headline) }
            }.padding(.horizontal, 4)
            if id == .tasks {
                pluginView(id)
            } else {
                PanelSectionCard {
                    pluginView(id)
                        .environment(\.panelModuleExpanded, true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .onAppear { model.pinnedPanelAppeared() }
    }

    private var remoteMenu: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                settingsPage = nil
            } label: {
                Label("Volair", systemImage: "chevron.left")
            }
            .buttonStyle(PanelBorderlessButtonStyle())
            .panelTarget("menu.back") { settingsPage = nil }
            PanelSectionCard {
                VStack(spacing: 0) {
                    settingsLink(.modules, "功能模块", "square.grid.2x2")
                    settingsLink(.shortcuts, "快捷键", "keyboard")
                    settingsLink(.cloudSync, "iCloud 备份与同步", "icloud")
                }.padding(8)
            }
        }.padding(16)
    }

    private func settingsLink(_ page: SettingsPage, _ title: String, _ symbol: String) -> some View {
        Button {
            settingsPage = page
        } label: {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.padding(10).contentShape(Rectangle())
        }
        .buttonStyle(PanelTitleButtonStyle())
        .panelTarget("menu.\(page)") { settingsPage = page }
    }

    private func overviewHeader(categories: [PluginCategory], category: PluginCategory) -> some View {
        HStack(spacing: 7) {
            if categories.count > 1 {
                categoryBar(categories, selected: category)
            } else {
                Image(nsImage: BrandIcon.template)
                    .resizable().scaledToFit()
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                Text("Volair").font(.system(size: 15, weight: .semibold))
                Spacer()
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
                Button("iCloud 备份与同步…") {
                    expandedSection = nil
                    settingsPage = .cloudSync
                }
                .accessibilityIdentifier("icloud.open")

                if model.canManageLogin {
                    Toggle("登录时启动", isOn: Binding(get: { model.loginEnabled }, set: { model.setLogin($0) }))
                }
                if !model.preview && !model.development {
                    UpdateMenuItem(model: model.updates)
                }
                Button("关于 Volair") {
                    NSApp.orderFrontStandardAboutPanel(options: [
                        .applicationName: "Volair",
                        .applicationVersion: Bundle.main.object(
                            forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                    ])
                }
                Button("退出 Volair") { NSApp.terminate(nil) }.keyboardShortcut("q")
                if model.maintenance {
                    Button("停用风扇助手") { model.fan.uninstallHelper() }.disabled(model.fan.busy)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 30)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("更多")
            .accessibilityIdentifier("settings")
            .panelTarget("settings", row: "categories", primary: categories.count <= 1) {
                expandedSection = nil
                settingsPage = .menu
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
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
                        .environment(\.panelModuleExpanded, expandedSection == id)
                        .clipped()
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

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    private func categoryBar(_ visibleCategories: [PluginCategory], selected: PluginCategory) -> some View {
        let tabs = HStack(spacing: 3) {
            ForEach(visibleCategories) { category in
                let isSelected = category == selected
                let hasError = !isSelected && model.categoryIndicator(for: category) == .error
                let status = hasError ? "有功能需要处理" : ""
                Button {
                    selectCategory(category)
                } label: {
                    HStack(spacing: 5) {
                        ZStack {
                            if !isSelected {
                                PanelCategoryIcon(category: category)
                                    .foregroundStyle(.secondary)
                                    .transition(.opacity)
                            }
                        }
                        .frame(width: 21, height: 18)
                        .anchorPreference(key: CategoryIconAnchors.self, value: .center) { [category: $0] }
                        Text(category.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(
                        isSelected
                            ? (scheme == .dark || contrast == .increased ? Color.primary : Color.accentColor)
                            : Color.secondary
                    )
                    .animation(reduceMotion ? nil : PanelMotion.feedback, value: isSelected)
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
                .buttonStyle(PanelTitleButtonStyle())
                .help(status.isEmpty ? category.title : "\(category.title) · \(status)")
                .accessibilityLabel(category.title)
                .accessibilityValue(status)
                .accessibilityIdentifier("panel.category.\(category.rawValue)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .panelIconHoverRegion()
                .panelTarget("category.\(category.rawValue)", row: "categories", primary: isSelected) {
                    selectCategory(category)
                }
            }
        }
        return tabs.overlayPreferenceValue(CategoryIconAnchors.self) { anchors in
            GeometryReader { geometry in
                CategoryGull(selected: selected, centers: anchors.mapValues { geometry[$0] })
            }
            .allowsHitTesting(false)
        }
    }

    private func pluginView(_ id: PluginID) -> some View {
        model.panelPlugin(id)?.row(
            PanelPluginRegistration.RowContext(
                expanded: expansion(for: id), panelVisible: model.panelVisible,
                configurationAvailable: model.configurationError == nil,
                protectInteraction: protectInteraction)
        )
        .panelIconHoverRegion()
    }

    private func expansion(for section: PluginID) -> Binding<Bool> {
        if model.pinnedPanel == section {
            return Binding(
                get: { model.pinnedPanel == section },
                set: { open in
                    if !open && model.pinnedPanel == section { model.showPin(nil) }
                })
        }
        return Binding(
            get: { expandedSection == section },
            set: { open in
                guard open || expandedSection == section else { return }
                expandedSection = open ? section : nil
            })
    }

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
