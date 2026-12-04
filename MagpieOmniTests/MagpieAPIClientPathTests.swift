import Foundation
import XCTest
@testable import MagpieOmni

final class MagpieAPIClientPathTests: XCTestCase {
    func testRootLoginAndStateRequests() throws {
        try checkRequests(base: "http://127.0.0.1:3426", expectedDirectory: "http://127.0.0.1:3426/")
        try checkRequests(base: "https://magpie.example.invalid/", expectedDirectory: "https://magpie.example.invalid/")
    }

    func testMountedLoginAndStateRequests() throws {
        let mount = "https://magpie.example.invalid/omni-magpie"
        try checkRequests(base: mount, expectedDirectory: mount + "/")
        try checkRequests(base: mount + "/", expectedDirectory: mount + "/")
    }

    private func checkRequests(base: String, expectedDirectory: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let client = MagpieAPIClient(baseURL: try XCTUnwrap(URL(string: base)), key: "demo")
        let login = try client.signInRequest(timeout: 5)
        XCTAssertEqual(login.url?.absoluteString, expectedDirectory + "?k=demo", file: file, line: line)
        XCTAssertEqual(login.httpMethod, "GET", file: file, line: line)
        XCTAssertEqual(login.timeoutInterval, 5, file: file, line: line)
        let state = try client.makeRequest(.get("/api/state"))
        XCTAssertEqual(state.url?.absoluteString, expectedDirectory + "api/state", file: file, line: line)
        XCTAssertEqual(state.value(forHTTPHeaderField: "Accept"), "application/json", file: file, line: line)
    }

    func testEncodedMountAndEndpointQuery() throws {
        let base = try XCTUnwrap(URL(string: "https://magpie.example.invalid/team%2Fone/omni%20magpie/"))
        let client = MagpieAPIClient(baseURL: base, key: "a&b")
        let login = try XCTUnwrap(try client.signInRequest().url)
        XCTAssertEqual(login.query(percentEncoded: true), "k=a%26b")
        let request = try client.makeRequest(.get("/api/state?after=1", query: [.init(name: "filter", value: "a&b")]))
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.path(percentEncoded: true), "/team%2Fone/omni%20magpie/api/state")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                       [.init(name: "filter", value: "a&b"), .init(name: "after", value: "1")])
    }

    func testScopedCookieLookupWithAndWithoutTrailingSlash() throws {
        let storage = try XCTUnwrap(URLSessionConfiguration.ephemeral.httpCookieStorage)
        let cookie = try XCTUnwrap(HTTPCookie(properties: [.domain: "magpie.example.invalid", .path: "/omni-magpie/",
                                                          .name: "magpie_web_demo", .value: "fixture"]))
        storage.setCookie(cookie)
        for (path, expected) in [("/omni-magpie", true), ("/omni-magpie/", true), ("/other", false), ("/", false)] {
            let base = try XCTUnwrap(URL(string: "https://magpie.example.invalid" + path))
            XCTAssertEqual(MagpieAPIClient(baseURL: base, key: "demo").hasCookie(in: storage), expected, path)
        }
    }

    func testRedirectStaysOnOriginAndWithinConfiguredMount() throws {
        let base = try XCTUnwrap(URL(string: "https://magpie.example.invalid/omni-magpie"))
        let delegate = MagpieTLSSessionDelegate(material: nil, fingerprint: nil, origin: base)
        for (destination, allowed) in [("/omni-magpie/", true), ("/omni-magpie/home", true), ("/?k=demo", false),
                                       ("/omni-magpie-other/", false), ("https://other.example.invalid/omni-magpie/", false)] {
            let target = try XCTUnwrap(URL(string: destination, relativeTo: base)?.absoluteURL)
            XCTAssertEqual(delegate.allowsRedirect(to: target), allowed, destination)
        }
    }
}
