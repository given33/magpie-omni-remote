import SwiftUI
import UIKit

/// Mount the singleton surface in the existing SwiftUI tab hierarchy.
@MainActor
struct T3ReactNativeTabView: UIViewRepresentable {
    var initialProps: T3ReactNativeHost.InitialProps
    var host: T3ReactNativeHost = .shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.magpieFloatingBarHeight) private var floatingBarHeight

    func makeUIView(context: Context) -> T3ReactNativeContainerView {
        T3ReactNativeContainerView(host: host, initialProps: initialProps, floatingBarHeight: floatingBarHeight)
    }

    func updateUIView(_ uiView: T3ReactNativeContainerView, context: Context) {
        uiView.compactTabLayout = horizontalSizeClass == .compact
        uiView.floatingBarHeight = floatingBarHeight
        uiView.updateSurfaceLayout()
        let scheme = colorScheme == .dark ? "dark" : "light"
        let container = host.activeContainer as? T3ReactNativeContainerView ?? uiView
        let props = initialProps.updating(bottomTabInset: container.measuredBottomTabInset, colorScheme: scheme)
        host.update(initialProps: props)
        host.updateAppearance(isForeground: scenePhase == .active, colorScheme: scheme)
        uiView.setNeedsLayout()
    }

    static func dismantleUIView(_ uiView: T3ReactNativeContainerView, coordinator: ()) {
        uiView.detach()
    }
}

@MainActor
final class T3ReactNativeContainerView: UIView {
    private let host: T3ReactNativeHost
    private(set) var measuredBottomTabInset: CGFloat = 0
    private var keyboardActive = false
    private var stableBottomInset: CGFloat?
    private weak var measuredWindow: UIWindow?
    private var measuredWindowSize: CGSize?
    var compactTabLayout = false {
        didSet {
            if oldValue != compactTabLayout {
                stableBottomInset = nil
                setNeedsLayout()
            }
        }
    }
    var floatingBarHeight: CGFloat {
        didSet {
            if oldValue != floatingBarHeight { setNeedsLayout() }
        }
    }

