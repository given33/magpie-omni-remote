import SwiftUI
import T3MobileCore

struct T3HandoffSheet: View {
    @Environment(T3DomainStore.self) private var store
    @Environment(UnifiedFleetStore.self) private var fleet
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        @Bindable var store = store
        NavigationStack { List {
            Toggle("断线后自动切换", isOn: $store.automatic)
            Text("支持接力时继续当前会话，否则打开目标节点自己的工作区。")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(store.nodes, id: \.host.id) { node in
                let h = store.health[node.host.id]
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text(node.host.name).font(.headline); Text(node.host.role == .local ? "桌面" : "云端").font(.caption).foregroundStyle(.secondary) }
                    Text([h?.result.health.label ?? "探测中", h?.probe.map { "\($0.latencyMs) ms" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).monospacedDigit().foregroundStyle(MagpieTheme.textSecondary)
                    if let r = h?.sync?.relay {
                        Text("租约 \(r.leaseState) · 冲突 \(r.conflicts)").font(.footnote).foregroundStyle(MagpieTheme.textSecondary)
                        ForEach(r.syncedWorkspaces, id: \.projectKey) { w in Text([w.projectKey, w.status, w.rev].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(MagpieTheme.textSecondary) }
                    }
                    if node.host.id == store.activeHostID { Label("当前节点", systemImage: "checkmark").font(.footnote).foregroundStyle(MagpieTheme.green) }
                    else if let target = fleet.nodes.first(where: { $0.service == .t3code && $0.id == T3DomainStore.fleetID(node.host.id) }) {
                        Button("切换到 \(node.host.name)") { Task { await fleet.select(target, using: T3FleetAdapter(store: store)); if store.activeHostID == node.host.id { dismiss() } } }
                            .buttonStyle(MagpiePressableStyle())
                            .disabled(store.switching)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .magpieLiquidCard()
            }
            if store.switching { ProgressView("正在等待目标确认") }
            if let e = store.problem {
                Label(e, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(MagpieTheme.red)
            }
        }.scrollContentBackground(.hidden).magpiePageBackground().navigationTitle("T3 节点与接力")
        .toolbar { Button("关闭") { dismiss() } } }
    }
}
