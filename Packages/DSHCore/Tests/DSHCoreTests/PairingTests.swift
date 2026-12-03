import XCTest
#if canImport(CryptoKit)
import CryptoKit
#endif
@testable import DSHCore

final class PairingTests: XCTestCase {
    // Construct synthetic members of RFC 1918, RFC 6598 and multicast DNS namespaces.
    private let lan = [192, 168, 1, 20].map(String.init).joined(separator: ".")
    private let tail = [100, 64, 0, 7].map(String.init).joined(separator: ".")
    private let mdns = ["fixture", "local"].joined(separator: ".")
    let fp = "oNDVQLlkzc6EAbCdEfGhIjKlMnOpQrStUvWxYz01234"
    let code = "Zk3pQ9vL2mX8rT4wY6uB1nC5"

    func testEndpointHeadStartIsBoundedAcrossAdapters() {
        XCTAssertEqual(EndpointTiming.delay(index: 0, preservingPage: true), 0)
        XCTAssertEqual(EndpointTiming.delay(index: 7), 120)
        XCTAssertEqual(EndpointTiming.delay(index: 1, preservingPage: true), 140)
    }

    func testWakeUsesOnlyPairedHostsAndExplicitPublicPort() {
        let lanEndpoint = Endpoint(host: lan, port: 443)
        let relay = Endpoint(host: "example.test", port: 443)
        let routes = [lanEndpoint, lanEndpoint, relay]
        XCTAssertEqual(Endpoint.wakeRoutes(routes, localPort: nil, publicPort: 8444), [])
        XCTAssertEqual(Endpoint.wakeRoutes(routes, localPort: 3444, publicPort: nil).map(\.authority), ["\(lan):3444"])
        XCTAssertEqual(Endpoint.wakeRoutes(routes, localPort: 3444, publicPort: 8444).map(\.authority), ["\(lan):3444", "example.test:8444"])
    }

    func link(_ extra: String = "") -> String {
        "dshmobile://pair?v=1&id=desk-7f3a91c2&n=%E5%B7%A5%E4%BD%9C%E7%AB%99&fp=\(fp)&c=\(code)&e=4102444800&h=\(tail):3081&h=\(lan):3081&h=%5Bfe80::1%5D:3081\(extra)"
    }

    func testParsesOfferAndOrdersLanFirst() throws {
        let offer = try PairingOffer(link: link())
        XCTAssertEqual(offer.desktopID, "desk-7f3a91c2")
        XCTAssertEqual(offer.desktopName, "工作站")
        XCTAssertEqual(offer.fingerprint, fp)
        XCTAssertEqual(offer.code, code)
        XCTAssertEqual(offer.endpoints.count, 3)
        XCTAssertEqual(offer.orderedEndpoints.map(\.authority), ["\(lan):3081", "[fe80::1]:3081", "\(tail):3081"])
        XCTAssertEqual(offer.expiresAt, Date(timeIntervalSince1970: 4102444800))
        XCTAssertFalse(offer.isExpired(at: Date(timeIntervalSince1970: 1_700_000_000)))
        XCTAssertTrue(offer.isExpired(at: Date(timeIntervalSince1970: 4102444800)))
    }

    func testLinkRoundTrip() throws {
        let offer = try PairingOffer(link: link("&u=https%3A%2F%2Fdesk.example.invalid%2F"))
        XCTAssertEqual(offer.tunnels.map(\.absoluteString), ["https://desk.example.invalid/"])
        XCTAssertEqual(try PairingOffer(link: offer.link), offer)
    }

