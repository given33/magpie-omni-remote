import Foundation
import XCTest
@testable import MagpieOmni

@MainActor final class RelayDefaultsTests: XCTestCase {
    func testFreshInstallUsesManualSelectionWithoutWritingRelayPreferences() throws {
        let suite = "RelayDefaultsTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fleet = UnifiedFleetStore(defaults: defaults)
        let t3 = T3DomainStore(defaults: defaults, loadPairs: { [] }, loadGrants: { [:] })
        let dsh = DSHDomainStore(defaults: defaults, devices: [], familyOwners: [:])
        XCTAssertFalse(HandoffPolicy().automatic)
        XCTAssertFalse(fleet.policy.automatic); XCTAssertFalse(fleet.policy.preferLAN)
        XCTAssertFalse(t3.automatic); XCTAssertFalse(dsh.automatic)
        for key in ["omni.fleet.policy", "t3.automatic", "dsh.automatic", "omni.relayDefaults.migrated.v1"] {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
    }

    func testLegacyPreferencesCannotEnableSwitchingAcrossStoreRecreation() throws {
        let suite = "RelayDefaultsTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = HandoffPolicy(automatic: true, preferLAN: true)
        defaults.set(try JSONEncoder().encode(legacy), forKey: "omni.fleet.policy")
        defaults.set(true, forKey: "t3.automatic"); defaults.set(true, forKey: "dsh.automatic")
        for migrated in [false, true] {
            defaults.set(migrated, forKey: "omni.relayDefaults.migrated.v1")
            let dsh = DSHDomainStore(defaults: defaults, devices: [], familyOwners: [:])
            let fleet = UnifiedFleetStore(defaults: defaults)
            let t3 = T3DomainStore(defaults: defaults, loadPairs: { [] }, loadGrants: { [:] })
            XCTAssertFalse(fleet.policy.automatic); XCTAssertFalse(fleet.policy.preferLAN)
            XCTAssertFalse(t3.automatic); XCTAssertFalse(dsh.automatic)
            XCTAssertEqual(defaults.bool(forKey: "omni.relayDefaults.migrated.v1"), migrated)
        }
    }
}
