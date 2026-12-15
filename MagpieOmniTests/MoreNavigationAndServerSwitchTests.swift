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

    func testPulseDotKeepsItsFootprintWithAndWithoutPulsing() {
        let key = "MAGPIE_DISABLE_PULSE"
        let original = ProcessInfo.processInfo.environment[key]
        defer {
            if let original { setenv(key, original, 1) } else { unsetenv(key) }
        }
        for disabled in [false, true] {
            if disabled { setenv(key, "1", 1) } else { unsetenv(key) }
            let host = UIHostingController(rootView: MagpiePulseDot(color: .green))
            let size = host.sizeThatFits(in: CGSize(width: 100, height: 100))
            XCTAssertEqual(size, CGSize(width: 14, height: 14), "Pulse disabled: \(disabled)")
        }
    }

    func testOnlyThePulseHaloRepeatsItsAnimation() throws {
        let theme = try source("MagpieOmni/Core/Design/MagpieTheme.swift")
        let start = try XCTUnwrap(theme.range(of: "struct MagpiePulseDot: View {"))
        let end = try XCTUnwrap(theme[start.upperBound...].range(of: "\n}"))
        let pulse = String(theme[start.upperBound..<end.lowerBound]).filter { !$0.isWhitespace }
        XCTAssertFalse(pulse.contains("withAnimation("))
        XCTAssertTrue(pulse.contains("guard!reduceMotion,ProcessInfo.processInfo.environment[\"MAGPIE_DISABLE_PULSE\"]!=\"1\""))
        let scale = try XCTUnwrap(pulse.range(of: ".scaleEffect("))
        let halo = pulse[scale.lowerBound...].prefix { $0 != "}" }
        XCTAssertTrue(halo.contains(".animation(isPulsing?"))
        XCTAssertTrue(halo.contains(".repeatForever(autoreverses:false):nil,value:isPulsing)"))
        XCTAssertEqual(pulse.components(separatedBy: ".repeatForever(").count, 2)
        XCTAssertTrue(pulse.contains(".onDisappear{isPulsing=false}"))
    }

    func testAgentsKeepDetailNavigationWithoutListZoom() throws {
        let agents = try source("MagpieOmni/Features/Agents/AgentsView.swift")
        XCTAssertTrue(agents.contains("NavigationLink(value: AgentRoute(id: agent.id))"))
        XCTAssertTrue(agents.contains("AgentDetailView(agentID: route.id)"))
        for modifier in ["magpieZoomSource", "magpieZoomDestination", ".matchedTransitionSource(",
                         ".navigationTransition(.zoom", ".transition(.magpieContent)", "value: agents.map(\\.id)"] {
            XCTAssertFalse(agents.contains(modifier), modifier)
        }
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
        let tabs = try source("MagpieOmni/App/MainTabView.swift")
        XCTAssertFalse(tabs.contains("content().id(app.activeID)"))
        XCTAssertTrue(tabs.contains("NavigationStack(path: $navPath)"))
        XCTAssertTrue(tabs.contains(".onChange(of: app.activeID)"))
        let switcher = try source("MagpieOmni/Features/Connection/ServerSwitcherSheet.swift")
        XCTAssertTrue(switcher.contains("presentedActiveID"))
        XCTAssertFalse(switcher.contains("MagpiePressableStyle()"))
    }

    func testHostManagementAndRecoveryRemainManual() throws {
        let entries = [
            ("Features/Settings/SettingsView.swift", ["Magpie 服务器管理", "配对 T3 Code 宿主", "桌面与云端切换",
                                                      "ConnectionListView()", "T3PairingView()", "Button(action: openFleetPanel)"]),
            ("App/FleetPanel.swift", ["全量切桌面", "全量切云端", "配对节点", "配对 T3 Code 宿主", "fleet.select(", "fleet.switchAll("]),
            ("App/OmniShell.swift", ["FleetPanel(", "fleet.refresh(", "requestPairing(link: url.absoluteString)"]),
            ("Features/T3Code/Views/T3SettingsView.swift", ["store.activate(node, automatic: false)", "添加本地或云端宿主",
                                                           "探测 T3 服务", "T3BarkSection()", "切换节点与查看租约", "T3HandoffSheet()", "撤销配对"]),
            ("Features/T3Code/Views/T3HandoffSheet.swift", ["fleet.select(", "relay.leaseState", "relay.syncedWorkspaces"]),
            ("Features/T3Code/Views/T3RootView.swift", ["store.activate(target, automatic: false)"])
        ]
        for (path, required) in entries {
            let view = try source("MagpieOmni/" + path)
            for entry in required { XCTAssertTrue(view.contains(entry), "\(path) missing \(entry)") }
            for removed in ["Loop", "自动循环", "自动接力", "局域网优先桌面", "断线后自动切换", ".automatic", ".preferLAN", "considerHandoff"] {
                XCTAssertFalse(view.contains(removed), "\(path) still includes \(removed)")
            }
        }
    }

    func testHostedTabsSurvivePresentedServerSwitchAndReturn() async throws {
        let suite = "hosted-switch-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try ModelContainer(for: Connection.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let first = Connection(name: "First", urlString: "https://first.invalid")
        let second = Connection(name: "Second", urlString: "https://second.invalid", sortOrder: 1)
        container.mainContext.insert(first); container.mainContext.insert(second); try container.mainContext.save()
        let state = try JSONDecoder().decode(StateDTO.self, from: Data(#"{"agents":[],"served":0}"#.utf8))
        let app = AppModel(defaults: defaults) { _, url, _ in (MagpieAPIClient(baseURL: url, key: ""), state) }
        let initial = await app.activate(id: first.id, name: first.name, urlString: first.urlString)
        XCTAssertTrue(initial)
        let presented = Binding(get: { app.showingServerSwitcher }, set: { app.showingServerSwitcher = $0 })
        let root = MainTabView().sheet(isPresented: presented) { ServerSwitcherSheet() }
            .environment(\.horizontalSizeClass, .compact).environment(app)
            .environment(T3DomainStore(defaults: defaults, loadPairs: { [] }, loadGrants: { [:] }))
            .environment(DSHDomainStore(defaults: defaults, devices: [], familyOwners: [:]))
            .environment(UnifiedFleetStore(defaults: defaults)).environment(MagpieHostSync()).modelContainer(container)
        let host = UIHostingController(rootView: root)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host; window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        for target in [second, first] {
            app.showingServerSwitcher = true
            try await waitForPresentation(host, visible: true)
            let switched = await app.activate(id: target.id, name: target.name, urlString: target.urlString)
            XCTAssertTrue(switched); XCTAssertEqual(app.activeID, target.id)
            app.showingServerSwitcher = false
            try await waitForPresentation(host, visible: false)
            XCTAssertTrue(window.rootViewController === host); XCTAssertGreaterThan(navigationCount(host), 0)
        }
    }

    private func waitForPresentation(_ host: UIViewController, visible: Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            host.view.layoutIfNeeded()
            if let sheet = host.presentedViewController {
                if visible && !sheet.isBeingPresented && sheet.view.window != nil { return }
            } else if !visible { return }
            try await Task.sleep(for: .milliseconds(16))
        }
        XCTFail("Server switch sheet transition timed out")
    }

    func testEveryMoreDestinationRendersEmbeddedInCompactAndRegularLayouts() throws {
        let suite = "more-render-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = AppModel(defaults: defaults)
        app.activeID = UUID()
        app.apply(try JSONDecoder().decode(StateDTO.self, from: Data("{\"agents\":[],\"served\":0}".utf8)))
        let container = try ModelContainer(for: Connection.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(MorePage.allCases.count, 12)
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
