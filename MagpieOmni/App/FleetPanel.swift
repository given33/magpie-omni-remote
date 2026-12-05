import SwiftData
import SwiftUI

struct FleetPanel: View {
    @Bindable var fleet: UnifiedFleetStore
    let connections: [Connection]
    let topology: OmniTopologySummary
    /// 交给壳层等当前 Sheet 退场后呈现配对界面。
    @Binding var pendingPairing: Bool
    @Environment(T3DomainStore.self) private var t3
    @Environment(DSHDomainStore.self) private var dsh
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var domain = OmniDomain.magpie
    @State private var desktop: UUID?
    @State private var cloud: UUID?
    @State private var message: String?
    @State private var adding = false
    @State private var editingLoop: LoopNodeRole?
    @State private var switchingAll = false

    private let engines: [OmniDomain] = [.magpie, .t3code]
    private var loop: LoopStore { .shared }
    private var nodes: [FleetNode] { fleet.nodes.filter { $0.service == domain } }
    private var busy: Bool {
        if switchingAll || fleet.switchingDomain != nil { return true }
        if case .switching = fleet.state { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "桌面 ↔ 云端")) { topologyRows }
                Section(String(localized: "分域管理")) {
                    Picker(String(localized: "引擎"), selection: $domain) {
                        ForEach(engines) { item in Text(item.title).tag(item) }
                    }.pickerStyle(.segmented)
                }
                Section(String(localized: "节点")) {
                    if nodes.isEmpty { Text(String(localized: "尚未配置节点")).foregroundStyle(.secondary) }
                    ForEach(nodes) { node in nodeRow(node) }
                    if domain == .magpie { Button(String(localized: "添加 Magpie 连接")) { adding = true } }
                }
                if domain == .t3code {
                    Section(String(localized: "T3 Code 接力")) {
                        Toggle(String(localized: "断线后自动接力"), isOn: Binding(get: { t3.automatic }, set: { t3.automatic = $0 }))
                        Button(String(localized: "配对 T3 Code 宿主")) { pendingPairing = true; dismiss() }
                        if let problem = t3.problem { Text(problem).foregroundStyle(MagpieTheme.amber) }
                    }
                }
                if domain == .magpie {
                    Section(String(localized: "Magpie 本地与云端配对")) {
                        Picker(String(localized: "本地节点"), selection: $desktop) { choices(excluding: cloud) }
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
                    Section(String(localized: "Magpie 接力策略")) {
                        Toggle(String(localized: "自动接力"), isOn: $fleet.policy.automatic)
                        Toggle(String(localized: "局域网优先桌面"), isOn: $fleet.policy.preferLAN)
                        Toggle(String(localized: "DSH 自动接力"), isOn: Binding(get: { dsh.automatic }, set: { dsh.automatic = $0 }))
                        if case .failed = fleet.state { Text(app.errorMessage ?? String(localized: "切换失败")) }
                        if let message { Text(message) }
                    }
                }
                Section {
                    LoopNodeStatus(store: loop)
                    ForEach(LoopNodeRole.allCases) { role in
                        Button { loop.select(role) } label: {
                            HStack {
                                Label(role == .primary ? String(localized: "阿里云主控") : String(localized: "香港镜像"), systemImage: "cloud")
                                Spacer()
                                if loop.selected == role { Image(systemName: "checkmark") }
                            }
                        }
                        .disabled(!loop.endpoints.contains(where: { $0.role == role }))
                        Button(role == .primary ? String(localized: "设置主控节点") : String(localized: "设置镜像节点")) {
                            editingLoop = role
                        }
                    }
                    NavigationLink(String(localized: "打开 Loop 中心")) {
                        LoopCenterView().environment(\.magpieEmbeddedNavigation, true)
                    }
                } header: {
                    Text(String(localized: "Loop · 主控 ↔ 镜像"))
                } footer: {
                    Text(String(localized: "Loop 使用独立的云端主控与镜像，按需选择状态节点。"))
                }
            }
            .modifier(LoopObservation(store: loop))
            .navigationTitle(String(localized: "设备接力"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .sheet(isPresented: $adding) { ConnectionEditView() }
            .sheet(item: $editingLoop) { role in LoopEndpointSheet(store: loop, initialRole: role) }
        }
    }

    @ViewBuilder private var topologyRows: some View {
        ForEach(engines) { item in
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
        Text("\(modeLabel) · 备用节点就绪 \(topology.readyDomains.intersection(Set(engines)).count)/2")
            .font(.subheadline)
        ViewThatFits(in: .horizontal) {
            HStack { switchButtons }
            VStack(alignment: .leading) { switchButtons }
        }.disabled(busy)
        Text(String(localized: "全量切换适用于 Magpie 与 T3 Code。"))
            .font(.caption).foregroundStyle(.secondary)
        if busy { ProgressView(String(localized: "正在检查并切换节点…")) }
        if let report = fleet.lastReport {
            ForEach(engines) { item in
                if let outcome = report.results[item] { Text("\(item.title) · \(outcome.label)").font(.caption) }
            }
        }
    }

    private func nodeRow(_ node: FleetNode) -> some View {
        let activeID = domain == .t3code ? t3.activeID : app.activeID
        let isActive = activeID == node.id
        let isSwitching: Bool = { if case .switching(let id) = fleet.state { return id == node.id }; return false }()
        return Button {
            MagpieHaptics.selection()
            Task {
                if domain == .t3code { await fleet.select(node, using: T3FleetAdapter(store: t3)) }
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
        .disabled(busy)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var modeLabel: String {
        let active = engines.compactMap { topology.active[$0] }
        if active.count == 2, active.allSatisfy({ $0.role == .desktop }) { return String(localized: "桌面优先") }
        if active.count == 2, active.allSatisfy({ $0.role == .cloud }) { return String(localized: "云端优先") }
        return String(localized: "按域独立")
    }

    @ViewBuilder private var switchButtons: some View {
        ForEach([FleetNode.Role.desktop, .cloud], id: \.self) { role in
            Button(role == .desktop ? String(localized: "全量切桌面") : String(localized: "全量切云端")) {
                switchingAll = true
                Task {
                    defer { switchingAll = false }
                    _ = await fleet.switchAll(to: role, adapters: [MagpieFleetAdapter(app: app), T3FleetAdapter(store: t3)])
                }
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
