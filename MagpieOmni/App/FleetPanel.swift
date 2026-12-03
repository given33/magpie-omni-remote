import SwiftData
import SwiftUI

struct FleetPanel: View {
    @Binding var domain: OmniDomain
    @Bindable var fleet: UnifiedFleetStore
    let connections: [Connection]
    let topology: OmniTopologySummary
    /// 配对请求交给壳层：等本 Sheet 真正 dismiss 后再呈现配对界面。
    @Binding var pendingPairing: OmniDomain?
    @Environment(T3DomainStore.self) private var t3
    @Environment(DSHDomainStore.self) private var dsh
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var desktop: UUID?
    @State private var cloud: UUID?
    @State private var message: String?
    @State private var adding = false

    private var nodes: [FleetNode] { fleet.nodes.filter { $0.service == domain } }

    var body: some View {
        NavigationStack {
            Form {
                // 拓扑直接铺成分组行，不再套一层卡片：分组列表本身已经是卡片。
                Section(String(localized: "Magpie 网关 → 工作台")) { topologyRows }
                Section(String(localized: "自动循环")) {
                    NavigationLink {
                        LoopCenterView().environment(\.magpieEmbeddedNavigation, true)
                    } label: {
                        LoopNodeStatus(store: .shared)
                    }
                }
                Section(String(localized: "按域管理")) {
                    Picker(String(localized: "工作台"), selection: $domain) {
                        ForEach(OmniDomain.allCases) { item in Text(item.title).tag(item) }
                    }.pickerStyle(.segmented)
                }
                Section(String(localized: "节点")) {
                    if nodes.isEmpty { Text(String(localized: "尚未配置节点")).foregroundStyle(.secondary) }
                    ForEach(nodes) { node in nodeRow(node) }
                    if domain == .magpie { Button(String(localized: "添加连接")) { adding = true } }
                }
                if domain == .t3code {
                    Section(String(localized: "T3 接力")) {
                        Toggle(String(localized: "断线后自动接力"), isOn: Binding(get: { t3.automatic }, set: { t3.automatic = $0 }))
                        Button(String(localized: "配对 T3 宿主")) { pendingPairing = .t3code; dismiss() }
                        if let message = t3.problem { Text(message).foregroundStyle(MagpieTheme.amber) }
                    }
                }
                if domain == .dsh {
                    Section(String(localized: "DSH 接力")) {
                        Toggle(String(localized: "断线后接力同一会话"), isOn: Binding(get: { dsh.automatic }, set: { dsh.automatic = $0 }))
                        if let problem = dsh.problem { Text(problem).foregroundStyle(MagpieTheme.amber) }
                        Button(String(localized: "扫码或粘贴配对链接")) { pendingPairing = .dsh; dismiss() }
                    }
                }
                if domain == .magpie {
                    Section(String(localized: "桌面与云端配对")) {
                        Picker(String(localized: "桌面节点"), selection: $desktop) { choices(excluding: cloud) }
                        Picker(String(localized: "云端节点"), selection: $cloud) { choices(excluding: desktop) }
                        Button(String(localized: "配对节点")) { pair() }.disabled(desktop == nil || cloud == nil)
                        ForEach(nodes.filter { $0.role == .desktop && $0.familyID != nil }) { node in
                            if let peer = nodes.first(where: { $0.familyID == node.familyID && $0.role == .cloud }) {
                                Button(role: .destructive) { clearFamily(node.familyID); save() } label: {
                                    Label("\(node.name) ↔ \(peer.name)", systemImage: "link.badge.minus")
                                }.accessibilityHint(String(localized: "移除配对"))
                            }
                        }
                    }
                    Section(String(localized: "接力策略")) {
                        Toggle(String(localized: "自动接力"), isOn: $fleet.policy.automatic)
                        Toggle(String(localized: "局域网优先桌面"), isOn: $fleet.policy.preferLAN)
                        if case .failed = fleet.state { Text(app.errorMessage ?? String(localized: "切换失败")) }
                        if let message { Text(message) }
                    }
                }
            }
            .modifier(LoopObservation(store: .shared))
            .navigationTitle(String(localized: "设备接力"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .sheet(isPresented: $adding) { ConnectionEditView() }
        }
    }

    @ViewBuilder private var topologyRows: some View {
        ForEach(OmniDomain.allCases) { item in
            let node = topology.active[item]
            HStack {
                if node?.health == .online { MagpiePulseDot(color: MagpieTheme.green) }
                else { Image(systemName: "exclamationmark.circle").foregroundStyle(MagpieTheme.amber) }
                Text(item.title)
                Spacer()
                VStack(alignment: .trailing) {
                    Text(node.map { $0.role == .desktop ? String(localized: "桌面") : String(localized: "云端") } ?? String(localized: "未连接"))
                    if let node {
                        Text(node.health.label + (node.latencyMs.map { " · \($0) ms" } ?? ""))
                            .font(.caption).foregroundStyle(MagpieTheme.textSecondary)
                    }
                }
            }.accessibilityElement(children: .combine)
        }
        Text("\(modeLabel) · 备用节点就绪 \(topology.readyDomains.count)/3").font(.subheadline)
        ViewThatFits(in: .horizontal) {
            HStack { switchButtons }
            VStack(alignment: .leading) { switchButtons }
        }.disabled(fleet.switchingDomain != nil)
        if let item = fleet.switchingDomain { ProgressView("正在检查 \(item.title)") }
        if let report = fleet.lastReport {
            ForEach(OmniDomain.allCases) { item in
                if let outcome = report.results[item] { Text("\(item.title) · \(outcome.label)").font(.caption) }
            }
        }
    }

    private func nodeRow(_ node: FleetNode) -> some View {
        let activeID = domain == .dsh ? dsh.activeID : domain == .t3code ? t3.activeID : app.activeID
        let isActive = activeID == node.id
        let isSwitching: Bool = { if case .switching(let id) = fleet.state { return id == node.id }; return false }()
        return Button {
            MagpieHaptics.selection()
            Task {
                if domain == .dsh { await fleet.select(node, using: DSHFleetAdapter(store: dsh)) }
                else if domain == .t3code { await fleet.select(node, using: T3FleetAdapter(store: t3)) }
                else { await fleet.select(node, using: MagpieFleetAdapter(app: app)) }
            }
        } label: {
            HStack {
                Image(systemName: node.role == .desktop ? "desktopcomputer" : "cloud")
                VStack(alignment: .leading) {
                    Text(node.name)
                    Text(node.health.label).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if isSwitching { ProgressView().controlSize(.small) }
                if let ms = node.latencyMs { Text("\(ms) ms").monospacedDigit() }
                if isActive { Image(systemName: "checkmark") }
            }
        }
        .disabled(fleet.switchingDomain != nil || isSwitching)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var modeLabel: String {
        switch topology.mode {
        case .desktopPreferred: String(localized: "桌面优先")
        case .cloudPreferred: String(localized: "云端优先")
        case .custom: String(localized: "按域独立")
        }
    }
    @ViewBuilder private var switchButtons: some View {
        ForEach([FleetNode.Role.desktop, .cloud], id: \.self) { role in
            Button(role == .desktop ? String(localized: "全量切桌面") : String(localized: "全量切云端")) {
                Task { _ = await fleet.switchAll(to: role, adapters: [MagpieFleetAdapter(app: app),
                                     DSHFleetAdapter(store: dsh), T3FleetAdapter(store: t3)]) }
            }.buttonStyle(.bordered).fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder private func choices(excluding other: UUID?) -> some View {
        Text(String(localized: "选择节点")).tag(UUID?.none)
        ForEach(connections.filter { $0.id != other }) { c in Text(c.name).tag(Optional(c.id)) }
    }

    private func clearFamily(_ id: UUID?) {
        guard let id else { return }
        for c in connections where c.familyID == id { c.familyID = nil; c.fleetRole = nil }
    }

    private func pair() {
        guard let a = connections.first(where: { $0.id == desktop }),
              let b = connections.first(where: { $0.id == cloud }), a.id != b.id else { return }
        clearFamily(a.familyID)
        clearFamily(b.familyID)
        let family = UUID()
        a.familyID = family; a.fleetRole = FleetNode.Role.desktop.rawValue
        b.familyID = family; b.fleetRole = FleetNode.Role.cloud.rawValue
        save()
    }

    private func save() {
        do { try context.save(); message = nil; desktop = nil; cloud = nil }
        catch { context.rollback(); message = error.localizedDescription }
    }
}
