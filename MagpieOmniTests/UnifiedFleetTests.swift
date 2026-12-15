import SwiftUI
import UIKit
import XCTest
@testable import MagpieOmni

@MainActor
final class UnifiedFleetTests: XCTestCase {
    private let family = UUID()

    private func node(_ role: FleetNode.Role, _ health: FleetNode.Health,
                      family: UUID?, service: OmniDomain = .magpie) -> FleetNode {
        FleetNode(id: UUID(), name: role.rawValue, role: role, service: service,
                  endpoints: [], familyID: family, pinnedFingerprint: nil, health: health)
    }

    func testLossRequiresTwoMissesAndHealthyPeerInSameFamilyAndService() {
        let policy = HandoffPolicy(automatic: true, preferLAN: false)
        let active = node(.desktop, .offline, family: family)
        let peer = node(.cloud, .online, family: family)
        let candidates = [node(.cloud, .online, family: UUID()), node(.cloud, .online, family: family, service: .dsh),
                          node(.cloud, .degraded, family: family), peer]
        func target(_ current: FleetNode, misses: Int) -> UUID? {
            policy.candidate(for: current, among: candidates, misses: misses, onLAN: false, manualOverride: true)?.id
        }
        XCTAssertNil(target(active, misses: 1))
        XCTAssertEqual(target(active, misses: 2), peer.id)
        XCTAssertNil(target(node(.desktop, .degraded, family: family), misses: 2))
        XCTAssertNil(target(node(.desktop, .offline, family: nil), misses: 2))
        XCTAssertNil(HandoffPolicy(automatic: false).candidate(for: active, among: candidates, misses: 2, onLAN: false, manualOverride: false))
    }

    func testLANPreferenceHonorsManualSelectionAndNetworkRoute() {
        let policy = HandoffPolicy(automatic: true, preferLAN: true)
        let cloud = node(.cloud, .online, family: family)
        let desk = node(.desktop, .online, family: family)
        XCTAssertEqual(policy.candidate(for: cloud, among: [desk], misses: 0, onLAN: true, manualOverride: false)?.id, desk.id)
        XCTAssertNil(policy.candidate(for: cloud, among: [desk], misses: 0, onLAN: true, manualOverride: true))
        XCTAssertNil(policy.candidate(for: cloud, among: [desk], misses: 0, onLAN: false, manualOverride: false))
    }

    func testOnlyCredentialFreeBaseURLsEnterInventory() {
        XCTAssertTrue(FleetNode.permits(URL(string: "https://magpie.example.invalid:3426")!))
        var userInfo = URLComponents(string: "https://magpie.example.invalid")!
        userInfo.user = "test-user"
        XCTAssertFalse(FleetNode.permits(userInfo.url!))
        for raw in ["file:///tmp", "https://magpie.example.invalid/?k=test-web-key-placeholder"] {
            XCTAssertFalse(FleetNode.permits(URL(string: raw)!))
        }
    }

    @MainActor private final class FakeSwitch: FleetSwitchAdapter {
        nonisolated let domain: OmniDomain
        var activeNodeID: UUID?
        let health: FleetNode.Health
        var activations = 0
        init(_ node: FleetNode, health: FleetNode.Health) {
            domain = node.service; activeNodeID = node.id; self.health = health
        }
        func probe(_ node: FleetNode) async -> ProbeResult { .init(health: health, latencyMs: 12) }
        func activate(_ node: FleetNode) async -> Bool { activations += 1; activeNodeID = node.id; return true }
    }

    private func runSwitch(dshHealth: FleetNode.Health, expected: GlobalSwitchReport.Outcome) async {
        let fleet = UnifiedFleetStore()
        let desktops = OmniDomain.allCases.map { node(.desktop, .online, family: family, service: $0) }
        let clouds = OmniDomain.allCases.map { node(.cloud, .probing, family: family, service: $0) }
        let adapters = desktops.map { FakeSwitch($0, health: $0.service == .dsh ? dshHealth : .online) }
        fleet.replaceNodes(desktops + clouds)
        let report = await fleet.switchAll(to: .cloud, adapters: adapters)
        XCTAssertEqual(report.results, [.magpie: .switched, .dsh: expected, .t3code: .switched])
        for (i, adapter) in adapters.enumerated() {
            let switched = report.results[adapter.domain] == .switched
            XCTAssertEqual(adapter.activations, switched ? 1 : 0)
            XCTAssertEqual(adapter.activeNodeID, switched ? clouds[i].id : desktops[i].id)
        }
        let repeated = await fleet.switchAll(to: .cloud, adapters: adapters)
        XCTAssertEqual(repeated.results[.magpie], .alreadyActive)
        XCTAssertEqual(adapters[0].activations, 1)
    }
    func testGlobalHealthy() async { await runSwitch(dshHealth: .online, expected: .switched) }
    func testGlobalOfflineIsIsolated() async { await runSwitch(dshHealth: .offline, expected: .skippedOffline) }
    func testGlobalDegradedIsIsolated() async { await runSwitch(dshHealth: .degraded, expected: .skippedDegraded) }

    func testGlobalAmbiguityAndUnrelatedFamilyDoNotActivate() async {
        let fleet = UnifiedFleetStore()
        let active = node(.desktop, .online, family: family)
        let adapter = FakeSwitch(active, health: .online)
        let first = node(.cloud, .online, family: family)
        for peers in [[node(.cloud, .online, family: UUID())], [first, node(.cloud, .online, family: family)]] {
            fleet.replaceNodes([active] + peers)
            let report = await fleet.switchAll(to: .cloud, adapters: [adapter])
            guard case .failed? = report.results[.magpie] else { return XCTFail("Expected family conflict") }
            XCTAssertEqual(adapter.activeNodeID, active.id)
            XCTAssertEqual(adapter.activations, 0)
        }
    }

    func testTopologyUsesSelectedNodesAndUniqueHealthyFamilyPeers() {
        let desktops = OmniDomain.allCases.map { node(.desktop, .online, family: family, service: $0) }
        let ids = Dictionary(desktops.map { ($0.service, $0.id) }, uniquingKeysWith: { _, latest in latest })
        XCTAssertEqual(ids.count, desktops.count)
        let peers = [node(.cloud, .online, family: family), node(.cloud, .degraded, family: family, service: .dsh),
                     node(.cloud, .online, family: UUID(), service: .t3code)]
        let summary = OmniTopologySummary(nodes: desktops + peers, activeIDs: ids)
        XCTAssertTrue(summary.allOnline); XCTAssertEqual(summary.readyDomains, [.magpie]); XCTAssertEqual(summary.mode, .desktopPreferred)
        let missing = OmniTopologySummary(nodes: peers, activeIDs: ids)
        XCTAssertFalse(missing.allOnline); XCTAssertEqual(missing.mode, .custom)
    }

    func testProductionCompactShellBuildsWithAllDestinationsReachable() {
        let host = UIHostingController(rootView: MainTabView().environment(AppModel()).environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] })).environment(UnifiedFleetStore()).environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:])).environment(MagpieHostSync()).environment(\.horizontalSizeClass, .compact))
        host.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        host.view.layoutIfNeeded()
        XCTAssertEqual(Set(MorePage.allCases.map(\.rawValue)), Set(AppPage.allCases.filter { $0 != .more }.map(\.rawValue)))
    }
}
