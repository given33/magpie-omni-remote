import UIKit
#if canImport(Expo)
@preconcurrency internal import Expo

/// D: install with @UIApplicationDelegateAdaptor(MagpieExpoAppDelegate.self).
/// Expo's base forwards subscriber lifecycle, URL and background-session callbacks.
/// SwiftUI remains the owner of the scene, window and root view controller.
@MainActor
final class MagpieExpoAppDelegate: ExpoAppDelegate {
    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        T3ReactNativeHost.shared.configureLaunchOptions(launchOptions)
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }
}
#else
@MainActor
final class MagpieExpoAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        T3ReactNativeHost.shared.configureLaunchOptions(launchOptions)
        return true
    }
}
#endif
