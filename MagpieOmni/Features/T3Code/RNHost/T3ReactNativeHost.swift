import UIKit
#if canImport(Expo) && canImport(React)
@preconcurrency internal import Expo
internal import ExpoModulesCore
@preconcurrency import React
import ReactAppDependencyProvider
#endif

/// One runtime and one surface for the lifetime of Magpie's process.
@MainActor
final class T3ReactNativeHost {
    // B owns the credential-free wire contract; the host uses the same value type.
    typealias InitialProps = MagpieHostInitialProps

    static let shared = T3ReactNativeHost()
    private(set) var initialProps: InitialProps?
    private(set) var isForeground = true
    private var persistentRootView: UIView?
    let surfaceViewController: UIViewController
    private(set) weak var activeContainer: UIView?
    private weak var fadedTabBar: UITabBar?
    private var parkingTask: Task<Void, Never>?
    private var prewarmHostView: UIView?
    private var windowObservers: [NSObjectProtocol] = []
    private var launchOptions: [UIApplication.LaunchOptionsKey: Any]?
#if canImport(Expo) && canImport(React)
    private var factoryDelegate: MagpieReactNativeFactoryDelegate?
    private var factory: ExpoReactNativeFactory?
#endif

    init(rootView: UIView? = nil) {
        surfaceViewController = UIViewController()
        surfaceViewController.definesPresentationContext = true
        surfaceViewController.view.backgroundColor = .clear
        if let rootView { installRoot(rootView) }
    }

    func configureLaunchOptions(_ options: [UIApplication.LaunchOptionsKey: Any]?) {
        launchOptions = options
    }

