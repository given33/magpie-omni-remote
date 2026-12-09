import Foundation
import T3MobileCore
import XCTest
@testable import MagpieOmni

final class T3BrowserSessionTests: XCTestCase {
    private func session(flags: String = "Path=/; Max-Age=3600; Secure; HttpOnly; SameSite=Strict", authority: String = "browser.invalid:3443") throws -> BrowserSession {
        let endpoint = try T3MobileCore.Endpoint(authority)
        let host = HostIdentity(id: "desktop", name: "Desk", role: .local)
        let node = PairedHost(host: host, hosts: [endpoint.authority],
                             fingerprint: Fingerprint.encode(Data(repeating: 1, count: 32)),
                             deviceId: "phone", token: String(repeating: "a", count: 43), family: nil)
        let payload: [String: Any] = [
            "host": ["id": "desktop", "name": "Desk", "role": "local"],
            "actions": true, "terminal": false, "cookieName": Wire.cookie,
        ]
        let meta = try JSONDecoder().decode(WebSessionResponse.self, from: JSONSerialization.data(withJSONObject: payload))
        let header = Wire.cookie + "=" + String(repeating: "b", count: 43) + "; " + flags
        let response = try XCTUnwrap(HTTPURLResponse(url: endpoint.origin, statusCode: 200,
                                                  httpVersion: nil, headerFields: ["Set-Cookie": header]))
        return try BrowserSession(node: node, endpoint: endpoint, meta: meta, response: response)
    }

    func testStrictCookieAndCapabilities() throws {
        let value = try session()
        XCTAssertTrue(value.cookie.isHTTPOnly)
        XCTAssertTrue(value.cookie.isSecure)
        XCTAssertEqual(value.cookie.path, "/")
        XCTAssertTrue(value.actions)
        XCTAssertFalse(value.terminal)
        XCTAssertGreaterThan(value.expiresAt, Date())
        XCTAssertLessThanOrEqual(value.expiresAt.timeIntervalSinceNow, 3600)
    }

    func testUnsafeCookieFlagsAreRejected() {
        for flags in [
            "Path=/; Max-Age=3600; HttpOnly; SameSite=Strict",
            "Path=/; Max-Age=3600; Secure; SameSite=Strict",
            "Path=/; Max-Age=3600; Secure; HttpOnly; SameSite=Lax",
            "Path=/; Max-Age=3600; Secure; HttpOnly; SameSite=Strict; Domain=browser.invalid",
            "Path=/other; Max-Age=3600; Secure; HttpOnly; SameSite=Strict",
            "Path=/; Max-Age=0; Secure; HttpOnly; SameSite=Strict",
            "Path=/; Max-Age=3601; Secure; HttpOnly; SameSite=Strict",
        ] {
            XCTAssertThrowsError(try session(flags: flags))
        }
    }

    func testBrowserDataIsBoundToHostAndPinnedKey() {
        let first = BrowserSession.storeID("desktop", "first-pin")
        XCTAssertEqual(first, BrowserSession.storeID("desktop", "first-pin"))
        XCTAssertNotEqual(first, BrowserSession.storeID("cloud", "first-pin"))
        XCTAssertNotEqual(first, BrowserSession.storeID("desktop", "rotated-pin"))
    }
    @MainActor func testCookieRenewalKeepsBindingAndCoordinatorWhileEndpointChangeDoesNot() throws {
        let first = try session(), renewed = try session()
        let suite = "T3BrowserSessionTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let node = PairedHost(host: HostIdentity(id: "desktop", name: "Desk", role: .local),
                              hosts: [first.endpoint.authority], fingerprint: first.fingerprint,
                              deviceId: "phone", token: String(repeating: "a", count: 43), family: nil)
        let model = T3DomainStore(defaults: defaults, loadPairs: { [node] }, loadGrants: { [:] })
        model.installBrowserSession(first)
        let identity = model.browserIdentity
        let coordinator = OfficialWebView.Coordinator(model, first)
        model.browser = coordinator
        model.bridge(.ready, in: first.id); model.bridge(.painted, in: first.id)
        model.installBrowserSession(renewed)
        XCTAssertNotEqual(first.id, renewed.id)
        XCTAssertEqual(first.binding, renewed.binding)
        XCTAssertEqual(model.browserIdentity, identity)
        XCTAssertTrue(model.ready); XCTAssertTrue(model.painted)
        XCTAssertTrue(model.browser === coordinator)
        XCTAssertEqual(coordinator.s.id, renewed.id)
        let changed = try session(authority: "other.invalid:3443")
        XCTAssertNotEqual(changed.binding, first.binding)
        model.installBrowserSession(changed)
        XCTAssertNotEqual(model.browserIdentity, identity)
        XCTAssertFalse(model.ready); XCTAssertFalse(model.painted)
        XCTAssertNil(model.browser)
    }

}
