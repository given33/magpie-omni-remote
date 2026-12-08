import SwiftUI

// MARK: - 统一插件图标容器（对齐原版 .pm-logo）

struct PluginLogoBadge: View {
    let icon: String?
    let name: String
    let kind: PluginKindFilter
    var size: CGFloat = 38
    var cornerRadius: CGFloat = 10

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(MagpieTheme.cardSecondary)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(MagpieTheme.borderSubtle, lineWidth: 0.7)
                )

            if MagpieIconView.hasAsset(for: icon, name: name) {
                MagpieIconView(
                    icon: icon,
                    name: name,
                    size: size * 0.62,
                    cornerRadius: max(4, cornerRadius * 0.45)
                )
            } else {
                Image(systemName: kind == .all ? "puzzlepiece.extension" : kind.icon)
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(kind == .all ? MagpieTheme.textSecondary : kind.semanticTint)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 克制的细线操作胶囊（对齐原版 .pm-act，避免卡片上出现刺眼实心色块）

enum PluginActionPillStyle {
    case hairline       // 安装 / 打开：1px 细线边框 + 正文字色
    case update         // 更新：1px 细线边框 + 绿色字
    case installed      // 已安装：柔绿底/纯绿文字
    case primary        // 仅用于详情页唯一主 CTA
    case subtle         // 启用 / 次要操作
}

struct PluginActionPill: View {
    let title: String
    var icon: String? = nil
    var style: PluginActionPillStyle = .hairline
    var isBusy: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            MagpieHaptics.light()
            action()
        } label: {
            HStack(spacing: 4) {
                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, style == .primary ? 16 : 11)
            .padding(.vertical, style == .primary ? 7 : 5)
            .foregroundStyle(foregroundColor)
            .background(backgroundView)
            .overlay(borderView)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isBusy)
        .opacity(style != .installed && isDisabled && !isBusy ? 0.55 : 1)
    }

    private var foregroundColor: Color {
        switch style {
        case .hairline: return MagpieTheme.textPrimary
        case .update: return MagpieTheme.green
        case .installed: return MagpieTheme.green
        case .primary: return .white
        case .subtle: return MagpieTheme.textSecondary
        }
    }

    @ViewBuilder
    private var backgroundView: some View {
        switch style {
        case .hairline, .update:
            Capsule().fill(Color.clear)
        case .installed:
            Capsule().fill(MagpieTheme.greenSoft)
        case .primary:
            Capsule().fill(MagpieTheme.accent)
        case .subtle:
            Capsule().fill(MagpieTheme.pill)
        }
    }

    @ViewBuilder
    private var borderView: some View {
        switch style {
        case .hairline:
            Capsule().stroke(MagpieTheme.textPrimary.opacity(0.18), lineWidth: 0.9)
        case .update:
            Capsule().stroke(MagpieTheme.green.opacity(0.45), lineWidth: 0.9)
        case .installed, .primary, .subtle:
            EmptyView()
        }
    }
}

// MARK: - 语义类型标签（对齐原版 .pm-chip.kind，无实心底色，仅图标 + 柔和色调文字）

struct PluginKindInlineTag: View {
    let kind: PluginKindFilter

    var body: some View {
        HStack(spacing: 3.5) {
            Image(systemName: kind.icon)
                .font(.system(size: 9.5, weight: .semibold))
            Text(kind.title)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(kind.semanticTint)
        .lineLimit(1)
    }
}

// MARK: - 插件详情 Sheet（商店卡片 & 已安装行共用，对齐原版 .pm-detail）

struct PluginDetailTarget: Identifiable {
    let id: String
    let packageName: String
    let listing: PluginListingDTO?
    let searchHit: PluginSearchHitDTO?
    let entrySpec: String?

    init(listing: PluginListingDTO) {
        self.id = "listing:\(listing.packageName)"
        self.packageName = listing.packageName
        self.listing = listing
        self.searchHit = nil
        self.entrySpec = nil
    }

    init(entry: PluginEntryDTO, listing: PluginListingDTO?) {
        self.id = "entry:\(entry.spec)"
        self.packageName = entry.packageName ?? entry.spec
        self.listing = listing
        self.searchHit = nil
        self.entrySpec = entry.spec
    }