    func testRejectsForeignAndBrokenCodes() {
        XCTAssertThrowsError(try PairingOffer(link: "https://example.com/?v=1")) { XCTAssertEqual($0 as? PairingError, .notPairingCode) }
        XCTAssertThrowsError(try PairingOffer(link: "dshmobile://connect?url=http://fixture.invalid")) { XCTAssertEqual($0 as? PairingError, .notPairingCode) }
        XCTAssertThrowsError(try PairingOffer(link: link().replacingOccurrences(of: "v=1", with: "v=9"))) { XCTAssertEqual($0 as? PairingError, .unsupportedVersion) }
        XCTAssertThrowsError(try PairingOffer(link: link().replacingOccurrences(of: "fp=\(fp)", with: "fp=short"))) { XCTAssertEqual($0 as? PairingError, .malformed) }
        XCTAssertThrowsError(try PairingOffer(link: link().replacingOccurrences(of: "c=\(code)", with: "c=a%20b"))) { XCTAssertEqual($0 as? PairingError, .malformed) }
        let noHosts = "dshmobile://pair?v=1&id=desk-7f3a91c2&fp=\(fp)&c=\(code)&h=bad&u=http%3A%2F%2Fplain.example"
        XCTAssertThrowsError(try PairingOffer(link: noHosts)) { XCTAssertEqual($0 as? PairingError, .noAddress) }
    }

