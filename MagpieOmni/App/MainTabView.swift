import SwiftData
import SwiftUI

// MARK: - 官方全量页面定义
/// 包含 Magpie Remote 支持的所有功能页面及其元数据与目标视图。
enum AppPage: String, Hashable, CaseIterable, Identifiable {
    case agents
    case sessions
    case library
    case providers
    case routing
    case groups
    case gateway
    case usage
    case masking
    case plugins
    case settings
    case about
    case more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .agents: return String(localized: "Agents")
        case .sessions: return String(localized: "会话")
        case .library: return String(localized: "知识库")
        case .providers: return String(localized: "模型")
        case .routing: return String(localized: "路由历史")
        case .groups: return String(localized: "路由组")
        case .gateway: return String(localized: "网关")
        case .usage: return String(localized: "用量统计")
        case .masking: return String(localized: "脱敏规则")
        case .plugins: return String(localized: "扩展插件")
        case .settings: return String(localized: "设置中心")
        case .about: return String(localized: "关于")
        case .more: return String(localized: "更多")
        }
    }

    var shortTitle: String {
        switch self {
        case .agents: return String(localized: "Agents")
        case .sessions: return String(localized: "会话")
        case .library: return String(localized: "知识库")
        case .providers: return String(localized: "模型")
        case .routing: return String(localized: "路由")
        case .groups: return String(localized: "路由组")
        case .gateway: return String(localized: "网关")
        case .usage: return String(localized: "用量")
        case .masking: return String(localized: "脱敏")
        case .plugins: return String(localized: "插件")
        case .settings: return String(localized: "设置")
        case .about: return String(localized: "关于")
        case .more: return String(localized: "更多")
        }
    }

    var subtitle: String {
        switch self {
        case .agents: return String(localized: "智能体与执行器")
        case .sessions: return String(localized: "T3 Code 项目与线程")
        case .library: return String(localized: "技能、指令与记忆")
        case .providers: return String(localized: "模型接入与鉴权")
        case .routing: return String(localized: "实时决策链与备选")
        case .groups: return String(localized: "策略与负载均衡")
        case .gateway: return String(localized: "调用密钥与权限")
        case .usage: return String(localized: "消耗与配额走势")
        case .masking: return String(localized: "敏感数据过滤")
        case .plugins: return String(localized: "扩展插件与市场")
        case .settings: return String(localized: "连接、设备切换与全部偏好")
        case .about: return String(localized: "版本、致谢与隐私")
        case .more: return String(localized: "全部页面与系统设置")
        }
    }

    var icon: String {
        switch self {
        case .agents: return "terminal"
        case .sessions: return "bubble.left.and.bubble.right"
        case .library: return "books.vertical"
        case .providers: return "key.radiowaves.forward"
        case .routing: return "arrow.triangle.branch"
        case .groups: return "square.3.layers.3d"
        case .gateway: return "server.rack"
        case .usage: return "chart.bar.xaxis"
        case .masking: return "shield.lefthalf.filled"
        case .plugins: return "puzzlepiece.extension"
        case .settings: return "gearshape"
        case .about: return "info.circle"
        case .more: return "ellipsis.circle.fill"
        }
    }

    /// 页面品牌色：Tailwind 固定色值统一走深浅色适配，避免浅色下刺眼、深色下发灰。
    var colors: [Color] {
        switch self {
        case .agents: return [MagpieTheme.accent, Color.magpieBrand("6366f1")]
        case .sessions: return [Color.magpieBrand("0284c7"), Color.magpieBrand("2563eb")]
        case .library: return [Color.magpieBrand("8b5cf6"), Color.magpieBrand("7c3aed")]
        case .providers: return [Color.magpieBrand("f59e0b"), Color.magpieBrand("d97706")]
        case .routing: return [Color.magpieBrand("9333ea"), Color.magpieBrand("6b21a8")]
        case .groups: return [Color.magpieBrand("0ea5e9"), Color.magpieBrand("0284c7")]
        case .gateway: return [Color.magpieBrand("ea580c"), Color.magpieBrand("c2410c")]
        case .usage: return [Color.magpieBrand("10b981"), Color.magpieBrand("059669")]
        case .masking: return [Color.magpieBrand("14b8a6"), Color.magpieBrand("0d9488")]
        case .plugins: return [Color.magpieBrand("ec4899"), Color.magpieBrand("db2777")]
        case .settings: return [Color.magpieBrand("64748b"), Color.magpieBrand("334155")]
        case .about: return [MagpieTheme.accent, MagpieTheme.purple]
        case .more: return [MagpieTheme.accent, MagpieTheme.purple]
        }
    }

    var primaryColor: Color {
        colors.first ?? MagpieTheme.accent
    }

    @MainActor
    @ViewBuilder
    var destination: some View {
        switch self {
        case .agents: MagpiePageGate { AgentsView() }
        case .sessions: T3RootView()
        case .library: MagpiePageGate { LibraryView() }
        case .providers: MagpiePageGate { ProvidersView() }
        case .routing: MagpiePageGate { RoutingView() }
        case .groups: MagpiePageGate { GroupsView() }
        case .gateway: MagpiePageGate { GatewayView() }
        case .usage: MagpiePageGate { UsageView() }
        case .masking: MagpiePageGate { MaskingView() }
        case .plugins: MagpiePageGate { PluginsView() }
        case .settings: ServerNavigationRoot { SettingsView() }
        case .about: AboutView()
        case .more: MoreView()
        }
    }
}

