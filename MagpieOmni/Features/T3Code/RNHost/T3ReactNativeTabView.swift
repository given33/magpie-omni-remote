import SwiftUI
import UIKit

/// Mount the singleton surface in the existing SwiftUI tab hierarchy.
@MainActor
struct T3ReactNativeTabView: UIViewRepresentable {
    var initialProps: T3ReactNativeHost.InitialProps
    var host: T3ReactNativeHost = .shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.magpieFloatingBarHeight) private var floatingBarHeight

    func makeUIView(context: Context) -> T3ReactNativeContainerView {
        T3ReactNativeContainerView(host: host, initialProps: initialProps, floatingBarHeight: floatingBarHeight)
    }

    func updateUIView(_ uiView: T3ReactNativeContainerView, context: Context) {
        uiView.floatingBarHeight = floatingBarHeight
        uiView.updateSurfaceLayout()
        let scheme = colorScheme == .dark ? "dark" : "light"
        let props = initialProps.updating(bottomTabInset: uiView.measuredBottomTabInset, colorScheme: scheme)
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

    func updateSurfaceLayout() {
        guard let window, host.activeContainer === self, !bounds.isEmpty else { return }
        let tabBar = host.surfaceViewController.tabBarController?.tabBar
        let barFrame: CGRect?
        if let tabBar, !tabBar.isHidden, tabBar.alpha > 0, tabBar.window === window {
            barFrame = tabBar.convert(tabBar.bounds, to: window)
        } else {
            barFrame = nil
        }
        let frame = convert(bounds, to: window)
        let extendUnderBar = barFrame != nil || floatingBarHeight > 0
        let gap = extendUnderBar ? max(0, window.bounds.maxY - frame.maxY) : 0
        let surface = host.surfaceViewController.view!
        let target = CGRect(origin: bounds.origin, size: CGSize(width: bounds.width, height: bounds.height + gap))
        if surface.frame != target { surface.frame = target }
        let inset = Self.bottomTabInset(root: surface.convert(surface.bounds, to: window), window: window.bounds,
            windowSafeBottom: window.safeAreaInsets.bottom, tabBar: barFrame,
            floatingBarHeight: floatingBarHeight, scale: window.screen.scale)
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
        if let tabBar, tabBar.maxY >= safeEdge, tabBar.minY < window.maxY, root.intersects(tabBar) {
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
        host.detachSurface(from: self)
    }
}
