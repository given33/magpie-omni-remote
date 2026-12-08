import SwiftUI

/// Plugins（插件）主视图：薄壳容器委托给 `PluginsPageContent`，保持真机 1MB 主线程栈安全。
/// 参照 Magpie 官方插件商店重构为「商店 / 已安装 / 内置」三段式体验，
/// 配合每周精选、分类排序筛选、克制细线按钮、完整插件详情页与独立运行环境设置 Sheet。
struct PluginsView: View {
    @State private var viewModel = PluginsViewModel()
    @State private var modals = PluginsModalState()

    var body: some View {
        MagpieNavigationContainer {
            PluginsPageContent(viewModel: viewModel, modals: $modals)
        }
    }
}

struct PluginsModalState {
    var detailTarget: PluginDetailTarget?
    var optionsPlugin: PluginEntryDTO?
    var pendingRemoval: PluginEntryDTO?
    var showingManualInstall = false
    var showingRuntimeSettings = false
}

enum PluginPrimaryTab: String, CaseIterable, Identifiable, Hashable {
    case discover
    case installed
    case builtin

    var id: String { rawValue }
}

// MARK: - 页面主体

struct PluginsPageContent: View {
    @Environment(AppModel.self) private var app
    var viewModel: PluginsViewModel
    @Binding var modals: PluginsModalState

    @State var tab: PluginPrimaryTab = .discover
    @State private var searchText = ""
    @State private var discoverKind: PluginKindFilter = .all
    @State private var installedKind: PluginKindFilter = .all
    @State private var sortOrder: PluginSortOrder = .popular
    @State private var hasPickedInitialTab = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                topTabHeader

                if let error = viewModel.errorMessage {
                    errorBanner(error)
                }