/// Magpie 的连接状态只影响本域页面，T3 Code 与设置保持独立可达。
private struct MagpiePageGate<Content: View>: View {
    @Environment(AppModel.self) private var app
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        if app.state != nil {
            ServerNavigationRoot { content() }
        } else if app.phase == .loading || app.activationInFlight {
            VStack(spacing: 12) {
                ProgressView()
                Text(String(localized: "正在连接…"))
                    .font(.subheadline)
                    .foregroundStyle(MagpieTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ConnectionListView()
        }
    }
}

private struct ServerNavigationRoot<Content: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(\.magpieEmbeddedNavigation) private var embedded
    @State private var navPath = NavigationPath()
    @ViewBuilder let content: () -> Content

    var body: some View {
        if embedded {
            content()
        } else {
            NavigationStack(path: $navPath) {
                content()
                    .environment(\.magpieEmbeddedNavigation, true)
                    .id(app.activeID)
            }
            .onChange(of: app.activeID) { _, _ in
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { navPath = NavigationPath() }
            }
        }
    }
}

extension EnvironmentValues {
    @Entry var magpieFloatingBarHeight: CGFloat = 0
}

// MARK: - 底部 TabBar 自定义存储中心
@MainActor
@Observable
final class TabStore {
    static let shared = TabStore()

    static let minPinned = 2
    static let maxPinned = 4
    static let defaultPinned: [AppPage] = [.agents, .usage, .routing, .sessions]

    private let defaults: UserDefaults
    private let storageKey: String

    var pinnedTabs: [AppPage] {
        didSet {
            save()
        }
    }

    init(defaults: UserDefaults = .standard, storageKey: String = "magpie_custom_tabs_v2") {
        self.defaults = defaults
        self.storageKey = storageKey
        if let raw = defaults.string(forKey: storageKey) {
            let keys = raw.split(separator: ",").map { String($0) }
            var seen: Set<AppPage> = []
            var loaded: [AppPage] = []
            for key in keys {
                if let page = AppPage(rawValue: key), page != .more, seen.insert(page).inserted {
                    loaded.append(page)
                }
            }
            if loaded.count >= Self.minPinned {
                let clamped = Array(loaded.prefix(Self.maxPinned))
                self.pinnedTabs = clamped
                if clamped.count != loaded.count {
                    save()
                }
                return
            }
        }
        self.pinnedTabs = Self.defaultPinned
    }

    var unpinnedTabs: [AppPage] {
        AppPage.allCases.filter { $0 != .more && !pinnedTabs.contains($0) }
    }

    func restoredSelection(environment: [String: String] = ProcessInfo.processInfo.environment) -> AppPage {
        #if DEBUG
        if let raw = environment["MAGPIE_DEV_TAB"], let page = AppPage(rawValue: raw) { return page }
        #endif
        return defaults.string(forKey: "magpie.selectedTab").flatMap(AppPage.init(rawValue:)) ?? .agents
    }

