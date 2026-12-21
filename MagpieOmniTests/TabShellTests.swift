import Foundation
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import MagpieOmni

@MainActor
final class TabShellTests: XCTestCase {
    private func makeIsolatedStore(
        initialRaw: String? = nil
    ) -> (store: TabStore, defaults: UserDefaults, key: String, cleanup: () -> Void) {
        let suiteName = "app.magpie.tests.tabstore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let key = "tabs_test"
        if let initialRaw {
            defaults.set(initialRaw, forKey: key)
        }
        let store = TabStore(defaults: defaults, storageKey: key)
        let cleanup = {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }
        return (store, defaults, key, cleanup)
    }

    func testRetiredTabIsIgnoredInPinnedTabsAndSelection() {
        XCTAssertNil(AppPage(rawValue: "loop"))
        XCTAssertNil(MorePage(rawValue: "loop"))
        let ctx = makeIsolatedStore(initialRaw: "loop,sessions,loop,settings")
        defer { ctx.cleanup() }
        XCTAssertEqual(ctx.store.pinnedTabs, [.sessions, .settings])
        ctx.defaults.set("loop", forKey: "magpie.selectedTab")
        XCTAssertEqual(ctx.store.restoredSelection(environment: [:]), .agents)
        ctx.defaults.set("settings,loop", forKey: ctx.key)
        let restored = TabStore(defaults: ctx.defaults, storageKey: ctx.key)
        XCTAssertEqual(restored.pinnedTabs, TabStore.defaultPinned)
    }

    func testSelectedTabSurvivesShellRecreation() {
        let ctx = makeIsolatedStore()
        defer { ctx.cleanup() }
        XCTAssertEqual(ctx.store.restoredSelection(environment: [:]), .agents)
        ctx.store.saveSelection(.sessions)
        let restored = TabStore(defaults: ctx.defaults, storageKey: ctx.key)
        XCTAssertEqual(restored.restoredSelection(environment: [:]), .sessions)
        XCTAssertEqual(restored.restoredSelection(environment: ["MAGPIE_DEV_TAB": "invalid"]), .sessions)
        #if DEBUG
        XCTAssertEqual(restored.restoredSelection(environment: ["MAGPIE_DEV_TAB": "usage"]), .usage)
        #endif
        restored.saveSelection(.more)
        XCTAssertEqual(ctx.store.restoredSelection(environment: [:]), .more)
        ctx.defaults.set("retired", forKey: "magpie.selectedTab")
        XCTAssertEqual(restored.restoredSelection(environment: [:]), .agents)
    }

    func testSessionSidebarControlFollowsTheVisibleColumnAndLeavesOtherPagesToTheSystem() {
        XCTAssertEqual(CGFloat(1194) - TabSidebarControl.sessionColumnWidth, 874)
        let open = TabSidebarControl(page: .sessions, visibility: .detailOnly)
        XCTAssertEqual(open, .openMagpie)
        XCTAssertEqual(open.targetVisibility, .all)
        XCTAssertEqual(open.acceptingSystemChange(.automatic), .detailOnly)
        XCTAssertEqual(open.acceptingSystemChange(.all), .detailOnly)
        let close = TabSidebarControl(page: .sessions, visibility: open.targetVisibility)
        XCTAssertEqual(close, .closeMagpie)
        XCTAssertEqual(close.targetVisibility, .detailOnly)
        XCTAssertEqual(close.acceptingSystemChange(.detailOnly), .detailOnly)
        XCTAssertEqual(TabSidebarControl.system.acceptingSystemChange(.all), .all)
        XCTAssertEqual(TabSidebarControl(page: .sessions, visibility: close.targetVisibility), open)
        for page in AppPage.allCases where page != .sessions {
            for visibility in [NavigationSplitViewVisibility.automatic, .all, .detailOnly] {
                XCTAssertEqual(TabSidebarControl(page: page, visibility: visibility), .system)
            }
        }
    }

