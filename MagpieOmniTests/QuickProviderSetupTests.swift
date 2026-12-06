import Foundation
import XCTest
@testable import MagpieOmni

@MainActor
final class QuickProviderSetupTests: XCTestCase {
    private var credential: String { "fixture-credential-value" }
    private func json(_ text: String) -> Data { Data(text.utf8) }
    private func detection(_ proto: String, ok: Bool = true, base: String? = nil) throws -> ProviderDetectionDTO {
        var value: [String: Any] = ["protocol": proto, "ok": ok]
        if let base { value["base"] = base }
        return try JSONDecoder().decode(ProviderDetectionDTO.self, from: JSONSerialization.data(withJSONObject: value))
    }
    private func request(_ results: [ProviderDetectionDTO]) throws -> ProviderSaveRequest {
        try QuickProviderSetupLogic.mergedRequest(base: "https://relay.invalid/v1/", key: credential,
            name: "", existing: [], results: results)
    }

    func testURLNormalizationPreservesVersionAndMount() throws {
        for (input, expected) in [
            (" relay.invalid/ ", "https://relay.invalid"),
            ("HTTPS://RELAY.INVALID/v1///", "https://relay.invalid/v1"),
            ("http://relay.invalid:8080/mount/v1/", "http://relay.invalid:8080/mount/v1"),
            ("https://relay.invalid", "https://relay.invalid")
        ] { XCTAssertEqual(try QuickProviderSetupLogic.normalizeBaseURL(input), expected) }
    }

    func testURLNormalizationRejectsCredentialsQueriesFragmentsAndMalformedInput() {
        for input in ["", " ", "ftp://relay.invalid", "https" + "://user:pass@relay.invalid", "https://relay.invalid?key=value", "https://relay.invalid/#fragment", "https://relay.invalid/ bad", "https://"] {
            XCTAssertThrowsError(try QuickProviderSetupLogic.normalizeBaseURL(input))
        }
    }

    func testSlugUsesDomainAndResolvesAllCollisions() {
        XCTAssertEqual(QuickProviderSetupLogic.uniqueID(base: "https://api.relay.invalid/v1", existing: []), "api-relay-invalid")
        XCTAssertEqual(QuickProviderSetupLogic.uniqueID(base: "https://api.relay.invalid", existing: ["api-relay-invalid", "api-relay-invalid-2", "api-relay-invalid-3"]), "api-relay-invalid-4")
        XCTAssertEqual(QuickProviderSetupLogic.uniqueID(base: "https://api.relay.invalid", existing: ["API-RELAY-INVALID"]), "api-relay-invalid-2")
    }

    func testAllSuccessfulProtocolsMergeWithoutOverwritingFirstEndpoint() throws {
        let results = try [detection("chat", base: "https://relay.invalid/v1/"), detection("responses"),
            detection("anthropic", base: "https://relay.invalid/messages/"), detection("gemini"),
            detection("chat", base: "https://other.invalid"), detection("unknown")]
        let body = try request(results)
        XCTAssertEqual(body.chat, "https://relay.invalid/v1")
        XCTAssertEqual(body.responses, "https://relay.invalid/v1")
        XCTAssertEqual(body.anthropic, "https://relay.invalid/messages")
        XCTAssertEqual(body.gemini, "https://relay.invalid/v1")
        XCTAssertEqual(QuickProviderSetupLogic.detectedProtocols(body), ["chat", "responses", "anthropic", "gemini"])
        XCTAssertTrue(body.isNew)
        XCTAssertEqual(body.name, "relay.invalid")
    }

    func testFailedAndUnknownDetectionsCannotEnableEndpoints() throws {
        XCTAssertThrowsError(try request([detection("chat", ok: false), detection("unknown")]))
        XCTAssertThrowsError(try request([]))
        let body = try request([detection("chat", ok: false), detection("responses")])
        XCTAssertNil(body.chat)
        XCTAssertNotNil(body.responses)
    }

    func testUnsafeDetectionBaseAndCredentialEchoAreRejected() throws {
        XCTAssertThrowsError(try request([detection("chat", base: "https://relay.invalid?key=\(credential)")]))
        XCTAssertThrowsError(try request([detection("chat", base: "https://relay.invalid/\(credential)")]))
        XCTAssertThrowsError(try QuickProviderSetupLogic.mergedRequest(base: "https://relay.invalid", key: credential,
            name: credential, existing: [], results: [detection("chat")]))
        for failure in [QuickProviderSetupLogic.Failure.invalidURL, .missingKey, .catalog, .detection, .save] {
            XCTAssertFalse(failure.localizedDescription.contains(credential))
        }
    }

    func testEmptyKeyFailsBeforeNetwork() async {
        var called = false
        do {
            _ = try await QuickProviderSetupService.run(base: "https://relay.invalid", key: " ", name: "", groupID: nil) { _ in
                called = true; return Data()
            }
            XCTFail("Expected missing key")
        } catch { XCTAssertTrue(error is QuickProviderSetupLogic.Failure) }
        XCTAssertFalse(called)
    }

