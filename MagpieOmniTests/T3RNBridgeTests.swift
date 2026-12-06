import XCTest
import Foundation
import Security
import T3MobileCore
@testable import MagpieOmni
#if canImport(ExpoModulesCore)
@preconcurrency internal import ExpoModulesCore
#endif

private final class RNBridgeURLProtocol: URLProtocol, @unchecked Sendable {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var stored: (@Sendable (RNBridgeURLProtocol) -> Void)?
  static func install(_ handler: @escaping @Sendable (RNBridgeURLProtocol) -> Void) {
    lock.lock(); defer { lock.unlock() }; stored = handler
  }
  private static func handler() -> (@Sendable (RNBridgeURLProtocol) -> Void)? {
    lock.lock(); defer { lock.unlock() }; return stored
  }
  override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "host.invalid" }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() { Self.handler()?(self) }
  override func stopLoading() { Self.stopped.fulfill() }
  nonisolated(unsafe) static var stopped = XCTestExpectation(description: "request cancelled")
  func reply(_ value: String, status: Int = 200) {
    let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["content-type": "application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(value.utf8)); client?.urlProtocolDidFinishLoading(self)
  }
}
@MainActor private final class RNBridgeDictationDriver: MagpieDictationDriver {
  var event: (@MainActor (String, String?, Double?) -> Void)?
  var partial: (@MainActor (String) -> Void)?
  var cancellations = 0
  func start(locale: String) async { event?("recording", nil, nil) }
  func stop() { event?("final", "final", nil) }
  func cancel() { cancellations += 1 }
}
final class T3RNBridgeTests: XCTestCase, @unchecked Sendable {
  private func node() -> PairedHost {
    PairedHost(host: HostIdentity(id: "host", name: "Fixture", role: .local), hosts: ["host.invalid"],
      fingerprint: Fingerprint.encode(Data(repeating: 7, count: 32)), deviceId: "device", token: String(repeating: "s", count: 43), family: nil)
  }
  private func adapter(_ handler: @escaping @Sendable (RNBridgeURLProtocol) -> Void) -> MagpieNativeSessionAdapter {
    RNBridgeURLProtocol.install(handler)
    let host = node()
    return MagpieNativeSessionAdapter(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
  }
  private static func bootstrap(_ request: RNBridgeURLProtocol) {
    let path = request.request.url!.path
    if path.hasSuffix("/mobile/v1/hello") {
      let pin = Fingerprint.encode(Data(repeating: 7, count: 32))
      request.reply("{\"protocol\":1,\"backend\":\"t3code\",\"appVersion\":\"fixture\",\"host\":{\"id\":\"host\",\"name\":\"Fixture\",\"role\":\"local\"},\"fingerprint\":\"" + pin + "\"}")
    } else if path.hasSuffix("/.well-known/t3/environment") {
      request.reply("{\"environmentId\":\"env\",\"orchestrationProtocolVersion\":2}")
    } else if path.hasSuffix("/mobile/v1/sync") {
      request.reply("{\"host\":{\"id\":\"host\",\"name\":\"Fixture\",\"role\":\"local\"},\"actions\":true,\"terminal\":false,\"ok\":true,\"upstreamOk\":true,\"environmentId\":\"env\",\"serverTimeMs\":0}")
    } else { request.reply("{}") }
  }
  func testPrefixAndCanonicalBoundaries() throws {
    for prefix in ["t3-local", "t3-cloud"] {
      let base = try MagpieNativeSessionAdapter.normalizedBase("https://host.invalid/" + prefix)
      XCTAssertEqual(try MagpieNativeSessionAdapter.endpointURL(base, "/api/assets/a").absoluteString, "https://host.invalid/" + prefix + "/api/assets/a")
    }
    for raw in ["https:" + "//user:synthetic@host.invalid/t3-local", "https://host.invalid/t3-local/../t3-cloud", "https://host.invalid/a%2fb"] {
      XCTAssertThrowsError(try MagpieNativeSessionAdapter.normalizedBase(raw))
    }
  }
  func testEphemeralConfigurationAndRedirectRejection() throws {
    let config = MagpieNativeSessionAdapter.configuration()
    XCTAssertNil(config.httpCookieStorage); XCTAssertNil(config.urlCache); XCTAssertNil(config.urlCredentialStorage)
    XCTAssertFalse(config.httpShouldSetCookies)
    let url = URL(string: "https://host.invalid/t3-local/api/assets/a")!
    let redirect = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["location": "https://other.invalid/"])!
    XCTAssertThrowsError(try MagpieNativeSessionAdapter.validateResponse(redirect, expected: url))
    let delegate = MagpiePinnedSessionDelegate(policy: T3PinPolicy(endpoint: try T3MobileCore.Endpoint("host.invalid"), fingerprint: "bad-pin"))
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    delegate.urlSession(session, task: session.dataTask(with: url), willPerformHTTPRedirection: redirect,
      newRequest: URLRequest(url: URL(string: "https://other.invalid/")!)) { XCTAssertNil($0) }
  }
  func testBadPinAndAuthorityChallengeAreRejected() throws {
    let policy = T3PinPolicy(endpoint: try T3MobileCore.Endpoint("host.invalid"), fingerprint: "bad-pin")
    // Synthetic self-signed P-256 certificate; no private key is stored.
    let der = Data(base64Encoded: "MIIBODCB3qADAgECAgEBMAoGCCqGSM49BAMCMBcxFTATBgNVBAMMDGhvc3QuaW52YWxpZDAeFw0yMDAxMDEwMDAwMDBaFw00MDAxMDEwMDAwMDBaMBcxFTATBgNVBAMMDGhvc3QuaW52YWxpZDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABCIktglGP/mdPifGzTvDv2IoOpunfkZ7JbJlHIwgM12FE8ljrvA5/q0/VLJ6vL7Axmb4lakT/Q815yze7kqEFsOjGzAZMBcGA1UdEQQQMA6CDGhvc3QuaW52YWxpZDAKBggqhkjOPQQDAgNJADBGAiEA8esSGI/KVK1ImNrMW+Im9ZKAMf7vNkWPtldWv2XLqbMCIQC4ldKf3Zlcd5pLRq2kxG43a3jkL+EoHQJ2W6YPYslP3A==")!
    let certificate = SecCertificateCreateWithData(nil, der as CFData)!
    var trust: SecTrust?
    XCTAssertEqual(SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, "host.invalid" as CFString), &trust), errSecSuccess)
    XCTAssertNotNil(trust)
    _ = SecTrustEvaluateWithError(trust!, nil)
    XCTAssertFalse(policy.accepts(trust!))
    let matching = T3PinPolicy(endpoint: try T3MobileCore.Endpoint("host.invalid"), fingerprint: Fingerprint.certificatePin(der)!)
    XCTAssertTrue(matching.accepts(trust!))
    let space = URLProtectionSpace(host: "other.invalid", port: 443, protocol: "https", realm: nil, authenticationMethod: NSURLAuthenticationMethodServerTrust)
    let challenge = URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil, previousFailureCount: 0,
      failureResponse: nil, error: nil, sender: RNBridgeChallengeSender())
    XCTAssertEqual(policy.decision(for: challenge).0, .cancelAuthenticationChallenge)
  }
  func testInitialPropsAndErrorsHaveNoCredentials() throws {
    let props = MagpieHostInitialProps(embeddedMode: "magpie-omni", hostId: "host", environmentId: "env", hostLabel: "Fixture",
      httpBaseUrl: "https://host.invalid/t3-local/", wsUrl: "wss://host.invalid/t3-local/ws", generation: 1,
      permissions: MagpieHostPermissions(readOnly: false, actions: true, terminal: false), initialThreadId: nil, bottomTabInset: 0, colorScheme: nil)
    let encoded = String(decoding: try JSONEncoder().encode(props), as: UTF8.self)
    XCTAssertFalse(encoded.lowercased().contains("token")); XCTAssertFalse(encoded.lowercased().contains("cookie"))
    XCTAssertFalse(encoded.contains(node().token))
    for error in [MagpieBridgeError.transportFailed, .identityRejected, .invalidRequest] {
      XCTAssertFalse(error.localizedDescription.contains(node().token)); XCTAssertFalse(error.localizedDescription.contains("https://"))
    }
  }
  func testGenerationSwitchCancelsOldFetchAndRejectsOldHandle() async throws {
    let started = expectation(description: "old fetch started")
    RNBridgeURLProtocol.stopped = expectation(description: "old fetch cancelled")
    RNBridgeURLProtocol.stopped.assertForOverFulfill = false
    let network = adapter { request in
      if request.request.url!.path.hasSuffix("/api/assets/slow") { started.fulfill() }
      else { Self.bootstrap(request) }
    }
    let first = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid/t3-local", environmentId: "env")
    let old = Task { try await network.fetch(MagpieBridgeFetchRequest(requestId: "old", hostId: "host", generation: first.generation,
      url: "https://host.invalid/t3-local/api/assets/slow", method: "GET")) }
    await fulfillment(of: [started], timeout: 2)
    let second = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid/t3-cloud", environmentId: "env")
    XCTAssertGreaterThan(second.generation, first.generation)
    await fulfillment(of: [RNBridgeURLProtocol.stopped], timeout: 2)
    do { _ = try await old.value; XCTFail("old fetch completed") } catch {}
    do {
      _ = try await network.fetch(MagpieBridgeFetchRequest(requestId: "stale", hostId: "host", generation: first.generation,
        url: "https://host.invalid/t3-local/api/assets/a", method: "GET"))
      XCTFail("stale handle was accepted")
    } catch { XCTAssertEqual(error as? MagpieBridgeError, .staleGeneration) }
    await network.deactivate()
  }
  func testIdentityFailureNeverPublishesProps() async throws {
    let network = adapter { request in request.reply("{\"environmentId\":\"wrong\"}") }
    do { _ = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid/t3-local", environmentId: "env"); XCTFail("identity accepted") }
    catch {}
    let state = await network.getHostState(); XCTAssertNil(state)
    await network.deactivate()
  }
  @MainActor func testHostSwitchCancelsDictationAndDropsLateEvents() async throws {
    let driver = RNBridgeDictationDriver()
    let dictation = MagpieDictationBridgeAdapter(driver: driver)
    var events: [String] = []
    dictation.emit = { events.append($0.type) }
    try await dictation.start(requestId: "speech", locale: "en-US", handle: MagpieSessionHandle(hostId: "host", generation: 1))
    let oldCallback = driver.event
    let cancellations = driver.cancellations
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in throw MagpieBridgeError.unavailable }, dictation: dictation)
    do { _ = try await coordinator.activateHost(hostId: "cloud", httpBaseUrl: "https://host.invalid/t3-cloud", environmentId: "env") }
    catch {}
    oldCallback?("final", "late", nil)
    XCTAssertGreaterThan(driver.cancellations, cancellations)
    XCTAssertEqual(events, ["recording"])
    await coordinator.deactivate()
  }
  @MainActor func testDomainStoreActivatesRoutesPaintsAndDisconnectsBridge() async throws {
    RNBridgeURLProtocol.install(Self.bootstrap)
    let host = node()
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let domain = "T3RNWiringTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let endpoint = try T3MobileCore.Endpoint("host.invalid")
    let sync: SyncResponse = try T3Value.object([
      "host": ["id": "host", "name": "Fixture", "role": "local"],
      "actions": .bool(true), "terminal": .bool(false), "ok": .bool(true), "upstreamOk": .bool(true),
      "environmentId": "env", "serverTimeMs": .integer(0)
    ]).decode(SyncResponse.self)
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, measure: { _ in
        T3Health(probe: Probe(endpoint: endpoint, latencyMs: 1, upstreamOk: true), sync: sync, lost: false)
      })
    _ = await store.refresh(host)
    let activated = expectation(description: "verified RN host published")
    coordinator.eventSink = { name, data in
      if name == "hostStateChanged", data != Data("null".utf8) { activated.fulfill() }
    }
    let observer = Task { await store.observeReactNative() }
    defer { observer.cancel() }
    await fulfillment(of: [activated], timeout: 2)
    let props = try XCTUnwrap(store.rnInitialProps)
    XCTAssertEqual(props.hostId, "host"); XCTAssertTrue(store.ready); XCTAssertFalse(store.painted)
    XCTAssertEqual(props, coordinator.getHostState())
    XCTAssertThrowsError(try coordinator.notifyFirstPaint(.init(hostId: "host", generation: props.generation - 1)))
    XCTAssertFalse(store.painted)
    try coordinator.notifyFirstPaint(.init(hostId: "host", generation: props.generation))
    XCTAssertTrue(store.painted)
    try coordinator.notifyRouteChanged(.init(hostId: "host", generation: props.generation, threadId: "thread-a", route: "/env/thread-a"))
    XCTAssertEqual(store.selection, "thread-a")
    XCTAssertThrowsError(try coordinator.notifyRouteChanged(.init(hostId: "host", generation: props.generation, threadId: "thread-a", route: "/other/thread-a")))
    try coordinator.requestHostAction(.init(kind: .openPairing))
    XCTAssertTrue(store.pairing)
    observer.cancel(); await observer.value
    await store.retryConnection()
    XCTAssertNil(store.rnInitialProps); XCTAssertFalse(store.painted)
    await coordinator.deactivate()
    XCTAssertNil(coordinator.getHostState())
  }