    init(hit: PluginSearchHitDTO) {
        self.id = "hit:\(hit.packageName)"
        self.packageName = hit.packageName
        self.listing = nil
        self.searchHit = hit
        self.entrySpec = nil
    }
}

struct PluginDetailSheet: View {
    let target: PluginDetailTarget
    var viewModel: PluginsViewModel
    let onOpenOptions: (PluginEntryDTO) -> Void
    let onRequestRemove: (PluginEntryDTO) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var entry: PluginEntryDTO? {
        if let spec = target.entrySpec {
            return viewModel.plugins.first { $0.spec == spec }
        }
        return viewModel.installedEntry(for: target.packageName)
    }

    private var listing: PluginListingDTO? {
        target.listing ?? entry.flatMap { viewModel.listing(for: $0) }
    }

    private var displayName: String {
        if let name = listing?.displayName, !name.isEmpty { return name }
        if let name = entry?.displayName, !name.isEmpty { return name }
        return target.packageName
    }

    private var iconName: String? {
        entry?.icon ?? listing?.icon ?? listing?.npm?.icon ?? target.searchHit?.icon
    }

    private var kind: PluginKindFilter {
        if let listing { return PluginKindFilter.of(listing) }
        if let entry { return PluginKindFilter.of(entry) }
        return .provider
    }

    private var summaryText: String {
        if let s = listing?.summaryText, !s.isEmpty { return s }
        if let d = target.searchHit?.description, !d.isEmpty { return d }
        return ""
    }

    private var publisher: String? {
        listing?.npm?.publisher ?? target.searchHit?.publisher
    }

    private var versionText: String {
        if let v = entry?.version, !v.isEmpty { return "v\(v)" }
        if let v = listing?.npm?.version ?? target.searchHit?.version, !v.isEmpty { return "v\(v)" }
        return "—"
    }

    private var licenseText: String {
        listing?.npm?.license ?? target.searchHit?.license ?? "—"
    }

    private var sourceText: String {
        if let spec = entry?.spec {
            if PluginFormat.isLocalPath(spec) { return String(localized: "本地目录") }
            if PluginFormat.isGitSpec(spec) { return "Git" }
        }
        return "npm"
    }

    private var weeklyDownloads: Int {
        listing?.npm?.weekly ?? target.searchHit?.weekly ?? 0
    }

    private var usersCount: Int {
        viewModel.usersCount(for: target.packageName)
    }

    private var likesCount: Int {
        viewModel.likesCount(for: target.packageName)
    }

    private var isLiked: Bool {
        viewModel.likedPlugins.contains(target.packageName)
    }

    private var changes: [PluginChangeDTO] {
        let pkg = entry?.packageName ?? target.packageName
        return viewModel.changesByPackage[pkg] ?? []
    }