    func saveSelection(_ page: AppPage) {
        defaults.set(page.rawValue, forKey: "magpie.selectedTab")
    }

    func pinTab(_ page: AppPage) {
        guard page != .more else { return }
        guard !pinnedTabs.contains(page) else { return }
        guard pinnedTabs.count < Self.maxPinned else { return }
        pinnedTabs.append(page)
    }

    func unpinTab(_ page: AppPage) {
        guard pinnedTabs.count > Self.minPinned else { return }
        pinnedTabs.removeAll { $0 == page }
    }

    func moveTab(fromOffsets: IndexSet, toOffset: Int) {
        pinnedTabs.move(fromOffsets: fromOffsets, toOffset: toOffset)
    }

    func resetToDefault() {
        pinnedTabs = Self.defaultPinned
    }

    private func save() {
        let raw = pinnedTabs.map(\.rawValue).joined(separator: ",")
        defaults.set(raw, forKey: storageKey)
    }
}

struct FloatingTabBarStyle {
    enum Surface: Equatable {
        case frosted(Color)
        case solid(Color)
    }

    let colorScheme: ColorScheme
    let reduceTransparency: Bool

    private var dark: Bool { colorScheme == .dark }

    var surface: Surface {
        if reduceTransparency { return .solid(MagpieTone.popover) }
        return .frosted(dark ? Color(white: 0.12).opacity(0.24) : Color.white.opacity(0.12))
    }

    var outline: Color { Color.white.opacity(dark ? 0.24 : 0.92) }
    var selectionFill: Color { Color.white.opacity(dark ? 0.16 : 0.96) }
    var selectionBorder: Color { dark ? Color.white.opacity(0.14) : Color.black.opacity(0.06) }
}

private extension FloatingTabBarStyle {
    var barBackground: some View {
        let shape = Capsule()
        return Group {
            switch surface {
            case .solid(let color):
                shape.fill(color)
            case .frosted(let tint):
                shape.fill(tint)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        shape.fill(LinearGradient(
                            colors: [.white.opacity(dark ? 0.09 : 0.46), .clear, .white.opacity(dark ? 0.02 : 0.16)],
                            startPoint: .top, endPoint: .bottom
                        ))
                    }
            }
        }
        .shadow(color: .black.opacity(dark ? 0.18 : 0.065), radius: 6, y: 3)
        .overlay(shape.strokeBorder(outline, lineWidth: 1))
        .allowsHitTesting(false)
    }

    var selectionPill: some View {
        Capsule()
            .fill(selectionFill)
            .shadow(color: .black.opacity(dark ? 0 : 0.08), radius: 5, y: 2)
            .overlay(Capsule().strokeBorder(selectionBorder, lineWidth: 0.5))
            .allowsHitTesting(false)
    }
}

enum TabSidebarControl: Equatable {
    case system, openMagpie, closeMagpie

    static let sessionColumnWidth: CGFloat = 320

    init(page: AppPage, visibility: NavigationSplitViewVisibility) {
        if page != .sessions { self = .system }
        else { self = visibility == .detailOnly ? .openMagpie : .closeMagpie }
    }

    var targetVisibility: NavigationSplitViewVisibility {
        switch self {
        case .system: .automatic
        case .openMagpie: .all
        case .closeMagpie: .detailOnly
        }
    }

    // A size transition can request .automatic or .all even after the user
    // explicitly hid Magpie. Only the sidebar control opens it in Sessions.
    func acceptingSystemChange(_ proposed: NavigationSplitViewVisibility) -> NavigationSplitViewVisibility {
        self == .openMagpie ? .detailOnly : proposed
    }
}

// Each destination owns its NavigationStack. Keep pinned stacks mounted when changing tabs.
struct MainTabView: View {
    @Environment(T3DomainStore.self) private var t3
    @Environment(\.scenePhase) private var scenePhase
    @State private var voiceOverlayVisible = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var keyboardVisible = false
    @ScaledMetric(relativeTo: .caption2) private var barHeight: CGFloat = 58
    @State private var store = TabStore.shared
    @State private var selection = TabStore.shared.restoredSelection()
    @State private var splitVisibility: NavigationSplitViewVisibility = .automatic
    @State private var sessionSidebarEdge: CGFloat = 0
    @State private var sessionWebPanelVisible = false