    func testSessionSidebarTracksTheListEdgeAndRequestsCollapseEvenWhenAlreadyHidden() {
        let bridge = MagpieOmniBridgeCoordinator()
        var edges: [CGFloat] = []
        var requests: [String] = []
        bridge.onSessionSidebarEdgeChanged = { edges.append($0) }
        bridge.dictionaryEventSink = { name, payload in
            XCTAssertTrue(payload.isEmpty)
            requests.append(name)
        }
        bridge.setSessionSidebarEdge(320)
        bridge.setSessionSidebarEdge(320)
        bridge.setSessionSidebarEdge(.nan)
        bridge.setSessionSidebarEdge(-20)
        bridge.collapseSessionSidebar()
        bridge.setSessionSidebarEdge(0)
        bridge.collapseSessionSidebar()
        bridge.setSessionSidebarEdge(330)
        XCTAssertEqual(edges, [320, 0, 330])
        XCTAssertEqual(requests, ["collapseSessionSidebar", "collapseSessionSidebar"])
    }

    func testWebPanelRestoresSidebarControlOnCloseAndHostTeardown() async {
        let bridge = MagpieOmniBridgeCoordinator()
        var changes: [Bool] = []
        bridge.onSessionWebPanelVisibilityChanged = { changes.append($0) }
        bridge.setSessionSidebarEdge(320)
        bridge.setSessionWebPanelVisible(true)
        bridge.setSessionWebPanelVisible(true)
        bridge.setSessionWebPanelVisible(false)
        bridge.setSessionWebPanelVisible(true)
        await bridge.deactivate()
        XCTAssertEqual(changes, [true, false, true, false])
        XCTAssertEqual(bridge.sessionSidebarEdge, 320)
        XCTAssertFalse(bridge.sessionWebPanelVisible)
    }

    func testFloatingTabBarUsesNeutralPillsAndContrastingOutlines() {
        let light = FloatingTabBarStyle(colorScheme: .light, reduceTransparency: false)
        XCTAssertEqual(light.surface, .frosted(Color.white.opacity(0.12)))
        XCTAssertEqual(light.outline, Color.white.opacity(0.92))
        XCTAssertEqual(light.selectionFill, Color.white.opacity(0.96))
        XCTAssertEqual(light.selectionBorder, Color.black.opacity(0.06))

        let dark = FloatingTabBarStyle(colorScheme: .dark, reduceTransparency: false)
        XCTAssertEqual(dark.surface, .frosted(Color(white: 0.12).opacity(0.24)))
        XCTAssertEqual(dark.outline, Color.white.opacity(0.24))
        XCTAssertEqual(dark.selectionFill, Color.white.opacity(0.16))
        XCTAssertEqual(dark.selectionBorder, Color.white.opacity(0.14))
    }

    func testFloatingTabBarReducesTransparencyWithoutChangingSelectionOrOutline() {
        for scheme in [ColorScheme.light, .dark] {
            let frosted = FloatingTabBarStyle(colorScheme: scheme, reduceTransparency: false)
            let solid = FloatingTabBarStyle(colorScheme: scheme, reduceTransparency: true)
            XCTAssertEqual(solid.surface, .solid(MagpieTone.popover))
            XCTAssertEqual(solid.outline, frosted.outline)
            XCTAssertEqual(solid.selectionFill, frosted.selectionFill)
            XCTAssertEqual(solid.selectionBorder, frosted.selectionBorder)
        }
    }

    func testTabOverlapRejectsKeyboardAndRespectsClippedRoot() {
        let window = CGRect(x: 0, y: 0, width: 390, height: 844)
        let bar = CGRect(x: 12, y: 754, width: 366, height: 62)
        let floating = CGRect(x: 16, y: 752, width: 358, height: 54)
        func overlap(_ frame: CGRect?, root: CGRect) -> CGFloat {
            T3ReactNativeContainerView.bottomOverlap(root: root, window: window, windowSafeBottom: 34, tabBar: frame)
        }
        XCTAssertEqual(overlap(bar, root: window), 90)
        XCTAssertEqual(overlap(floating, root: window), 92)
        XCTAssertEqual(overlap(nil, root: window), 34)
        XCTAssertEqual(overlap(bar.offsetBy(dx: 0, dy: -200), root: window), 34)
        XCTAssertEqual(overlap(bar.offsetBy(dx: 0, dy: -310), root: window), 34)
        XCTAssertEqual(overlap(bar, root: CGRect(x: 0, y: 0, width: 390, height: 754)), 0)
    }