    private var externalLinks: [(title: String, icon: String, url: URL)] {
        var out: [(String, String, URL)] = []
        if let hp = listing?.npm?.homepage ?? target.searchHit?.homepage,
           let url = URL(string: hp) {
            out.append((String(localized: "主页"), "safari", url))
        }
        if let repo = listing?.npm?.repository ?? target.searchHit?.repository,
           let url = normalizedRepoURL(repo) {
            out.append((String(localized: "源码"), "chevron.left.forwardslash.chevron.right", url))
        }
        if !PluginFormat.isLocalPath(target.packageName) && !PluginFormat.isGitSpec(target.packageName),
           let encoded = target.packageName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let url = URL(string: "https://registry.npmjs.org/\(encoded)") {
            out.append(("npm", "shippingbox", url))
        }
        return out
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerCard

                    if !summaryText.isEmpty {
                        Text(summaryText)
                            .font(.subheadline)
                            .foregroundStyle(MagpieTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 2)
                    }

                    factsGrid

                    if !externalLinks.isEmpty || entry != nil {
                        linksAndLikeBar
                    }

                    if let entry {
                        installedControlsSection(entry)
                    }

                    if !changes.isEmpty {
                        changelogSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .padding(.bottom, 24)
            }
            .magpiePageBackground()
            .navigationTitle(String(localized: "插件详情"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                PluginLogoBadge(icon: iconName, name: displayName, kind: kind, size: 54, cornerRadius: 14)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(displayName)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(MagpieTheme.textPrimary)
                            .lineLimit(2)

                        if listing?.community == true {
                            communityTag
                        }
                    }

                    Text(target.packageName)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textMuted)
                        .lineLimit(2)
                        .textSelection(.enabled)

                    HStack(spacing: 8) {
                        PluginKindInlineTag(kind: kind)
                        if let publisher, !publisher.isEmpty {
                            Text("· \(publisher)")
                                .font(.caption2)
                                .foregroundStyle(MagpieTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                primaryDetailAction

                if let entry, entry.hasUpdate {
                    PluginActionPill(
                        title: String(localized: "检查"),
                        icon: "arrow.clockwise",
                        style: .subtle,
                        isDisabled: viewModel.isOperating
                    ) {
                        guard let client = app.client else { return }
                        Task { await viewModel.checkUpdates(client: client) }
                    }
                }

                Spacer()
            }
        }
        .magpieCard(padding: 16, cornerRadius: 18)
    }

    @ViewBuilder
    private var primaryDetailAction: some View {
        let busyHere = viewModel.installingSpec == target.packageName || viewModel.installingSpec == entry?.spec
        if let entry {
            if entry.isOff {
                PluginActionPill(
                    title: String(localized: "启用插件"),
                    icon: "power",
                    style: .primary,
                    isBusy: busyHere,
                    isDisabled: viewModel.isOperating
                ) {
                    guard let client = app.client else { return }
                    Task { await viewModel.toggle(client: client, spec: entry.spec, turnOn: true) }
                }
            } else if entry.hasUpdate {
                let targetVer = entry.latest.map { "v\($0)" } ?? entry.head ?? String(localized: "最新")
                PluginActionPill(
                    title: String(localized: "更新到 \(targetVer)"),
                    icon: "arrow.down.circle",
                    style: .primary,
                    isBusy: busyHere,
                    isDisabled: viewModel.isOperating
                ) {
                    guard let client = app.client else { return }
                    Task { _ = await viewModel.upgrade(client: client, spec: entry.spec) }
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
                title: busyHere ? String(localized: "正在安装…") : String(localized: "安装插件"),
                icon: "arrow.down.to.line",
                style: .primary,
                isBusy: busyHere,
                isDisabled: viewModel.isOperating
            ) {
                guard let client = app.client else { return }
                Task { _ = await viewModel.install(client: client, spec: target.packageName) }
            }
        }
    }

    private var communityTag: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(MagpieTheme.amber)
                .frame(width: 5, height: 5)
            Text(String(localized: "社区"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(MagpieTheme.textSecondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .overlay(Capsule().stroke(MagpieTheme.borderSubtle, lineWidth: 0.8))
    }

    private var factsGrid: some View {
        let metricTitle = usersCount > 0 ? String(localized: "使用人数") : String(localized: "每周下载")
        let metricValue = usersCount > 0
            ? PluginFormat.compactCount(usersCount)
            : (weeklyDownloads > 0 ? PluginFormat.compactCount(weeklyDownloads) : "—")

        let cols = [GridItem(.flexible(), spacing: 1), GridItem(.flexible(), spacing: 1)]
        return LazyVGrid(columns: cols, spacing: 1) {
            factCell(label: String(localized: "版本"), value: versionText, isMono: true)
            factCell(label: metricTitle, value: metricValue, isMono: true)
            factCell(label: String(localized: "类型"), value: kind.title, isMono: false)
            factCell(label: String(localized: "来源 · 协议"), value: licenseText == "—" ? sourceText : "\(sourceText) · \(licenseText)", isMono: false)
        }
        .background(MagpieTheme.borderSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
        )
    }

    private func factCell(label: String, value: String, isMono: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MagpieTheme.textMuted)
            Text(value)
                .font(isMono ? .system(size: 13.5, weight: .semibold, design: .monospaced) : .system(size: 13.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(MagpieTheme.textPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(MagpieTheme.card)
    }

    private var linksAndLikeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if entry != nil {
                    Button {
                        guard let client = app.client else { return }
                        Task { await viewModel.toggleLike(client: client, name: target.packageName) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isLiked ? "heart.fill" : "heart")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(likesCount > 0 ? "\(likesCount)" : String(localized: "点赞"))
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .foregroundStyle(isLiked ? MagpieTheme.red : MagpieTheme.textSecondary)
                        .background(isLiked ? MagpieTheme.redSoft : MagpieTheme.card, in: Capsule())
                        .overlay(Capsule().stroke(isLiked ? MagpieTheme.red.opacity(0.3) : MagpieTheme.borderSubtle, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }

                ForEach(externalLinks, id: \.title) { link in
                    Button {
                        openURL(link.url)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: link.icon)
                                .font(.system(size: 11, weight: .semibold))
                            Text(link.title)
                                .font(.system(size: 12, weight: .medium))
                            Image(systemName: "arrow.up.forward")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(MagpieTheme.textMuted)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .foregroundStyle(MagpieTheme.textPrimary)
                        .background(MagpieTheme.card, in: Capsule())
                        .overlay(Capsule().stroke(MagpieTheme.borderSubtle, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func installedControlsSection(_ entry: PluginEntryDTO) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "已安装配置"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(MagpieTheme.textSecondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(String(localized: "启用此插件"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { !entry.isOff },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { await viewModel.toggle(client: client, spec: entry.spec, turnOn: on) }
                        }
                    ))
                    .labelsHidden()
                    .tint(MagpieTheme.green)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                if entry.hasEditableOptions {
                    Divider().background(MagpieTheme.borderSubtle).padding(.leading, 14)
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            onOpenOptions(entry)
                        }
                    } label: {
                        HStack {
                            Text(String(localized: "运行选项 (Options JSON)"))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(MagpieTheme.textPrimary)
                            Spacer()
                            Text(entry.options != nil ? String(localized: "已自定义") : String(localized: "默认"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textMuted)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(MagpieTheme.textMuted)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if let providers = entry.providers, !providers.isEmpty {
                    Divider().background(MagpieTheme.borderSubtle).padding(.leading, 14)
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "提供的服务"))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(MagpieTheme.textPrimary)
                            Text(providers.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textSecondary)
                        }
                        Spacer()
                        if providers.count > 1 {
                            Menu {
                                ForEach(providers, id: \.self) { provider in
                                    Button(provider) {
                                        guard let client = app.client else { return }
                                        Task { await viewModel.prefer(client: client, spec: entry.spec, provider: provider) }
                                    }
                                }
                            } label: {
                                Text(String(localized: "指定优先"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(MagpieTheme.accent)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }

                if let tools = entry.tools, !tools.isEmpty {
                    Divider().background(MagpieTheme.borderSubtle).padding(.leading, 14)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(localized: "暴露的 MCP 工具（\(tools.count)）"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(MagpieTheme.textPrimary)
                        Text(tools.map(\.name).joined(separator: " · "))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }
            }
            .magpieCard(padding: 0, cornerRadius: 15)

            if let error = entry.error, !error.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.red)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MagpieTheme.redSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if let clashes = entry.clashes, !clashes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(clashes) { clash in
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(MagpieTheme.amber)
                                .padding(.top, 2)
                            Text(
                                clash.note?.isEmpty == false
                                    ? clash.note!
                                    : String(localized: "\(clash.kind ?? "") \(clash.name ?? "") 与 \(clash.other ?? "") 冲突")
                            )
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.amber)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MagpieTheme.amberSoft.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            Button(role: .destructive) {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    onRequestRemove(entry)
                }
            } label: {
                HStack {
                    Spacer()
                    Label(String(localized: "卸载插件"), systemImage: "trash")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                }
                .padding(.vertical, 12)
                .foregroundStyle(MagpieTheme.red)
                .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(MagpieTheme.red.opacity(0.22), lineWidth: 0.8)
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
    }

    private var changelogSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "更新日志"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(MagpieTheme.textSecondary)
                .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(changes.prefix(6)) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("v\(item.version)")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textPrimary)
                            if let date = item.date, !date.isEmpty {
                                Text(date)
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }
                        }
                        Text(item.text)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magpieCard(padding: 14, cornerRadius: 15)
        }
    }

    private func normalizedRepoURL(_ raw: String) -> URL? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("git+") { cleaned = String(cleaned.dropFirst(4)) }
        if cleaned.hasSuffix(".git") { cleaned = String(cleaned.dropLast(4)) }
        if cleaned.hasPrefix("github:") {
            cleaned = "https://github.com/\(cleaned.dropFirst(7))"
        }
        return URL(string: cleaned)
    }
}

// MARK: - 运行环境、国内镜像与 Registry 设置 Sheet

struct PluginRuntimeSettingsSheet: View {
    var viewModel: PluginsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var registryDraft = ""
    @State private var savedRegistryHint = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "shippingbox.fill")
                            .foregroundStyle(MagpieTheme.accent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "Bun 插件运行时"))
                                .font(.subheadline.weight(.medium))
                            Text(
                                viewModel.hasBun
                                    ? (viewModel.bunVersion ?? String(localized: "已就绪"))
                                    : String(localized: "安装第一个插件时自动下载")
                            )
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.textMuted)
                        }
                        Spacer()
                        MagpieStatusChip(
                            text: viewModel.hasBun ? String(localized: "就绪") : String(localized: "未安装"),
                            color: viewModel.hasBun ? MagpieTheme.green : MagpieTheme.amber
                        )
                    }
                } header: {
                    Text(String(localized: "运行环境"))
                }

                Section {
                    Toggle(isOn: Binding(
                        get: { viewModel.isMirrorOn },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { await viewModel.setMirror(client: client, enable: on) }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "国内镜像加速"))
                                .font(.subheadline.weight(.medium))
                            Text(String(localized: "通过国内镜像下载 npm 插件包与 Bun 运行时"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textMuted)
                        }
                    }
                    .tint(MagpieTheme.green)
                } header: {
                    Text(String(localized: "下载镜像"))
                }

                Section {
                    TextField("https://registry.npmjs.org", text: $registryDraft)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .font(.system(size: 13, design: .monospaced))

                    Button {
                        guard let client = app.client else { return }
                        let url = registryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task {
                            await viewModel.setRegistry(client: client, url: url)
                            savedRegistryHint = true
                        }
                    } label: {
                        HStack {
                            Text(String(localized: "保存 npm Registry"))
                            Spacer()
                            if savedRegistryHint {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(MagpieTheme.green)
                            }
                        }
                    }
                    .disabled(viewModel.isOperating)
                } header: {
                    Text(String(localized: "npm Registry"))
                } footer: {
                    Text(String(localized: "留空恢复自动选择：环境变量 → 登录 shell → bunfig / .npmrc → 国内镜像 → npm 官方。"))
                }
            }
            .navigationTitle(String(localized: "运行环境与镜像"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .onAppear {
                registryDraft = viewModel.registry?.url ?? ""
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 手动安装插件 Sheet

struct PluginManualInstallSheet: View {
    var viewModel: PluginsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var specText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "npm 包名、GitHub 仓库或本地路径"), text: $specText)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.system(size: 13, design: .monospaced))
                } header: {
                    Text(String(localized: "插件来源"))
                } footer: {
                    Text(String(localized: "例如 @magpie-community/foo、foo@1.2.3、github:user/repo 或本地文件夹路径。"))
                }

