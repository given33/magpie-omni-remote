import UIKit
#if canImport(Expo)
@preconcurrency internal import Expo

/// D: install with @UIApplicationDelegateAdaptor(MagpieExpoAppDelegate.self).
/// Expo's base forwards subscriber lifecycle, URL and background-session callbacks.
/// SwiftUI remains the owner of the scene, window and root view controller.
@MainActor
final class MagpieExpoAppDelegate: ExpoAppDelegate {
    private var fallbackWindow: UIWindow?

    @objc var window: UIWindow? {
        get { magpieSceneWindow() ?? fallbackWindow }
        set { fallbackWindow = newValue }
    }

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
    private var fallbackWindow: UIWindow?

    @objc var window: UIWindow? {
        get { magpieSceneWindow() ?? fallbackWindow }
        set { fallbackWindow = newValue }
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        T3ReactNativeHost.shared.configureLaunchOptions(launchOptions)
        return true
    }
}
#endif

@MainActor
private func magpieSceneWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    for scene in scenes where scene.activationState == .foregroundActive {
        if let activeKey = scene.windows.first(where: \.isKeyWindow) { return activeKey }
    }
    let windows = scenes.flatMap(\.windows)
    return windows.first(where: \.isKeyWindow) ?? windows.first(where: { !$0.isHidden }) ?? scenes.first?.windows.first
}