    func prewarm(initialProps props: InitialProps) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let window = activeWindow
        let parked = activeContainer == nil
        let inset = props.bottomTabInset == 0 ? prewarmBottomInset(in: activeContainer?.window ?? window) : nil
        let effective = props.updating(bottomTabInset: inset,
                                       colorScheme: window.map { $0.traitCollection.userInterfaceStyle == .dark ? "dark" : "light" })
        _ = rootView(initialProps: effective)
        if parked && window?.rootViewController == nil && windowObservers.isEmpty {
            // Scene activation and key-window installation can arrive in either order on launch.
            for name in [UIScene.didActivateNotification, UIWindow.didBecomeKeyNotification, UIWindow.didBecomeVisibleNotification] {
                windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.parkSurfaceIfPossible() }
                })
            }
        }
        parkSurfaceIfPossible()
    }

    private var activeWindow: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive && $0.keyWindow != nil })?.keyWindow
            ?? scenes.first(where: { $0.activationState == .foregroundInactive && $0.keyWindow != nil })?.keyWindow
    }

    func prewarmBottomInset(in window: UIWindow?) -> CGFloat? {
        // Host activation can replace the connection generation while the same surface stays visible.
        if let container = activeContainer as? T3ReactNativeContainerView, container.measuredBottomTabInset > 0 {
            return container.measuredBottomTabInset
        }
        return window.map { Self.estimatedInset($0) }
    }

    static func estimatedInset(_ window: UIWindow) -> CGFloat {
        window.safeAreaInsets.bottom + (window.traitCollection.horizontalSizeClass == .compact ? 49 : 0)
    }

    func parkSurfaceIfPossible() {
        guard persistentRootView != nil, activeContainer == nil,
              let window = activeWindow else { return }
        parkSurface(in: window)
    }

    func parkSurface(in window: UIWindow) {
        guard persistentRootView != nil, activeContainer == nil,
              let owner = window.rootViewController, owner !== surfaceViewController else { return }
        stopWaitingForWindow()
        if initialProps?.bottomTabInset == 0 { updateLayout(bottomTabInset: Self.estimatedInset(window)) }
        let host = prewarmHostView ?? UIView()
        prewarmHostView = host
        host.alpha = 0.001
        host.isUserInteractionEnabled = false
        host.accessibilityElementsHidden = true
        host.frame = owner.view.bounds
        host.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if host.superview !== owner.view { owner.view.insertSubview(host, at: 0) }
        moveSurface(to: owner, container: host)
        surfaceViewController.view.isUserInteractionEnabled = false
        host.layoutIfNeeded()
    }

    private func moveSurface(to owner: UIViewController, container: UIView) {
        let surface = surfaceViewController
        if surface.parent !== owner || surface.view.superview !== container {
            surface.willMove(toParent: nil)
            surface.view.removeFromSuperview()
            surface.removeFromParent()
            owner.addChild(surface)
            container.addSubview(surface.view)
            surface.didMove(toParent: owner)
        }
        surface.view.frame = container.bounds
        surface.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        setModalPresenter(surface)
    }

    func attachSurface(to owner: UIViewController, container: UIView) {
        parkingTask?.cancel()
        if activeContainer !== container { resetVoiceOverlay() }
        activeContainer = container
        moveSurface(to: owner, container: container)
        surfaceViewController.view.isUserInteractionEnabled = isForeground
        removeEmptyPrewarmHost()
    }

    func detachSurface(from container: UIView) {
        guard activeContainer === container else { return }
        resetVoiceOverlay()
        activeContainer = nil
        let surface = surfaceViewController
        surface.willMove(toParent: nil)
        surface.view.removeFromSuperview()
        surface.removeFromParent()
        surface.view.isUserInteractionEnabled = false
        parkingTask?.cancel()
        // UIKit must finish its current window/Tab transition before the surface is parked.
        parkingTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self, self.activeContainer == nil else { return }
            self.parkSurfaceIfPossible()
        }
    }

    func setVoiceOverlayVisible(_ visible: Bool) {
        let hide = visible && isForeground && activeContainer?.window != nil
        let bar = hide ? surfaceViewController.tabBarController?.tabBar : nil
        if let previous = fadedTabBar, previous !== bar {
            animateTabBar(previous, visible: true)
        }
        fadedTabBar = bar
        if let bar { animateTabBar(bar, visible: false) }
    }

    private func animateTabBar(_ bar: UITabBar, visible: Bool) {
        bar.isUserInteractionEnabled = visible
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.16,
                       delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            bar.alpha = visible ? 1 : 0
        }
    }

    private func resetVoiceOverlay() {
        if self === Self.shared, MagpieOmniBridgeCoordinator.shared.voiceOverlayVisible {
            MagpieOmniBridgeCoordinator.shared.setVoiceOverlayVisible(false)
        }
        setVoiceOverlayVisible(false)
    }

    private func installRoot(_ root: UIView) {
        persistentRootView = root
        root.frame = surfaceViewController.view.bounds
        root.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        surfaceViewController.view.addSubview(root)
        setModalPresenter(surfaceViewController)
    }

    private func stopWaitingForWindow() {
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        windowObservers.removeAll()
    }

    func removeEmptyPrewarmHost() {
        stopWaitingForWindow()
        guard let host = prewarmHostView, host.subviews.isEmpty else { return }
        host.removeFromSuperview()
        prewarmHostView = nil
    }

    func rootView(initialProps props: InitialProps) -> UIView {
        let effectiveProps: InitialProps
        if persistentRootView != nil,
           let current = initialProps,
           current.hostId == props.hostId,
           current.environmentId == props.environmentId,
           current.generation == props.generation || current.generation == 1 {
            effectiveProps = props.updating(
                bottomTabInset: props.bottomTabInset == 0 ? current.bottomTabInset : nil,
                colorScheme: props.colorScheme ?? current.colorScheme
            )
        } else {
            effectiveProps = props
        }
        update(initialProps: effectiveProps)
        if let persistentRootView { return persistentRootView }
#if canImport(Expo) && canImport(React)
        let delegate = MagpieReactNativeFactoryDelegate()
        delegate.dependencyProvider = RCTAppDependencyProvider()
        let factory = ExpoReactNativeFactory(delegate: delegate)
        factoryDelegate = delegate
        self.factory = factory
        let view = factory.rootViewFactory.view(
            withModuleName: "T3Sessions",
            initialProperties: effectiveProps.dictionary,
            launchOptions: launchOptions
        )
        installRoot(view)
        return view
#else
        let label = UILabel()
        label.text = "T3 Code requires the CocoaPods workspace build."
        label.numberOfLines = 0
        label.textAlignment = .center
        label.accessibilityIdentifier = "magpie-rn-unavailable"
        installRoot(label)
        return label
#endif
    }

    func update(initialProps props: InitialProps) {
        let surfaceProps: InitialProps
        if let current = initialProps, persistentRootView != nil,
           current.hostId == props.hostId, current.generation == props.generation,
           current.environmentId == props.environmentId, current.permissions == props.permissions,
           current.httpBaseUrl != props.httpBaseUrl {
            surfaceProps = current.updating(bottomTabInset: CGFloat(props.bottomTabInset), colorScheme: props.colorScheme)
        } else {
            surfaceProps = props
        }
        guard surfaceProps != initialProps else { return }
        initialProps = surfaceProps
#if canImport(Expo) && canImport(React)
        // RN 0.88 uses this Fabric surface proxy; appProperties updates the same surface.
        if let root = persistentRootView as? RCTSurfaceHostingProxyRootView {
            root.appProperties = surfaceProps.dictionary
        }
#endif
    }

    func updateLayout(bottomTabInset: CGFloat) {
        guard let props = initialProps else { return }
        update(initialProps: props.updating(bottomTabInset: bottomTabInset))
    }

    func updateAppearance(isForeground: Bool, colorScheme: String) {
        self.isForeground = isForeground
        if !isForeground { resetVoiceOverlay() }
        surfaceViewController.view.isUserInteractionEnabled = isForeground && activeContainer != nil
        guard let props = initialProps else { return }
        update(initialProps: props.updating(colorScheme: colorScheme))
        // JS AppState receives foreground/background through ExpoAppDelegate forwarding.
    }

    func setModalPresenter(_ presenter: UIViewController?) {
#if canImport(Expo) && canImport(React)
        if let root = persistentRootView as? RCTSurfaceHostingProxyRootView,
           root.responds(to: NSSelectorFromString("setReactViewController:")) {
            root.setValue(presenter, forKey: "reactViewController")
        }
#endif
    }
}

