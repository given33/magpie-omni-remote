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
    private var launchOptions: [UIApplication.LaunchOptionsKey: Any]?
#if canImport(Expo) && canImport(React)
    private var factoryDelegate: MagpieReactNativeFactoryDelegate?
    private var factory: ExpoReactNativeFactory?
#endif

    private init() {}

    func configureLaunchOptions(_ options: [UIApplication.LaunchOptionsKey: Any]?) {
        launchOptions = options
    }

    func rootView(initialProps props: InitialProps) -> UIView {
        update(initialProps: props)
        if let persistentRootView { return persistentRootView }
#if canImport(Expo) && canImport(React)
        let delegate = MagpieReactNativeFactoryDelegate()
        delegate.dependencyProvider = RCTAppDependencyProvider()
        let factory = ExpoReactNativeFactory(delegate: delegate)
        factoryDelegate = delegate
        self.factory = factory
        let view = factory.rootViewFactory.view(
            withModuleName: "T3Sessions",
            initialProperties: props.dictionary,
            launchOptions: launchOptions
        )
        persistentRootView = view
        return view
#else
        let label = UILabel()
        label.text = "T3 Code requires the CocoaPods workspace build."
        label.numberOfLines = 0
        label.textAlignment = .center
        label.accessibilityIdentifier = "magpie-rn-unavailable"
        persistentRootView = label
        return label
#endif
    }

    func update(initialProps props: InitialProps) {
        guard props != initialProps else { return }
        initialProps = props
#if canImport(Expo) && canImport(React)
        // RN 0.88 uses this Fabric surface proxy; appProperties updates the same surface.
        if let root = persistentRootView as? RCTSurfaceHostingProxyRootView {
            root.appProperties = props.dictionary
        }
#endif
    }

    func updateLayout(bottomTabInset: CGFloat) {
        guard let props = initialProps else { return }
        update(initialProps: props.updating(bottomTabInset: bottomTabInset))
    }

    func updateAppearance(isForeground: Bool, colorScheme: String) {
        self.isForeground = isForeground
        persistentRootView?.isUserInteractionEnabled = isForeground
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
