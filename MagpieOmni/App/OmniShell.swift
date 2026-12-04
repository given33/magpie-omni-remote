import Network
import SwiftData
import SwiftUI

@Observable @MainActor
private final class NetworkRoute {
    private(set) var onLAN = false
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let local = path.status == .satisfied && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
            Task { @MainActor in self?.onLAN = local }
        }
        monitor.start(queue: DispatchQueue(label: "omni.fleet.route"))
    }
    deinit { monitor.cancel() }
}

struct OmniShell: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scene
    @Query(sort: \Connection.createdAt) private var connections: [Connection]
    @State private var fleet = UnifiedFleetStore()
    @State private var t3 = T3DomainStore()
    @State private var dsh = DSHDomainStore()
    @State private var route = NetworkRoute()
    private enum Panel: Identifiable, Hashable {
        case fleet, loopCenter, loop(OmniLoopLink), t3Pairing
        var id: Self { self }
    }
    @State private var panel: Panel?
    /// 配对请求先落到这里：只有当前 Sheet 真正 dismiss 之后才呈现配对界面，
    /// 否则在 Sheet 还在退场时触发的配对 Sheet 会被系统直接丢弃（跨 Sheet 竞态）。
    @State private var pendingPairing = false
    @State private var pairingLink: String?

    private var inventory: [FleetNode] {
        connections.map { c in
            FleetNode(id: c.id, name: c.name, role: c.fleetRole.flatMap(FleetNode.Role.init(rawValue:)) ?? .desktop,
                      service: .magpie, endpoints: [c.url].compactMap { $0 }, familyID: c.familyID,
                      pinnedFingerprint: c.pinnedFingerprint)
        } + dsh.fleetNodes + t3.fleetNodes
    }
    private var topology: OmniTopologySummary {
        let ids: [OmniDomain: UUID?] = [.magpie: app.activeID, .t3code: t3.activeID]
        return .init(nodes: fleet.nodes, activeIDs: ids.compactMapValues { $0 })
    }
    private struct MonitorKey: Equatable { let nodes: [FleetNode]; let revisions: [UUID?]; let foreground: Bool }

    var body: some View {
        RootView()
        .sheet(item: $panel, onDismiss: { flushPairing() }) { item in
            switch item {
            case .loop(let link):
                NavigationStack {
                    Group {
                        switch link {
                        case .workflow(let id): LoopWorkflowDetailView(store: .shared, id: id)
                        case .pr(let key): LoopPRDetailView(store: .shared, key: key)
                        }
                    }
                    .toolbar {
                        // 深链直接打开的 Loop Sheet 没有系统返回按钮，必须自带「关闭」。
                        ToolbarItem(placement: .cancellationAction) {
                            Button(String(localized: "关闭")) { panel = nil }
                        }
                    }
                }.modifier(LoopObservation(store: .shared))
            case .loopCenter:
                NavigationStack {
                    LoopCenterView()
                        .environment(\.magpieEmbeddedNavigation, true)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(String(localized: "完成")) { panel = nil }
                            }
                        }
                }
            case .t3Pairing:
                T3PairingView()
            case .fleet:
                FleetPanel(fleet: fleet, connections: connections, topology: topology,
                           pendingPairing: $pendingPairing)
            }
        }
        .environment(dsh).environment(t3).environment(fleet)
        .environment(\.openFleetPanel, { panel = .fleet })
        .environment(\.openLoopCenter, { panel = .loopCenter })
        .environment(\.fleetTopology, topology)
        .modifier(LoopObservation(store: .shared))
        .onOpenURL { url in
            guard let scheme = url.scheme?.lowercased(), ["t3mobile", "magpieomni"].contains(scheme) else { return }
            if let link = OmniLoopLink(url: url) { panel = .loop(link); return }
            if scheme == "t3mobile", url.host?.lowercased() == "pair" { requestPairing(link: url.absoluteString) }
        }
        .onChange(of: scene, initial: true) { _, phase in dsh.taskPush.scene(phase == .active); if phase == .active { FastReconnectPolicy.networkReturned() } }
        .task(id: MonitorKey(nodes: inventory, revisions: connections.map(\.configurationRevision), foreground: scene == .active)) {
            fleet.replaceNodes(inventory)
            guard scene == .active, !inventory.isEmpty,
                  ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
            let pathWake = FastReconnectPolicy()
            let adapter = MagpieFleetAdapter(app: app)
            while !Task.isCancelled {
                let id = app.activeID ?? app.lastActiveID
                async let magpieRefresh: Void = fleet.refresh(using: adapter)
                let dshID = dsh.activeID
                let peerAdapter = DSHFleetAdapter(store: dsh, automatic: true)
                let t3Adapter = T3FleetAdapter(store: t3, automatic: true)
                async let t3Refresh: Void = fleet.refresh(using: t3Adapter)
                await fleet.refresh(using: peerAdapter)
                await t3Refresh
                if !Task.isCancelled, let next = t3.automaticTarget() { await fleet.select(next, using: t3Adapter, manual: false) }
                await magpieRefresh
                if !Task.isCancelled, dshID == dsh.activeID, dsh.automatic {
                    await fleet.considerHandoff(from: dshID, onLAN: false, userSelected: nil, using: peerAdapter,
                                                policyOverride: .init(automatic: true, preferLAN: false))
                }
                guard !Task.isCancelled else { return }
                if !app.activationInFlight && (app.activeID ?? app.lastActiveID) == id {
                    await fleet.considerHandoff(from: id, onLAN: route.onLAN, userSelected: app.manuallySelectedID, using: adapter)
                }
                await pathWake.wait(30)
            }
        }
    }

    /// 跨 Sheet 配对：先记下请求并关掉当前 Sheet，交给 `onDismiss` 统一呈现。
    private func requestPairing(link: String) {
        pendingPairing = true
        pairingLink = link
        if panel == nil { flushPairing() } else { panel = nil }
    }

    private func flushPairing() {
        guard pendingPairing else { return }
        pendingPairing = false
        t3.pairText = pairingLink ?? ""
        pairingLink = nil
        panel = .t3Pairing
    }
}

