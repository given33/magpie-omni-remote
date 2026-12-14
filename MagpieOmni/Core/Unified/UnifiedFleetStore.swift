import Foundation
import Observation

struct HandoffPolicy: Codable, Equatable {
    var automatic = true
    var preferLAN = true

    enum State: Equatable {
        case idle, switching(UUID), active(UUID), failed(UUID)
    }

    func candidate(for active: FleetNode, among nodes: [FleetNode], misses: Int,
                   onLAN: Bool, manualOverride: Bool) -> FleetNode? {
        guard automatic, let family = active.familyID else { return nil }
        let peers = nodes.filter {
            $0.id != active.id && $0.familyID == family && $0.service == active.service && $0.health == .online
        }
        if active.health == .offline && misses >= 2 { return peers.first }
        if active.health == .online && active.role == .cloud && preferLAN && onLAN && !manualOverride {
            return peers.first { $0.role == .desktop }
        }
        return nil
    }
}

/// Force the four relay defaults once; subsequent user choices are retained.
enum RelayDefaults {
    static let migrationKey = "omni.relayDefaults.migrated.v1"
    static func migrate(in defaults: UserDefaults) {
        guard !defaults.bool(forKey: migrationKey) else { return }
        var policy = defaults.data(forKey: "omni.fleet.policy")
            .flatMap { try? JSONDecoder().decode(HandoffPolicy.self, from: $0) } ?? .init()
        policy.automatic = true
        policy.preferLAN = true
        defaults.set(try? JSONEncoder().encode(policy), forKey: "omni.fleet.policy")
        defaults.set(true, forKey: "t3.automatic")
        defaults.set(true, forKey: "dsh.automatic")
        defaults.set(true, forKey: migrationKey)
    }
}

enum FleetTargetMode { case desktopPreferred, cloudPreferred, custom }

struct GlobalSwitchReport {
    enum Outcome: Equatable {
        case switched, alreadyActive, skippedOffline, skippedDegraded, failed(String)
        var label: String {
            switch self {
            case .switched: "已切换"
            case .alreadyActive: "已在目标节点"
            case .skippedOffline: "目标离线，已跳过"
            case .skippedDegraded: "目标健康检查未通过"
            case .failed(let reason): reason
            }
        }
    }
    let role: FleetNode.Role
    var results: [OmniDomain: Outcome] = [:]
}

struct OmniTopologySummary {
    let active: [OmniDomain: FleetNode]
    let readyDomains: Set<OmniDomain>
    var allOnline: Bool { OmniDomain.allCases.allSatisfy { active[$0]?.health == .online } }
    var mode: FleetTargetMode {
        guard active.count == OmniDomain.allCases.count else { return .custom }
        if active.values.allSatisfy({ $0.role == .desktop }) { return .desktopPreferred }
        if active.values.allSatisfy({ $0.role == .cloud }) { return .cloudPreferred }
        return .custom
    }
    init(nodes: [FleetNode], activeIDs: [OmniDomain: UUID]) {
        let current = nodes.filter { activeIDs[$0.service] == $0.id }
        active = Dictionary(current.map { ($0.service, $0) }, uniquingKeysWith: { _, latest in latest })
        readyDomains = Set(current.filter { source in
            guard let family = source.familyID else { return false }
            let peers = nodes.filter { $0.service == source.service && $0.familyID == family && $0.role != source.role }
            return peers.count == 1 && peers[0].health == .online
        }.map(\.service))
    }
}

protocol FleetSwitchAdapter: OmniServiceAdapter {
    @MainActor var activeNodeID: UUID? { get }
    @MainActor func preflight(_ node: FleetNode) async -> ProbeResult
}
extension FleetSwitchAdapter {
    @MainActor func preflight(_ node: FleetNode) async -> ProbeResult { await probe(node) }
}
extension MagpieFleetAdapter: FleetSwitchAdapter { @MainActor var activeNodeID: UUID? { app.activeID } }
extension DSHFleetAdapter: FleetSwitchAdapter { @MainActor var activeNodeID: UUID? { store.activeID } }
extension T3FleetAdapter: FleetSwitchAdapter {
    @MainActor var activeNodeID: UUID? { store.activeID }
    @MainActor func preflight(_ node: FleetNode) async -> ProbeResult {
        let result = await probe(node)
        guard let host = store.nodes.first(where: { T3DomainStore.fleetID($0.host.id) == node.id }),
              let sync = store.health[host.host.id]?.sync else { return result }
        let degraded = ProbeResult(health: .degraded, latencyMs: result.latencyMs)
        if store.pairs.contains(host), sync.upstreamOk { return result }
        guard sync.upstreamOk, (sync.relay?.conflicts ?? 0) == 0,
              sync.relay?.leaseState != "fenced" else { return degraded }
        if let source = store.active, source.host.id != host.host.id {
            guard store.reciprocal(host, sync) else { return degraded }
            if store.selection != nil {
                guard let relay = sync.relay, relay.enabled, relay.role == host.host.role,
                      relay.peerRole == source.host.role else { return degraded }
            }
        }
        return result
    }
}

