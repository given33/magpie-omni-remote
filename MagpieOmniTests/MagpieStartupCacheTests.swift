import Foundation
import UIKit
import XCTest
@testable import MagpieOmni

final class MagpieStartupCacheTests: XCTestCase {
    func testSWRProjectsOnlyDisplayFieldsAndIsConnectionBound() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = MagpieSWRCache(directory: directory), id = UUID()
        let secret = "test-sensitive-placeholder"
        let state = try JSONDecoder().decode(StateDTO.self, from: Data("""
        {"agents":[{"id":"codex","name":"Codex","icon":"terminal","wired":true,"path":"\(secret)","fields":[{"key":"apiKey","label":"Key","value":"\(secret)"}],"own":[{"key":"token","label":"Token","value":"\(secret)"}]}],"settings":{"apiKey":"\(secret)","currency":"usd"},"notice":"\(secret)"}
        """.utf8))
        let providers = try JSONDecoder().decode(ProvidersResponseDTO.self, from: Data("""
        {"providers":[{"id":"p","name":"Provider","host":"\(secret)","headers":{"Authorization":"\(secret)"},"key":{"set":true,"optional":false,"masked":"\(secret)"},"account":{"token":"\(secret)"}}]}
        """.utf8))
        let groups = try JSONDecoder().decode(GroupsResponseDTO.self, from: Data("""
        {"groups":[{"id":"g","ref":"group","name":"Group","keys":["\(secret)"],"classifyPrompt":"\(secret)","rules":{"password":"\(secret)"}}]}
        """.utf8))
        let usage = try JSONDecoder().decode(UsageDTO.self, from: Data("""
        {"calls":12,"cost":0.5,"path":"\(secret)","accounts":[{"id":"\(secret)"}],"callerKeys":[{"id":"\(secret)"}],"agents":[{"id":"codex","calls":12}]}
        """.utf8))
        let binding = MagpieSWRCache.binding(url: "https://gateway.invalid", fingerprint: nil)
        let data = try MagpieSWRCache.data(binding: binding, state: state, providers: providers, usage30d: usage, groups: groups)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains(secret))
        for forbidden in ["apiKey", "Authorization", "password", "token", "cookie", "headers", "classifyPrompt"] { XCTAssertFalse(text.contains(forbidden)) }
        cache.save(id: id, binding: binding, state: state, providers: providers, usage30d: usage, groups: groups)
        let loaded = try XCTUnwrap(cache.load(id: id, binding: binding))
        XCTAssertEqual(loaded.state.agents.first?.name, "Codex")
        XCTAssertEqual(loaded.state.agents.first?.fields.count, 0)
        XCTAssertNil(loaded.state.agents.first?.path)
        XCTAssertEqual(loaded.providers?.providers.first?.name, "Provider")
        XCTAssertEqual(loaded.groups?.groups.first?.name, "Group")
        XCTAssertEqual(loaded.usage30d?.calls, 12)
        XCTAssertNil(loaded.usage30d?.accounts); XCTAssertNil(loaded.usage30d?.callerKeys)
        XCTAssertNil(cache.load(id: UUID(), binding: binding))
        XCTAssertNil(cache.load(id: id, binding: "different-endpoint"))
        cache.remove(id: id)
        XCTAssertNil(cache.load(id: id, binding: binding))
    }

    @MainActor func testAppHydratesBeforeAuthenticationAndKeepsStaleUIOnFailure() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "SWRTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let cache = MagpieSWRCache(directory: directory), id = UUID(), url = "https://gateway.invalid"
        let snapshot = try JSONDecoder().decode(StateDTO.self, from: Data(#"{"agents":[{"id":"a","name":"Instant Agent","icon":"terminal","fields":[]}]}"#.utf8))
        cache.save(id: id, binding: MagpieSWRCache.binding(url: url, fingerprint: nil), state: snapshot, providers: nil, usage30d: nil, groups: nil)
        let model = AppModel(defaults: defaults, prefetchOnActivation: false, swrCache: cache, loadConnection: { _, _, _ in throw URLError(.notConnectedToInternet) })
        model.hydratePreview(id: id, name: "Fixture", urlString: url, fingerprint: nil)
        XCTAssertEqual(model.activeID, id); XCTAssertTrue(model.isConnected)
        XCTAssertEqual(model.state?.agents.first?.name, "Instant Agent"); XCTAssertNil(model.client)
        let activated = await model.activate(id: id, name: "Fixture", urlString: url)
        XCTAssertFalse(activated); XCTAssertTrue(model.isConnected)
        XCTAssertEqual(model.state?.agents.first?.name, "Instant Agent")
        model.disconnect()
        XCTAssertNil(cache.load(id: id, binding: MagpieSWRCache.binding(url: url, fingerprint: nil)))
    }

    func testImmutableAssetsSurviveCacheRecreationAndNeverStorePrivateResponses() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = MagpieWebAssetCache(directory: directory), path = "/assets/index-Abcd1234.js"
        let response = MagpieProxyHTTPResponse(status: 200, headers: ["content-type": "application/javascript"], body: Data("export default 1".utf8))
        await cache.write(namespace: "host-a", path: path, response: response)
        let coldCache = MagpieWebAssetCache(directory: directory)
        let cached = await coldCache.read(namespace: "host-a", path: path)
        XCTAssertEqual(cached?.body, response.body)
        let isolated = await coldCache.read(namespace: "host-b", path: path)
        XCTAssertNil(isolated)
        for forbidden in ["/", "/api/state", "/assets/index.js", "/assets/index-Abcd1234.js?token=test-asset-placeholder", "/assets/../index-Abcd1234.js"] {
            XCTAssertFalse(MagpieWebAssetCache.immutablePath(forbidden))
            await cache.write(namespace: "host-a", path: forbidden, response: response)
            let denied = await cache.read(namespace: "host-a", path: forbidden)
            XCTAssertNil(denied)
        }
        for headers in [["content-type": "text/html"], ["content-type": "application/javascript", "Set-Cookie": "fixture"],
                        ["content-type": "application/javascript", "Vary": "Authorization"], ["content-type": "application/javascript", "Cache-Control": "private"]] {
            XCTAssertFalse(MagpieWebAssetCache.permits(.init(status: 200, headers: headers, body: response.body)))
        }
        XCTAssertFalse(MagpieWebAssetCache.permits(.init(status: 401, headers: response.headers, body: response.body)))
        XCTAssertFalse(MagpieWebAssetCache.permits(.init(status: 200, headers: response.headers, body: response.body, cacheAllowed: false)))
    }

    @MainActor func testPersistentSurfaceKeepsNavigationContainmentAcrossRepeatedTabTransfers() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let tabs = UITabBarController(), sessions = UIViewController(), agents = UIViewController()
        tabs.viewControllers = [sessions, agents]
        window.rootViewController = tabs; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        let root = UIView(), host = T3ReactNativeHost(rootView: root)
        let surface = host.surfaceViewController
        let navigation = UINavigationController(rootViewController: UIViewController())
        surface.addChild(navigation); root.addSubview(navigation.view); navigation.didMove(toParent: surface)
        let container = UIView(frame: window.bounds)
        sessions.view.addSubview(container)
        for _ in 0..<20 {
            host.parkSurface(in: window)
            XCTAssertTrue(surface.parent === tabs)
            XCTAssertTrue(surface.view.superview?.superview === tabs.view)
            XCTAssertFalse(surface.view.isUserInteractionEnabled)
            host.attachSurface(to: sessions, container: container)
            XCTAssertTrue(surface.parent === sessions); XCTAssertTrue(surface.view.superview === container)
            XCTAssertTrue(root.superview === surface.view); XCTAssertTrue(navigation.parent === surface)
            tabs.selectedIndex = 1
            host.detachSurface(from: container)
            XCTAssertNil(surface.parent); XCTAssertNil(surface.view.superview)
            XCTAssertTrue(root.superview === surface.view); XCTAssertTrue(navigation.parent === surface)
            host.parkSurface(in: window)
            XCTAssertTrue(surface.parent === tabs); XCTAssertFalse(surface.view.isUserInteractionEnabled)
            host.updateAppearance(isForeground: true, colorScheme: "dark")
            XCTAssertFalse(surface.view.isUserInteractionEnabled)
            tabs.selectedIndex = 0
            host.attachSurface(to: sessions, container: container)
            XCTAssertTrue(surface.parent === sessions); XCTAssertTrue(surface.view.superview === container)
            XCTAssertTrue(navigation.parent === surface); XCTAssertTrue(root.superview === surface.view)
            host.detachSurface(from: container)
        }
    }
}
