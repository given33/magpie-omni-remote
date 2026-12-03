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
    @AppStorage("omni.domain") private var domain = OmniDomain.magpie
    @State private var fleet = UnifiedFleetStore()
    @State private var t3 = T3DomainStore()
    @State private var dsh = DSHDomainStore()
    @State private var route = NetworkRoute()
    private enum Panel: Identifiable, Hashable {
        case fleet, loop(OmniLoopLink)
        var id: Self { self }
    }
    @State private var panel: Panel?
    /// 配对请求先落到这里：只有当前 Sheet 真正 dismiss 之后才呈现配对界面，
    /// 否则在 Sheet 还在退场时触发的配对 Sheet 会被系统直接丢弃（跨 Sheet 竞态）。
    @State private var pendingPairing: OmniDomain?
    @State private var pairingLink: String?

    private var inventory: [FleetNode] {
        connections.map { c in
            FleetNode(id: c.id, name: c.name, role: c.fleetRole.flatMap(FleetNode.Role.init(rawValue:)) ?? .desktop,
                      service: .magpie, endpoints: [c.url].compactMap { $0 }, familyID: c.familyID,
                      pinnedFingerprint: c.pinnedFingerprint)
        } + dsh.fleetNodes + t3.fleetNodes
    }
    private var topology: OmniTopologySummary {
        let ids: [OmniDomain: UUID?] = [.magpie: app.activeID, .dsh: dsh.activeID, .t3code: t3.activeID]
        return .init(nodes: fleet.nodes, activeIDs: ids.compactMapValues { $0 })
    }
    private struct MonitorKey: Equatable { let nodes: [FleetNode]; let revisions: [UUID?]; let foreground: Bool }

    var body: some View {
        Group {
            if domain == .magpie {
                RootView()
            } else if domain == .dsh {
                DSHRootView()
            } else {
                T3RootView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            UnifiedFleetPillBar(domain: $domain, topology: topology,
                                busy: fleet.switchingDomain != nil, state: fleet.state, openFleet: { panel = .fleet })
        }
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
            case .fleet:
                // Sheet 继承呈现者的 environment，dsh / t3 / fleet 已在下面注入，无需重复注入。
                FleetPanel(domain: $domain, fleet: fleet, connections: connections, topology: topology,
                           pendingPairing: $pendingPairing)
            }
        }
        .environment(dsh).environment(t3).environment(fleet)
        .modifier(LoopObservation(store: .shared))
        .onOpenURL { url in
            guard ["dshmobile", "t3mobile", "magpieomni"].contains(url.scheme?.lowercased() ?? "") else { return }
            if let link = OmniLoopLink(url: url) { panel = .loop(link); return }
            if url.scheme == "t3mobile" {
                guard url.host == "pair" else { return }
                requestPairing(.t3code, link: url.absoluteString)
            } else if url.host == "pair", url.scheme == "dshmobile" {
                requestPairing(.dsh, link: url.absoluteString)
            } else if url.host == "task" {
                let parts = url.pathComponents.filter { $0 != "/" }
                guard parts.count == 2, let target = dsh.devices.first(where: { $0.id == parts[0] }) else { return }
                domain = .dsh; panel = nil
                Task { if await dsh.activate(target, automatic: false) { dsh.selection = parts[1] } }
            }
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
    private func requestPairing(_ target: OmniDomain, link: String) {
        pendingPairing = target
        pairingLink = link
        if panel == nil { flushPairing() } else { panel = nil }
    }

    private func flushPairing() {
        guard let target = pendingPairing else { return }
        pendingPairing = nil
        let link = pairingLink ?? ""
        pairingLink = nil
        domain = target
        switch target {
        case .t3code: t3.presentPairing(link)
        case .dsh: dsh.presentPairing(link.isEmpty ? nil : link)
        case .magpie: break
        }
    }
}

struct UnifiedFleetPillBar: View {
    @Binding var domain: OmniDomain
    let topology: OmniTopologySummary
    let busy: Bool
    let state: HandoffPolicy.State
    let openFleet: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var switching: Bool { if case .switching = state { true } else { false } }
    private var failed: Bool { if case .failed = state { true } else { false } }
    private var deviceStatus: String {
        if failed { return String(localized: "上次切换失败，点按重试") }
        return topology.allOnline ? String(localized: "三域均在线") : String(localized: "部分节点未就绪")
    }

    var body: some View {
        HStack {
            Menu {
                Picker("Workspace", selection: $domain) {
                    ForEach(OmniDomain.allCases) { item in Label(item.title, systemImage: item.icon).tag(item) }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: domain.icon)
                    Text(domain.title).font(.headline)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
                .padding(.horizontal, 14).frame(minHeight: 44).magpieLiquidCapsule(interactive: true)
            }
            .accessibilityLabel(String(localized: "工作区，\(domain.title)"))
            Spacer()
            Button(action: openFleet) {
                HStack(spacing: 6) {
                    if busy || switching { ProgressView().controlSize(.small) }
                    else if failed { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(MagpieTheme.red) }
                    else { Image(systemName: topology.allOnline ? "circle.fill" : "exclamationmark.circle")
                            .foregroundStyle(topology.allOnline ? MagpieTheme.green : MagpieTheme.amber) }
                    Text(topology.active[domain]?.name ?? "设备").lineLimit(1)
                }.font(.subheadline).padding(.horizontal, 14).frame(minHeight: 44).magpieLiquidCapsule(interactive: true)
            }
            .accessibilityLabel("设备，\(deviceStatus)")
        }
        .buttonStyle(.plain).padding(.horizontal, 12).padding(.vertical, 4)
        .foregroundStyle(MagpieTheme.textPrimary)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle().fill(MagpieTheme.borderSubtle).frame(height: 0.5)
        }
        .onChange(of: domain) { _, _ in MagpieHaptics.selection() }
        .animation(MagpieMotion.snappy(reduceMotion: reduceMotion), value: domain)
    }
}
