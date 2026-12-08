import Foundation
import XCTest
@testable import MagpieOmni

@MainActor
final class WhatsNewTests: XCTestCase {
    private func makeIsolatedDefaults() -> (defaults: UserDefaults, cleanup: () -> Void) {
        let suiteName = "app.magpie.tests.whatsnew.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let cleanup = {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }
        return (defaults, cleanup)
    }

    func testExactVersionResolutionAndNormalization() throws {
        let newest = try XCTUnwrap(WhatsNewCatalog.resolve(version: "v0.3.0", platform: .mobile))
        XCTAssertEqual(newest.version, "0.3.0")
        XCTAssertEqual(newest.displayVersion, "0.3.0")
        XCTAssertEqual(newest.releaseNotesURL.absoluteString, "https://github.com/zxfccmm4/magpie-remote/releases/tag/v0.3.0")
        XCTAssertEqual(newest.features.count, 5)

        let latest = try XCTUnwrap(WhatsNewCatalog.resolve(version: "v0.2.9", platform: .mobile))
        XCTAssertEqual(latest.version, "0.2.9")
        XCTAssertEqual(latest.displayVersion, "0.2.9")
        XCTAssertEqual(latest.features.count, 4)

        let resolved = try XCTUnwrap(WhatsNewCatalog.resolve(version: "v0.2.7", platform: .mobile))
        XCTAssertEqual(resolved.version, "0.2.7")
        XCTAssertEqual(resolved.displayVersion, "0.2.7")
        XCTAssertEqual(resolved.releaseNotesURL.absoluteString, "https://github.com/zxfccmm4/magpie-remote/releases/tag/v0.2.7")
        XCTAssertEqual(resolved.features.count, 5)

        let older = try XCTUnwrap(WhatsNewCatalog.resolve(version: "0.2.0", platform: .mobile))
        XCTAssertEqual(older.version, "0.2.0")
        XCTAssertEqual(older.displayVersion, "0.2.0")
        XCTAssertEqual(older.features.count, 4)
    }

    func testUnknownVersionFallsBackToLatestReleasePreservingDisplayVersion() throws {
        let resolved = try XCTUnwrap(WhatsNewCatalog.resolve(version: "0.9.0", platform: .mobile))
        XCTAssertEqual(resolved.version, "0.3.0")
        XCTAssertEqual(resolved.displayVersion, "0.9.0")
        XCTAssertEqual(resolved.releaseNotesURL, WhatsNewCatalog.fallbackReleaseNotesURL)
        XCTAssertFalse(resolved.features.isEmpty)
    }

    func testPlatformFilteringExcludesOtherPlatformFeatures() throws {
        let sampleRelease = WhatsNewRelease(
            version: "1.0.0",
            releaseNotesURL: WhatsNewCatalog.fallbackReleaseNotesURL,
            features: [
                WhatsNewFeature(
                    id: "all",
                    symbolName: "sparkles",
                    accentColor: .indigo,
                    title: "All",
                    summary: "All platforms",
                    platform: .all
                ),
                WhatsNewFeature(
                    id: "mobile",
                    symbolName: "iphone",
                    accentColor: .green,
                    title: "Mobile",
                    summary: "Mobile only",
                    platform: .mobile
                ),
                WhatsNewFeature(
                    id: "desktop",
                    symbolName: "macwindow",
                    accentColor: .blue,
                    title: "Desktop",
                    summary: "Desktop only",
                    platform: .desktop
                ),
            ]
        )

        let mobileResolved = try XCTUnwrap(
            WhatsNewCatalog.resolve(version: "1.0.0", platform: .mobile, releases: [sampleRelease])
        )
        XCTAssertEqual(mobileResolved.features.map(\.id), ["all", "mobile"])

        let desktopResolved = try XCTUnwrap(
            WhatsNewCatalog.resolve(version: "1.0.0", platform: .desktop, releases: [sampleRelease])
        )
        XCTAssertEqual(desktopResolved.features.map(\.id), ["all", "desktop"])
    }