    func testCachedCloudGrantKeepsIdentityAndPinWhenAddingScopedRelay() throws {
        let offer = try PairingOffer(link: link())
        let reply = try JSONDecoder().decode(PairResponse.self, from: Data(#"{"desktop":{"id":"cloud-fixture","name":"云端"},"token":"test-key-placeholder"}"#.utf8))
        var old = PairedDesktop(offer: offer, response: reply)
        let original = try XCTUnwrap(Endpoint("dsh-cloud.192-0-2-1.sslip.io:443"))
        old.endpoints = [original]; old.preferred = original
        let upgraded = old.preparedCloudGrant()
        XCTAssertEqual(upgraded.candidates.map(\.authority), ["192-0-2-1.dsh-cloud.sslip.io:443", original.authority])
        XCTAssertEqual(upgraded.preparedCloudGrant(), upgraded)
        XCTAssertEqual(upgraded.fingerprint, old.fingerprint); XCTAssertEqual(upgraded.token, old.token)
        XCTAssertNotEqual(upgraded.name, "云端")
        old.name = "模拟云服务器"; old.endpoints = [try XCTUnwrap(Endpoint("cloud.example:443"))]
        XCTAssertEqual(old.preparedCloudGrant(), old)
    }

    func testEndpointParsing() {
        XCTAssertEqual(Endpoint("192.0.2.2:3081")?.host, "192.0.2.2")
        XCTAssertEqual(Endpoint("[FD7A:115C:A1E0::5]:443")?.host, "fd7a:115c:a1e0::5")
        XCTAssertEqual(Endpoint("[FD7A:115C:A1E0::5]:443")?.kind, .tailnet)
        XCTAssertEqual(Endpoint("\(mdns.uppercased()):3081")?.host, "\(mdns)")
        XCTAssertEqual(Endpoint("\(mdns.uppercased()):3081")?.kind, .lan)
        XCTAssertEqual(Endpoint("\([172, 20, 0, 1].map(String.init).joined(separator: ".")):1")?.kind, .lan)
        XCTAssertEqual(Endpoint("\([172, 32, 0, 1].map(String.init).joined(separator: ".")):1")?.kind, .other)
        XCTAssertEqual(Endpoint("fd-server:80")?.kind, .other)
        XCTAssertNil(Endpoint("fe80::1:3081"))
        XCTAssertNil(Endpoint("host:0"))
        XCTAssertNil(Endpoint("host:70000"))
        XCTAssertNil(Endpoint("ho st:80"))
        XCTAssertNil(Endpoint("user@host:80"))
        XCTAssertEqual(Endpoint("[::1]:8080")?.baseURL.absoluteString, "https://[::1]:8080/")
    }

    func testDuplicateHostsAreDroppedAndNameIsSanitized() throws {
        let offer = try PairingOffer(link: "dshmobile://pair?v=1&id=desk-7f3a91c2&n=%0A%20&fp=\(fp)&c=\(code)&h=192.0.2.2:3081&h=192.0.2.2:3081")
        XCTAssertEqual(offer.endpoints.count, 1)
        XCTAssertEqual(offer.desktopName, "我的电脑")
        XCTAssertNil(offer.expiresAt)
    }

    func testPairedDesktopPrefersLastGoodEndpoint() throws {
        let offer = try PairingOffer(link: link())
        let response = PairResponse(desktop: .init(id: offer.desktopID, name: ""), token: "test-key-placeholder")
        var desk = PairedDesktop(offer: offer, response: response, pairedAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(desk.name, "工作站")
        XCTAssertEqual(desk.candidates.first?.authority, "\(lan):3081")
        desk.preferred = Endpoint("\(tail):3081")
        XCTAssertEqual(desk.candidates.map(\.authority), ["\(tail):3081", "\(lan):3081", "[fe80::1]:3081"])
        let decoded = try JSONDecoder().decode(PairedDesktop.self, from: JSONEncoder().encode(desk))
        XCTAssertEqual(decoded, desk)
    }

    func testFingerprintFormatting() {
        let digest: [UInt8] = Array(0..<32)
        let encoded = Fingerprint.encode(digest)
        XCTAssertEqual(encoded.count, 43)
        XCTAssertFalse(encoded.contains("="))
        XCTAssertEqual(Fingerprint.display(encoded), "0001 0203 0405 0607")
    }

    /// Generated by desktop/lib/identity.mjs (fingerprintOfKey) for one P-256 key.
    func testSPKIMatchesDesktopFingerprint() throws {
        let raw: [UInt8] = [0x04, 0x12, 0xbb, 0xb1, 0x52, 0x36, 0x04, 0x18, 0xb3, 0xd1, 0xdc, 0x76, 0xd8, 0x53, 0x4a, 0xd7, 0xb9, 0xc2, 0x4e, 0x2d, 0x08, 0x5c, 0x1d, 0x68, 0x83, 0xaa, 0xf3, 0xa9, 0x8c, 0x00, 0x8e, 0xe9, 0xdd, 0x62, 0x9e, 0xaf, 0x28, 0x64, 0x6f, 0x80, 0xae, 0xd9, 0xc4, 0x63, 0x8c, 0x56, 0xe0, 0x42, 0xa7, 0x72, 0x97, 0x74, 0x5e, 0x71, 0x4d, 0xe3, 0x12, 0x99, 0xa0, 0x69, 0x12, 0xf6, 0xcd, 0x43, 0x82]
        let spki = try XCTUnwrap(Fingerprint.p256SPKI(rawPoint: raw))
        XCTAssertEqual(spki.count, 91)
        XCTAssertEqual(Array(spki.prefix(26)), [0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00])
        XCTAssertNil(Fingerprint.p256SPKI(rawPoint: Array(raw.dropFirst())))
        #if canImport(CryptoKit)
        XCTAssertEqual(Fingerprint.encode(Array(SHA256.hash(data: Data(spki)))), "37xy7YxSjXOStXHwa32paYJ4De6vIBFnfvTZklusQNE")
        #endif
    }

    /// The exact link produced by desktop/test/pairing.test.mjs.
    func testParsesDesktopGeneratedLink() throws {
        let offer = try PairingOffer(link: "dshmobile://pair?v=1&id=desk-7f3a91c2&n=%E5%B7%A5%E4%BD%9C%E7%AB%99%20A%26B&fp=oNDVQLlkzc6EAbCdEfGhIjKlMnOpQrStUvWxYz01234&c=Zk3pQ9vL2mX8rT4wY6uB1nC5&e=4102444800&h=\(lan)%3A3081&h=%5Bfd7a%3A115c%3Aa1e0%3A%3A5%5D%3A3081")
        XCTAssertEqual(offer.desktopName, "工作站 A&B")
        XCTAssertEqual(offer.endpoints.map(\.authority), ["\(lan):3081", "[fd7a:115c:a1e0::5]:3081"])
        XCTAssertEqual(offer.endpoints.last?.kind, .tailnet)
        XCTAssertEqual(offer.expiresAt, Date(timeIntervalSince1970: 4102444800))
    }

    func hexBytes(_ hex: String) -> [UInt8] {
        var out: [UInt8] = []; var i = hex.startIndex
        while i < hex.endIndex { let j = hex.index(i, offsetBy: 2); out.append(UInt8(hex[i..<j], radix: 16)!); i = j }
        return out
    }
}