#if canImport(Expo) && canImport(React)
// Expo generates an internal superclass; keep its packages, subscribers,
// delegate handlers and entitlements while exposing the expected Objective-C name.
@objc(ExpoModulesProvider)
final class ExpoModulesProvider: MagpieAutolinkedModulesProvider {
    override func getModuleClasses() -> [ExpoModuleTupleType] {
        super.getModuleClasses() + [(module: MagpieOmniBridgeModule.self, name: nil)]
    }
}

private final class MagpieReactNativeFactoryDelegate: ExpoReactNativeFactoryDelegate {
    override func bundleURL() -> URL? {
        // Both configurations embed a real Hermes bundle; Metro is never required to launch.
        Bundle.main.url(forResource: "main", withExtension: "jsbundle")
    }
}
#endif

extension MagpieHostInitialProps {
    /// Copy the immutable B contract when only UIKit geometry or appearance changes.
    func updating(bottomTabInset: CGFloat? = nil, colorScheme: String? = nil) -> Self {
        Self(
            embeddedMode: embeddedMode, hostId: hostId, environmentId: environmentId,
            hostLabel: hostLabel, httpBaseUrl: httpBaseUrl, wsUrl: wsUrl,
            generation: generation, permissions: permissions, initialThreadId: initialThreadId,
            bottomTabInset: bottomTabInset.map { Double(max(0, $0.isFinite ? $0 : 0)) } ?? self.bottomTabInset,
            colorScheme: colorScheme ?? self.colorScheme
        )
    }

    var dictionary: [String: Any] {
        precondition(embeddedMode == "magpie-omni")
        guard let http = URL(string: httpBaseUrl), let ws = URL(string: wsUrl) else {
            preconditionFailure("T3 host requires valid HTTP and WebSocket URLs")
        }
        precondition(http.scheme == "https")
        precondition(ws.scheme == "wss")
        // Authentication belongs to RNBridge/Keychain, never to surface props.
        [http, ws].forEach {
            precondition($0.host != nil, "T3 host URLs must not carry credentials, queries or fragments")
            precondition($0.user == nil, "T3 host URLs must not carry credentials, queries or fragments")
            precondition($0.password == nil, "T3 host URLs must not carry credentials, queries or fragments")
            precondition($0.query == nil, "T3 host URLs must not carry credentials, queries or fragments")
            precondition($0.fragment == nil, "T3 host URLs must not carry credentials, queries or fragments")
        }
        var result: [String: Any] = [
            "embeddedMode": "magpie-omni", "hostId": hostId,
            "environmentId": environmentId, "hostLabel": hostLabel,
            "httpBaseUrl": httpBaseUrl, "wsUrl": wsUrl, "generation": generation,
            "permissions": ["readOnly": permissions.readOnly, "actions": permissions.actions, "terminal": permissions.terminal],
            "bottomTabInset": max(0, bottomTabInset.isFinite ? bottomTabInset : 0)
        ]
        if let initialThreadId { result["initialThreadId"] = initialThreadId }
        if let colorScheme, ["light", "dark"].contains(colorScheme) { result["colorScheme"] = colorScheme }
        return result
    }
}
