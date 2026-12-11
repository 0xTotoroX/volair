// [INPUT]: AppModel、BrandIcon、PluginCategory、各功能分区与主线程内的 SwiftUI 设置提交。
// [OUTPUT]: 恢复上次的分类和展开项、填满实际弹窗的滚动区，以及原生弹窗的目标高度。
// [POS]: 日常管理主界面，提供固定分类栏、按内容定高的原地展开、首行定位和面板级设置导航。
// [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
import ServiceManagement
import SwiftUI
import VorsmateCore
import VorsmateSystem

struct PanelView: View {
    @ObservedObject var model: AppModel
    let maximumHeight: CGFloat
    var protectInteraction: (Bool) -> Void
    var onHeightChange: (CGFloat, Bool) -> Void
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

    private enum SettingsPage: Hashable {
        case modules, shortcuts, cloudSync
    }
    private enum ScrollPage: Hashable {
        case category(PluginCategory)
        case settings(SettingsPage)
    }
    @State private var settingsPage: SettingsPage?
    @State private var overviewHeaderHeight: CGFloat = 100
    private struct ScrollMeasurement: Equatable {
        let page: ScrollPage
        let section: PluginID?
        let height: CGFloat
    }
    @State private var scrollMeasurement: ScrollMeasurement?
    @State private var followsDisclosure = false
    @State private var viewportAtLimit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var measuredPanelHeight: CGFloat {
        guard let scrollMeasurement else { return min(360, maximumHeight) }
        let header: CGFloat = if case .category = scrollMeasurement.page { overviewHeaderHeight } else { 0 }
        return min(maximumHeight, scrollMeasurement.height + header)
    }

    init(
        model: AppModel,
        maximumHeight: CGFloat,
        protectInteraction: @escaping (Bool) -> Void,
        onHeightChange: @escaping (CGFloat, Bool) -> Void
    ) {
        self.model = model
        self.maximumHeight = maximumHeight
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
        .frame(maxHeight: .infinity, alignment: .top)
        .modifier(PanelMaterial())
        .onChange(of: order, initial: true) { _, enabled in
            if let expandedSection, !enabled.contains(expandedSection) { self.expandedSection = nil }
        }
        .onChange(of: model.panelVisible) { _, visible in
            if !visible {
                settingsPage = nil
            }
        }
        .onReceive(model.statusDestination) { section in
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
            if let settingsPage {
                .settings(settingsPage)
            } else { .category(category) }
        let showsOverview = page == .category(category)
        let measuredSection =
            showsOverview && expandedSection?.defaultCategory == category ? expandedSection : nil
        let headerHeight = showsOverview ? overviewHeaderHeight : 0
        let viewport = max(1, maximumHeight - headerHeight)
        // 切页、展开或收起后只采用新内容的测量值，测量前沿用当前面板高度。
        let measured = scrollMeasurement.flatMap { $0.page == page && $0.section == measuredSection ? $0 : nil }
        let scrollHeight = min(max(1, measuredPanelHeight - headerHeight), viewport)
        let tracksRows = followsDisclosure && scrollMeasurement?.page == page && !reduceMotion
        let revealSection = viewportAtLimit ? measured?.section : nil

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
                        case .settings(.cloudSync):
                            CloudSyncSettings(model: model.cloudSync, protectInteraction: protectInteraction) {
                                settingsPage = nil
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: ScrollMeasurement.self) {
                        ScrollMeasurement(page: page, section: measuredSection, height: ceil($0.size.height))
                    } action: { measurement in
                        followsDisclosure =
                            showsOverview && scrollMeasurement?.page == page
                            && scrollMeasurement?.section != measurement.section
                        scrollMeasurement = measurement
                    }
                }
                .id(page)
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .onGeometryChange(for: Bool.self) { geometry in
                    geometry.size.height >= viewport - 0.5
                } action: { atLimit in
                    viewportAtLimit = atLimit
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
        .background(alignment: .top) {
            // 把期望高度交给 AppKit；滚动区本身始终填满系统实际分配的空间。
            Color.clear
                .modifier(PanelHeightRequest(height: headerHeight + scrollHeight))
                .animation(tracksRows ? PanelMotion.moduleDisclosure : nil, value: scrollHeight)
                .onGeometryChange(for: CGFloat.self) {
                    ceil($0.size.height)
                } action: { height in
                    if height > 0 { onHeightChange(min(height, maximumHeight), !tracksRows && !reduceMotion) }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func overviewHeader(categories: [PluginCategory], category: PluginCategory) -> some View {
        return VStack(spacing: 0) {
            ZStack {
                Image(nsImage: BrandIcon.panelMark)
                    .resizable()
                    .scaledToFit()
                    .frame(width: BrandIcon.panelMarkSize, height: BrandIcon.panelMarkSize)
                    .accessibilityLabel("Volair")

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
                        .environment(\.panelModuleExpanded, expandedSection == id)
                        .clipped()
                }
                .animation(reduceMotion ? nil : PanelMotion.moduleDisclosure, value: expandedSection)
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
                        .font(.system(size: 15, weight: .medium))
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
                protectInteraction: protectInteraction))
    }

    private func expansion(for section: PluginID) -> Binding<Bool> {
        Binding(
            get: { expandedSection == section },
            set: { open in
                guard open || expandedSection == section else { return }
                expandedSection = open ? section : nil
            })
    }

}

// 展开期间逐帧向原生弹窗报告内容所需高度。
private struct PanelHeightRequest: AnimatableModifier {
    var height: CGFloat

    nonisolated var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func body(content: Content) -> some View {
        content.frame(width: 386, height: height, alignment: .top)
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
