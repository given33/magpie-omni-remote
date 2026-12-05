import Foundation
import XCTest
@testable import MagpieOmni

@MainActor final class RelayDefaultsTests: XCTestCase {
    func testFreshInstallEnablesAllRelayDefaults() throws {
        let suite = "RelayDefaultsTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fleet = UnifiedFleetStore(defaults: defaults)
        let t3 = T3DomainStore(defaults: defaults, loadPairs: { [] }, loadGrants: { [:] })
        let dsh = DSHDomainStore(defaults: defaults, devices: [], familyOwners: [:])
        XCTAssertTrue(HandoffPolicy().automatic)
        XCTAssertTrue(fleet.policy.automatic); XCTAssertTrue(fleet.policy.preferLAN)
        XCTAssertTrue(t3.automatic); XCTAssertTrue(dsh.automatic)
        XCTAssertTrue(defaults.bool(forKey: RelayDefaults.migrationKey))
    }
    func testMigrationOverridesOldValuesOnceThenPersistsUserChoices() throws {
        let suite = "RelayDefaultsTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(HandoffPolicy(automatic: false, preferLAN: false)), forKey: "omni.fleet.policy")
        defaults.set(false, forKey: "t3.automatic"); defaults.set(false, forKey: "dsh.automatic")
        // DSH may initialize before the other domains; the migration covers every domain together.
        let dsh = DSHDomainStore(defaults: defaults, devices: [], familyOwners: [:])
        let fleet = UnifiedFleetStore(defaults: defaults)
        let t3 = T3DomainStore(defaults: defaults, loadPairs: { [] }, loadGrants: { [:] })
        XCTAssertTrue(fleet.policy.automatic); XCTAssertTrue(fleet.policy.preferLAN)
        XCTAssertTrue(t3.automatic); XCTAssertTrue(dsh.automatic)
        fleet.policy.automatic = false; fleet.policy.preferLAN = false
        t3.automatic = false; dsh.automatic = false
        RelayDefaults.migrate(in: defaults)
        let restored = UnifiedFleetStore(defaults: defaults)
        XCTAssertFalse(restored.policy.automatic); XCTAssertFalse(restored.policy.preferLAN)
        XCTAssertFalse(T3DomainStore(defaults: defaults, loadPairs: { [] }, loadGrants: { [:] }).automatic)
        XCTAssertFalse(DSHDomainStore(defaults: defaults, devices: [], familyOwners: [:]).automatic)
    }
}
