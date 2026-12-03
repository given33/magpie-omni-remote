import CryptoKit
import DSHCore
import XCTest
@testable import MagpieOmni

@MainActor final class DSHDomainTests: XCTestCase {
    private let pin = Fingerprint.encode(Array(0..<32))
    private let session = "session-fixture"

    private func offer(_ id: String) throws -> PairingOffer {
        try PairingOffer(link: "dshmobile://pair?v=1&id=\(id)&fp=\(pin)&c=\(String(repeating: "a", count: 24))&h=fixture.invalid:443")
    }
    private func device(_ id: String) throws -> PairedDesktop {
        let data = try JSON.object(["desktop": .object(["id": .string(id), "name": .string(id)]), "token": .string(String(repeating: "b", count: 43))]).encoded()
        return try PairedDesktop(offer: offer(id), response: JSONDecoder().decode(PairResponse.self, from: data))
    }
    private func status(_ state: String, session id: String = "session-fixture", role: String = "cloud") throws -> RelayStatus {
        let value: JSON = .object(["protocol": .number(1), "role": .string(role), "state": .string(state), "activeSession": .string(id), "autoFailover": .bool(true), "capabilities": .array([.string("failover-v1")])])
        return try JSONDecoder().decode(RelayStatus.self, from: value.encoded())
    }

    func testPairingValidatesAuthorityExpiryAndSafetyCode() throws {
        let value = try offer("desktop-fixture")
        XCTAssertEqual(value.safetyCode, "0001 0203 0405 0607")
        XCTAssertEqual(try PairingOffer(link: value.link), value)
        for bad in [value.link + "&fp=" + pin, value.link + "&e=nan", value.link.replacingOccurrences(of: "//pair?", with: "//user@pair?")] {
            XCTAssertThrowsError(try PairingOffer(link: bad))
        }
        XCTAssertThrowsError(try PairingOffer(link: value.link.replacingOccurrences(of: pin, with: "short")))
        XCTAssertTrue(try PairingOffer(link: value.link + "&e=1").isExpired())
        XCTAssertNil(DSHCore.Endpoint("[ff:::]:443"))
    }
    func testSPKIAndFamilyGrantBindDestinationToAuthenticatedOwner() throws {
        let point = [UInt8(4)] + Array(repeating: UInt8(3), count: 64)
        let bytes = try XCTUnwrap(Fingerprint.p256SPKI(rawPoint: point))
        XCTAssertEqual(bytes, Fingerprint.p256SPKIHeader + point)
        XCTAssertNotEqual(SHA256.hash(data: Data(bytes)), SHA256.hash(data: Data(point)))
        XCTAssertNil(Fingerprint.p256SPKI(rawPoint: Array(point.dropFirst())))
        var wire: [String: JSON] = ["familyID": .string("desk-fixture"), "desktop": .object(["id": .string("cloud-fixture"), "name": .string("Fixture")]), "endpoint": .string("cloud.invalid:443"), "fingerprint": .string(pin), "token": .string(String(repeating: "x", count: 43))]
        func decode() throws -> FamilyGrant { try JSONDecoder().decode(FamilyGrant.self, from: JSON.object(wire).encoded()) }
        XCTAssertEqual(try decode().destination(for: "desk-fixture").fingerprint, pin)
        XCTAssertThrowsError(try decode().destination(for: "wrong-family"))
        wire["endpoint"] = .string("localhost:443"); XCTAssertThrowsError(try decode().destination(for: "desk-fixture"))
    }
    func testFailoverRequiresMatchingSessionRoleAndState() throws {
        XCTAssertTrue(try status("accepted").supportsFailover(to: "cloud"))
        XCTAssertTrue(try status("auto-taking-over").canFollow(session, role: "cloud", running: true))
        XCTAssertFalse(try status("running", session: "other").canFollow(session, role: "cloud", running: true))
        XCTAssertFalse(try status("running", role: "desktop").canFollow(session, role: "cloud", running: true))
        XCTAssertFalse(try status("idle").canFollow(session, role: "cloud", running: true))
        XCTAssertTrue(try status("idle").canFollow(session, role: "cloud", running: false))
        XCTAssertFalse(try status("fenced").canFollow(session, role: "cloud", running: false))
        XCTAssertEqual(RelayClaimStep.afterRequest("yielded"), .awaitReceipt)
        XCTAssertEqual(RelayClaimStep.afterRequest("accepted"), .verifySession)
        XCTAssertEqual(RelayClaimStep.afterRequest("failed"), .rejected)
    }
    func testTranscriptToolClosesAtMatchingResultAndDeduplicatesSequence() throws {
        var transcript = Transcript()
        func event(_ seq: Int, _ type: String, _ fields: [String: JSON]) -> JSON {
            .object(["type": .string("event"), "event": .object(["seq": .number(Double(seq)), "type": .string(type), "data": .object(fields)])])
        }
        let call = event(1, "tool/call", ["callId": .string("tool-fixture"), "name": .string("read")])
        transcript.receive(call); transcript.receive(call)
        func toolState() -> ToolState? {
            for turn in ConversationBuilder.build(transcript) { for case .group(let group) in turn.elements {
                for case .tool(let tool) in group.items where tool.id == "tool-fixture" { return tool.state }
            } }; return nil
        }
        XCTAssertEqual(transcript.events.count, 1); XCTAssertEqual(toolState(), .running)
        transcript.receive(event(2, "tool/result", ["message": .object(["toolCallId": .string("tool-fixture"), "error": .object(["code": .string("interrupted")])])]))
        XCTAssertEqual(toolState(), .stopped)
    }
    func testFleetUsesDSHInventoryAndRequiresTwoOfflineSamples() async throws {
        let suite = UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try DSHDomainStore(defaults: defaults, devices: [device("desktop-fixture"), device("cloud-fixture")], familyOwners: ["cloud-fixture": "desktop-fixture"])
        let adapter = DSHFleetAdapter(store: store), fleet = UnifiedFleetStore(defaults: defaults)
        fleet.replaceNodes(store.fleetNodes)
        XCTAssertEqual(fleet.nodes.map(\.service), [.dsh, .dsh]); XCTAssertEqual(fleet.nodes.map(\.role), [.desktop, .cloud])
        XCTAssertEqual(fleet.nodes[0].familyID, fleet.nodes[1].familyID); XCTAssertNil(fleet.nodes[1].pinnedFingerprint)
        var active = fleet.nodes[0], cloud = fleet.nodes[1]; active.health = .offline; cloud.health = .online
        let policy = HandoffPolicy(automatic: true, preferLAN: false)
        XCTAssertNil(policy.candidate(for: active, among: [cloud], misses: 1, onLAN: false, manualOverride: false))
        XCTAssertEqual(policy.candidate(for: active, among: [cloud], misses: 2, onLAN: false, manualOverride: false)?.id, cloud.id)
        let unknown = FleetNode(id: UUID(), name: "fixture", role: .desktop, service: .dsh, endpoints: [], familyID: nil, pinnedFingerprint: nil)
        fleet.replaceNodes([unknown]); await fleet.refresh(using: adapter); XCTAssertEqual(fleet.nodes[0].health, .degraded)
        await fleet.select(unknown, using: adapter); XCTAssertEqual(fleet.state, .failed(unknown.id))
    }
}