    var body: some View {
        Group {
            if sizeClass == .compact {
                compactTabs
            } else {
                // iPad 侧栏：按「底部栏 / 全部页面 / 系统」分组。
                // 详情不再 `.id(selection)`——那会在每次切换时重建整个目标视图并强杀列表滚动位置。
                let control = TabSidebarControl(page: selection, visibility: splitVisibility)
                NavigationSplitView(columnVisibility: Binding(
                    get: { splitVisibility },
                    set: { splitVisibility = TabSidebarControl(page: selection, visibility: splitVisibility).acceptingSystemChange($0) }
                )) {
                    let pages = List(selection: Binding<AppPage?>(get: { selection }, set: { if let page = $0 { selection = page } })) {
                        Section(String(localized: "底部栏")) {
                            ForEach(store.pinnedTabs) { page in
                                Label(page.title, systemImage: page.icon).tag(page)
                            }
                        }
                        Section(String(localized: "全部页面")) {
                            ForEach(sidebarPages) { page in
                                Label(page.title, systemImage: page.icon).tag(page)
                            }
                        }
                        Section(String(localized: "系统")) {
                            ForEach(systemPages) { page in
                                Label(page.title, systemImage: page.icon).tag(page)
                            }
                        }
                    }
                    .navigationTitle("Magpie")
                    if control == .system {
                        pages
                    } else {
                        pages
                            .navigationSplitViewColumnWidth(TabSidebarControl.sessionColumnWidth)
                            .toolbar(removing: .sidebarToggle)
                            .safeAreaPadding(.trailing, 44)
                            .overlay(alignment: .topTrailing) {
                                if control == .closeMagpie { sessionSidebarButton(control) }
                            }
                    }
                } detail: {
                    if control == .system {
                        selection.destination
                    } else {
                        selection.destination
                            .toolbar(removing: .sidebarToggle)
                            .overlay(alignment: .topLeading) {
                                if control == .openMagpie && !sessionWebPanelVisible && !voiceOverlayVisible &&
                                    (t3.active == nil || t3.painted || t3.paintTimedOut || t3.problem != nil) {
                                    sessionSidebarButton(control)
                                        .padding(.leading, sessionSidebarEdge)
                                        .padding(.top, 56)
                                }
                            }
                    }
                }
            }
        }
        .onChange(of: selection, initial: true) { _, page in
            splitVisibility = page == .sessions ? .detailOnly : .automatic
        }
        .onAppear {
            let coordinator = MagpieOmniBridgeCoordinator.shared
            sessionSidebarEdge = coordinator.sessionSidebarEdge
            coordinator.onSessionSidebarEdgeChanged = { edge in sessionSidebarEdge = edge }
            sessionWebPanelVisible = coordinator.sessionWebPanelVisible
            coordinator.onSessionWebPanelVisibilityChanged = { visible in sessionWebPanelVisible = visible }
            MagpieOmniBridgeCoordinator.shared.onVoiceOverlayVisibilityChanged = { visible in
                let host = T3ReactNativeHost.shared
                let active = visible && host.isForeground && host.activeContainer?.window != nil
                voiceOverlayVisible = active
                if #available(iOS 26.0, *) { host.setVoiceOverlayVisible(active) }
            }
        }
        .onChange(of: selection) { _, page in
            store.saveSelection(page)
            if page != .sessions { MagpieOmniBridgeCoordinator.shared.setVoiceOverlayVisible(false) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { MagpieOmniBridgeCoordinator.shared.setVoiceOverlayVisible(false) }
        }
        .onDisappear {
            MagpieOmniBridgeCoordinator.shared.onSessionSidebarEdgeChanged = nil
            MagpieOmniBridgeCoordinator.shared.onSessionWebPanelVisibilityChanged = nil
            MagpieOmniBridgeCoordinator.shared.setVoiceOverlayVisible(false)
            MagpieOmniBridgeCoordinator.shared.onVoiceOverlayVisibilityChanged = nil
        }
        .tint(MagpieTheme.accent)
    }

    private func sessionSidebarButton(_ control: TabSidebarControl) -> some View {
        Button {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            MagpieOmniBridgeCoordinator.shared.collapseSessionSidebar()
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                splitVisibility = control.targetVisibility
            }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(MagpieTone.inkSecondary)
                .frame(width: 34, height: 44)
                .magpieLiquidCapsule(interactive: true)
                .frame(width: 44, height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(control == .openMagpie ? "打开 Magpie 侧栏" : "收起 Magpie 侧栏")
        .accessibilityIdentifier("magpie.sessions.sidebar.toggle")
        .keyboardShortcut("s", modifiers: [.command, .control])
        .padding(control == .openMagpie ? .leading : .trailing, 3)
    }

    @ViewBuilder private var compactTabs: some View {
        if #available(iOS 26.0, *) {
            TabView(selection: compactSelection) {
                ForEach(store.pinnedTabs) { page in
                    Tab(value: page) {
                        page.destination
                    } label: {
                        Label {
                            Text(page.shortTitle)
                                .fontWeight(.regular)
                        } icon: {
                            Image(systemName: page.icon)
                                .font(.system(size: 18, weight: .regular))
                                .environment(\.symbolVariants, .none)
                        }
                    }
                }
                Tab(value: AppPage.more) {
                    MoreView()
                } label: {
                    Label {
                        Text(AppPage.more.shortTitle)
                            .fontWeight(.regular)
                    } icon: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 18, weight: .regular))
                            .environment(\.symbolVariants, .none)
                    }
                }
            }
            .tabBarMinimizeBehavior(selection == .sessions ? .never : .onScrollDown)
        } else {
            TabView(selection: compactSelection) {
                ForEach(store.pinnedTabs + [.more]) { page in
                    page.destination
                        .safeAreaPadding(.bottom, page == .sessions || keyboardVisible ? 0 : barHeight + 12)
                        .environment(\.magpieFloatingBarHeight, barHeight + 2)
                        .toolbar(.hidden, for: .tabBar)
                        .tag(page)
                }
            }
            .overlay(alignment: .bottom) {
                // Keep the material and tab layout mounted throughout keyboard dismissal.
                let hidden = keyboardVisible || voiceOverlayVisible
                floatingBar.padding(.bottom, 2)
                    .opacity(hidden ? 0 : 1)
                    .allowsHitTesting(!hidden)
                    .accessibilityHidden(hidden)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: hidden)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let bounds = UIScreen.main.bounds
                keyboardVisible = frame.intersects(bounds) && frame.maxY >= bounds.maxY
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
        }
    }

    private var floatingBar: some View {
        let style = FloatingTabBarStyle(colorScheme: colorScheme, reduceTransparency: reduceTransparency)
        return HStack(spacing: 0) {
            ForEach(store.pinnedTabs + [.more]) { page in
                let selected = compactSelection.wrappedValue == page
                Button {
                    guard !selected else { return }
                    MagpieHaptics.selection()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { selection = page }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: page == .more && !selected ? "ellipsis.circle" : page.icon)
                            .font(.system(size: 18, weight: selected ? .medium : .regular))
                        Text(page.shortTitle)
                            .font(.system(size: 10, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .foregroundStyle(selected ? MagpieTheme.accent : MagpieTheme.textSecondary)
                    .background {
                        if selected { style.selectionPill }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(maxWidth: 460, minHeight: barHeight, maxHeight: barHeight)
        .background { style.barBackground }
        .padding(.horizontal, 14)
    }

    private var compactSelection: Binding<AppPage> {
        Binding(get: { store.pinnedTabs.contains(selection) ? selection : .more },
                set: { selection = $0 })
    }

    /// 侧栏「全部页面」：不含「更多」、系统页与已固定页面。
    private var sidebarPages: [AppPage] {
        AppPage.allCases.filter { $0 != .more && $0 != .settings && $0 != .about && !store.pinnedTabs.contains($0) }
    }

    /// 侧栏也沿用「更多 → 设置中心」的统一入口。
    private var systemPages: [AppPage] { [.more] }

}

// MARK: - 底部栏自定义配置 Sheet
struct TabBarCustomizationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var store = TabStore.shared

    var body: some View {
        NavigationStack {
            List {
                // 实时预览卡片
                Section {
                    VStack(spacing: 12) {
                        Text(String(localized: "实时效果预览"))
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.textMuted)

                        miniPreviewBar
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }

                // 已固定的标签
                Section {
                    ForEach(store.pinnedTabs) { page in
                        HStack(spacing: 12) {
                            pageIcon(page)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(page.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                Text(page.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }

                            Spacer()

                            if store.pinnedTabs.count > TabStore.minPinned {
                                Button {
                                    MagpieHaptics.light()
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                                        store.unpinTab(page)
                                    }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(MagpieTheme.red)
                                        .font(.title3)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(String(localized: "从底部栏移除 \(page.title)"))
                            }
                        }
                    }
                    .onMove { from, to in
                        store.moveTab(fromOffsets: from, toOffset: to)
                    }
                } header: {
                    Text(String(localized: "显示在底部栏（\(store.pinnedTabs.count)/4，可拖动排序）"))
                } footer: {
                    Text(String(localized: "底部栏至少保留 2 个、最多 4 个标签；第 5 个标签固定为「更多」页，其余页面在「更多」里打开。"))
                }

                // 菜单中的其他标签
                if !store.unpinnedTabs.isEmpty {
                    Section {
                        ForEach(store.unpinnedTabs) { page in
                            HStack(spacing: 12) {
                                pageIcon(page)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(page.title)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(MagpieTheme.textPrimary)
                                    Text(page.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(MagpieTheme.textMuted)
                                }

                                Spacer()

                                if store.pinnedTabs.count < TabStore.maxPinned {
                                    Button {
                                        MagpieHaptics.light()
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                                            store.pinTab(page)
                                        }
                                    } label: {
                                        Image(systemName: "plus.circle.fill")
                                            .foregroundStyle(MagpieTheme.green)
                                            .font(.title3)
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(String(localized: "固定到底部栏：\(page.title)"))
                                }
                            }
                        }
                    } header: {
                        Text(String(localized: "在「更多」菜单中显示"))
                    } footer: {
                        if store.pinnedTabs.count >= TabStore.maxPinned {
                            Text(String(localized: "底部栏已满（4/4），移除现有标签后可添加新标签。"))
                        }
                    }
                }

                // 恢复默认操作
                Section {
                    Button(role: .destructive) {
                        MagpieHaptics.medium()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                            store.resetToDefault()
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text(String(localized: "恢复默认底部栏"))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "自定义底部栏"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    EditButton()
                }
            }
        }
    }

    private func pageIcon(_ page: AppPage) -> some View {
        ZStack {
            Circle()
                .fill(page.primaryColor.opacity(0.18))
                .frame(width: 32, height: 32)

            Circle()
                .stroke(page.primaryColor.opacity(0.25), lineWidth: 0.8)
                .frame(width: 32, height: 32)

            Image(systemName: page.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(page.primaryColor)
        }
    }

    private var miniPreviewBar: some View {
        let style = FloatingTabBarStyle(colorScheme: colorScheme, reduceTransparency: reduceTransparency)
        return HStack(spacing: 6) {
            ForEach(store.pinnedTabs) { tab in
                VStack(spacing: 2) {
                    Image(systemName: tab.icon)
                        .font(.system(size: 12))
                    Text(tab.shortTitle)
                        .font(.system(size: 8))
                        .lineLimit(1)
                }
                .foregroundStyle(tab == store.pinnedTabs.first ? MagpieTheme.accent : MagpieTheme.textMuted)
                .frame(maxWidth: .infinity)
                .background {
                    if tab == store.pinnedTabs.first { style.selectionPill.padding(.vertical, -4) }
                }
            }

            VStack(spacing: 2) {
                Image(systemName: overflowIcon)
                    .font(.system(size: 12))
                Text(String(localized: "更多"))
                    .font(.system(size: 8))
            }
            .foregroundStyle(MagpieTheme.textMuted)
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background { style.barBackground }
        .frame(maxWidth: 320)
    }

    /// 第 5 个入口的图标：iOS 26 是浮动「全部页面」按钮，旧系统是「更多」Tab。
    private var overflowIcon: String {
        if #available(iOS 26.0, *) { return "square.grid.2x2" }
        return AppPage.more.icon
    }
}