@Observable @MainActor
final class UnifiedFleetStore {
    private(set) var nodes: [FleetNode] = []
    private(set) var state: HandoffPolicy.State = .idle
    var policy: HandoffPolicy {
        didSet { defaults.set(try? JSONEncoder().encode(policy), forKey: Self.policyKey) }
    }
    private(set) var switchingDomain: OmniDomain?
    private(set) var lastReport: GlobalSwitchReport?
    private let defaults: UserDefaults
    private static let policyKey = "omni.fleet.policy"
    private var misses: [UUID: Int] = [:]
    private var manualIDs: [OmniDomain: UUID] = [:]
    private var revision = UUID()
    private var operation = UUID()

    init(defaults: UserDefaults = .standard) {
        RelayDefaults.migrate(in: defaults)
        self.defaults = defaults
        policy = defaults.data(forKey: Self.policyKey).flatMap { try? JSONDecoder().decode(HandoffPolicy.self, from: $0) } ?? .init()
    }

    func replaceNodes(_ inventory: [FleetNode]) {
        revision = UUID()
        nodes = inventory
        misses.removeAll()
    }

    func refresh(using adapter: any OmniServiceAdapter) async {
        let revision = self.revision
        let snapshot = nodes.filter { $0.service == adapter.domain }
        await withTaskGroup(of: (UUID, ProbeResult).self) { group in
            for node in snapshot { group.addTask { (node.id, await adapter.probe(node)) } }
            for await (id, result) in group {
                guard !Task.isCancelled, self.revision == revision,
                      let i = nodes.firstIndex(where: { $0.id == id }) else { continue }
                nodes[i].health = result.health
                nodes[i].latencyMs = result.latencyMs
                misses[id] = result.health == .offline ? min(2, misses[id, default: 0] + 1) : 0
            }
        }
    }

    func switchAll(to role: FleetNode.Role, adapters: [any FleetSwitchAdapter]) async -> GlobalSwitchReport {
        var report = GlobalSwitchReport(role: role)
        if switchingDomain != nil || isSelecting {
            for domain in OmniDomain.allCases { report.results[domain] = .failed("另一项切换正在进行") }
            return report
        }
        defer { switchingDomain = nil }
        for domain in OmniDomain.allCases {
            switchingDomain = domain
            if let adapter = adapters.first(where: { $0.domain == domain }), !Task.isCancelled {
                report.results[domain] = await switchDomain(to: role, using: adapter)
            } else { report.results[domain] = .failed("操作取消或缺少适配器") }
            lastReport = report
        }
        return report
    }

    private var isSelecting: Bool { if case .switching = state { true } else { false } }

    private func switchDomain(to role: FleetNode.Role, using adapter: any FleetSwitchAdapter) async -> GlobalSwitchReport.Outcome {
        let id = adapter.activeNodeID, stamp = revision
        let inventory = nodes.filter { $0.service == adapter.domain }
        let source = inventory.first { $0.id == id }
        guard id == nil || source != nil else { return .failed("当前节点已变更") }
        var candidates = inventory.filter { node in
            guard node.role == role else { return false }
            guard let source else { return true }
            if source.role == role { return node.id == source.id }
            return source.familyID != nil && source.familyID == node.familyID
        }
        if candidates.isEmpty, adapter.domain == .t3code, source?.role != role {
            candidates = inventory.filter { $0.role == role }
        }
        guard candidates.count == 1, let target = candidates.first else {
            return .failed(candidates.isEmpty ? "没有匹配的目标节点" : "多个候选，请按域选择")
        }
        let probe = await adapter.preflight(target)
        guard !Task.isCancelled, revision == stamp, adapter.activeNodeID == id,
              let index = nodes.firstIndex(where: { $0.id == target.id }) else { return .failed("节点已变更或操作取消") }
        nodes[index].health = probe.health
        nodes[index].latencyMs = probe.latencyMs
        switch probe.health {
        case .offline: return .skippedOffline
        case .degraded, .probing: return .skippedDegraded
        case .online: break
        }
        if id == target.id {
            manualIDs[adapter.domain] = target.id
            return .alreadyActive
        }
        guard await adapter.activate(target) else { return .failed("接力未确认，请核对域内状态和回执") }
        manualIDs[adapter.domain] = target.id
        return .switched
    }

    func considerHandoff(from id: UUID?, onLAN: Bool, userSelected: UUID?, using adapter: any OmniServiceAdapter,
                         policyOverride: HandoffPolicy? = nil) async {
        guard switchingDomain == nil else { return }
        if case .switching = state { return }
        guard let active = nodes.first(where: { $0.id == id && $0.service == adapter.domain }),
              let next = (policyOverride ?? policy).candidate(for: active, among: nodes, misses: misses[active.id, default: 0],
                                          onLAN: onLAN, manualOverride: manualIDs[adapter.domain] == active.id || userSelected == active.id) else { return }
        await select(next, using: adapter, manual: false)
    }

    func select(_ node: FleetNode, using adapter: any OmniServiceAdapter, manual: Bool = true) async {
        guard switchingDomain == nil, node.service == adapter.domain, nodes.contains(where: { $0.id == node.id }) else { return }
        let token = UUID()
        operation = token
        state = .switching(node.id)
        let ok = await adapter.activate(node)
        guard operation == token else { return }
        if ok { manualIDs[adapter.domain] = manual ? node.id : nil }
        state = ok ? .active(node.id) : .failed(node.id)
    }
}
