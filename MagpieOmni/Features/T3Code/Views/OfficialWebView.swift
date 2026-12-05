// Adapted from given33/t3code-mobile-open; revision and local changes: upstream/LOCK.json.
import QuickLook
import SwiftUI
import T3MobileCore
import WebKit
import UIKit.UIGestureRecognizerSubclass

@MainActor struct OfficialWebView: UIViewRepresentable {
  @Bindable var model: T3DomainStore
  let session: BrowserSession
  @MainActor final class Container {
    let view: WKWebView
    let coordinator: Coordinator
    init(_ view: WKWebView, _ coordinator: Coordinator) {
      self.view = view; self.coordinator = coordinator
    }
  }
  static func background(_ model: T3DomainStore) -> UIColor {
    guard let hex = model.themeBackground, hex.count == 7, hex.first == "#",
      let value = UInt32(hex.dropFirst(), radix: 16) else { return .systemBackground }
    return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                   green: CGFloat((value >> 8) & 255) / 255,
                   blue: CGFloat(value & 255) / 255, alpha: 1)
  }
  func makeCoordinator() -> Coordinator {
    if let c = model.webContainer?.coordinator, c.s.binding == session.binding { return c }
    return Coordinator(model, session)
  }
  func makeUIView(context: Context) -> WKWebView {
    let c = context.coordinator
    if let container = model.webContainer, container.coordinator === c {
      c.update(session)
      return container.view
    }
    let config = WKWebViewConfiguration()
    config.websiteDataStore = WKWebsiteDataStore(forIdentifier: session.storeID)
    config.preferences.javaScriptCanOpenWindowsAutomatically = false
    config.userContentController.add(WeakScriptMessageHandler(c), name: Wire.handler)
    let args = [
      "origin": session.origin.absoluteString, "route": model.route(session),
    ]
    let json = String(decoding: (try? JSONEncoder().encode(args)) ?? Data("{}".utf8), as: UTF8.self)
    let script = """
      (() => {
        const v = \(json);
        if (location.origin !== v.origin) return;
        globalThis.__T3_NATIVE_VOICE__ = 1;
        const root = document.documentElement;
        const mark = () => document.documentElement?.setAttribute('data-t3m-native-nav', '');
        if (root) mark(); else {
          const observer = new MutationObserver(() => {
            if (document.documentElement) { mark(); observer.disconnect(); }
          });
          observer.observe(document, {childList:true});
        }
        const key = 't3m-restored-this-session', session = '\(session.id.uuidString)';
        if (location.pathname === '/' && v.route !== '/' && sessionStorage.getItem(key) !== session) {
          sessionStorage.setItem(key, session);
          history.replaceState(null, '', v.route);
        }
      })();
      """
    config.userContentController.addUserScript(
      WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    let view = WKWebView(frame: .zero, configuration: config)
    // iOS WebKit presents the system picker for HTML file inputs; do not override its open panel.
    view.uiDelegate = c
    view.scrollView.delegate = c
    view.scrollView.bounces = false
    view.scrollView.contentInsetAdjustmentBehavior = .never
    view.navigationDelegate = c
    view.isOpaque = false
    view.scrollView.keyboardDismissMode = .interactive
    view.allowsBackForwardNavigationGestures = false
    view.allowsLinkPreview = false
    view.underPageBackgroundColor = Self.background(model)
    view.backgroundColor = Self.background(model)
    model.webContainer = Container(view, c)
    c.attach(view)
    return view
  }
  func updateUIView(_ view: WKWebView, context: Context) {
    context.coordinator.update(session)
    view.underPageBackgroundColor = Self.background(model)
    view.backgroundColor = Self.background(model)
  }
  static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
    coordinator.cancelVoice()
    if coordinator.model?.webContainer?.view !== view { coordinator.detach(view) }
  }

  @MainActor
  final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, UIScrollViewDelegate, WKDownloadDelegate,
    WKScriptMessageHandler, QLPreviewControllerDataSource, QLPreviewControllerDelegate
  {
    weak var model: T3DomainStore?, view: WKWebView?
    private(set) var s: BrowserSession
    let policy: T3PinPolicy
    private let voice = LocalDictation()
    private var voiceID: String?
    private var voiceTouch: (point: CGPoint, time: TimeInterval)?
    private var lastKeyboardOverlap: CGFloat = 0
    private var voiceRoute: String?
    private var paintFallback: Task<Void, Never>?
    func update(_ next: BrowserSession) {
      guard next.binding == s.binding else { return }
      if next.id != s.id { cancelVoice(); s = next }
    }
    func recordVoiceTouch(_ point: CGPoint) {
      voiceTouch = (point, ProcessInfo.processInfo.systemUptime)
    }
    @objc func cancelVoice() {
      voiceID = nil; voiceTouch = nil; voice.cancel()
    }
    private func handleVoice(_ event: BridgeEvent) {
      let type: String, payload: [String: Any]
      switch event {
      case let .voiceStart(id, x, y, width):
        type = "voice-start"; payload = ["id": id, "x": x, "y": y, "width": width]
      case let .voiceStop(id): type = "voice-stop"; payload = ["id": id]
      case let .voiceCancel(id): type = "voice-cancel"; payload = ["id": id]
      default: return
      }
      guard let id = payload["id"] as? String, id.hasPrefix("t3m-"), id.count < 64 else { return }
      if type == "voice-cancel", voiceID == id { cancelVoice(); return }
      if type == "voice-stop", voiceID == id {
        if !voice.requesting { voice.stop() }
        return
      }
      guard type == "voice-start", voiceID == nil, model?.painted == true, s.actions,
        UIApplication.shared.applicationState == .active, let web = view,
        let touch = voiceTouch, ProcessInfo.processInfo.systemUptime - touch.time < 1.2,
        let x = payload["x"] as? Double, let y = payload["y"] as? Double,
        let width = payload["width"] as? Double, width > 0, width.isFinite else { return }
      let scale = web.bounds.width / CGFloat(width)
      guard hypot(touch.point.x - CGFloat(x) * scale, touch.point.y - CGFloat(y) * scale) < 44 else { return }
      voiceTouch = nil; voiceID = id; voice.text = ""
      voice.event = { [weak self] status, message, level in
        guard let self, self.voiceID == id else { return }
        var result: [String: Any] = ["id": id, "status": status]
        if let message { result[status == "final" ? "text" : "message"] = message }
        if let level { result["level"] = level }
        self.voiceEvent(result)
        if status == "final" || status == "error" || status == "permission-ready" { self.voiceID = nil }
      }
      Task { [weak self] in
        guard let self, self.voiceID == id else { return }
        await self.voice.start(locale: UserDefaults.standard.string(forKey: "dsh.voice.locale") ?? "",
                               freshGestureAfterPermissions: true)
      }
    }
    private var downloads: [ObjectIdentifier: URL] = [:], previewURL: URL?, boot: Task<Void, Never>?
    init(_ model: T3DomainStore, _ s: BrowserSession) {
      self.model = model
      self.s = s
      policy = T3PinPolicy(endpoint: s.endpoint, fingerprint: s.fingerprint)
    }
    private var current: Bool { model?.session?.binding == s.binding && s.expiresAt > Date() }
    func attach(_ v: WKWebView) {
      view = v
      model?.browser = self
      let touch = VoiceTouchObserver(target: nil, action: nil)
      touch.cancelsTouchesInView = false
      touch.delaysTouchesBegan = false
      touch.delaysTouchesEnded = false
      touch.began = { [weak self] point in self?.recordVoiceTouch(point) }
      v.addGestureRecognizer(touch)
      NotificationCenter.default.addObserver(self, selector: #selector(cancelVoice),
        name: UIApplication.didEnterBackgroundNotification, object: nil)
      for name in [
        UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillChangeFrameNotification,
        UIResponder.keyboardWillHideNotification,
      ] {
        NotificationCenter.default.addObserver(
          self, selector: #selector(keyboard(_:)), name: name, object: nil)
      }
      boot = Task { [weak self, weak v] in
        guard let self, let v else { return }
        do {
          // Navigation delegates don't cover fetch/images. Block other network authorities,
          // including a different port on the cookie's own host, for all resource types.
          let escaped = NSRegularExpression.escapedPattern(for: s.endpoint.authority)
            .replacingOccurrences(of: "\\-", with: "-")
          let port = s.origin.port == nil ? "(:443)?" : ""
          // blob: and data: image previews do not match the network-scheme blocker.
          // They stay inside the pinned main document; navigation still rejects both schemes.
          var rules = [["trigger": ["url-filter": "^[a-z]+://"], "action": ["type": "block"]]]
          for scheme in ["https", "wss"] {
            rules.append([
              "trigger": ["url-filter": "^" + scheme + "://" + escaped + port + "/"],
              "action": ["type": "ignore-previous-rules"],
            ])
          }
          let supported = String(decoding: try JSONEncoder().encode(rules), as: UTF8.self)
          guard
            let list = try await WKContentRuleListStore.default().compileContentRuleList(
              forIdentifier: "origin-" + s.storeID.uuidString, encodedContentRuleList: supported),
            current, !Task.isCancelled
          else { return }
          v.configuration.userContentController.add(list)
          await v.configuration.websiteDataStore.httpCookieStore.setCookie(s.cookie)
          guard current, !Task.isCancelled else { return }
          let savedRoute = model?.route(s) ?? "/"
          let entry = savedRoute.hasPrefix("/relay-inbox/") ? savedRoute : "/"
          v.load(
            URLRequest(
              url: s.origin.appendingPathComponent(entry), cachePolicy: .useProtocolCachePolicy)
          )
        } catch { if current { model?.webFailed(s.id) } }
      }
    }
    func detach(_ v: WKWebView) {
      boot?.cancel(); paintFallback?.cancel(); cancelVoice()
      NotificationCenter.default.removeObserver(self)
      v.stopLoading()
      v.uiDelegate = nil
      v.scrollView.delegate = nil
      v.navigationDelegate = nil
      v.configuration.userContentController.removeScriptMessageHandler(forName: Wire.handler)
      if model?.browser === self { model?.browser = nil }
      view = nil
      if let previewURL {
        cleanup(previewURL)
        self.previewURL = nil
      }
      for url in downloads.values { cleanup(url) }
      downloads.removeAll()
    }
    private func trusted(_ v: WKWebView?) -> Bool {
      guard current, let v, v === view, s.endpoint.matches(v.url), let path = v.url?.path,
        Wire.route(path.isEmpty ? "/" : path) != nil, let trust = v.serverTrust
      else { return false }
      return policy.accepts(trust)
    }
    func userContentController(
      _ userContentController: WKUserContentController, didReceive m: WKScriptMessage
    ) {
      let o = m.frameInfo.securityOrigin
      guard m.name == Wire.handler, m.frameInfo.isMainFrame, trusted(m.webView),
        s.endpoint.matches(m.frameInfo.request.url),
        let framePath = m.frameInfo.request.url?.path,
        Wire.route(framePath.isEmpty ? "/" : framePath) != nil,
        o.protocol == "https",
        o.host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
          == s.origin.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
        (o.port == 0 ? 443 : o.port) == (s.origin.port ?? 443),
        JSONSerialization.isValidJSONObject(m.body),
        let data = try? JSONSerialization.data(withJSONObject: m.body), data.count <= 32768,
        let event = try? JSONDecoder().decode(BridgeEvent.self, from: data)
      else { return }
      switch event {
      case .ready:
        dispatchKeyboard(overlap: lastKeyboardOverlap, durationSeconds: 0, force: true)
        paintFallback?.cancel()
        paintFallback = Task { [weak self] in
          do { try await Task.sleep(for: .seconds(5)) } catch { return }
          guard let self, self.current else { return }
          self.model?.bridge(.painted, in: self.s.id)
        }
      case .painted: paintFallback?.cancel()
      case let .route(path, _):
        if voiceRoute != path { cancelVoice(); voiceRoute = path }
      case .voiceStart, .voiceStop, .voiceCancel: handleVoice(event)
      default: break
      }
      model?.bridge(event, in: s.id)
    }
    func webView(
      _ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
      completionHandler: @escaping @MainActor @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
      guard current else {
        completionHandler(.cancelAuthenticationChallenge, nil)
        return
      }
      let (disposition, credential) = policy.decision(for: challenge)
      completionHandler(disposition, credential)
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
      if scrollView.zoomScale <= 1.01,
        scrollView.contentOffset != .zero {
        scrollView.contentOffset = .zero
      }
    }
    private func userLink(_ action: WKNavigationAction, in view: WKWebView) -> URL? {
      guard action.sourceFrame.isMainFrame, s.endpoint.matches(action.sourceFrame.request.url),
        action.navigationType == .linkActivated, trusted(view), let url = action.request.url,
        url.scheme?.lowercased() == "https", url.host != nil, url.user == nil, url.password == nil
      else { return nil }
      return url
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
      guard action.targetFrame == nil, let url = userLink(action, in: webView) else { return nil }
      if s.endpoint.matches(url) { webView.load(action.request) }
      else { UIApplication.shared.open(url) }
      return nil
    }
    private func dialogPresenter(_ frame: WKFrameInfo, _ webView: WKWebView) -> UIViewController? {
      guard frame.isMainFrame, s.endpoint.matches(frame.request.url), trusted(webView),
        let presenter = webView.window?.rootViewController, presenter.presentedViewController == nil
      else { return nil }
      return presenter
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable () -> Void) {
      guard let presenter = dialogPresenter(frame, webView) else { completionHandler(); return }
      let dialog = UIAlertController(title: s.endpoint.authority, message: message, preferredStyle: .alert)
      dialog.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
      presenter.present(dialog, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
      guard let presenter = dialogPresenter(frame, webView) else { completionHandler(false); return }
      let dialog = UIAlertController(title: s.endpoint.authority, message: message, preferredStyle: .alert)
      dialog.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
      dialog.addAction(UIAlertAction(title: "确认", style: .default) { _ in completionHandler(true) })
      presenter.present(dialog, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable (String?) -> Void) {
      guard let presenter = dialogPresenter(frame, webView) else { completionHandler(nil); return }
      let dialog = UIAlertController(title: s.endpoint.authority, message: prompt, preferredStyle: .alert)
      dialog.addTextField { $0.text = defaultText }
      dialog.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
      dialog.addAction(UIAlertAction(title: "好", style: .default) { [weak dialog] _ in
        completionHandler(dialog?.textFields?.first?.text ?? "")
      })
      presenter.present(dialog, animated: true)
    }
    func webView(
      _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
      decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
      if (action.targetFrame == nil || action.targetFrame?.isMainFrame == true),
        let url = userLink(action, in: webView), !s.endpoint.matches(url) {
        decisionHandler(.cancel)
        UIApplication.shared.open(url)
        return
      }
      if action.targetFrame == nil {
        decisionHandler(userLink(action, in: webView) == nil ? .cancel : .allow)
        return
      }
      guard current, let u = action.request.url, s.endpoint.matches(u),
        action.targetFrame?.isMainFrame == true,
        action.sourceFrame.isMainFrame
      else {
        decisionHandler(.cancel)
        return
      }
      if action.shouldPerformDownload || Wire.route(u.path.isEmpty ? "/" : u.path) == nil {
        decisionHandler(
          action.navigationType == .linkActivated && trusted(webView) ? .download : .cancel)
      } else {
        decisionHandler(.allow)
      }
    }
    func webView(
      _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
      decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
    ) {
      guard current, response.isForMainFrame, s.endpoint.matches(response.response.url),
        let http = response.response as? HTTPURLResponse
      else {
        decisionHandler(.cancel)
        return
      }
      guard (200..<300).contains(http.statusCode) else {
        decisionHandler(.cancel)
        model?.webFailed(s.id)
        return
      }
      let attachment =
        http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment")
        == true
      let path = http.url?.path ?? ""
      decisionHandler(
        attachment || Wire.route(path.isEmpty ? "/" : path) == nil || !response.canShowMIMEType
          || http.mimeType != "text/html" ? .download : .allow)
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
      cancelVoice(); paintFallback?.cancel()
      if current { model?.browserNavigating() }
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
      guard trusted(webView) else {
        webView.stopLoading()
        model?.webFailed(s.id)
        return
      }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { model?.webFailed(s.id) }
    func webView(
      _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
      withError error: Error
    ) { navigationFailed(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
      navigationFailed(error)
    }
    private func navigationFailed(_ error: Error) {
      let e = error as NSError
      if (e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled)
        || (e.domain == WKError.errorDomain && e.code == 102)
      {
        return
      }
      model?.webFailed(s.id)
    }
    private func call(_ body: String, args: [String: Any] = [:], done: ((Bool) -> Void)? = nil) {
      guard let view, trusted(view) else {
        done?(false)
        return
      }
      view.callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { result in
        if case let .success(value) = result { done?(value as? Bool == true) } else { done?(false) }
      }
    }
    func toggleSidebar() { call("return window.__T3_MOBILE_BRIDGE__?.toggleSidebar()") }
    func reconnect() { call("return await window.__T3_MOBILE_BRIDGE__?.reconnect()") }
    func insertDraft(_ text: String, done: @escaping (Bool) -> Void) {
      call(
        "return window.__T3_MOBILE_BRIDGE__?.insertDraft(text)", args: ["text": text], done: done)
    }
    func openRoute(_ route: String) {
      guard let safe = Wire.route(route) else { return }
      call("return window.__T3_MOBILE_BRIDGE__?.openRoute(route)", args: ["route": safe])
    }
    func voiceEvent(_ event: [String: Any]) {
      call("return window.__T3_MOBILE_BRIDGE__?.voiceEvent(event)", args: ["event": event])
    }
    @objc private func keyboard(_ note: Notification) {
      // WebKit may scroll its outer view when focusing an HTML input. Keep the
      // document anchored; only the compositor moves the composer and agent capsule.
      if let scrollView = view?.scrollView { scrollView.contentOffset = .zero }
      let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
      if note.name == UIResponder.keyboardWillHideNotification {
        dispatchKeyboard(overlap: 0, durationSeconds: duration)
      } else if let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
        dispatchKeyboard(overlap: keyboardOverlap(for: frame), durationSeconds: duration)
      }
    }
    private func keyboardOverlap(for screenEndFrame: CGRect) -> CGFloat {
      guard let web = view, let window = web.window else { return 0 }
      let windowFrame = window.convert(screenEndFrame, from: nil)
      let localEnd = web.convert(windowFrame, from: window)
      let raw = web.bounds.maxY - localEnd.minY
      guard raw > 1, web.bounds.height > 0 else { return 0 }
      return min(raw, web.bounds.height * 0.78)
    }
    private func dispatchKeyboard(overlap: CGFloat, durationSeconds: Double, force: Bool = false) {
      let clamped = max(0, (overlap * 2).rounded() / 2)
      if !force, abs(clamped - lastKeyboardOverlap) < 0.5 { return }
      lastKeyboardOverlap = clamped
      let ms = max(0, min(600, Int(((durationSeconds.isFinite ? durationSeconds : 0) * 1000).rounded())))
      if model?.ready == true || force {
        call("window.__T3_MOBILE_BRIDGE__?.setKeyboard(px, ms)", args: ["px": clamped, "ms": ms])
      }
    }
    func webView(
      _ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload
    ) { download.delegate = self }
    func webView(
      _ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload
    ) { download.delegate = self }
    func download(
      _ download: WKDownload, didReceive challenge: URLAuthenticationChallenge,
      completionHandler: @escaping @MainActor @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
      guard current else {
        completionHandler(.cancelAuthenticationChallenge, nil)
        return
      }
      let (disposition, credential) = policy.decision(for: challenge)
      completionHandler(disposition, credential)
    }
    func download(
      _ download: WKDownload, willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest, decisionHandler: @escaping @MainActor @Sendable (WKDownload.RedirectPolicy) -> Void
    ) { decisionHandler(.cancel) }
    func download(
      _ download: WKDownload, decideDestinationUsing response: URLResponse,
      suggestedFilename: String, completionHandler: @escaping @MainActor @Sendable (URL?) -> Void
    ) {
      guard current, s.endpoint.matches(response.url) else {
        completionHandler(nil)
        return
      }
      let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString, isDirectory: true)
      let name = (suggestedFilename as NSString).lastPathComponent
      guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\\") else {
        completionHandler(nil)
        return
      }
      do {
        try FileManager.default.createDirectory(
          at: dir, withIntermediateDirectories: false,
          attributes: [.protectionKey: FileProtectionType.complete])
        let url = dir.appendingPathComponent(name)
        downloads[ObjectIdentifier(download)] = url
        completionHandler(url)
      } catch { completionHandler(nil) }
    }
    func downloadDidFinish(_ download: WKDownload) {
      guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
      guard current, previewURL == nil, QLPreviewController.canPreview(url as NSURL),
        let root = view?.window?.rootViewController, root.presentedViewController == nil
      else {
        cleanup(url)
        return
      }
      previewURL = url
      let q = QLPreviewController()
      q.dataSource = self
      q.delegate = self
      root.present(q, animated: true)
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
      if let url = downloads.removeValue(forKey: ObjectIdentifier(download)) { cleanup(url) }
    }
    private func cleanup(_ url: URL) {
      try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
      previewURL == nil ? 0 : 1
    }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int)
      -> QLPreviewItem
    { (previewURL ?? FileManager.default.temporaryDirectory) as NSURL }
    nonisolated func previewControllerDidDismiss(_ controller: QLPreviewController) {
      Task { @MainActor in
        if let url = self.previewURL { self.cleanup(url) }
        self.previewURL = nil
      }
    }
  }
}
@MainActor private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
  weak var target: OfficialWebView.Coordinator?
  init(_ target: OfficialWebView.Coordinator) { self.target = target }
  func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
    target?.userContentController(c, didReceive: message)
  }
}

/// Observe a real touch without delaying WebKit's gestures.
@MainActor private final class VoiceTouchObserver: UIGestureRecognizer {
  var began: ((CGPoint) -> Void)?
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    if touches.count == 1, let view, let touch = touches.first { began?(touch.location(in: view)) }
    state = .failed
  }
  override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
  override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