                switch tab {
                case .discover:
                    PluginsDiscoverSection(
                        viewModel: viewModel,
                        searchText: searchText,
                        kindFilter: $discoverKind,
                        sortOrder: $sortOrder,
                        onSelectDetail: { modals.detailTarget = $0 },
                        onOpenManualInstall: { modals.showingManualInstall = true },
                        onSearchNPM: { submitNPMSearch() }
                    )
                case .installed:
                    PluginsInstalledSection(
                        viewModel: viewModel,
                        searchText: searchText,
                        kindFilter: $installedKind,
                        onSelectDetail: { modals.detailTarget = $0 },
                        onOpenOptions: { modals.optionsPlugin = $0 },
                        onRequestRemove: { modals.pendingRemoval = $0 },
                        onOpenRuntimeSettings: { modals.showingRuntimeSettings = true },
                        onJumpToDiscover: {
                            withAnimation(.snappy(duration: 0.22)) { tab = .discover }
                        }
                    )
                case .builtin:
                    PluginsBuiltinAndPagesSection(viewModel: viewModel)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .padding(.bottom, 28)
            .magpieReadableContent()
        }
        .magpiePageBackground()
        .searchable(text: $searchText, prompt: String(localized: "搜索插件、作者或提供商…"))
        .onSubmit(of: .search) {
            if tab == .discover {
                submitNPMSearch()
            }
        }
        .onChange(of: searchText) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                viewModel.searchHits = []
            }
        }
        .navigationTitle(String(localized: "插件"))
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    modals.showingRuntimeSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel(String(localized: "运行环境与镜像"))
            }

            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        modals.showingManualInstall = true
                    } label: {
                        Label(String(localized: "手动安装插件…"), systemImage: "plus")
                    }

                    Button {
                        modals.showingRuntimeSettings = true
                    } label: {
                        Label(String(localized: "运行环境与国内镜像…"), systemImage: "shippingbox")
                    }

                    Divider()

                    Button {
                        if let client = app.client {
                            Task { await viewModel.checkUpdates(client: client) }
                        }
                    } label: {
                        Label(String(localized: "立即检查更新"), systemImage: "arrow.down.circle")
                    }
                    .disabled(viewModel.isOperating)

                    Button {
                        if let client = app.client {
                            Task { await loadAll(client: client) }
                        }
                    } label: {
                        Label(String(localized: "刷新"), systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoading || viewModel.isOperating)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .refreshable {
            if let client = app.client {
                await loadAll(client: client)
            }
        }
        .task {
            if let client = app.client {
                await loadAll(client: client)
                if !hasPickedInitialTab {
                    hasPickedInitialTab = true
                    if viewModel.updateCount > 0 {
                        tab = .installed
                    }
                }
            }
        }
        .sheet(item: $modals.detailTarget) { target in
            PluginDetailSheet(
                target: target,
                viewModel: viewModel,
                onOpenOptions: { modals.optionsPlugin = $0 },
                onRequestRemove: { modals.pendingRemoval = $0 }
            )
            .presentationDetents([.large])
        }
        .sheet(isPresented: $modals.showingManualInstall) {
            PluginManualInstallSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $modals.showingRuntimeSettings) {
            PluginRuntimeSettingsSheet(viewModel: viewModel)
        }
        .sheet(item: $modals.optionsPlugin) { plugin in
            PluginOptionsEditorSheet(plugin: plugin, viewModel: viewModel)
        }
        .confirmationDialog(
            String(localized: "卸载 \(modals.pendingRemoval?.displayName ?? String(localized: "插件"))？"),
            isPresented: Binding(
                get: { modals.pendingRemoval != nil },
                set: { if !$0 { modals.pendingRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(String(localized: "卸载"), role: .destructive) {
                if let plugin = modals.pendingRemoval, let client = app.client {
                    Task { await viewModel.remove(client: client, spec: plugin.spec) }
                }
                modals.pendingRemoval = nil
            }
            Button(String(localized: "取消"), role: .cancel) { modals.pendingRemoval = nil }
        } message: {
            Text(String(localized: "插件提供的提供商、工具或页面会同时消失。"))
        }
        .overlay(alignment: .bottom) {
            if let spec = viewModel.installingSpec {
                operationToast(spec: spec)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: viewModel.installingSpec != nil)
    }

    // MARK: - 顶部三段切换栏（克制现代风格 + 未读更新小红点）

    private var topTabHeader: some View {
        HStack(spacing: 4) {
            tabPill(
                .discover,
                title: String(localized: "商店"),
                badgeCount: nil,
                showDot: false
            )
            tabPill(
                .installed,
                title: String(localized: "已安装"),
                badgeCount: viewModel.plugins.isEmpty ? nil : viewModel.plugins.count,
                showDot: viewModel.updateCount > 0
            )
            tabPill(
                .builtin,
                title: String(localized: "内置"),
                badgeCount: nil,
                showDot: false
            )
        }
        .padding(3)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
        )
    }

    private func tabPill(
        _ item: PluginPrimaryTab,
        title: String,
        badgeCount: Int?,
        showDot: Bool
    ) -> some View {
        let active = tab == item
        return Button {
            guard tab != item else { return }
            MagpieHaptics.light()
            withAnimation(.snappy(duration: 0.22)) {
                tab = item
            }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 13, weight: active ? .semibold : .medium))
                if let badgeCount {
                    Text("\(badgeCount)")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(active ? MagpieTheme.accent : MagpieTheme.textMuted)
                }
                if showDot {
                    Circle()
                        .fill(MagpieTheme.accent)
                        .frame(width: 6, height: 6)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .foregroundStyle(active ? MagpieTheme.textPrimary : MagpieTheme.textMuted)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active ? MagpieTheme.cardSecondary : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func operationToast(spec: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(String(localized: "正在处理 \(spec)…"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textPrimary)
                    .lineLimit(1)
                Text(
                    viewModel.hasBun
                        ? String(localized: "正在同步依赖并重启插件上下文")
                        : String(localized: "首次安装可能需要下载 Bun，请保持页面打开")
                )
                .font(.caption2)
                .foregroundStyle(MagpieTheme.textSecondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.14), radius: 16, y: 6)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
            Text(message)
                .font(.caption)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .foregroundStyle(MagpieTheme.red)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MagpieTheme.redSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func submitNPMSearch() {
        guard let client = app.client else { return }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return }
        Task { await viewModel.search(client: client, query: q) }
    }

    private func loadAll(client: MagpieAPIClient) async {
        async let pluginsTask: Void = viewModel.load(client: client)
        async let marketTask: Void = viewModel.loadMarket(client: client)
        async let updatesTask: Void = viewModel.loadUpdates(client: client)
        async let builtinsTask: Void = viewModel.loadBuiltins(client: client)
        async let countsTask: Void = viewModel.loadCounts(client: client)
        async let pagesTask: Void = viewModel.loadPages(client: client)
        async let panelsTask: Void = viewModel.loadPanels(client: client)
        _ = await (pluginsTask, marketTask, updatesTask, builtinsTask, countsTask, pagesTask, panelsTask)
    }
}