#if canImport(ExpoModulesCore)
  @MainActor func testGeneratedProviderRegistersBridgeAndRetainsAutolinkedModules() {
    let provider = AppContext.modulesProvider()
    let classes = provider.getModuleClasses()
    XCTAssertGreaterThan(classes.count, 1, "The embedded provider must retain autolinked modules")
    XCTAssertEqual(classes.filter { ObjectIdentifier($0.module) == ObjectIdentifier(MagpieOmniBridgeModule.self) }.count, 1)
    let context = AppContext()
    context.registerNativeModules(provider: provider)
    XCTAssertTrue(context.moduleRegistry.has(moduleWithName: "MagpieOmniBridge"))
  }
#endif
  @MainActor func testHostAppearanceUpdatesPreserveCredentialFreeContract() throws {
    let props = MagpieHostInitialProps(embeddedMode: "magpie-omni", hostId: "host", environmentId: "env", hostLabel: "Fixture",
      httpBaseUrl: "https://host.invalid/", wsUrl: "wss://host.invalid/ws", generation: 7,
      permissions: MagpieHostPermissions(readOnly: true, actions: false, terminal: false), initialThreadId: "thread-a", bottomTabInset: 0, colorScheme: nil)
    let updated = props.updating(bottomTabInset: 42, colorScheme: "dark")
    XCTAssertEqual(updated.hostId, props.hostId); XCTAssertEqual(updated.generation, 7)
    XCTAssertEqual(updated.permissions, props.permissions); XCTAssertEqual(updated.initialThreadId, "thread-a")
    let dictionary = updated.dictionary
    XCTAssertEqual(dictionary["bottomTabInset"] as? Double, 42)
    XCTAssertEqual(dictionary["colorScheme"] as? String, "dark")
    XCTAssertNil(dictionary["token"]); XCTAssertNil(dictionary["cookie"])
    T3ReactNativeHost.shared.update(initialProps: updated)
    T3ReactNativeHost.shared.updateAppearance(isForeground: false, colorScheme: "light")
    XCTAssertFalse(T3ReactNativeHost.shared.isForeground)
    XCTAssertEqual(T3ReactNativeHost.shared.initialProps?.generation, 7)
  }
  func testOnlyShortLivedProxyTicketsAreAccepted() throws {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let now = formatter.date(from: "2040-01-01T00:00:00.000Z")!.timeIntervalSince1970 * 1000
    XCTAssertNoThrow(try MagpieNativeSessionAdapter.validateSocketTicket(String(repeating: "t", count: 32), expiresAt: "2040-01-01T00:00:30.000Z", serverTimeMs: now))
    XCTAssertThrowsError(try MagpieNativeSessionAdapter.validateSocketTicket(String(repeating: "t", count: 32), expiresAt: "2040-01-01T00:10:00.000Z", serverTimeMs: now))
    XCTAssertThrowsError(try MagpieNativeSessionAdapter.validateSocketTicket(node().token, expiresAt: "2040-01-01T00:00:30.000Z", serverTimeMs: now))
  }
  func testReadOnlyAndTerminalPermissionGates() throws {
    let read = MagpieHostPermissions(readOnly: true, actions: false, terminal: false)
    XCTAssertNoThrow(try MagpieNativeSessionAdapter.checkSocketPayload("{\"_tag\":\"Request\",\"tag\":\"orchestration.subscribeShell\"}", isBinary: false, permissions: read))
    XCTAssertThrowsError(try MagpieNativeSessionAdapter.checkSocketPayload("{\"_tag\":\"Request\",\"tag\":\"orchestration.dispatchCommand\"}", isBinary: false, permissions: read))
    XCTAssertThrowsError(try MagpieNativeSessionAdapter.checkSocketPayload("{\"_tag\":\"Request\",\"tag\":\"terminal.open\"}", isBinary: false,
      permissions: MagpieHostPermissions(readOnly: false, actions: true, terminal: false)))
    let batch = "[{\"_tag\":\"Ping\"},{\"_tag\":\"Request\",\"tag\":\"orchestration.subscribeShell\"}]"
    XCTAssertNoThrow(try MagpieNativeSessionAdapter.checkSocketPayload(batch, isBinary: false, permissions: read))
    let terminal = Data("{\"_tag\":\"Request\",\"tag\":\"terminal.open\"}".utf8).base64EncodedString()
    XCTAssertThrowsError(try MagpieNativeSessionAdapter.checkSocketPayload(terminal, isBinary: true,
      permissions: MagpieHostPermissions(readOnly: false, actions: true, terminal: false)))
  }
}
private final class RNBridgeChallengeSender: NSObject, URLAuthenticationChallengeSender {
  func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
  func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
  func cancel(_ challenge: URLAuthenticationChallenge) {}
  func performDefaultHandling(for challenge: URLAuthenticationChallenge) {}
  func rejectProtectionSpaceAndContinue(with challenge: URLAuthenticationChallenge) {}
}
