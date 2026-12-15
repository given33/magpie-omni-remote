import SwiftUI

/// 插件商店页（对齐官方 `plugins.js` Discover 体验）：
/// 1. 本周精选（今日精选主卡 + 热门使用/下载榜 + 最受欢迎榜，自适应 iPhone / iPad）
/// 2. 分类筛选胶囊条 + 排序菜单
/// 3. 自适应卡片网格（克制的细线操作胶囊 + 柔和语义类型标签，点击任意卡片打开完整详情页）
/// 4. npm 全量搜索结果 + 底部手动安装与安全提示
struct PluginsDiscoverSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL

    var viewModel: PluginsViewModel
    let searchText: String
    @Binding var kindFilter: PluginKindFilter
    @Binding var sortOrder: PluginSortOrder
    let onSelectDetail: (PluginDetailTarget) -> Void
    let onOpenManualInstall: () -> Void
    let onSearchNPM: () -> Void

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var kindCounts: [PluginKindFilter: Int] {
        viewModel.discoverKindCounts(search: trimmedSearch)
    }

    private var listings: [PluginListingDTO] {
        viewModel.filteredListings(search: trimmedSearch, kind: kindFilter, sort: sortOrder)
    }

    private var picks: PluginWeeklyPicks? {
        guard trimmedSearch.isEmpty, kindFilter == .all else { return nil }
        return viewModel.weeklyPicks()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let picks {
                weeklyPicksSection(picks)
            }

            filterAndSortBar

            if viewModel.isLoading && viewModel.listings.isEmpty {
                skeletonGrid
            } else if listings.isEmpty {
                discoverEmptyState
            } else {
                marketGrid
            }

            if !trimmedSearch.isEmpty {
                npmSearchSection
            }

            manualInstallPromptCard
            trustFooter
        }
    }

    // MARK: - 本周精选（今日插件 + 榜单）

    private func weeklyPicksSection(_ picks: PluginWeeklyPicks) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(localized: "本周精选"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(MagpieTheme.textPrimary)
                Text(String(localized: "每日推荐与社区热门"))
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.textMuted)
                Spacer()
            }
            .padding(.horizontal, 2)

            if sizeClass == .regular {
                HStack(alignment: .top, spacing: 12) {
                    featuredHeroCard(picks.featured)
                        .frame(maxWidth: .infinity)
                    if !picks.topUsed.isEmpty {
                        rankedListCard(
                            title: picks.usesNpmDownloads ? String(localized: "周下载最多") : String(localized: "使用最多"),
                            subtitle: picks.usesNpmDownloads ? "npm" : "magpie",
                            items: picks.topUsed,
                            metric: { item in
                                let n = picks.usesNpmDownloads ? (item.npm?.weekly ?? 0) : viewModel.usersCount(for: item.packageName)
                                return picks.usesNpmDownloads ? "\(PluginFormat.compactCount(n))/周" : String(localized: "\(PluginFormat.compactCount(n)) 人")
                            }
                        )
                        .frame(maxWidth: 260)
                    }
                    if !picks.topLiked.isEmpty {
                        rankedListCard(
                            title: String(localized: "最受欢迎"),
                            subtitle: String(localized: "社区点赞"),
                            items: picks.topLiked,
                            metric: { item in
                                "\(PluginFormat.compactCount(viewModel.likesCount(for: item.packageName)))"
                            },
                            metricIcon: "heart.fill"
                        )
                        .frame(maxWidth: 240)
                    }
                }
            } else {
                VStack(spacing: 10) {
                    featuredHeroCard(picks.featured)

                    if !picks.topUsed.isEmpty || !picks.topLiked.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 10) {
                                if !picks.topUsed.isEmpty {
                                    rankedListCard(
                                        title: picks.usesNpmDownloads ? String(localized: "周下载最多") : String(localized: "使用最多"),
                                        subtitle: picks.usesNpmDownloads ? "npm" : "magpie",
                                        items: picks.topUsed,
                                        metric: { item in
                                            let n = picks.usesNpmDownloads ? (item.npm?.weekly ?? 0) : viewModel.usersCount(for: item.packageName)
                                            return picks.usesNpmDownloads ? "\(PluginFormat.compactCount(n))/周" : String(localized: "\(PluginFormat.compactCount(n)) 人")
                                        }
                                    )
                                    .frame(width: 266)
                                }
                                if !picks.topLiked.isEmpty {
                                    rankedListCard(
                                        title: String(localized: "最受欢迎"),
                                        subtitle: String(localized: "社区点赞"),
                                        items: picks.topLiked,
                                        metric: { item in
                                            "\(PluginFormat.compactCount(viewModel.likesCount(for: item.packageName)))"
                                        },
                                        metricIcon: "heart.fill"
                                    )
                                    .frame(width: 252)
                                }
                            }
                            .padding(.vertical, 1)
                        }
                    }
                }
            }
        }
    }

    private func featuredHeroCard(_ listing: PluginListingDTO) -> some View {
        let kind = PluginKindFilter.of(listing)
        let users = viewModel.usersCount(for: listing.packageName)
        let likes = viewModel.likesCount(for: listing.packageName)
        let weekly = listing.npm?.weekly ?? 0

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(String(localized: "今日精选"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MagpieTheme.accent)
                Spacer()
                PluginKindInlineTag(kind: kind)
            }

            HStack(alignment: .center, spacing: 12) {
                PluginLogoBadge(
                    icon: listing.icon ?? listing.npm?.icon,
                    name: listing.displayName,
                    kind: kind,
                    size: 48,
                    cornerRadius: 13
                )
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(listing.displayName)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(MagpieTheme.textPrimary)
                        .lineLimit(1)
                    Text(listing.npm?.publisher ?? listing.packageName)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            if !listing.summaryText.isEmpty {
                Text(listing.summaryText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 18) {
                if users > 0 {
                    heroStat(value: PluginFormat.compactCount(users), label: String(localized: "正在使用"))
                }
                if weekly > 0 {
                    heroStat(value: PluginFormat.compactCount(weekly), label: String(localized: "周下载"))
                }
                if likes > 0 {
                    heroStat(value: PluginFormat.compactCount(likes), label: String(localized: "点赞"))
                }
                if let version = listing.npm?.version, !version.isEmpty {
                    heroStat(value: "v\(version)", label: String(localized: "最新"))
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                listingActionButton(listing)
                PluginActionPill(title: String(localized: "详情"), style: .subtle) {
                    onSelectDetail(PluginDetailTarget(listing: listing))
                }
                Spacer()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.9)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            onSelectDetail(PluginDetailTarget(listing: listing))
        }
    }

    private func heroStat(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(MagpieTheme.textPrimary)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(MagpieTheme.textMuted)
        }
    }

    private func rankedListCard(
        title: String,
        subtitle: String,
        items: [PluginListingDTO],
        metric: @escaping (PluginListingDTO) -> String,
        metricIcon: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(MagpieTheme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(MagpieTheme.textMuted)
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 2)

            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                let kind = PluginKindFilter.of(item)
                Button {
                    MagpieHaptics.light()
                    onSelectDetail(PluginDetailTarget(listing: item))
                } label: {
                    HStack(spacing: 9) {
                        Text("\(idx + 1)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(idx == 0 ? MagpieTheme.accent : MagpieTheme.textMuted)
                            .frame(width: 14)

                        PluginLogoBadge(
                            icon: item.icon ?? item.npm?.icon,
                            name: item.displayName,
                            kind: kind,
                            size: 28,
                            cornerRadius: 8
                        )

                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.displayName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(MagpieTheme.textPrimary)
                                .lineLimit(1)
                            HStack(spacing: 3) {
                                if let metricIcon {
                                    Image(systemName: metricIcon)
                                        .font(.system(size: 8.5))
                                        .foregroundStyle(MagpieTheme.red.opacity(0.8))
                                }
                                Text(metric(item))
                                    .font(.system(size: 10.5))
                                    .monospacedDigit()
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }
                        }

                        Spacer(minLength: 4)

                        if viewModel.isInstalled(item) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(MagpieTheme.green)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.9)
        )
    }

    // MARK: - 分类筛选与排序条

    private var filterAndSortBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(trimmedSearch.isEmpty ? String(localized: "全部插件") : String(localized: "匹配结果"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.textSecondary)

                Text("\(listings.count)")
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(MagpieTheme.textMuted)

                Spacer()

                Menu {
                    ForEach(PluginSortOrder.allCases) { order in
                        Button {
                            MagpieHaptics.light()
                            sortOrder = order
                        } label: {
                            if sortOrder == order {
                                Label(order.title, systemImage: "checkmark")
                            } else {
                                Text(order.title)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10, weight: .semibold))
                        Text(sortOrder.title)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
                    )
                }
            }
            .padding(.horizontal, 2)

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
                                    if kind != .all {
                                        Image(systemName: kind.icon)
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(active ? MagpieTheme.accent : kind.semanticTint)
                                    }
                                    Text(kind.title)
                                        .font(.system(size: 12, weight: active ? .semibold : .medium))
                                    Text("\(count)")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(active ? MagpieTheme.accent.opacity(0.85) : MagpieTheme.textMuted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .foregroundStyle(active ? MagpieTheme.accent : MagpieTheme.textPrimary)
                                .background(active ? MagpieTheme.accentSoft : MagpieTheme.card, in: Capsule())
                                .overlay(
                                    Capsule().stroke(active ? MagpieTheme.accent.opacity(0.42) : MagpieTheme.borderSubtle, lineWidth: 0.85)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    // MARK: - 商店卡片网格

    private var marketGrid: some View {
        let columns: [GridItem] = sizeClass == .regular
            ? [GridItem(.adaptive(minimum: 360), spacing: 12)]
            : [GridItem(.flexible())]

        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(listings) { listing in
                marketCard(listing)
            }
        }
    }

    private func marketCard(_ listing: PluginListingDTO) -> some View {
        let kind = PluginKindFilter.of(listing)
        let stat = viewModel.pluginCounts[listing.packageName]
        let users = stat?.users ?? 0
        let likes = stat?.likes ?? 0
        let liked = viewModel.likedPlugins.contains(listing.packageName)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 11) {
                PluginLogoBadge(
                    icon: listing.icon ?? listing.npm?.icon,
                    name: listing.displayName,
                    kind: kind,
                    size: 38,
                    cornerRadius: 10
                )

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(listing.displayName)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(MagpieTheme.textPrimary)
                        .lineLimit(1)

                    Text(listing.npm?.publisher.map { "\($0) · \(listing.packageName)" } ?? listing.packageName)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                listingActionButton(listing)
            }

            if !listing.summaryText.isEmpty {
                Text(listing.summaryText)
                    .font(.system(size: 12))
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                PluginKindInlineTag(kind: kind)

                if listing.community == true {
                    HStack(spacing: 3.5) {
                        Circle()
                            .fill(MagpieTheme.amber)
                            .frame(width: 4.5, height: 4.5)
                        Text(String(localized: "社区"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(MagpieTheme.textSecondary)
                    }
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .overlay(Capsule().stroke(MagpieTheme.borderSubtle, lineWidth: 0.75))
                }

                if let version = listing.npm?.version, !version.isEmpty {
                    Text("v\(version)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textMuted)
                }

                if users > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "person.2")
                            .font(.system(size: 9.5))
                        Text(PluginFormat.compactCount(users))
                            .monospacedDigit()
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(MagpieTheme.textMuted)
                } else if let weekly = listing.npm?.weekly, weekly > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: 9.5))
                        Text("\(PluginFormat.compactCount(weekly))/周")
                            .monospacedDigit()
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(MagpieTheme.textMuted)
                }

                Spacer(minLength: 0)

                if viewModel.isInstalled(listing) {
                    Button {
                        guard let client = app.client else { return }
                        Task { await viewModel.toggleLike(client: client, name: listing.packageName) }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: liked ? "heart.fill" : "heart")
                                .font(.system(size: 10.5))
                            if likes > 0 {
                                Text("\(likes)")
                                    .font(.system(size: 10.5, design: .monospaced))
                            }
                        }
                        .foregroundStyle(liked ? MagpieTheme.red : MagpieTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                } else if likes > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "heart")
                            .font(.system(size: 10))
                        Text("\(likes)")
                            .font(.system(size: 10.5, design: .monospaced))
                    }
                    .foregroundStyle(MagpieTheme.textMuted)
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
        )
        .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .onTapGesture {
            onSelectDetail(PluginDetailTarget(listing: listing))
        }
    }

    @ViewBuilder
    private func listingActionButton(_ listing: PluginListingDTO) -> some View {
        let busyHere = viewModel.installingSpec == listing.packageName
        if let installed = viewModel.installedEntry(for: listing.packageName) {
            if installed.isOff {
                PluginActionPill(
                    title: String(localized: "启用"),
                    style: .subtle,
                    isDisabled: viewModel.isOperating
                ) {
                    guard let client = app.client else { return }
                    Task { await viewModel.toggle(client: client, spec: installed.spec, turnOn: true) }
                }
            } else if installed.hasUpdate {
                PluginActionPill(
                    title: String(localized: "更新"),
                    style: .update,
                    isBusy: viewModel.installingSpec == installed.spec,
                    isDisabled: viewModel.isOperating
                ) {
                    guard let client = app.client else { return }
                    Task { _ = await viewModel.upgrade(client: client, spec: installed.spec) }
                }
            } else {
                PluginActionPill(
                    title: String(localized: "已安装"),
                    icon: "checkmark",
                    style: .installed,
                    isDisabled: true
                ) {}
            }
        } else {
            PluginActionPill(
                title: busyHere ? String(localized: "安装中") : String(localized: "安装"),
                icon: "arrow.down.to.line",
                style: .hairline,
                isBusy: busyHere,
                isDisabled: viewModel.isOperating
            ) {
                guard let client = app.client else { return }
                Task { _ = await viewModel.install(client: client, spec: listing.packageName) }
            }
        }
    }

    // MARK: - npm 全量搜索区域

    private var npmSearchSection: some View {
        let known = Set(viewModel.listings.map(\.packageName))
        let extraHits = viewModel.searchHits.filter { !known.contains($0.packageName) }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "在 npm 上查找"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Text(String(localized: "社区发布的 OpenCode 与 pi 插件包，安装前请确认来源"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
                Spacer()
                Button(String(localized: "搜 npm")) {
                    onSearchNPM()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(MagpieTheme.accent)
                .buttonStyle(.plain)
                .disabled(viewModel.isOperating || trimmedSearch.count < 2)
            }
            .padding(.horizontal, 2)

            if extraHits.isEmpty {
                Text(
                    trimmedSearch.count < 2
                        ? String(localized: "输入至少 2 个字符后可按回车搜索 npm 仓库。")
                        : String(localized: "点击「搜 npm」或按键盘搜索键查询更多社区包。")
                )
                .font(.caption)
                .foregroundStyle(MagpieTheme.textMuted)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
                )
            } else {
                VStack(spacing: 10) {
                    ForEach(extraHits) { hit in
                        npmHitCard(hit)
                    }
                }
            }
        }
    }

    private func npmHitCard(_ hit: PluginSearchHitDTO) -> some View {
        let busyHere = viewModel.installingSpec == hit.packageName
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 11) {
                PluginLogoBadge(icon: hit.icon, name: hit.packageName, kind: .provider, size: 34, cornerRadius: 9)

                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.packageName)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        if let version = hit.version {
                            Text("v\(version)")
                        }
                        if let publisher = hit.publisher, !publisher.isEmpty {
                            Text("· \(publisher)")
                        }
                        if let weekly = hit.weekly, weekly > 0 {
                            Text("· \(PluginFormat.compactCount(weekly))/周")
                        }
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(MagpieTheme.textMuted)
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                if viewModel.isInstalled(packageName: hit.packageName) {
                    PluginActionPill(title: String(localized: "已安装"), icon: "checkmark", style: .installed, isDisabled: true) {}
                } else {
                    PluginActionPill(
                        title: String(localized: "安装"),
                        icon: "arrow.down.to.line",
                        style: .hairline,
                        isBusy: busyHere,
                        isDisabled: viewModel.isOperating
                    ) {
                        guard let client = app.client else { return }
                        Task { _ = await viewModel.install(client: client, spec: hit.packageName) }
                    }
                }
            }

            if let desc = hit.description, !desc.isEmpty {
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            onSelectDetail(PluginDetailTarget(hit: hit))
        }
    }

    // MARK: - 底部手动安装提示 & 安全声明（对齐原版 .pm-manual + .pm-foot）

    private var manualInstallPromptCard: some View {
        Button {
            MagpieHaptics.light()
            onOpenManualInstall()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(MagpieTheme.accent)

                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "商店里没找到想装的插件？"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Text(String(localized: "手动输入 npm 包名、GitHub 仓库（github:owner/repo）或本地路径安装"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textMuted)
            }
            .padding(13)
            .background(MagpieTheme.card.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .foregroundStyle(MagpieTheme.borderSubtle)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var trustFooter: some View {
        HStack(alignment: .top, spacing: 10) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "checkmark.shield")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MagpieTheme.green)
                    .padding(.top, 1)
                Text(String(localized: "插件是第三方代码，可访问你的登录态或请求，请只安装信任的来源。"))
                    .font(.system(size: 11))
                    .foregroundStyle(MagpieTheme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button {
                if let url = URL(string: "https://github.com/yetone/magpie/blob/main/site/public/docs/plugins.html") {
                    openURL(url)
                }
            } label: {
                HStack(spacing: 3) {
                    Text(String(localized: "编写插件"))
                    Image(systemName: "arrow.up.forward")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MagpieTheme.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(MagpieTheme.pill, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 2)
    }

    private var discoverEmptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 30))
                .foregroundStyle(MagpieTheme.textMuted.opacity(0.65))
            Text(String(localized: "没有找到匹配的插件"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MagpieTheme.textPrimary)
            Text(String(localized: "尝试切换分类筛选，或直接在下方查询 npm 全量仓库。"))
                .font(.caption)
                .foregroundStyle(MagpieTheme.textSecondary)
                .multilineTextAlignment(.center)
            if kindFilter != .all {
                Button(String(localized: "查看全部类型")) {
                    kindFilter = .all
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(MagpieTheme.accent)
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
        .magpieCard(padding: 0, cornerRadius: 16)
    }

    private var skeletonGrid: some View {
        VStack(spacing: 10) {
            ForEach(0..<4, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(MagpieTheme.card)
                    .frame(height: 104)
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
                    )
            }
        }
        .redacted(reason: .placeholder)
    }
}
