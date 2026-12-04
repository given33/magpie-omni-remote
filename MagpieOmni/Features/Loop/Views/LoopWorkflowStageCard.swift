import SwiftUI

struct LoopWorkflowStageCard: View {
    let store: LoopStore
    let filter: LoopFilter
    let select: (LoopFilter) -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("上游审查与发布", systemImage: "arrow.triangle.branch").font(.headline)
            if sizeClass == .regular && !textSize.isAccessibilitySize {
                HStack(alignment: .top, spacing: 8) {
                    sources
                    arrow("arrow.right")
                    hub
                    arrow("arrow.right")
                    targets
                }
            } else if !textSize.isAccessibilitySize {
                HStack(alignment: .top, spacing: 8) {
                    sources
                    arrow("arrow.right")
                    hub
                }
                arrow("arrow.down")
                targets
            } else {
                sources
                arrow("arrow.down")
                hub
                arrow("arrow.down")
                targets
            }
            Divider()
            filters
        }.magpieLiquidCard()
    }

    /// 筛选胶囊：选中态按语义着色，未选中保持中性，热区不低于 44pt。
    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LoopFilter.allCases) { item in
                    Button { select(item) } label: { chip(item) }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(filter == item ? .isSelected : [])
                }
            }.padding(.vertical, 3)
        }
    }

    private func chip(_ item: LoopFilter) -> some View {
        let color = tint(item)
        return VStack(spacing: 2) {
            Text(count(item), format: .number).font(.title3.bold()).monospacedDigit()
            Text(Self.title(item)).font(.caption).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(color ?? MagpieTheme.textPrimary)
        .padding(8)
        .frame(minWidth: 64, minHeight: MagpieCardMetrics.minimumHit)
        .contentShape(Capsule())
        .magpieLiquidCapsule(tint: color)
    }

    /// 筛选语义色：全部=强调、审查中=进行中、已合并=成功、拦截=错误、待晋升=提醒。
    private func tint(_ item: LoopFilter) -> Color? {
        guard filter == item else { return nil }
        switch item {
        case .all: return MagpieTheme.accent
        case .reviewing: return MagpieTheme.cyan
        case .merged: return MagpieTheme.green
        case .blocked: return MagpieTheme.red
        case .promotion: return MagpieTheme.amber
        }
    }

    /// 筛选标题用字面量本地化，rawValue 只是标识符。
    private static func title(_ item: LoopFilter) -> String {
        switch item {
        case .all: return String(localized: "全部 PR")
        case .reviewing: return String(localized: "审查中")
        case .merged: return String(localized: "已合并 / 部署")
        case .blocked: return String(localized: "拦截 / 熔断")
        case .promotion: return String(localized: "待晋升")
        }
    }

    private func arrow(_ name: String) -> some View {
        Image(systemName: name).font(.caption).foregroundStyle(MagpieTheme.textMuted).accessibilityHidden(true)
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("上游源", systemImage: "square.stack.3d.up").font(.subheadline.bold())
            ForEach(store.upstreamSummary) { source in
                let preflight = source.memory?.conflictPreflight ?? String(localized: "待同步")
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.id)
                        .font(.callout.bold())
                        .foregroundStyle(RoutingStagePalette.color(for: source.id))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text("\(preflight) · \(source.pending) 待处理")
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let sha = source.memory?.newSha {
                        Text(String(sha.prefix(9)))
                            .font(.caption.monospaced())
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hub: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Magpie / T3 编排", systemImage: "bird.fill").font(.subheadline.bold())
            ForEach(store.routeSummary, id: \.tier) { entry in
                routeRow(entry.route, tier: entry.tier.rawValue)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .magpieLiquidCard(padding: 10, cornerRadius: 14, tint: MagpieTheme.accent)
    }

    private func routeRow(_ route: LoopRoute, tier: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                if route.status == "started" && !reduceMotion { MagpiePulseDot(color: MagpieTheme.cyan) }
                Text(tier).font(.caption.bold()).lineLimit(1)
            }
            Text(route.model + " · " + route.reasoningEffort)
                .font(.callout)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            LoopBadge(text: route.magpieRouteGroup, tint: RoutingStagePalette.color(for: route.provider))
                .lineLimit(1)
            Text("\(route.calls) 次 · 均耗 \(route.averageMs.map { $0.formatted() + " ms" } ?? "—")")
                .font(.caption)
                .foregroundStyle(MagpieTheme.textSecondary)
                .lineLimit(2)
            Text("\(route.status) · 最近路由 \(route.lastRouteGroup ?? "—")")
                .font(.caption2)
                .foregroundStyle(MagpieTheme.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var targets: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("滚动发布", systemImage: "server.rack").font(.subheadline.bold())
            ForEach(LoopNodeRole.allCases) { role in
                if role == .mirror { arrow("arrow.down") }
                Text(Self.roleTitle(role)).font(.callout.bold()).lineLimit(1).minimumScaleFactor(0.8)
                let services = store.snapshot?.deployments[role.node] ?? [:]
                if services.isEmpty {
                    Text("暂无部署").font(.caption).foregroundStyle(MagpieTheme.textSecondary)
                }
                ForEach(services.keys.sorted(), id: \.self) { key in
                    Text(key + " · " + (services[key]?.status ?? "—"))
                        .font(.caption)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 节点角色标题用字面量本地化，与 LoopNodeRole.title 的文案保持一致。
    private static func roleTitle(_ role: LoopNodeRole) -> String {
        switch role {
        case .primary: return String(localized: "阿里云主控")
        case .mirror: return String(localized: "HK 镜像")
        }
    }

    private func count(_ item: LoopFilter) -> Int {
        if item == .promotion { return store.snapshot?.promotionCandidates.count ?? 0 }
        return store.snapshot?.prs.values.filter(item.accepts).count ?? 0
    }
}
