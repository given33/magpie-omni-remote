import SwiftUI

// MARK: - 已安装插件页（对齐官方 .pm-updates + .pm-list + .pm-foot）

struct PluginsInstalledSection: View {
    @Environment(AppModel.self) private var app

    var viewModel: PluginsViewModel
    let searchText: String
    @Binding var kindFilter: PluginKindFilter
    let onSelectDetail: (PluginDetailTarget) -> Void
    let onOpenOptions: (PluginEntryDTO) -> Void
    let onRequestRemove: (PluginEntryDTO) -> Void
    let onOpenRuntimeSettings: () -> Void
    let onJumpToDiscover: () -> Void

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var kindCounts: [PluginKindFilter: Int] {
        viewModel.installedKindCounts(search: trimmedSearch)
    }

    private var filtered: [PluginEntryDTO] {
        viewModel.filteredInstalled(search: trimmedSearch, kind: kindFilter)
    }

    private var availableUpdates: [PluginEntryDTO] {
        viewModel.availableUpdates
    }

    private var activeKindTypesCount: Int {
        PluginKindFilter.allCases.filter { $0 != .all && (kindCounts[$0] ?? 0) > 0 }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !availableUpdates.isEmpty || !viewModel.pendingWaits.isEmpty {
                updatesBanner
            }

            if viewModel.plugins.isEmpty && !viewModel.isLoading {
                emptyInstalledCard
            } else {
                if activeKindTypesCount > 1 {
                    installedKindFilterStrip
                }

                if filtered.isEmpty {
                    emptyFilteredCard
                } else {
                    installedListCard
                }
            }

            if let updated = viewModel.updates?.updated, !updated.isEmpty {
                recentAutoUpdatesCard(updated)
            }

            if !viewModel.leftovers.isEmpty {
                leftoversCard
            }

            runtimeFooterBar
        }
    }

    // MARK: - 顶部更新横幅（对齐官方 .pm-updates）

    private var updatesBanner: some View {
        let count = max(availableUpdates.count, viewModel.pendingWaits.count)
        let names = availableUpdates.isEmpty
            ? viewModel.pendingWaits.map(\.packageName)
            : availableUpdates.map(\.displayName)
        let summaryLine = count == 1
            ? String(localized: "\(names.first ?? "") 有新版本可用")
            : String(localized: "\(count) 个插件有新版本：\(names.prefix(3).joined(separator: "、"))")

        return HStack(spacing: 10) {
            Circle()
                .fill(MagpieTheme.accent)
                .frame(width: 7, height: 7)

            Text(summaryLine)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(MagpieTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6)

            if !availableUpdates.isEmpty {
                PluginActionPill(
                    title: String(localized: "全部更新 (\(availableUpdates.count))"),
                    style: .update,
                    isBusy: viewModel.isOperating && viewModel.installingSpec == nil,
                    isDisabled: viewModel.isOperating
                ) {
                    guard let client = app.client else { return }
                    Task { _ = await viewModel.updateAll(client: client) }
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(MagpieTheme.accentSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(MagpieTheme.accent.opacity(0.24), lineWidth: 0.8)
        )
    }

    // MARK: - 分类筛选条

    private var installedKindFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(PluginKindFilter.allCases) { kind in
                    let count = kindCounts[kind] ?? 0
                    if kind == .all || count > 0 || kindFilter == kind {
                        let active = kindFilter == kind
                        Button {
                            MagpieHaptics.light()
                            withAnimation(.snappy(duration: 0.2)) {
                                kindFilter = kind
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(kind.title)
                                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                                Text("\(count)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(active ? MagpieTheme.accent.opacity(0.85) : MagpieTheme.textMuted)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .foregroundStyle(active ? MagpieTheme.accent : MagpieTheme.textPrimary)
                            .background(active ? MagpieTheme.accentSoft : MagpieTheme.card, in: Capsule())
                            .overlay(
                                Capsule().stroke(active ? MagpieTheme.accent.opacity(0.4) : MagpieTheme.borderSubtle, lineWidth: 0.8)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 1)
        }
    }

    // MARK: - 统一分组列表（对齐官方 .pm-list + iOS Inset Grouped）

    private var installedListCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(filtered.enumerated()), id: \.element.id) { index, plugin in
                installedRow(plugin)

                if index < filtered.count - 1 {
                    Divider()
                        .background(MagpieTheme.borderSubtle)
                        .padding(.leading, 58)
                }
            }
        }
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
        )
    }

    private func installedRow(_ plugin: PluginEntryDTO) -> some View {
        let kind = PluginKindFilter.of(plugin)
        let matchedListing = viewModel.listing(for: plugin)
        let busyHere = viewModel.installingSpec == plugin.spec

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 11) {
                PluginLogoBadge(
                    icon: plugin.icon ?? matchedListing?.icon,
                    name: plugin.displayName,
                    kind: kind,
                    size: 36,
                    cornerRadius: 9
                )
                .opacity(plugin.isOff ? 0.5 : 1)

                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(spacing: 6) {
                        Text(plugin.displayName)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(plugin.isOff ? MagpieTheme.textMuted : MagpieTheme.textPrimary)
                            .lineLimit(1)
                            .layoutPriority(1)

                        if let version = plugin.version, !version.isEmpty {
                            Text("v\(version)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textMuted)
                                .lineLimit(1)
                        }
                    }

                    HStack(spacing: 6) {
                        PluginKindInlineTag(kind: kind)

                        if let providers = plugin.providers, !providers.isEmpty {
                            Text("· \(providers.joined(separator: "、"))")
                                .font(.system(size: 11))
                                .foregroundStyle(MagpieTheme.textSecondary)
                                .lineLimit(1)
                        } else if let tools = plugin.tools, !tools.isEmpty {
                            Text(String(localized: "· \(tools.count) 个工具"))
                                .font(.system(size: 11))
                                .foregroundStyle(MagpieTheme.textSecondary)
                                .lineLimit(1)
                        } else {
                            Text("· \(plugin.packageName ?? plugin.spec)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textMuted)
                                .lineLimit(1)
                        }

                        if !plugin.hasUpdate, plugin.autoUpdated != nil {
                            Text(String(localized: "已自动更新"))
                                .font(.system(size: 9.5, weight: .medium))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .overlay(Capsule().stroke(MagpieTheme.borderSubtle, lineWidth: 0.7))
                                .foregroundStyle(MagpieTheme.textMuted)
                                .lineLimit(1)
                        }
                    }
                    .opacity(plugin.isOff ? 0.6 : 1)
                }

                Spacer(minLength: 4)

                Toggle("", isOn: Binding(
                    get: { !plugin.isOff },
                    set: { on in
                        MagpieHaptics.light()
                        guard let client = app.client else { return }
                        Task { await viewModel.toggle(client: client, spec: plugin.spec, turnOn: on) }
                    }
                ))
                .labelsHidden()
                .tint(MagpieTheme.green)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                onSelectDetail(PluginDetailTarget(entry: plugin, listing: matchedListing))
            }

            if plugin.hasUpdate && !plugin.isOff {
                let targetVer = plugin.latest.map { "v\($0)" } ?? plugin.head ?? String(localized: "有更新")
                HStack(spacing: 8) {
                    Text("\(plugin.version.map { "v\($0)" } ?? "—") → \(targetVer)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(MagpieTheme.accent)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    PluginActionPill(
                        title: String(localized: "更新到 \(targetVer)"),
                        style: .update,
                        isBusy: busyHere,
                        isDisabled: viewModel.isOperating
                    ) {
                        guard let client = app.client else { return }
                        Task { _ = await viewModel.upgrade(client: client, spec: plugin.spec) }
                    }
                }
                .padding(.leading, 47)
            }

            if let error = plugin.error, !error.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption2)
                    Text(error)
                        .font(.caption2)
                        .lineLimit(2)
                }
                .foregroundStyle(MagpieTheme.red)
                .padding(.leading, 47)
            }

            if let clashes = plugin.clashes, !clashes.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(clashes) { clash in
                        HStack(alignment: .top, spacing: 5) {
                            Circle()
                                .fill(MagpieTheme.amber)
                                .frame(width: 5, height: 5)
                                .padding(.top, 4)
                            Text(
                                clash.note?.isEmpty == false
                                    ? clash.note!
                                    : String(localized: "\(clash.kind ?? "") \(clash.name ?? "") 与 \(clash.other ?? "") 冲突")
                            )
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.amber)
                        }
                    }
                }
                .padding(.leading, 47)
            }

            if plugin.hasUpdate,
               let pkg = plugin.packageName,
               let changes = viewModel.changesByPackage[pkg], !changes.isEmpty {
                DisclosureGroup(String(localized: "查看更新说明（\(changes.count)）")) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(changes.prefix(4)) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("v\(item.version)")
                                        .font(.caption2.weight(.semibold).monospaced())
                                        .foregroundStyle(MagpieTheme.textPrimary)
                                    if let date = item.date, !date.isEmpty {
                                        Text(date)
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.textMuted)
                                    }
                                }
                                Text(item.text)
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(MagpieTheme.textSecondary)
                .padding(.leading, 47)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .contextMenu {
            Button {
                onSelectDetail(PluginDetailTarget(entry: plugin, listing: matchedListing))
            } label: {
                Label(String(localized: "插件详情"), systemImage: "info.circle")
            }

            if plugin.hasEditableOptions {
                Button {
                    onOpenOptions(plugin)
                } label: {
                    Label(String(localized: "编辑运行选项"), systemImage: "slider.horizontal.3")
                }
            }

            Button(role: .destructive) {
                onRequestRemove(plugin)
            } label: {
                Label(String(localized: "卸载插件"), systemImage: "trash")
            }
        }
    }

    // MARK: - 最近自动更新

    private func recentAutoUpdatesCard(_ updated: [PluginUpdatedDTO]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "最近自动更新"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(MagpieTheme.textSecondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(updated.prefix(4).enumerated()), id: \.element.id) { index, item in
                    HStack {
                        Text(item.packageName)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(item.from ?? "—") → \(item.to ?? "—")")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(MagpieTheme.green)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    if index < min(updated.count, 4) - 1 {
                        Divider().background(MagpieTheme.borderSubtle).padding(.leading, 14)
                    }
                }
            }
            .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
            )
        }
    }

    // MARK: - 残留依赖包

    private var leftoversCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "残留依赖包（\(viewModel.leftovers.count)）"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(MagpieTheme.textSecondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(viewModel.leftovers.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(MagpieTheme.textPrimary)
                            Text(item.version.map { "\(item.spec) · v\($0)" } ?? item.spec)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textMuted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button(String(localized: "清理")) {
                            guard let client = app.client else { return }
                            Task { await viewModel.dropLeftover(client: client, spec: item.spec) }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MagpieTheme.red)
                        .buttonStyle(.plain)
                        .disabled(viewModel.isOperating)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if index < viewModel.leftovers.count - 1 {
                        Divider().background(MagpieTheme.borderSubtle).padding(.leading, 14)
                    }
                }
            }
            .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
            )
        }
    }

    // MARK: - 底部轻量化运行环境状态条（对齐原版 .pm-foot）

    private var runtimeFooterBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(viewModel.hasBun ? MagpieTheme.green : MagpieTheme.amber)
                    .frame(width: 6, height: 6)
                Text(
                    viewModel.hasBun
                        ? String(localized: "运行于 Bun \(viewModel.bunVersion ?? "")").trimmingCharacters(in: .whitespaces)
                        : String(localized: "Bun 未安装")
                )
                .font(.system(size: 11.5))
                .foregroundStyle(MagpieTheme.textMuted)

                if viewModel.isMirrorOn {
                    Text(String(localized: "· 镜像已开"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(MagpieTheme.textMuted)
                }
            }

            Spacer(minLength: 6)

            if !viewModel.plugins.isEmpty {
                Button {
                    guard let client = app.client else { return }
                    Task { await viewModel.checkUpdates(client: client) }
                } label: {
                    Text(String(localized: "检查更新"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(MagpieTheme.accent)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isOperating)

                Text("·")
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textMuted)
            }

            Button {
                onOpenRuntimeSettings()
            } label: {
                Text(String(localized: "运行环境"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(MagpieTheme.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    private var emptyInstalledCard: some View {
        VStack(spacing: 12) {
            PluginLogoBadge(icon: nil, name: "Plugins", kind: .all, size: 48, cornerRadius: 13)
            Text(String(localized: "还没有安装插件"))
                .font(.headline)
                .foregroundStyle(MagpieTheme.textPrimary)
            Text(String(localized: "从「商店」安装提供商、中间件或工具扩展，也可点击右上角 + 通过 npm 包名或 Git 仓库安装。"))
                .font(.caption)
                .foregroundStyle(MagpieTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)

            PluginActionPill(title: String(localized: "浏览插件商店"), icon: "sparkles", style: .hairline) {
                onJumpToDiscover()
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .padding(.horizontal, 18)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
        )
    }

    private var emptyFilteredCard: some View {
        VStack(spacing: 8) {
            Text(String(localized: "当前条件下没有已安装插件"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MagpieTheme.textPrimary)
            Button(String(localized: "显示全部")) {
                kindFilter = .all
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(MagpieTheme.accent)
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
        )
    }
}

// MARK: - 内置模块与插件页面（合二为一，减少碎片 Tab）

struct PluginsBuiltinAndPagesSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL

    var viewModel: PluginsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            builtinsGroup
            pagesAndPanelsGroup
        }
    }

    private var builtinsGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "内置功能模块"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.textSecondary)
                Text(String(localized: "按需开关内置功能；关闭后会从侧栏与设置中隐藏，不影响网关核心转发。"))
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.textMuted)
            }
            .padding(.horizontal, 4)

            if viewModel.builtins.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.title2)
                        .foregroundStyle(MagpieTheme.textMuted.opacity(0.7))
                    Text(String(localized: "暂无内置模块信息"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Text(String(localized: "下拉刷新从服务器读取内置功能模块开关。"))
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
                )
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.builtins.enumerated()), id: \.element.id) { index, item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2.5) {
                                    HStack(spacing: 6) {
                                        Text(item.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(MagpieTheme.textPrimary)
                                        if let inUse = item.inUse, inUse > 0 {
                                            HStack(spacing: 4) {
                                                Circle()
                                                    .fill(MagpieTheme.green)
                                                    .frame(width: 5, height: 5)
                                                Text(item.use ?? String(localized: "使用中"))
                                                    .font(.system(size: 10.5, weight: .medium))
                                                    .foregroundStyle(MagpieTheme.green)
                                            }
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(MagpieTheme.greenSoft, in: Capsule())
                                        }
                                    }
                                    if let sub = item.sub, !sub.isEmpty {
                                        Text(sub)
                                            .font(.caption)
                                            .foregroundStyle(MagpieTheme.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer(minLength: 8)
                                Toggle("", isOn: Binding(
                                    get: { item.on },
                                    set: { next in
                                        guard let client = app.client else { return }
                                        Task { await viewModel.setBuiltin(client: client, id: item.id, on: next) }
                                    }
                                ))
                                .labelsHidden()
                                .tint(MagpieTheme.green)
                                .disabled(viewModel.isOperating || (item.on && (item.inUse ?? 0) > 0) || !(item.broken ?? "").isEmpty)
                            }

                            if let why = item.why, !why.isEmpty {
                                Text(why)
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.amber)
                            }
                            if let broken = item.broken, !broken.isEmpty {
                                Text(broken)
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.red)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)

                        if index < viewModel.builtins.count - 1 {
                            Divider().background(MagpieTheme.borderSubtle).padding(.leading, 14)
                        }
                    }
                }
                .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
                )
            }
        }
    }

    private var pagesAndPanelsGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "扩展页面与内嵌面板"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(MagpieTheme.textSecondary)
                .padding(.horizontal, 4)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "侧边栏默认折叠插件分组"))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Text(String(localized: "同步控制桌面端侧栏中「插件页面」分组的默认展开状态"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { app.state?.settings?.pluginPagesFolded ?? false },
                    set: { folded in
                        guard let client = app.client else { return }
                        Task { _ = await viewModel.foldPages(client: client, app: app, folded: folded) }
                    }
                ))
                .labelsHidden()
                .tint(MagpieTheme.accent)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
            )

            if viewModel.pluginPages.isEmpty && viewModel.pluginPanels.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.subheadline)
                        .foregroundStyle(MagpieTheme.textMuted)
                    Text(String(localized: "已启用的插件若提供自定义页面或内嵌面板，会显示在这里。"))
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
                )
            } else {
                if !viewModel.pluginPages.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(viewModel.pluginPages.enumerated()), id: \.element.id) { index, page in
                            HStack(spacing: 11) {
                                PluginLogoBadge(icon: page.icon ?? page.key, name: page.displayTitle, kind: .page, size: 32, cornerRadius: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(page.displayTitle)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(MagpieTheme.textPrimary)
                                    Text(page.spec)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(MagpieTheme.textMuted)
                                        .lineLimit(1)
                                    if let replaces = page.replaces, !replaces.isEmpty {
                                        Text(String(localized: "替代内置页面：\(replaces)"))
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.textSecondary)
                                    }
                                }
                                Spacer()
                                if let base = app.activeURL,
                                   let targetURL = URL(string: page.url, relativeTo: base) {
                                    PluginActionPill(title: String(localized: "打开"), icon: "arrow.up.forward", style: .hairline) {
                                        openURL(targetURL)
                                    }
                                }
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10)

                            if index < viewModel.pluginPages.count - 1 {
                                Divider().background(MagpieTheme.borderSubtle).padding(.leading, 56)
                            }
                        }
                    }
                    .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
                    )
                }

                if !viewModel.pluginPanels.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(viewModel.pluginPanels.enumerated()), id: \.element.id) { index, panel in
                            HStack(spacing: 11) {
                                PluginLogoBadge(icon: nil, name: panel.displayTitle, kind: .page, size: 32, cornerRadius: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(panel.displayTitle)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(MagpieTheme.textPrimary)
                                    Text("\(panel.slot) · \(panel.spec)")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(MagpieTheme.textMuted)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if let base = app.activeURL,
                                   let targetURL = URL(string: panel.url, relativeTo: base) {
                                    PluginActionPill(title: String(localized: "打开"), icon: "arrow.up.forward", style: .hairline) {
                                        openURL(targetURL)
                                    }
                                }
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10)

                            if index < viewModel.pluginPanels.count - 1 {
                                Divider().background(MagpieTheme.borderSubtle).padding(.leading, 56)
                            }
                        }
                    }
                    .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
                    )
                }
            }
        }
    }
}
