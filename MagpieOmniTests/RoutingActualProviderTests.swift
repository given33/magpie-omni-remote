import Foundation
import XCTest
@testable import MagpieOmni

final class RoutingActualProviderTests: XCTestCase {
    private func decode(_ fields: String) throws -> GatewayRouteDTO {
        try JSONDecoder().decode(GatewayRouteDTO.self, from: Data(("{\"id\":1," + fields + "}").utf8))
    }

    func testRoundRobinUsesActualAttemptInsteadOfFirstGroupMember() throws {
        let route = try decode(#"""
        "provider":"pixel-gpt","group":{"id":"auto-gpt-6-1-sol","routing":"round-robin"},
        "tries":[{"id":"quanquanji","status":200}],"usage":[{"provider":"quanquanji"}]
        """#)
        XCTAssertEqual(route.provider, "pixel-gpt")
        XCTAssertEqual(route.actualProvider, "quanquanji")
    }

    func testOppositeDirectionDoesNotFavorEitherProvider() throws {
        let route = try decode(#"""
        "provider":"quanquanji","tries":[{"id":"pixel-gpt","status":200}],"usage":[{"provider":"pixel-gpt"}]
        """#)
        XCTAssertEqual(route.actualProvider, "pixel-gpt")
    }

    func testSuccessfulRetryWinsOverFailedAttemptAndTopLevelProvider() throws {
        let route = try decode(#"""
        "provider":"pixel-gpt","tries":[{"id":"pixel-gpt","status":503},{"id":"quanquanji","status":200}]
        """#)
        XCTAssertEqual(route.actualProvider, "quanquanji")
    }

    func testLastSuccessfulAttemptWinsEvenWithLaterFailedMetadata() throws {
        let route = try decode(#"""
        "provider":"planned","tries":[{"id":"first","status":200},{"id":"winner","status":201},{"id":"failed","status":502}]
        """#)
        XCTAssertEqual(route.actualProvider, "winner")
    }

    func testErrorOnHTTP200IsNotASuccessfulAttempt() throws {
        let route = try decode(#"""
        "provider":"planned","tries":[{"id":"failed","status":200,"error":"upstream error"},{"id":"running"}]
        """#)
        XCTAssertEqual(route.actualProvider, "running")
    }

    func testFailedOrPendingRouteUsesLastAttempt() throws {
        for tail in [#"{"id":"last","status":429}"#, #"{"id":"last"}"#] {
            let route = try decode(#"""
            "provider":"planned","tries":[{"id":"first","status":503},\#(tail)]
            """#)
            XCTAssertEqual(route.actualProvider, "last")
        }
    }

    func testAttemptIDTakesPrecedenceOverProviderAliasAndUsage() throws {
        let route = try decode(#"""
        "provider":"planned","tries":[{"id":"actual","provider":"alias","status":200}],"usage":[{"provider":"older"}]
        """#)
        XCTAssertEqual(route.actualProvider, "actual")
    }

    func testAttemptProviderIsUsedWhenIDIsBlank() throws {
        let route = try decode(#"""
        "provider":"planned","tries":[{"id":"  ","provider":" actual ","status":200}]
        """#)
        XCTAssertEqual(route.actualProvider, "actual")
    }

    func testUsageProviderIsUsedWithoutAttemptIdentity() throws {
        for tries in ["[]", #"[{"status":200}]"#] {
            let route = try decode(#"""
            "provider":"planned","tries":\#(tries),"usage":[{"provider":"older"},{"provider":" actual "},{"provider":" "}]
            """#)
            XCTAssertEqual(route.actualProvider, "actual")
        }
        XCTAssertEqual(try decode(#""provider":"planned","usage":[{"provider":"actual"}]"#).actualProvider, "actual")
    }

    func testUnidentifiedExecutionDoesNotFallBackToPlannedProvider() throws {
        for fields in [
            #""provider":"planned","tries":[{"status":503}]"#,
            #""provider":"planned","usage":[{"provider":" "}]"#,
            #""provider":"planned","tries":[{"id":"old","status":503},{"status":502}]"#
        ] {
            XCTAssertNil(try decode(fields).actualProvider)
        }
    }

    func testLegacyRecordsFallBackOnlyWithoutExecutionEntries() throws {
        for fields in [
            #""provider":"legacy""#,
            #""provider":"legacy","tries":[],"usage":[]"#,
            #""provider":"legacy","tries":null,"usage":null"#
        ] {
            XCTAssertEqual(try decode(fields).actualProvider, "legacy")
        }
        XCTAssertNil(try decode(#""provider":" ""#).actualProvider)
        XCTAssertNil(try decode(#""tries":[],"usage":[]"#).actualProvider)
    }

    func testCandidateSelectionUsesExactActualIDBeforeAliases() throws {
        let route = try decode(#"""
        "provider":"pixel-gpt","tries":[{"id":"quanquanji","status":200}],
        "order":[{"id":"alias","provider":"quanquanji"},{"id":"pixel-gpt"},{"id":"quanquanji","fallback":true}]
        """#)
        XCTAssertEqual(route.actualCandidateID, "quanquanji")
    }

    func testCandidateSelectionSupportsProviderAndNameAliases() throws {
        for identity in [#""provider":"actual""#, #""name":"actual""#] {
            let route = try decode(#"""
            "provider":"planned","usage":[{"provider":"actual"}],
            "order":[{"id":"first"},{"id":"matched",\#(identity)}]
            """#)
            XCTAssertEqual(route.actualCandidateID, "matched")
        }
    }

    func testUnknownCandidateNeverSelectsFirstMember() throws {
        for execution in [#""tries":[{"status":503}]"#, #""tries":[{"id":"unlisted","status":200}]"#] {
            let route = try decode(#"""
            "provider":"planned",\#(execution),"order":[{"id":"planned"}]
            """#)
            XCTAssertNil(route.actualCandidateID)
        }
    }

}