    init(host: T3ReactNativeHost, initialProps: T3ReactNativeHost.InitialProps, floatingBarHeight: CGFloat = 0) {
        self.host = host
        self.floatingBarHeight = floatingBarHeight
        if let existing = host.initialProps,
           existing.hostId == initialProps.hostId,
           existing.generation == initialProps.generation {
            measuredBottomTabInset = CGFloat(existing.bottomTabInset)
            let preservedProps = initialProps.updating(
                bottomTabInset: initialProps.bottomTabInset == 0 ? existing.bottomTabInset : nil,
                colorScheme: initialProps.colorScheme ?? existing.colorScheme
            )
            _ = host.rootView(initialProps: preservedProps)
        } else {
            _ = host.rootView(initialProps: initialProps)
        }
        super.init(frame: .zero)
        backgroundColor = .clear
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow(_:)),
            name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardDidHide(_:)),
            name: UIResponder.keyboardDidHideNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(sceneDidActivate(_:)),
            name: UIScene.didActivateNotification, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { detach() } else { attach() }
    }

    private func attach() {
        guard host.activeContainer !== self else { return }
        var responder: UIResponder? = next
        while let candidate = responder, !(candidate is UIViewController) { responder = candidate.next }
        guard let owner = responder as? UIViewController else { return }
        host.attachSurface(to: owner, container: self)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if window != nil && host.activeContainer !== self { attach() }
        updateSurfaceLayout()
    }

    @objc private func keyboardWillShow(_ notification: Notification) {
        guard let window, host.activeContainer === self else { return }
        if let screen = notification.object as? UIScreen, screen !== window.screen { return }
        if let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
           frame.width.rounded() < window.screen.bounds.width.rounded() {
            keyboardActive = false
            setNeedsLayout()
            return
        }
        keyboardActive = true
    }

    @objc private func keyboardDidHide(_ notification: Notification) {
        if let screen = notification.object as? UIScreen, screen !== window?.screen { return }
        keyboardActive = false
        setNeedsLayout()
    }

    @objc private func sceneDidActivate(_ notification: Notification) {
        guard let window, let scene = notification.object as? UIWindowScene,
              window.windowScene === scene, host.activeContainer === self else { return }
        // The keyboard can be dismissed while this scene is suspended.
        let guide = window.keyboardLayoutGuide.layoutFrame
        keyboardActive = guide.maxY >= window.bounds.maxY - 0.5 && guide.height > window.safeAreaInsets.bottom
        updateSurfaceLayout()
        setNeedsLayout()
    }

    func updateSurfaceLayout() {
        guard let window, host.activeContainer === self, !bounds.isEmpty else { return }
        if measuredWindow !== window || measuredWindowSize != window.bounds.size {
            measuredWindow = window
            measuredWindowSize = window.bounds.size
            stableBottomInset = nil
        }
        let tabBar = host.surfaceViewController.tabBarController?.tabBar
        let barFrame: CGRect?
        if let tabBar, tabBar.window === window, !tabBar.isHidden {
            barFrame = tabBar.convert(tabBar.bounds, to: window)
        } else {
            barFrame = nil
        }
        let frame = convert(bounds, to: window)
        let extendUnderBar = compactTabLayout || tabBar?.window === window || floatingBarHeight > 0 || stableBottomInset != nil
        let gap = extendUnderBar ? max(0, window.bounds.maxY - frame.maxY) : 0
        let surface = host.surfaceViewController.view!
        let target = CGRect(origin: bounds.origin, size: CGSize(width: bounds.width, height: bounds.height + gap))
        if surface.frame != target { surface.frame = target }
        var inset = Self.bottomTabInset(root: surface.convert(surface.bounds, to: window), window: window.bounds,
            windowSafeBottom: window.safeAreaInsets.bottom, tabBar: barFrame,
            floatingBarHeight: floatingBarHeight, scale: window.screen.scale)
        // During scene activation UIKit may temporarily detach the entire tab controller.
        // Keep the last actual overlap for this window, including across surface parking.
        if let stableBottomInset, keyboardActive || inset <= window.safeAreaInsets.bottom {
            inset = stableBottomInset
        } else if compactTabLayout && inset <= window.safeAreaInsets.bottom {
            inset = T3ReactNativeHost.estimatedInset(window)
        } else if !keyboardActive, inset > window.safeAreaInsets.bottom {
            stableBottomInset = inset
        }
        if inset != measuredBottomTabInset || host.initialProps?.bottomTabInset != Double(inset) {
            measuredBottomTabInset = inset
            host.updateLayout(bottomTabInset: inset)
        }
    }

    static func bottomTabInset(root: CGRect, window: CGRect, windowSafeBottom: CGFloat,
                               tabBar: CGRect?, floatingBarHeight: CGFloat, scale: CGFloat) -> CGFloat {
        let overlap = bottomOverlap(root: root, window: window, windowSafeBottom: windowSafeBottom, tabBar: tabBar)
        let floating = floatingBarHeight > 0 ? floatingBarHeight + windowSafeBottom : 0
        return ceil(max(overlap, floating) * scale) / scale
    }

    static func bottomOverlap(root: CGRect, window: CGRect, windowSafeBottom: CGFloat, tabBar: CGRect?) -> CGFloat {
        let safeEdge = window.maxY - windowSafeBottom
        var top = safeEdge
        if let tabBar, tabBar.maxY >= safeEdge - 32, tabBar.minY < window.maxY, root.intersects(tabBar) {
            top = min(top, tabBar.minY)
        }
        return max(0, min(root.maxY, window.maxY) - max(root.minY, top))
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        updateSurfaceLayout()
        setNeedsLayout()
    }

    func detach() {
        keyboardActive = false
        host.detachSurface(from: self)
    }
}
