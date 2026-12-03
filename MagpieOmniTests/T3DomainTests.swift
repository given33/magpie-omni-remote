import Foundation
import T3MobileCore
import XCTest
@testable import MagpieOmni

final class T3DomainTests: XCTestCase {
    func testPairLinksPinAndIdentity() throws {
        let pin = "XNJS-wzokyQ2-vjM0QQJgbie5K1rn-niorfnGqyyfNM"
        let url = "t3mobile://pair?v=1&id=desk&name=Desk&role=local&hosts=host.invalid&pin=" + pin + "&code=" + String(repeating: "a", count: 24)
        let pair = try PairLink(url)
        XCTAssertEqual(pair.safetyCode, "5CD2 52FB 0CE8 9324")
        XCTAssertEqual(pair.endpoints.first?.origin.scheme, "https")
        XCTAssertThrowsError(try PairLink(url + "&role=cloud"))
        XCTAssertThrowsError(try T3MobileCore.Endpoint("http://host.invalid"))
        XCTAssertNil(Fingerprint.spki(rawPoint: Data(repeating: 0, count: 65)))
        XCTAssertNil(Fingerprint.certificatePin(Data([0x30, 0])))
    }
    func testEffectRPCBatchCorrelationAndControlFrames() throws {
        let frame = T3RPCFrame(.Request, id: "7", method: .orchestrationSubscribeThread, payload: ["threadId": "a"])
        let encoded = try JSONEncoder().encode(frame)
        XCTAssertEqual(try T3RPCFrame.frames(encoded), [frame]); XCTAssertEqual(frame.headers, [])
        let data = Data(#"[{"_tag":"Chunk","requestId":"7","values":[{"kind":"synchronized"}]},{"_tag":"Exit","requestId":9,"exit":{"_tag":"Success","value":42}},{"_tag":"Pong"}]"#.utf8)
        let frames = try T3RPCFrame.frames(data)
        XCTAssertEqual(frames.map(\.requestId), ["7", "9", nil]); XCTAssertEqual(frames[0].values?.first?["kind"], "synchronized")
        XCTAssertEqual(frames[1].exit?.value, .integer(42)); XCTAssertEqual(frames[2]._tag, .Pong)
        for kind in [T3RPCFrame.Kind.Ack, .Interrupt, .Ping, .Eof] {
            let f = T3RPCFrame(kind, requestId: kind == .Interrupt || kind == .Ack ? "7" : nil)
            XCTAssertEqual(try T3RPCFrame.frames(JSONEncoder().encode(f)), [f])
        }
        XCTAssertThrowsError(try T3RPCFrame.frames(Data(#"{"_tag":"Exit","requestId":{}}"#.utf8)))
    }
    func testMethodCapabilitiesAndClaimRoutes() {
        for m in T3Method.allCases {
            XCTAssertTrue(m.permitted(actions: true, terminal: true))
            XCTAssertEqual(m.permitted(actions: false, terminal: true), m.permitted(actions: false, terminal: false))
        }
        XCTAssertTrue(T3Method.orchestrationSubscribeThread.permitted(actions: false, terminal: false))
        XCTAssertFalse(T3Method.attachmentsCreateUploadUrl.permitted(actions: false, terminal: false))
        XCTAssertTrue(T3Method.orchestrationDispatchCommand.permitted(actions: true, terminal: false))
        XCTAssertFalse(T3Method.terminalOpen.permitted(actions: true, terminal: false))
        XCTAssertNil(T3Method(rawValue: "projects.readFile"))
        XCTAssertEqual(Wire.handoffRoute("/env/thread-a", environment: "env"), "/env/thread-a")
        for path in ["//host.invalid/path", "/elsewhere/thread-a", "/env/%2Fsecret", "/relay-inbox/x/y", "/env/a?x"] {
            XCTAssertNil(Wire.handoffRoute(path, environment: "env"))
        }
    }
    func testProbeRankingAndConfirmedLoss() throws {
        let local = Probe(endpoint: try T3MobileCore.Endpoint("localhost"), latencyMs: 50, upstreamOk: true)
        let cloud = Probe(endpoint: try T3MobileCore.Endpoint("cloud.invalid"), latencyMs: 1, upstreamOk: true)
        let down = Probe(endpoint: local.endpoint, latencyMs: 0, upstreamOk: false)
        XCTAssertEqual(Probe.preferred([down, cloud, local])?.endpoint, local.endpoint)
        var policy = FailoverPolicy()
        func round(_ lost: Bool, _ now: Double) -> Bool {
            policy.shouldSwitch(autoFailoverEnabled: true, current: nil, peer: cloud, sameFamily: true, confirmedLoss: lost, now: now)
        }
        XCTAssertFalse(round(true, 1)); XCTAssertFalse(round(false, 2)); XCTAssertFalse(round(true, 3)); XCTAssertTrue(round(true, 4))
        policy.switched(at: 4); XCTAssertFalse(round(true, 5)); XCTAssertFalse(round(true, 6)); XCTAssertTrue(round(true, 34))
    }
    @MainActor func testUnifiedFleetOnlyFollowsVerifiedReadyPeerAfterTwoRounds() async throws {
        let domain = "T3DomainTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain)); defer { defaults.removePersistentDomain(forName: domain) }
        let pin = Fingerprint.encode(Data(repeating: 9, count: 32)), token = String(repeating: "x", count: 43)
        func fixture(_ role: HostRole, _ peer: HostRole) throws -> (PairedHost, SyncResponse) {
            let host: T3Value = ["id": .string(role.rawValue), "role": .string(role.rawValue), "name": .string(role.rawValue)]
            let route: T3Value = ["familyId": "family", "role": .string(role.rawValue), "peer": ["id": .string(peer.rawValue), "role": .string(peer.rawValue), "name": "Peer", "displayName": "Peer", "hosts": ["peer.invalid"], "fingerprint": .string(pin)]]
            let relay: T3Value = ["enabled": .bool(true), "role": .string(role.rawValue), "peerRole": .string(peer.rawValue), "leaseState": "idle", "syncedWorkspaces": [], "conflicts": .integer(0)]
            let sync: T3Value = ["host": host, "family": route, "actions": .bool(true), "terminal": .bool(false), "ok": .bool(true), "upstreamOk": .bool(true), "environmentId": "env", "serverTimeMs": .integer(0), "relay": relay]
            let node = PairedHost(host: try host.decode(HostIdentity.self), hosts: ["peer.invalid"], fingerprint: pin, deviceId: "device", token: token, family: try route.decode(FamilyRoute.self))
            return (node, try sync.decode(SyncResponse.self))
        }
        let (desk, _) = try fixture(.local, .cloud), (cloud, sync) = try fixture(.cloud, .local)
        let endpoint = try T3MobileCore.Endpoint("peer.invalid")
        let store = T3DomainStore(defaults: defaults, loadPairs: { [desk] }, loadGrants: { [desk.host.id: cloud] }) { node in
            node.host.role == .local ? T3Health(probe: nil, sync: nil, lost: true) : T3Health(probe: Probe(endpoint: endpoint, latencyMs: 5, upstreamOk: true), sync: sync, lost: false)
        }
        store.automatic = true
        let fleet = UnifiedFleetStore(defaults: defaults), adapter = T3FleetAdapter(store: store, automatic: true)
        fleet.replaceNodes(store.fleetNodes); await fleet.refresh(using: adapter)
        XCTAssertNil(store.automaticTarget()); await fleet.refresh(using: adapter)
        let destination = try XCTUnwrap(store.automaticTarget()); XCTAssertEqual(destination.role, .cloud)
        await fleet.select(destination, using: adapter, manual: false)
        XCTAssertEqual(fleet.state, .active(destination.id)); XCTAssertEqual(store.activeID, destination.id); XCTAssertNil(store.selection)
    }
}