private struct OpenFleetPanelKey: EnvironmentKey {
    static var defaultValue: () -> Void { {} }
}

private struct OpenLoopCenterKey: EnvironmentKey {
    static var defaultValue: () -> Void { {} }
}

private struct FleetTopologyKey: EnvironmentKey {
    static var defaultValue: OmniTopologySummary { .init(nodes: [], activeIDs: [:]) }
}

extension EnvironmentValues {
    var openFleetPanel: () -> Void {
        get { self[OpenFleetPanelKey.self] }
        set { self[OpenFleetPanelKey.self] = newValue }
    }

    var openLoopCenter: () -> Void {
        get { self[OpenLoopCenterKey.self] }
        set { self[OpenLoopCenterKey.self] = newValue }
    }

    var fleetTopology: OmniTopologySummary {
        get { self[FleetTopologyKey.self] }
        set { self[FleetTopologyKey.self] = newValue }
    }
}

/// 使用系统工具栏表面，44 点热区不会挤占大标题或内容安全区。
struct FleetToolbarButton: View {
    @Environment(\.openFleetPanel) private var openFleetPanel
    @Environment(\.fleetTopology) private var topology

    private var engines: [FleetNode] {
        let domains: [OmniDomain] = [.magpie, .t3code]
        return domains.compactMap { topology.active[$0] }
    }

    private var icon: String {
        guard engines.count == 2 else { return "arrow.left.arrow.right.circle" }
        if engines.allSatisfy({ $0.role == .desktop }) { return "desktopcomputer" }
        if engines.allSatisfy({ $0.role == .cloud }) { return "cloud" }
        return "arrow.left.arrow.right.circle"
    }

    private var health: Color {
        if engines.contains(where: { $0.health == .offline }) { return MagpieTheme.red }
        if engines.count == 2, engines.allSatisfy({ $0.health == .online }), LoopStore.shared.online {
            return MagpieTheme.green
        }
        return MagpieTheme.amber
    }

    var body: some View {
        Button {
            MagpieHaptics.selection()
            openFleetPanel()
        } label: {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .overlay(alignment: .bottomTrailing) {
                    Circle().fill(health).frame(width: 7, height: 7)
                        .offset(x: 4, y: 3)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "桌面与云端设备接力"))
        .accessibilityValue(engines.count == 2 && engines.allSatisfy({ $0.health == .online })
                            ? String(localized: "双引擎在线") : String(localized: "部分节点未就绪"))
        .accessibilityHint(String(localized: "管理 Magpie、T3 Code 和 Loop 节点"))
        .accessibilityIdentifier("fleet-toolbar-button")
    }
}