    func testLocalPersistenceTriggersOncePerVersionAndReTriggersOnBump() {
        let env = makeIsolatedDefaults()
        defer { env.cleanup() }

        let storeV1 = WhatsNewStore(
            defaults: env.defaults,
            platform: .mobile,
            currentVersionProvider: { "0.2.7" },
            forcePreviewProvider: { false },
            previewVersionProvider: { nil }
        )

        XCTAssertNil(storeV1.lastSeenVersion)
        XCTAssertTrue(storeV1.shouldAutoPresent)

        storeV1.presentManually()
        XCTAssertNotNil(storeV1.activePresentation)
        storeV1.dismiss()
        XCTAssertNil(storeV1.activePresentation)
        XCTAssertEqual(storeV1.lastSeenVersion, "0.2.7")
        XCTAssertFalse(storeV1.shouldAutoPresent)

        // 模拟设备本地升级到新版本后重新读取本地存储
        let storeV2 = WhatsNewStore(
            defaults: env.defaults,
            platform: .mobile,
            currentVersionProvider: { "0.2.8" },
            forcePreviewProvider: { false },
            previewVersionProvider: { nil }
        )
        XCTAssertTrue(storeV2.shouldAutoPresent)

        storeV2.presentManually()
        storeV2.handleSheetDismissed()
        XCTAssertEqual(storeV2.lastSeenVersion, "0.2.8")
        XCTAssertFalse(storeV2.shouldAutoPresent)
    }

    func testForcePreviewSwitchOverridesSeenVersion() {
        let env = makeIsolatedDefaults()
        defer { env.cleanup() }

        let store = WhatsNewStore(
            defaults: env.defaults,
            platform: .mobile,
            currentVersionProvider: { "0.2.7" },
            forcePreviewProvider: { true },
            previewVersionProvider: { nil }
        )

        store.markCurrentVersionSeen()
        XCTAssertEqual(store.lastSeenVersion, "0.2.7")
        XCTAssertTrue(store.shouldAutoPresent)
    }

    func testDelayedAutomaticPresentationWaitsForReadyStateAndHidesCloseButton() async throws {
        let env = makeIsolatedDefaults()
        defer { env.cleanup() }

        let store = WhatsNewStore(
            defaults: env.defaults,
            platform: .mobile,
            currentVersionProvider: { "0.2.7" },
            forcePreviewProvider: { false },
            previewVersionProvider: { nil }
        )

        // 未就绪时不触发
        store.scheduleAutomaticPresentationIfNeeded(isReady: false, delay: .milliseconds(30))
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertNil(store.activePresentation)

        // 就绪后延迟弹出，且自动模式不显示关闭按钮
        store.scheduleAutomaticPresentationIfNeeded(isReady: true, delay: .milliseconds(30))
        try await Task.sleep(for: .milliseconds(90))
        await Task.yield()
        let presentation = try XCTUnwrap(store.activePresentation)
        XCTAssertEqual(presentation.source, .automatic)
        XCTAssertFalse(presentation.showsCloseButton)

        store.dismiss()
        XCTAssertNil(store.activePresentation)

        // 同一生命周期内不再自动重复弹出
        store.scheduleAutomaticPresentationIfNeeded(isReady: true, delay: .milliseconds(20))
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertNil(store.activePresentation)
    }

    func testManualPresentationShowsCloseButtonEvenWhenAlreadySeen() throws {
        let env = makeIsolatedDefaults()
        defer { env.cleanup() }

        let store = WhatsNewStore(
            defaults: env.defaults,
            platform: .mobile,
            currentVersionProvider: { "0.2.7" },
            forcePreviewProvider: { false },
            previewVersionProvider: { nil }
        )
        store.markCurrentVersionSeen()
        XCTAssertFalse(store.shouldAutoPresent)

        store.presentManually()
        let presentation = try XCTUnwrap(store.activePresentation)
        XCTAssertEqual(presentation.source, .manual)
        XCTAssertTrue(presentation.showsCloseButton)
    }
}
