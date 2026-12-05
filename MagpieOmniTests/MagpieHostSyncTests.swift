import Foundation
import SwiftData
import T3MobileCore
import XCTest
@testable import MagpieOmni

private actor MagpieSyncFixture {
    enum Reply: Sendable { case config(MagpieHostConfiguration), missing, failure, readOnly }
    let replies: [String: Reply]
    private(set) var calls = 0
    init(_ replies: [String: Reply]) { self.replies = replies }
    func fetch(_ node: PairedHost) throws -> MagpieHostConfiguration? {
        calls += 1
        switch replies[node.host.id] {
        case let .config(value): return value
        case .missing: throw T3LinkError.status(404)
        case .readOnly: return nil
        default: throw T3LinkError.status(503)
        }
    }
}

@MainActor final class MagpieHostSyncTests: XCTestCase {
    private func config(_ role: String = "desktop", url: String = "https://desk.invalid/") -> MagpieHostConfiguration {
        .init(version: 1, role: role, name: role, url: url, webKey: String(repeating: "x", count: 24))
    }
    private func node(_ id: String) -> PairedHost {
        .init(host: .init(id: id, name: id, role: id == "cloud" ? .cloud : .local),
              hosts: [id + ".invalid"], fingerprint: Fingerprint.encode(Data(repeating: 4, count: 32)),
              deviceId: "phone", token: String(repeating: "a", count: 43), family: nil)
    }
    private func container() throws -> ModelContainer {
        try ModelContainer(for: Connection.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }
    func testNormalizedUpsertStoresKeySeparatelyPairsFamilyAndPreservesUserConnections() throws {
        let store = try container(), context = store.mainContext
        let user = Connection(name: "Custom", urlString: "https://custom.invalid/", sortOrder: 8)
        context.insert(user); try context.save()
        var keys: [String: String] = [:]
        let sync = MagpieHostSync(fetch: { _ in nil }, saveKey: { keys[$1] = $0; return true },
                                  readKey: { keys[$0] }, deleteKey: { keys.removeValue(forKey: $0) })
        let desktop = try sync.upsert(config(url: "https://DESK.invalid:443"), context: context)
        XCTAssertEqual(desktop.urlString, "https://desk.invalid/")
        XCTAssertEqual(desktop.sortOrder, 9)
        XCTAssertEqual(keys[desktop.id.uuidString], String(repeating: "x", count: 24))
        let repeated = try sync.upsert(config(url: "https://desk.invalid/"), context: context)
        XCTAssertEqual(repeated.id, desktop.id)
        let cloud = try sync.upsert(config("cloud", url: "https://cloud.invalid/omni-magpie/"), context: context)
        XCTAssertEqual(cloud.sortOrder, 10)
        XCTAssertNotNil(desktop.familyID); XCTAssertEqual(desktop.familyID, cloud.familyID)
        XCTAssertEqual(desktop.fleetRole, "desktop"); XCTAssertEqual(cloud.fleetRole, "cloud")
        XCTAssertNil(user.familyID); XCTAssertNil(user.fleetRole)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Connection>()), 3)
    }
    func testKeychainFailureAndInvalidPayloadLeaveConnectionsUntouched() throws {
        let store = try container(), context = store.mainContext
        let existing = Connection(name: "User", urlString: "https://desk.invalid/", sortOrder: 2)
        context.insert(existing); try context.save()
        let sync = MagpieHostSync(fetch: { _ in nil }, saveKey: { _, _ in false }, readKey: { _ in nil })
        XCTAssertThrowsError(try sync.upsert(config(), context: context))
        XCTAssertEqual(existing.name, "User"); XCTAssertNil(existing.fleetRole)
        XCTAssertThrowsError(try sync.upsert(config(url: "https://new.invalid/"), context: context))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Connection>()), 1)
        for raw in ["http://desk.invalid/", "https://desk.invalid/?k=placeholder", "https://desk.invalid/#key"] {
            XCTAssertThrowsError(try sync.upsert(config(url: raw), context: context))
        }
        XCTAssertThrowsError(try sync.upsert(config("unknown"), context: context))
    }
    func testMissingAndReadOnlyAreSilentErrorsAreNonblockingAndManualBypassesThrottle() async throws {
        let store = try container(), context = store.mainContext
        let suite = "MagpieHostSyncTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = MagpieSyncFixture(["missing": .missing, "readonly": .readOnly, "broken": .failure])
        var instant = Date(timeIntervalSince1970: 100_000)
        let sync = MagpieHostSync(defaults: defaults, fetch: { try await fixture.fetch($0) },
                                  saveKey: { _, _ in true }, readKey: { _ in nil }, now: { instant })
        await sync.synchronize(nodes: [node("missing"), node("readonly")], context: context,
                               activeID: { nil }, activate: { _ in XCTFail("No connection to activate"); return false })
        XCTAssertNil(sync.notice)
        await sync.synchronize(nodes: [node("broken")], context: context, activeID: { nil }, activate: { _ in false })
        XCTAssertNotNil(sync.notice)
        let firstCount = await fixture.calls; XCTAssertEqual(firstCount, 3)
        await sync.synchronize(nodes: [node("missing")], context: context, activeID: { nil }, activate: { _ in false })
        let throttledCount = await fixture.calls; XCTAssertEqual(throttledCount, 3)
        await sync.synchronize(nodes: [node("missing")], context: context, manual: true, activeID: { nil }, activate: { _ in false })
        let manualCount = await fixture.calls; XCTAssertEqual(manualCount, 4)
        instant += 6 * 3600
        await sync.synchronize(nodes: [node("missing")], context: context, activeID: { nil }, activate: { _ in false })
        let refreshedCount = await fixture.calls; XCTAssertEqual(refreshedCount, 5)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Connection>()), 0)
    }
    func testActivationPrefersReachableDesktopFallsBackToCloudAndHonorsActiveConnection() async throws {
        let suite = "MagpieHostSyncTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = MagpieSyncFixture(["desk": .config(config()), "cloud": .config(config("cloud", url: "https://cloud.invalid/"))])
        let sync = MagpieHostSync(defaults: defaults, fetch: { try await fixture.fetch($0) }, saveKey: { _, _ in true }, readKey: { _ in nil })
        let store = try container(), context = store.mainContext
        var attempts: [String] = []
        await sync.synchronize(nodes: [node("cloud"), node("desk")], context: context, activeID: { nil }, activate: {
            attempts.append($0.fleetRole ?? ""); return $0.fleetRole == "cloud"
        })
        XCTAssertEqual(attempts, ["desktop", "cloud"])
        let connections = try context.fetch(FetchDescriptor<Connection>())
        XCTAssertEqual(connections.count, 2)
        XCTAssertNotNil(connections.first?.familyID)
        XCTAssertEqual(connections.first?.familyID, connections.last?.familyID)
        attempts = []
        await sync.synchronize(nodes: [node("desk")], context: context, manual: true, activeID: { nil }, activate: {
            attempts.append($0.fleetRole ?? ""); return true
        })
        XCTAssertEqual(attempts, ["desktop"])
        await sync.synchronize(nodes: [node("desk")], context: context, manual: true, activeID: { UUID() }, activate: { _ in
            XCTFail("Existing user selection must remain active"); return false
        })
    }
}
