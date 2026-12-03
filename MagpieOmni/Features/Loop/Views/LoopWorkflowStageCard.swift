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
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LoopFilter.allCases) { item in
                        Button { select(item) } label: {
                            VStack {
                                Text(count(item), format: .number).font(.title3.bold()).monospacedDigit()
                                Text(item.rawValue).font(.caption)
                            }.padding(8).magpieLiquidCapsule(tint: filter == item ? MagpieTheme.accent : nil)
                        }.buttonStyle(.plain).accessibilityElement(children: .combine)
                    }
                }.padding(.vertical, 3)
            }
        }.magpieLiquidCard()
    }
    private func arrow(_ name: String) -> some View {
        Image(systemName: name).font(.caption).foregroundStyle(MagpieTheme.textMuted).accessibilityHidden(true)
    }
    private var sources: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("上游源", systemImage: "square.stack.3d.up").font(.subheadline.bold())
            ForEach(store.upstreamSummary) { source in
                VStack(alignment: .leading) {
                    Text(source.id).font(.callout.bold()).foregroundStyle(RoutingStagePalette.color(for: source.id))
                    Text("\(source.memory?.conflictPreflight ?? "待同步") · \(source.pending) 待处理").font(.caption)
                    if let sha = source.memory?.newSha { Text(String(sha.prefix(9))).font(.caption.monospaced()).foregroundStyle(.secondary) }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var hub: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Magpie / T3 编排", systemImage: "bird.fill").font(.subheadline.bold())
            ForEach(store.routeSummary, id: \.tier) { entry in
                let route = entry.route
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        if route.status == "started" && !reduceMotion { MagpiePulseDot(color: MagpieTheme.cyan) }
                        Text(entry.tier.rawValue).font(.caption.bold())
                    }
                    Text(route.model + " · " + route.reasoningEffort).font(.callout)
                    LoopBadge(text: route.magpieRouteGroup, tint: RoutingStagePalette.color(for: route.provider))
                    Text("\(route.calls) 次 · 均耗 \(route.averageMs.map { $0.formatted() + " ms" } ?? "—")").font(.caption)
                    Text("\(route.status) · 最近路由 \(route.lastRouteGroup ?? "—")").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).magpieLiquidCard(padding: 10, cornerRadius: 14, tint: MagpieTheme.accentSoft)
    }
    private var targets: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("滚动发布", systemImage: "server.rack").font(.subheadline.bold())
            ForEach(LoopNodeRole.allCases) { role in
                if role == .mirror { arrow("arrow.down") }
                Text(role.title).font(.callout.bold())
                let services = store.snapshot?.deployments[role.node] ?? [:]
                if services.isEmpty { Text("暂无部署").font(.caption).foregroundStyle(.secondary) }
                ForEach(services.keys.sorted(), id: \.self) { key in
                    Text(key + " · " + (services[key]?.status ?? "—")).font(.caption)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func count(_ item: LoopFilter) -> Int {
        if item == .promotion { return store.snapshot?.promotionCandidates.count ?? 0 }
        return store.snapshot?.prs.values.filter(item.accepts).count ?? 0
    }
}