                Section {
                    Label(String(localized: "首次安装插件时如服务端尚未安装 Bun，会自动下载运行时。"), systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
            }
            .navigationTitle(String(localized: "手动安装插件"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "安装")) {
                        guard let client = app.client else { return }
                        let spec = specText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !spec.isEmpty else { return }
                        Task {
                            if await viewModel.install(client: client, spec: spec) {
                                dismiss()
                            }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(specText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isOperating)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - 插件 Options JSON 编辑 Sheet

struct PluginOptionsEditorSheet: View {
    let plugin: PluginEntryDTO
    var viewModel: PluginsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var optionsText = ""
    @State private var optionsError: String?

    private var hasSavedOptions: Bool { plugin.options != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $optionsText)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 200)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text(String(localized: "Options (JSON)"))
                } footer: {
                    Text(
                        hasSavedOptions
                            ? String(localized: "已保存的选项：应用到下一次请求。")
                            : String(localized: "还没设置：这是它的包给出的示例。")
                    )
                }

                if let optionsError {
                    Section {
                        Text(optionsError)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .navigationTitle(plugin.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "保存")) {
                        save()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                optionsText = (plugin.options ?? plugin.optionsExample)?.prettyText ?? "{\n  \n}"
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let client = app.client else { return }
        let trimmed = optionsText.trimmingCharacters(in: .whitespacesAndNewlines)
        let value: JSONValue?
        if trimmed.isEmpty {
            value = nil
        } else {
            guard let parsed = JSONValue.parse(trimmed), case .object = parsed else {
                optionsError = String(localized: "Options 需要是一个 JSON 对象。")
                return
            }
            value = parsed
        }
        dismiss()
        Task {
            await viewModel.setOptions(client: client, spec: plugin.spec, options: value)
        }
    }
}