    func testSuccessfulSetupUsesOfficialEndpointsAndPersistsModels() async throws {
        var paths: [String] = []
        let result = try await QuickProviderSetupService.run(base: "https://relay.invalid/", key: credential) { endpoint in
            paths.append(endpoint.path)
            switch endpoint.path {
            case "/api/providers": return self.json("{\"providers\":[{\"id\":\"relay-invalid\",\"name\":\"Existing\"}]}")
            case "/api/provider/detect":
                let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: endpoint.body!) as? [String: Any])
                XCTAssertEqual(body["id"] as? String, "", "An unsaved provider must not trigger Find(id)")
                XCTAssertEqual(body["base"] as? String, "https://relay.invalid")
                XCTAssertEqual(body["new"] as? Bool, true)
                return self.json("{\"results\":[{\"protocol\":\"chat\",\"ok\":true},{\"protocol\":\"responses\",\"ok\":true}]}")
            case "/api/provider/save":
                let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: endpoint.body!) as? [String: Any])
                XCTAssertEqual(body["id"] as? String, "relay-invalid-2")
                XCTAssertEqual(body["new"] as? Bool, true)
                XCTAssertNotNil(body["chat"]); XCTAssertNotNil(body["responses"])
                XCTAssertNil(body["off"])
                return self.json("{}")
            case "/api/provider/list": return self.json("{\"models\":[{\"id\":\"model-a\"},{\"id\":\"model-a\"},{\"id\":\"model-b\"}]}")
            case "/api/provider/models": return self.json("{\"count\":2}")
            default: XCTFail("Unexpected endpoint"); return self.json("{}")
            }
        }
        XCTAssertEqual(paths, ["/api/providers", "/api/provider/detect", "/api/provider/save", "/api/provider/list", "/api/provider/models"])
        XCTAssertEqual(result.modelCount, 2)
        XCTAssertTrue(result.modelsConfigured)
        XCTAssertFalse(result.groupAdded)
        XCTAssertNil(result.warning)
    }

    func testAllFailedDetectionNeverWritesAndNeverEchoesRemoteError() async {
        var writes = 0
        do {
            _ = try await QuickProviderSetupService.run(base: "https://relay.invalid", key: credential, name: "", groupID: nil) { endpoint in
                if endpoint.path == "/api/providers" { return self.json("{\"providers\":[]}") }
                if endpoint.path == "/api/provider/detect" {
                    return self.json("{\"results\":[{\"protocol\":\"chat\",\"ok\":false,\"error\":\"\(self.credential)\"}]}")
                }
                writes += 1; return self.json("{}")
            }
            XCTFail("Expected detection failure")
        } catch { XCTAssertFalse(error.localizedDescription.contains(credential)) }
        XCTAssertEqual(writes, 0)
    }

    func testModelListFailureReturnsPartialSuccessWithoutCreatingAgain() async throws {
        var saves = 0
        let result = try await QuickProviderSetupService.run(base: "https://relay.invalid", key: credential, name: "", groupID: nil) { endpoint in
            switch endpoint.path {
            case "/api/providers": return self.json("{\"providers\":[]}")
            case "/api/provider/detect": return self.json("{\"results\":[{\"protocol\":\"chat\",\"ok\":true}]}")
            case "/api/provider/save": saves += 1; return self.json("{}")
            default: throw NSError(domain: self.credential, code: 1, userInfo: [NSLocalizedDescriptionKey: self.credential])
            }
        }
        XCTAssertEqual(saves, 1)
        XCTAssertFalse(result.modelsConfigured)
        XCTAssertNotNil(result.warning)
        XCTAssertFalse(result.warning!.contains(credential))
    }

    func testBlankOptionalGroupKeepsSmartRoutingWithoutGroupRequests() async throws {
        for groupID in ["", "  \n "] {
            var paths: [String] = []
            let result = try await QuickProviderSetupService.run(base: "https://relay.invalid", key: credential, groupID: groupID) { endpoint in
                paths.append(endpoint.path)
                switch endpoint.path {
                case "/api/providers": return self.json("{\"providers\":[]}")
                case "/api/provider/detect": return self.json("{\"results\":[{\"protocol\":\"chat\",\"ok\":true}]}")
                case "/api/provider/list": return self.json("{\"models\":[{\"id\":\"model-a\"}]}")
                case "/api/provider/save", "/api/provider/models": return self.json("{}")
                default: XCTFail("Smart routing must not read or mutate manual groups"); return self.json("{}")
                }
            }
            XCTAssertEqual(paths, ["/api/providers", "/api/provider/detect", "/api/provider/save", "/api/provider/list", "/api/provider/models"])
            XCTAssertTrue(result.modelsConfigured)
            XCTAssertFalse(result.groupAdded)
            XCTAssertNil(result.warning)
        }
    }

    func testNoModelsKeepsProviderWithoutAttemptingManualGroupSetup() async throws {
        var paths: [String] = []
        let result = try await QuickProviderSetupService.run(base: "https://relay.invalid", key: credential) { endpoint in
            paths.append(endpoint.path)
            switch endpoint.path {
            case "/api/providers": return self.json("{\"providers\":[]}")
            case "/api/provider/detect": return self.json("{\"results\":[{\"protocol\":\"chat\",\"ok\":true}]}")
            case "/api/provider/list": return self.json("{\"models\":[]}")
            case "/api/provider/save", "/api/provider/models": return self.json("{}")
            default: XCTFail("No manual group requests are needed"); return self.json("{}")
            }
        }
        XCTAssertEqual(paths, ["/api/providers", "/api/provider/detect", "/api/provider/save", "/api/provider/list", "/api/provider/models"])
        XCTAssertEqual(result.modelCount, 0)
        XCTAssertTrue(result.modelsConfigured)
        XCTAssertFalse(result.groupAdded)
        XCTAssertNotNil(result.warning)
        XCTAssertFalse(result.warning!.contains(credential))
    }

    func testGroupJoinUsesCanonicalReferencesAndPreservesExistingConfiguration() async throws {
        var savedGroup: [String: Any]?
        let result = try await QuickProviderSetupService.run(base: "https://relay.invalid", key: credential, name: "", groupID: "group-a") { endpoint in
            switch endpoint.path {
            case "/api/providers": return self.json("{\"providers\":[]}")
            case "/api/provider/detect": return self.json("{\"results\":[{\"protocol\":\"chat\",\"ok\":true}]}")
            case "/api/provider/list": return self.json("{\"models\":[{\"id\":\"model-a\"}]}")
            case "/api/groups": return self.json("{\"groups\":[{\"id\":\"group-a\",\"ref\":\"group/group-a\",\"name\":\"Group\",\"members\":[\"old/model\"],\"routing\":\"smart\",\"note\":\"keep\",\"keys\":[\"scope\"]}],\"models\":[{\"id\":\"relay-invalid/model-a\",\"provider\":\"relay-invalid\"}]}")
            case "/api/groups/save": savedGroup = try JSONSerialization.jsonObject(with: endpoint.body!) as? [String: Any]; return self.json("{}")
            default: return self.json("{}")
            }
        }
        XCTAssertTrue(result.groupAdded)
        XCTAssertEqual(savedGroup?["members"] as? [String], ["old/model", "relay-invalid/model-a"])
        XCTAssertEqual(savedGroup?["keys"] as? [String], ["scope"])
        XCTAssertEqual(savedGroup?["note"] as? String, "keep")
        XCTAssertEqual(savedGroup?["from"] as? String, "group-a")
    }

    func testRemoteDetectionErrorIsReplacedWithLocalMessage() async {
        do {
            _ = try await QuickProviderSetupService.run(base: "https://relay.invalid", key: credential, name: "", groupID: nil) { endpoint in
                if endpoint.path == "/api/providers" { return self.json("{\"providers\":[]}") }
                throw NSError(domain: self.credential, code: 1, userInfo: [NSLocalizedDescriptionKey: self.credential])
            }
            XCTFail("Expected detection failure")
        } catch {
            XCTAssertTrue(error is QuickProviderSetupLogic.Failure)
            XCTAssertFalse(error.localizedDescription.contains(credential))
        }
    }

    func testMissingGroupIsPartialSuccessAndDoesNotCreateAGroup() async throws {
        var groupWrites = 0
        let result = try await QuickProviderSetupService.run(base: "https://relay.invalid", key: credential, name: "", groupID: "removed") { endpoint in
            switch endpoint.path {
            case "/api/providers": return self.json("{\"providers\":[]}")
            case "/api/provider/detect": return self.json("{\"results\":[{\"protocol\":\"chat\",\"ok\":true}]}")
            case "/api/provider/list": return self.json("{\"models\":[{\"id\":\"model-a\"}]}")
            case "/api/groups": return self.json("{\"groups\":[]}")
            case "/api/groups/save": groupWrites += 1; return self.json("{}")
            default: return self.json("{}")
            }
        }
        XCTAssertTrue(result.modelsConfigured)
        XCTAssertFalse(result.groupAdded)
        XCTAssertNotNil(result.warning)
        XCTAssertEqual(groupWrites, 0)
    }

    func testCustomNameEmptyKeyAndFallbackSlug() throws {
        let body = try QuickProviderSetupLogic.mergedRequest(base: "https://relay.invalid", key: credential,
            name: "  My Relay  ", existing: [], results: [detection("CHAT", base: "")])
        XCTAssertEqual(body.name, "My Relay")
        XCTAssertEqual(body.chat, "https://relay.invalid")
        XCTAssertThrowsError(try QuickProviderSetupLogic.mergedRequest(base: "https://relay.invalid", key: " ",
            name: "", existing: [], results: [detection("chat")]))
        XCTAssertEqual(QuickProviderSetupLogic.uniqueID(base: "", existing: ["provider"]), "provider-2")
    }
}
