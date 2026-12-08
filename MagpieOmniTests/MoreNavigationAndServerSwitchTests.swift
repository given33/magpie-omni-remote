import Foundation
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import MagpieOmni

@MainActor
final class MoreNavigationAndServerSwitchTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    func testEmbeddedRootsAndGlobalSheetHaveStructuralGuards() throws {
        let agents = try source("MagpieOmni/Features/Agents/AgentsView.swift")
        XCTAssertTrue(agents.contains("if embedded {\n            pageContent\n        } else {\n            NavigationStack(path: $navPath) { pageContent }"))
        XCTAssertFalse(agents.contains("ServerSwitcherSheet()"))
        XCTAssertFalse(agents.contains("showingServers"))
        XCTAssertTrue(agents.contains("app.showingServerSwitcher = true"))
        let providers = try source("MagpieOmni/Features/Providers/ProvidersView.swift")
        XCTAssertTrue(providers.contains("MagpieNavigationContainer {"))
        XCTAssertFalse(providers.contains("NavigationStack {"))
        let shell = try source("MagpieOmni/App/OmniShell.swift")
        XCTAssertTrue(shell.contains(".sheet(isPresented: $app.showingServerSwitcher) { ServerSwitcherSheet() }"))
        XCTAssertFalse(shell.contains(".id(app.activeID)"))
        let more = try source("MagpieOmni/Features/More/MoreView.swift")
        XCTAssertFalse(more.contains("magpieZoomDestination"))
        XCTAssertFalse(more.contains("magpieZoomSource"))
        XCTAssertTrue(more.contains(".onChange(of: app.activeID)"))
    }

    func testEveryMoreDestinationRendersEmbeddedInCompactAndRegularLayouts() throws {
        let suite = "more-render-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = AppModel(defaults: defaults)
        app.activeID = UUID()
        app.apply(try JSONDecoder().decode(StateDTO.self, from: Data("{\"agents\":[],\"served\":0}".utf8)))
        let container = try ModelContainer(for: Connection.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(MorePage.allCases.count, 13)
        for page in MorePage.allCases {
            for size in [CGSize(width: 390, height: 844), CGSize(width: 1024, height: 768)] {
                let root = NavigationStack {
                    page.destination.environment(\.magpieEmbeddedNavigation, true)
                }
                .environment(\.horizontalSizeClass, size.width > 700 ? .regular : .compact)
                .environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(DSHDomainStore(defaults: defaults, devices: [], familyOwners: [:]))
                .environment(UnifiedFleetStore())
                .environment(MagpieHostSync())
                .modelContainer(container)
                let host = UIHostingController(rootView: root)
                host.view.frame = CGRect(origin: .zero, size: size)
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                XCTAssertEqual(host.view.bounds.size, size, page.rawValue)
                XCTAssertLessThanOrEqual(navigationCount(host), 1, "Nested navigation: \(page.rawValue)")
            }
        }
    }

    private func navigationCount(_ controller: UIViewController) -> Int {
        (controller is UINavigationController ? 1 : 0) + controller.children.reduce(0) { $0 + navigationCount($1) }
    }

    func testServerSwitchCommitsSnapshotTogetherAndKeepsGlobalPresentation() async throws {
        let suite = "server-switch-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = UUID(), second = UUID()
        let oldState = try JSONDecoder().decode(StateDTO.self, from: Data("{\"agents\":[],\"served\":1}".utf8))
        let newState = try JSONDecoder().decode(StateDTO.self, from: Data("{\"agents\":[],\"served\":2}".utf8))
        let oldClient = MagpieAPIClient(baseURL: URL(string: "https://first.invalid")!, key: "")
        let newClient = MagpieAPIClient(baseURL: URL(string: "https://second.invalid")!, key: "")
        var resume: CheckedContinuation<(MagpieAPIClient, StateDTO), any Error>?
        let app = AppModel(defaults: defaults) { id, _, _ in
            if id == first { return (oldClient, oldState) }
            return try await withCheckedThrowingContinuation { resume = $0 }
        }
        let initial = await app.activate(id: first, name: "First", urlString: "https://first.invalid")
        XCTAssertTrue(initial)
        app.showingServerSwitcher = true
        let task = Task { await app.activate(id: second, name: "Second", urlString: "https://second.invalid") }
        for _ in 0..<100 { if resume != nil { break }; await Task.yield() }
        let continuation = try XCTUnwrap(resume)
        XCTAssertEqual(app.activeID, first)
        XCTAssertEqual(app.activeName, "First")
        XCTAssertEqual(app.lastActiveID, first)
        XCTAssertTrue(app.client === oldClient)
        XCTAssertEqual(app.state?.served, 1)
        XCTAssertTrue(app.isConnected)
        XCTAssertTrue(app.activationInFlight)
        continuation.resume(returning: (newClient, newState))
        let switched = await task.value
        XCTAssertTrue(switched)
        XCTAssertEqual(app.activeID, second)
        XCTAssertEqual(app.activeName, "Second")
        XCTAssertEqual(app.activeURL?.host, "second.invalid")
        XCTAssertEqual(app.lastActiveID, second)
        XCTAssertTrue(app.client === newClient)
        XCTAssertEqual(app.state?.served, 2)
        XCTAssertTrue(app.isConnected)
        XCTAssertFalse(app.activationInFlight)
        XCTAssertTrue(app.showingServerSwitcher)
    }

    func testFailedSwitchPreservesCurrentServerAndSheet() async throws {
        let suite = "server-failure-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = UUID()
        let snapshot = try JSONDecoder().decode(StateDTO.self, from: Data("{\"agents\":[],\"served\":1}".utf8))
        let client = MagpieAPIClient(baseURL: URL(string: "https://first.invalid")!, key: "")
        let app = AppModel(defaults: defaults) { id, _, _ in
            guard id == first else { throw APIError.unauthorized }
            return (client, snapshot)
        }
        let initial = await app.activate(id: first, name: "First", urlString: "https://first.invalid")
        XCTAssertTrue(initial)
        app.showingServerSwitcher = true
        let switched = await app.activate(id: UUID(), name: "Second", urlString: "https://second.invalid")
        XCTAssertFalse(switched)
        XCTAssertEqual(app.activeID, first)
        XCTAssertEqual(app.lastActiveID, first)
        XCTAssertTrue(app.client === client)
        XCTAssertTrue(app.isConnected)
        XCTAssertTrue(app.showingServerSwitcher)
        XCTAssertFalse(app.activationInFlight)
    }

    func testSupersededServerResponseCannotReplaceLatestSelection() async throws {
        let suite = "server-race-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let slowID = UUID(), latestID = UUID()
        let snapshot = try JSONDecoder().decode(StateDTO.self, from: Data("{\"agents\":[],\"served\":3}".utf8))
        let client = MagpieAPIClient(baseURL: URL(string: "https://latest.invalid")!, key: "")
        var resume: CheckedContinuation<(MagpieAPIClient, StateDTO), any Error>?
        let app = AppModel(defaults: defaults) { id, _, _ in
            if id == slowID { return try await withCheckedThrowingContinuation { resume = $0 } }
            return (client, snapshot)
        }
        let slow = Task { await app.activate(id: slowID, name: "Slow", urlString: "https://slow.invalid") }
        for _ in 0..<100 { if resume != nil { break }; await Task.yield() }
        let continuation = try XCTUnwrap(resume)
        let latest = await app.activate(id: latestID, name: "Latest", urlString: "https://latest.invalid")
        XCTAssertTrue(latest)
        continuation.resume(returning: (client, snapshot))
        let stale = await slow.value
        XCTAssertFalse(stale)
        XCTAssertEqual(app.activeID, latestID)
        XCTAssertEqual(app.activeName, "Latest")
        XCTAssertEqual(app.lastActiveID, latestID)
        XCTAssertTrue(app.isConnected)
        XCTAssertFalse(app.activationInFlight)
    }
}
