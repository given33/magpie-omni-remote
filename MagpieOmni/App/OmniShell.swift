import Network
import SwiftData
import SwiftUI
import T3MobileCore

@Observable @MainActor
private final class NetworkRoute {
    private(set) var onLAN = false
    private(set) var revision = 0
    private var previous: NWPath?
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let local = path.status == .satisfied && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
            Task { @MainActor in
                guard let self else { return }
                if let previous = self.previous, previous != path { self.revision &+= 1 }
                self.previous = path
                self.onLAN = local
            }
        }
        monitor.start(queue: DispatchQueue(label: "omni.fleet.route"))
    }
    deinit { monitor.cancel() }
}

struct OmniShell: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scene
    @Query(sort: \Connection.createdAt) private var connections: [Connection]
    @State private var fleet = UnifiedFleetStore()
    @State private var t3 = T3DomainStore()
    @State private var dsh = DSHDomainStore()
    @State private var route = NetworkRoute()
    @State private var magpieSync = MagpieHostSync(fetch: { node in
        try await MagpieOmniBridgeCoordinator.shared.magpieConfiguration(for: node)
    })
    @State private var backgroundedAt: ContinuousClock.Instant?
    @State private var backgroundRoute = 0
    @State private var foreground = false
    @State private var quietResume = false
    @State private var lastFleetRefresh: ContinuousClock.Instant?
    @State private var lastInventory: MonitorKey?
    @State private var syncedNodes: [PairedHost] = []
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
    private struct ProbeKey: Equatable { let hostID: String?; let foreground: Bool; let route: Int }
    private struct SyncKey: Equatable { let nodes: [PairedHost]; let foreground: Bool }
    private struct MonitorKey: Equatable { let nodes: [FleetNode]; let revisions: [UUID?] }
    private var monitorKey: MonitorKey { .init(nodes: inventory, revisions: connections.map(\.configurationRevision)) }
    private var canSyncConfiguration: Bool {
        foreground && (t3.active == nil || t3.ready || t3.sample?.lost == true || t3.problem != nil)
    }
    private var syncNodes: [PairedHost] { t3.nodes.filter { t3.health[$0.host.id]?.revoked != true } }

    var body: some View {
        @Bindable var app = app
        RootView()
        // The sheet host survives MagpiePageGate and activeID replacement.
        .sheet(isPresented: $app.showingServerSwitcher) { ServerSwitcherSheet() }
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
        .environment(dsh).environment(t3).environment(fleet).environment(magpieSync)
        .environment(\.openFleetPanel, { panel = .fleet })
        .environment(\.openLoopCenter, { panel = .loopCenter })
        .environment(\.fleetTopology, topology)
        .modifier(LoopObservation(store: .shared))
        .onOpenURL { url in
            guard let scheme = url.scheme?.lowercased(), ["t3mobile", "magpieomni"].contains(scheme) else { return }
            if let link = OmniLoopLink(url: url) { panel = .loop(link); return }
            if scheme == "t3mobile", url.host?.lowercased() == "pair" { requestPairing(link: url.absoluteString) }
        }
        .onChange(of: scene, initial: true) { _, phase in
            dsh.taskPush.scene(phase == .active)
            t3.setForeground(phase == .active)
            if phase == .active {
                quietResume = backgroundedAt.map { $0.duration(to: .now) < .seconds(15) } == true &&
                    route.revision == backgroundRoute && t3.ready && t3.painted && t3.sample?.probe?.upstreamOk == true
                if !quietResume { FastReconnectPolicy.networkReturned() }
                backgroundedAt = nil
            } else if foreground {
                backgroundedAt = .now
                backgroundRoute = route.revision
            }
            foreground = phase == .active
        }
        .onAppear {
            let env = ProcessInfo.processInfo.environment
            guard env["XCTestConfigurationFilePath"] == nil, env["MAGPIE_DEV_URL"]?.isEmpty != false,
                  app.activeID == nil else { return }
            let target = connections.first(where: { $0.id == app.lastActiveID })
                ?? (connections.count == 1 ? connections.first : nil)
            if let target {
                app.hydratePreview(id: target.id, name: target.name, urlString: target.urlString,
                                   fingerprint: target.pinnedFingerprint)
            }
        }
        .task(id: connections.map(\.id)) {
            let env = ProcessInfo.processInfo.environment
            guard env["XCTestConfigurationFilePath"] == nil,
                  env["MAGPIE_DEV_URL"]?.isEmpty != false,
                  app.client == nil, !app.activationInFlight else { return }
            let target = connections.first(where: { $0.id == app.lastActiveID })
                ?? (connections.count == 1 ? connections.first : nil)
            if let target {
                await app.activate(id: target.id, name: target.name, urlString: target.urlString,
                                   fingerprint: target.pinnedFingerprint, manual: false)
            }
        }
        .task(id: foreground, priority: .userInitiated) {
            guard foreground, scene == .active, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
            await t3.observeReactNative()
        }
        .task(id: ProbeKey(hostID: t3.activeHostID, foreground: foreground, route: route.revision), priority: .userInitiated) {
            guard foreground, scene == .active, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
                  let node = t3.active, t3.sample != nil, t3.sample?.revoked != true,
                  !quietResume || route.revision != backgroundRoute || !t3.ready else { return }
            _ = await t3.refresh(node)
        }
        .task(id: SyncKey(nodes: syncNodes, foreground: canSyncConfiguration), priority: .utility) {
            let nodes = syncNodes
            guard canSyncConfiguration, scene == .active, !nodes.isEmpty, !quietResume || syncedNodes != nodes,
                  ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
            syncedNodes = nodes
            await magpieSync.synchronize(nodes: nodes, context: context, app: app)
        }
        .task(id: foreground ? monitorKey : nil) {
            guard foreground, scene == .active else { return }
            let key = monitorKey
            let inventoryChanged = lastInventory != key
            if inventoryChanged {
                fleet.replaceNodes(key.nodes)
                lastInventory = key
                lastFleetRefresh = nil
            }
            guard !key.nodes.isEmpty,
                  ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            let pathWake = FastReconnectPolicy()
            if quietResume && !inventoryChanged && route.revision == backgroundRoute {
                await pathWake.wait(120)
            } else if let lastFleetRefresh, route.revision == backgroundRoute {
                let elapsed = lastFleetRefresh.duration(to: .now).components.seconds
                if elapsed < 120 { await pathWake.wait(Double(120 - elapsed)) }
            }
            let adapter = MagpieFleetAdapter(app: app)
            while !Task.isCancelled {
                let id = app.activeID ?? app.lastActiveID
                async let magpieRefresh: Void = fleet.refresh(using: adapter)
                let dshID = dsh.activeID
                let peerAdapter = DSHFleetAdapter(store: dsh, automatic: true)
                let t3Adapter = T3FleetAdapter(store: t3, automatic: true)
                async let t3Refresh: Void = fleet.refresh(using: t3Adapter)
                let hasDSH = !dsh.fleetNodes.isEmpty
                if hasDSH { await fleet.refresh(using: peerAdapter) }
                await t3Refresh
                await magpieRefresh
                if hasDSH, !Task.isCancelled, dshID == dsh.activeID, dsh.automatic {
                    await fleet.considerHandoff(from: dshID, onLAN: false, userSelected: nil, using: peerAdapter,
                                                policyOverride: .init(automatic: true, preferLAN: false))
                }
                guard !Task.isCancelled else { return }
                if !app.activationInFlight && (app.activeID ?? app.lastActiveID) == id {
                    await fleet.considerHandoff(from: id, onLAN: route.onLAN, userSelected: app.manuallySelectedID, using: adapter)
                }
                guard !Task.isCancelled else { return }
                lastFleetRefresh = .now
                let unhealthy = fleet.nodes.contains { $0.service != .t3code && $0.health == .offline }
                await pathWake.wait(unhealthy ? 30 : 120)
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
