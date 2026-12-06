import SwiftUI
import UIKit

/// Mount the singleton surface in the existing SwiftUI tab hierarchy.
@MainActor
struct T3ReactNativeTabView: UIViewRepresentable {
    var initialProps: T3ReactNativeHost.InitialProps
    var host: T3ReactNativeHost = .shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    func makeUIView(context: Context) -> T3ReactNativeContainerView {
        T3ReactNativeContainerView(host: host, initialProps: initialProps)
    }

    func updateUIView(_ uiView: T3ReactNativeContainerView, context: Context) {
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
    private let presenter = UIViewController()
    private let root: UIView
    private(set) var measuredBottomTabInset: CGFloat = 0

    init(host: T3ReactNativeHost, initialProps: T3ReactNativeHost.InitialProps) {
        self.host = host
        root = host.rootView(initialProps: initialProps)
        super.init(frame: .zero)
        presenter.view.backgroundColor = .clear
        presenter.definesPresentationContext = true
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { detach() } else { attach() }
    }

    private func attach() {
        guard presenter.parent == nil else { return }
        var responder: UIResponder? = next
        while let candidate = responder, !(candidate is UIViewController) { responder = candidate.next }
        guard let owner = responder as? UIViewController else { return }
        owner.addChild(presenter)
        addSubview(presenter.view)
        presenter.view.frame = bounds
        presenter.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // addSubview detaches the retained surface from any obsolete SwiftUI container.
        presenter.view.addSubview(root)
        root.frame = presenter.view.bounds
        root.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        presenter.didMove(toParent: owner)
        host.setModalPresenter(presenter)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if window != nil && presenter.parent == nil { attach() }
        guard let window else { return }
        let rootFrame = convert(bounds, to: window)
        let tabBar = presenter.tabBarController?.tabBar
        var inset: CGFloat = 0
        if let tabBar, !tabBar.isHidden, tabBar.alpha > 0, tabBar.window === window {
            let barFrame = tabBar.convert(tabBar.bounds, to: window)
            if rootFrame.intersects(barFrame) {
                // Includes space below a floating bar, only when it overlaps this surface.
                inset = max(0, rootFrame.maxY - max(rootFrame.minY, barFrame.minY))
            }
        } else {
            // UIKit already measures safe-area reservations in the actual responder hierarchy.
            inset = max(0, safeAreaInsets.bottom - window.safeAreaInsets.bottom)
        }
        let scale = window.screen.scale
        inset = ceil(inset * scale) / scale
        if inset != measuredBottomTabInset {
            measuredBottomTabInset = inset
            host.updateLayout(bottomTabInset: inset)
        }
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    func detach() {
        if root.superview === presenter.view {
            host.setModalPresenter(nil)
            root.removeFromSuperview()
        }
        guard presenter.parent != nil else { return }
        presenter.willMove(toParent: nil)
        presenter.view.removeFromSuperview()
        presenter.removeFromParent()
        // The host retains the surface and Factory after tab removal.
    }
}