    func testSessionInsetSurvivesParkingWithNoTabControllerAndClearsForRegularLayout() {
        let props = MagpieHostInitialProps(embeddedMode: "magpie-omni", hostId: "host", environmentId: "env",
            hostLabel: "Fixture", httpBaseUrl: "https://host.invalid/", wsUrl: "wss://host.invalid/ws", generation: 2,
            permissions: .init(readOnly: false, actions: true, terminal: false), initialThreadId: nil,
            bottomTabInset: 0, colorScheme: nil)
        let host = T3ReactNativeHost(rootView: UIView())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let owner = UIViewController()
        window.rootViewController = owner
        window.makeKeyAndVisible()
        let container = T3ReactNativeContainerView(host: host, initialProps: props, floatingBarHeight: 60)
        container.compactTabLayout = true
        container.frame = owner.view.bounds
        owner.view.addSubview(container)
        defer { container.removeFromSuperview(); window.isHidden = true; window.rootViewController = nil }
        container.updateSurfaceLayout()
        let stable = container.measuredBottomTabInset
        XCTAssertEqual(stable, window.safeAreaInsets.bottom + 60, accuracy: 0.5)
        XCTAssertEqual(host.prewarmBottomInset(in: window), stable)

        container.removeFromSuperview()
        XCTAssertEqual(host.prewarmBottomInset(in: window), T3ReactNativeHost.estimatedInset(window))
        container.floatingBarHeight = 0
        owner.view.addSubview(container)
        container.updateSurfaceLayout()
        XCTAssertEqual(container.measuredBottomTabInset, stable)
        XCTAssertEqual(host.initialProps?.bottomTabInset, Double(stable))

        let floating = CGRect(x: 0, y: window.bounds.maxY - 200, width: window.screen.bounds.width / 2, height: 200)
        NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: window.screen,
            userInfo: [UIResponder.keyboardFrameEndUserInfoKey: floating])
        container.floatingBarHeight = 68
        container.updateSurfaceLayout()
        XCTAssertEqual(container.measuredBottomTabInset, window.safeAreaInsets.bottom + 68, accuracy: 0.5)
        NotificationCenter.default.post(name: UIResponder.keyboardDidHideNotification, object: window.screen)
        container.floatingBarHeight = 0
        container.compactTabLayout = false
        container.updateSurfaceLayout()
        XCTAssertEqual(container.measuredBottomTabInset, window.safeAreaInsets.bottom, accuracy: 0.5)
    }

    func testTabStoreDefaultAndCaps() {
        let ctx = makeIsolatedStore()
        defer { ctx.cleanup() }
        let store = ctx.store

        XCTAssertEqual(store.pinnedTabs, [.agents, .usage, .routing, .sessions])
        XCTAssertEqual(store.pinnedTabs.count, TabStore.maxPinned)
        XCTAssertFalse(store.unpinnedTabs.contains(.more))
        XCTAssertTrue(store.unpinnedTabs.contains(.library))

        // At maxPinned (4), pinning another tab is a no-op
        store.pinTab(.library)
        XCTAssertEqual(store.pinnedTabs.count, 4)
        XCTAssertFalse(store.pinnedTabs.contains(.library))

        // Unpinning down to minPinned (2) works, below minPinned is blocked
        store.unpinTab(.routing)
        store.unpinTab(.usage)
        XCTAssertEqual(store.pinnedTabs, [.agents, .sessions])
        store.unpinTab(.sessions)
        XCTAssertEqual(store.pinnedTabs, [.agents, .sessions])

        // Can pin back up to maxPinned (4)
        store.pinTab(.usage)
        store.pinTab(.groups)
        XCTAssertEqual(store.pinnedTabs, [.agents, .sessions, .usage, .groups])
    }

    func testTabStoreClampsOverFourPinnedTabs() {
        let ctx = makeIsolatedStore(initialRaw: "agents,usage,routing,sessions,providers")
        defer { ctx.cleanup() }

        XCTAssertEqual(ctx.store.pinnedTabs, [.agents, .usage, .routing, .sessions])
        XCTAssertEqual(ctx.defaults.string(forKey: ctx.key), "agents,usage,routing,sessions")
    }

    func testSpring1DConvergesAndHandlesLargeDT() {
        var spring = MagpieSpring1D(value: 0, velocity: 0)
        for _ in 0..<240 {
            spring.step(dt: 1.0 / 120.0, target: 1.0, stiffness: 340, damping: 24)
        }
        XCTAssertTrue(spring.isSettled(near: 1.0, epsilon: 0.01))

        // Closing spring back to 0
        for _ in 0..<240 {
            spring.step(dt: 1.0 / 120.0, target: 0.0, stiffness: 420, damping: 38)
        }
        XCTAssertTrue(spring.isSettled(near: 0.0, epsilon: 0.01))

        // Large dt must remain finite and clamped
        var shock = MagpieSpring1D(value: 0, velocity: 0)
        shock.step(dt: 5.0, target: 1.0, stiffness: 340, damping: 24)
        XCTAssertTrue(shock.value.isFinite)
        XCTAssertTrue(shock.velocity.isFinite)
    }

    func testLiquidOverflowLayoutAndDragHitTesting() {
        let anchor = LiquidOverflowAnchor(
            platterFrame: CGRect(x: 16, y: 760, width: 350, height: 54),
            moreSlotFrame: CGRect(x: 296, y: 762, width: 70, height: 50),
            bottomMargin: 30
        )
        let bounds = CGRect(x: 0, y: 0, width: 402, height: 874)
        let safe = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)

        // 9 items (8 unpinned + customize) on tall portrait phone: anchors at platter maxY, fits without scroll
        let tallMetrics = LiquidOverflowLayout.menuMetrics(
            for: 9,
            hasSeparatorBeforeLast: true,
            anchor: anchor,
            containerBounds: bounds,
            safeArea: safe
        )
        XCTAssertEqual(tallMetrics.frame.maxY, anchor.platterFrame.maxY, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(tallMetrics.frame.minY, safe.top + 16 - 0.5)
        XCTAssertFalse(tallMetrics.scrollable)
        XCTAssertEqual(tallMetrics.rowHeight, 44)

        // Hit-testing each row including separator gap before customize row
        for idx in 0..<9 {
            let rowRect = LiquidOverflowLayout.rowFrame(
                at: idx,
                itemCount: 9,
                contentWidth: tallMetrics.frame.width,
                rowHeight: tallMetrics.rowHeight,
                hasSeparatorBeforeLast: true
            )
            let hit = LiquidOverflowLayout.rowIndex(
                at: CGPoint(x: rowRect.midX, y: rowRect.midY),
                itemCount: 9,
                rowHeight: tallMetrics.rowHeight,
                hasSeparatorBeforeLast: true
            )
            XCTAssertEqual(hit, idx)
        }

        // Short landscape height: caps height and enables scroll
        let landscapeAnchor = LiquidOverflowAnchor(
            platterFrame: CGRect(x: 60, y: 310, width: 320, height: 48),
            moreSlotFrame: CGRect(x: 310, y: 312, width: 66, height: 44),
            bottomMargin: 20
        )
        let landscapeBounds = CGRect(x: 0, y: 0, width: 874, height: 402)
        let landscapeMetrics = LiquidOverflowLayout.menuMetrics(
            for: 9,
            hasSeparatorBeforeLast: true,
            anchor: landscapeAnchor,
            containerBounds: landscapeBounds,
            safeArea: UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59)
        )
        XCTAssertEqual(landscapeMetrics.rowHeight, 38)
        XCTAssertTrue(landscapeMetrics.scrollable)
        XCTAssertLessThan(landscapeMetrics.frame.height, landscapeMetrics.contentHeight)
    }

    func testCompactShellUpdateBeforeAndAfterLoadDoesNotCrash() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Upstream UIKit reference requires iOS 26") }
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Connection.self, configurations: config)
        let controller = MagpieCompactShellController(app: AppModel(), modelContainer: container)

        // Exact makeUIViewController sequence: update called before accessing .view
        controller.update(
            selection: .agents,
            pinnedTabs: TabStore.defaultPinned,
            unpinnedTabs: TabStore.shared.unpinnedTabs,
            openMoreOnAppear: false
        )

        controller.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        controller.view.layoutIfNeeded()

        // 4 pinned tabs + 1 More slot = 5 tabs total (no detached button)
        XCTAssertEqual(controller.barController.systemBar.tabs.count, TabStore.defaultPinned.count + 1)

        // Switch to an overflow page hosted under the More slot
        controller.update(
            selection: .library,
            pinnedTabs: TabStore.defaultPinned,
            unpinnedTabs: TabStore.shared.unpinnedTabs,
            openMoreOnAppear: false
        )
        XCTAssertEqual(controller.barController.systemBar.selectedTab?.identifier, "magpie.tab.more")
    }
}
