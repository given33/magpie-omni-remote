import Foundation
import T3MobileCore
import XCTest
@testable import MagpieOmni

final class T3BrowserSessionTests: XCTestCase {
    private func session(flags: String = "Path=/; Max-Age=3600; Secure; HttpOnly; SameSite=Strict") throws -> BrowserSession {
        let endpoint = try T3MobileCore.Endpoint("browser.invalid:3443")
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
}
