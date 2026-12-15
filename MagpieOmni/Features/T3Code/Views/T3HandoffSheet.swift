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
                let health = store.health[node.host.id]
                let local = node.host.role == .local
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(node.host.name)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(MagpieTone.ink)
                        Spacer(minLength: 0)
                        MagpieStatusChip(text: local ? String(localized: "桌面") : String(localized: "云端"),
                            color: MagpieTone.inkMuted, icon: local ? "desktopcomputer" : "cloud")
                    }
                    Text([health?.result.health.label ?? "探测中", health?.probe.map { "\($0.latencyMs) ms" }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).monospacedDigit().foregroundStyle(MagpieTone.inkMuted)
                    if let relay = health?.sync?.relay {
                        Text("租约 \(relay.leaseState) · 冲突 \(relay.conflicts)")
                            .font(.footnote).monospacedDigit().foregroundStyle(MagpieTone.inkMuted)
                        ForEach(relay.syncedWorkspaces, id: \.projectKey) { workspace in
                            Text([workspace.projectKey, workspace.status, workspace.rev].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(MagpieTone.inkMuted)
                        }
                    }
                    if node.host.id == store.activeHostID {
                        MagpieStatusChip(text: String(localized: "当前节点"), color: MagpieTone.success, icon: "checkmark")
                    } else if let target = fleet.nodes.first(where: { $0.service == .t3code && $0.id == T3DomainStore.fleetID(node.host.id) }) {
                        Button {
                            Task {
                                await fleet.select(target, using: T3FleetAdapter(store: store))
                                if store.activeHostID == node.host.id { dismiss() }
                            }
                        } label: {
                            Text("切换到 \(node.host.name)").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(MagpieToneButtonStyle(variant: .secondary))
                        .disabled(store.switching)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .magpieLiquidCard()
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            if store.switching { ProgressView("正在等待目标确认") }
            if let problem = store.problem {
                MagpieProblemBanner(kind: .error, message: problem)
            }
        }.scrollContentBackground(.hidden).magpiePageBackground().navigationTitle("T3 节点与接力")
        .toolbar { Button("关闭") { dismiss() } } }
    }
}
