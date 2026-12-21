import XCTest
import Foundation
import Network
import Security
import SwiftUI
import UIKit
import T3MobileCore
@testable import MagpieOmni
#if canImport(ExpoModulesCore)
@preconcurrency internal import ExpoModulesCore
#endif

final class RNBridgeURLProtocol: URLProtocol, @unchecked Sendable {
  static let loopbackAuthority = "127.0.0.1:8443"
  private static let lock = NSLock()
  nonisolated(unsafe) private static var stored: (@Sendable (RNBridgeURLProtocol) -> Void)?
  static func install(_ handler: @escaping @Sendable (RNBridgeURLProtocol) -> Void) {
    lock.lock(); defer { lock.unlock() }; stored = handler
  }
  private static func handler() -> (@Sendable (RNBridgeURLProtocol) -> Void)? {
    lock.lock(); defer { lock.unlock() }; return stored
  }
  override class func canInit(with request: URLRequest) -> Bool {
    guard let url = request.url else { return false }
    return url.host?.hasSuffix(".invalid") == true || url.absoluteString.hasPrefix("https://" + loopbackAuthority + "/")
  }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() { Self.handler()?(self) }
  override func stopLoading() { Self.stopped.fulfill() }
  nonisolated(unsafe) static var stopped = XCTestExpectation(description: "request cancelled")
  func replyBytes(_ bytes: Data, headers: [String: String], status: Int = 200) {
    let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: bytes); client?.urlProtocolDidFinishLoading(self)
  }
  func reply(_ value: String, status: Int = 200) {
    let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["content-type": "application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(value.utf8)); client?.urlProtocolDidFinishLoading(self)
  }
}
private actor RNTransferEvents {
  private(set) var values: [MagpieBridgeTransferProgress] = []
  func append(_ event: MagpieBridgeTransferProgress) { values.append(event) }
}
private final class RNBridgeDiagnostics: @unchecked Sendable {
  private let lock = NSLock()
  private var events: [MagpieWebDiagnostic] = []
  func append(_ event: MagpieWebDiagnostic) { lock.withLock { events.append(event) } }
  var snapshot: [MagpieWebDiagnostic] { lock.withLock { events } }
}
private final class RNBridgeHandshakeBarrier: @unchecked Sendable {
  private let lock = NSLock()
  private var requests: [RNBridgeURLProtocol] = []
  let started: XCTestExpectation
  init(_ started: XCTestExpectation) { self.started = started }
  func accept(_ request: RNBridgeURLProtocol) {
    lock.lock(); requests.append(request); lock.unlock()
    started.fulfill()
  }
  func take() -> [RNBridgeURLProtocol] {
    lock.lock(); defer { lock.unlock() }
    let result = requests; requests.removeAll(); return result
  }
}
private final class RNBridgePermissionState: @unchecked Sendable {
  private let lock = NSLock()
  private var writable = true
  private var disconnected = false
  private var revoked = false
  func setDisconnected(_ value: Bool, revoked: Bool = false) { lock.withLock { disconnected = value; self.revoked = revoked } }
  func health(endpoint: T3MobileCore.Endpoint) -> T3Health {
    let state = lock.withLock { (disconnected, revoked) }
    if state.0 { return T3Health(probe: nil, sync: nil, lost: true, revoked: state.1) }
    return T3Health(probe: Probe(endpoint: endpoint, latencyMs: 1, upstreamOk: true), sync: try? sync, lost: false)
  }
  func setActions(_ value: Bool) { lock.withLock { writable = value } }
  var actions: Bool { lock.withLock { writable } }
  var sync: SyncResponse {
    get throws {
      try T3Value.object([
        "host": ["id": "host", "name": "Fixture", "role": "local"],
        "actions": .bool(actions), "terminal": .bool(false), "ok": .bool(true), "upstreamOk": .bool(true),
        "environmentId": "env", "serverTimeMs": .integer(0)
      ]).decode(SyncResponse.self)
    }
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
  func testToneConcentricRadiusClampsToTwoPoints() {
    XCTAssertEqual(MagpieTone.concentricRadius(outer: 24, padding: 12), 12)
    XCTAssertEqual(MagpieTone.concentricRadius(outer: 24, padding: 18), 6)
    XCTAssertEqual(MagpieTone.concentricRadius(outer: 12, padding: 11), 2)
    XCTAssertEqual(MagpieTone.concentricRadius(outer: 8, padding: 12), 2)
  }

  @MainActor private func renderRoot(_ store: T3DomainStore, scheme: ColorScheme = .light,
      size: CGSize = CGSize(width: 375, height: 667), typeSize: DynamicTypeSize = .large) {
    let root = T3RootView().environment(store).environment(\.colorScheme, scheme)
      .environment(\.dynamicTypeSize, typeSize)
      .environment(\.magpieEmbeddedNavigation, true)
    let controller = UIHostingController(rootView: root)
    controller.view.frame = CGRect(origin: .zero, size: size)
    controller.view.layoutIfNeeded()
    let measured = controller.sizeThatFits(in: size)
    XCTAssertGreaterThan(measured.width, 0)
    XCTAssertGreaterThan(measured.height, 0)
    XCTAssertLessThanOrEqual(measured.width, size.width)
  }

  @MainActor func testRootRendersUnpairedAndOfflineWithAndWithoutStandby() async throws {
    let domain = "T3RootRecovery." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let host = node()
    let standby = PairedHost(host: HostIdentity(id: "backup", name: "Backup", role: .cloud), hosts: ["backup.invalid"],
      fingerprint: host.fingerprint, deviceId: host.deviceId, token: host.token, family: nil)
    let endpoint = try T3MobileCore.Endpoint("backup.invalid")
    let scenarios: [[PairedHost]] = [[], [host], [host, standby]]
    for pairs in scenarios {
      let store = T3DomainStore(defaults: defaults, loadPairs: { pairs }, loadGrants: { [:] },
        bridgeCoordinator: MagpieOmniBridgeCoordinator(credentials: { _ in host }), measure: { node in
          if node == standby {
            return T3Health(probe: Probe(endpoint: endpoint, latencyMs: 17, upstreamOk: true), sync: nil, lost: false)
          }
          return T3Health(probe: nil, sync: nil, lost: true)
        })
      for paired in pairs { _ = await store.refresh(paired) }
      XCTAssertEqual(store.activeHostID, pairs.first?.host.id)
      if !pairs.isEmpty { XCTAssertEqual(store.sample?.lost, true) }
      XCTAssertEqual(store.manualStandby?.host.id, pairs.count == 2 ? standby.host.id : nil)
      let recovery = T3RootView.Recovery(store)
      XCTAssertEqual(recovery.presentation, pairs.isEmpty ? .hidden : .dialog)
      XCTAssertEqual(recovery.target, pairs.count == 2 ? standby : nil)
      if !pairs.isEmpty {
        XCTAssertEqual(recovery.phase, .offline)
        XCTAssertTrue(recovery.canPair)
        XCTAssertFalse(recovery.canDismiss || recovery.busy)
      }
      XCTAssertEqual(T3RootView.retryButtonVariant(for: store.manualStandby), pairs.count == 2 ? .secondary : .primary)
      renderRoot(store)
      renderRoot(store, scheme: .dark)
      if pairs.count == 2 {
        renderRoot(store, size: CGSize(width: 834, height: 1194))
        renderRoot(store, scheme: .dark, size: CGSize(width: 1194, height: 834), typeSize: .accessibility3)
      }
    }
  }

  @MainActor func testRootRendersWhileRetryIsInFlight() async throws {
    let domain = "T3RootRetry." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let host = node()
    let started = expectation(description: "retry reached probe")
    let (gate, release) = AsyncStream<Void>.makeStream()
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: MagpieOmniBridgeCoordinator(credentials: { _ in host }), measure: { _ in
        started.fulfill()
        for await _ in gate { break }
        return T3Health(probe: nil, sync: nil, lost: true)
      })
    let retry = Task { await store.retryConnection() }
    await fulfillment(of: [started], timeout: 2)
    XCTAssertTrue(store.retrying)
    let recovery = T3RootView.Recovery(store)
    XCTAssertEqual(recovery.phase, .retrying)
    XCTAssertTrue(recovery.busy)
    XCTAssertFalse(recovery.canDismiss || recovery.canPair)
    await store.retryConnection()
    XCTAssertEqual(T3RootView.retryButtonVariant(for: store.manualStandby), .primary)
    renderRoot(store)
    release.finish()
    await retry.value
    XCTAssertFalse(store.retrying)
    XCTAssertNotNil(store.problem)
    renderRoot(store, scheme: .dark)
  }

  private func node(authority: String = "host.invalid") -> PairedHost {
    PairedHost(host: HostIdentity(id: "host", name: "Fixture", role: .local), hosts: [authority],
      fingerprint: Fingerprint.encode(Data(repeating: 7, count: 32)), deviceId: "device", token: String(repeating: "s", count: 43), family: nil)
  }
  @MainActor func testRecoveryLocksActionsWhileSwitchingAndRestoresThemAfterFailure() async throws {
    let domain = "T3RecoverySwitch." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let host = node()
    let standby = PairedHost(host: HostIdentity(id: "backup", name: "Backup", role: .cloud), hosts: ["backup.invalid"],
      fingerprint: host.fingerprint, deviceId: host.deviceId, token: host.token, family: nil)
    let started = expectation(description: "standby check")
    let (gate, release) = AsyncStream<Void>.makeStream()
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host, standby] }, loadGrants: { [:] },
      bridgeCoordinator: MagpieOmniBridgeCoordinator(credentials: { _ in host }), measure: { node in
        if node == standby {
          started.fulfill()
          for await _ in gate { break }
        }
        return T3Health.failure(URLError(.notConnectedToInternet))
      })
    _ = await store.refresh(host)
    let switching = Task { await store.activate(standby, automatic: false) }
    await fulfillment(of: [started], timeout: 2)
    let recovery = T3RootView.Recovery(store)
    XCTAssertEqual(recovery.phase, .switching)
    XCTAssertEqual(recovery.target, standby)
    XCTAssertTrue(recovery.busy)
    XCTAssertFalse(recovery.canDismiss || recovery.canPair)
    let duplicate = await store.activate(standby, automatic: false)
    XCTAssertFalse(duplicate)
    release.finish()
    let switched = await switching.value
    XCTAssertFalse(switched)
    XCTAssertEqual(store.active, host)
    XCTAssertTrue(T3RootView.Recovery(store).canPair)
    store.presentPairing()
    XCTAssertTrue(store.pairing)
  }
  private func adapter(events: RNTransferEvents? = nil, mediaCache: MagpiePersistentMediaCache = .shared,
                       authority: String = "host.invalid",
                       _ handler: @escaping @Sendable (RNBridgeURLProtocol) -> Void) -> MagpieNativeSessionAdapter {
    RNBridgeURLProtocol.install(handler)
    let host = node(authority: authority)
    return MagpieNativeSessionAdapter(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }, mediaCache: mediaCache, directEmit: { name, payload in
      if name == "transferProgress", let progress = payload as? MagpieBridgeTransferProgress {
        await events?.append(progress)
      }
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
  func testPersistentMediaSurvivesRestartIsolatesPinsAndEvictsLeastRecentlyUsed() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = MagpiePersistentMediaCache(directory: directory, maximumBytes: 9000)
    let image = MagpieProxyHTTPResponse(status: 200, headers: ["content-type": "image/png", "etag": "\"one\""],
      body: Data(repeating: 7, count: 4096))
    let namespace = "host|pin"
    let first = "/api/assets/one", second = "/attachments/two", third = "/api/attachments/three"
    await cache.storeWeb(namespace: namespace, key: first, response: image)
    await cache.storeWeb(namespace: namespace, key: second, response: image)
    let touched = await cache.readWeb(namespace: namespace, key: first)
    XCTAssertEqual(touched?.body, image.body)
    await cache.storeWeb(namespace: namespace, key: third, response: image)
    let cold = MagpiePersistentMediaCache(directory: directory, maximumBytes: 9000)
    let hit = await cold.readWeb(namespace: namespace, key: first)
    let evicted = await cold.readWeb(namespace: namespace, key: second)
    let newest = await cold.readWeb(namespace: namespace, key: third)
    XCTAssertEqual(hit?.headers["etag"], "\"one\""); XCTAssertNil(evicted); XCTAssertEqual(newest?.body, image.body)
    for other in ["other|pin", "host|rotated"] {
      let miss = await cold.readWeb(namespace: other, key: first)
      XCTAssertNil(miss)
    }
    let tiny = MagpiePersistentMediaCache(directory: directory.appendingPathComponent("tiny"), maximumBytes: 4095)
    await tiny.storeWeb(namespace: namespace, key: first, response: image)
    let tooLarge = await tiny.readWeb(namespace: namespace, key: first)
    XCTAssertNil(tooLarge)
    let promoted = try await cold.resolve(namespace: namespace, key: "native:one", webKey: first) {
      throw MagpieBridgeError.transportFailed
    }
    XCTAssertEqual(try Data(contentsOf: promoted.url), image.body)
    let restarted = MagpiePersistentMediaCache(directory: directory, maximumBytes: 9000)
    let native = await restarted.read(namespace: namespace, key: "native:one")
    let shared = await restarted.readWeb(namespace: namespace, key: first)
    XCTAssertEqual(native?.url, promoted.url); XCTAssertEqual(shared?.body, image.body)
  }

  func testCachedMediaCoalescesSingleGETAndReopensWithoutNetwork() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = MagpiePersistentMediaCache(directory: directory)
    let started = expectation(description: "one media GET")
    started.assertForOverFulfill = true
    let barrier = RNBridgeHandshakeBarrier(started)
    let network = adapter(mediaCache: cache) { request in
      guard request.request.url?.lastPathComponent == "picture" else { return Self.bootstrap(request) }
      XCTAssertEqual(request.request.httpMethod, "GET")
      barrier.accept(request)
    }
    let base = "https://host.invalid/prefix"
    let state = try await network.activateHost(hostId: "host", httpBaseUrl: base, environmentId: "env")
    let lookup = MagpieBridgeCachedMediaRequest(hostId: "host", generation: state.generation, cacheKey: "asset:picture")
    let miss = try await network.getCachedMedia(lookup)
    XCTAssertNil(miss)
    let downloads = (0..<6).map { index in
      Task { try await network.downloadToTempFile(.init(requestId: "image-\(index)", hostId: "host", generation: state.generation,
        url: base + "/api/assets/picture", cacheKey: lookup.cacheKey)) }
    }
    await fulfillment(of: [started], timeout: 3)
    let requests = barrier.take()
    XCTAssertEqual(requests.count, 1)
    for request in requests {
      request.replyBytes(Data([1, 2, 3]), headers: ["Content-Type": "image/png", "Content-Length": "3", "ETag": "\"v1\""])
    }
    var urls = Set<String>()
    for (index, task) in downloads.enumerated() {
      let result = try await task.value
      XCTAssertEqual(result.requestId, "image-\(index)")
      XCTAssertEqual(result.byteLength, 3); XCTAssertEqual(result.mimeType, "image/png")
      urls.insert(result.fileUri)
    }
    XCTAssertEqual(urls.count, 1)
    let cached = try await network.getCachedMedia(lookup)
    XCTAssertEqual(cached?.fileUri, urls.first)
    let url = try XCTUnwrap(URL(string: try XCTUnwrap(cached?.fileUri)))
    XCTAssertEqual(url.pathExtension, "png"); XCTAssertFalse(url.lastPathComponent.contains("picture"))
    let web = await cache.readWeb(namespace: "host|" + node().fingerprint, key: "/api/assets/picture")
    XCTAssertEqual(web?.body, Data([1, 2, 3]))
    await network.deactivate()
    do { _ = try await network.getCachedMedia(lookup); XCTFail("stale generation accepted") }
    catch { XCTAssertEqual(error as? MagpieBridgeError, .staleGeneration) }
    XCTAssertEqual(try Data(contentsOf: url), Data([1, 2, 3]))
    let reopened = adapter(mediaCache: .init(directory: directory)) { request in
      XCTAssertNotEqual(request.request.url?.lastPathComponent, "picture")
      Self.bootstrap(request)
    }
    let next = try await reopened.activateHost(hostId: "host", httpBaseUrl: base, environmentId: "env")
    let result = try await reopened.downloadToTempFile(.init(requestId: "again", hostId: "host", generation: next.generation,
      url: base + "/api/assets/picture", cacheKey: lookup.cacheKey))
    XCTAssertEqual(result.fileUri, url.absoluteString)
    await reopened.deactivate()
  }

  func testOpaqueMediaKeyBoundariesApplyBeforeDownloadAndLookup() async throws {
    let network = adapter { request in
      XCTAssertFalse(request.request.url!.path.contains("/api/assets/"))
      Self.bootstrap(request)
    }
    let base = "https://host.invalid"
    let state = try await network.activateHost(hostId: "host", httpBaseUrl: base, environmentId: "env")
    for key in ["../bad", "./file", "%2e%2e/file", "%5c", String(repeating: "é", count: 2048)] {
      XCTAssertTrue(MagpiePersistentMediaCache.validKey(key))
    }
    for key in ["", "   ", "bad\0key", "bad\nkey", String(repeating: "x", count: 4097), String(repeating: "é", count: 2049)] {
      do {
        _ = try await network.getCachedMedia(.init(hostId: "host", generation: state.generation, cacheKey: key))
        XCTFail("invalid lookup key accepted")
      } catch { XCTAssertEqual(error as? MagpieBridgeError, .invalidRequest) }
      do {
        _ = try await network.downloadToTempFile(.init(requestId: "invalid", hostId: "host", generation: state.generation,
          url: base + "/api/assets/photo.png", cacheKey: key))
        XCTFail("invalid download key accepted")
      } catch { XCTAssertEqual(error as? MagpieBridgeError, .invalidRequest) }
    }
    await network.deactivate()
  }

  func testUnkeyedSmallImageSkipsProbeAndRemainsTemporary() async throws {
    let network = adapter { request in
      guard request.request.url?.lastPathComponent == "photo.jpg" else { return Self.bootstrap(request) }
      XCTAssertEqual(request.request.httpMethod, "GET")
      request.replyBytes(Data([7]), headers: ["Content-Type": "image/jpeg", "Content-Length": "1"])
    }
    let state = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid", environmentId: "env")
    let result = try await network.downloadToTempFile(.init(requestId: "small", hostId: "host", generation: state.generation,
      url: "https://host.invalid/api/assets/photo.jpg?path=C%3A%5Cwork%5Cphoto.jpg"))
    let url = try XCTUnwrap(URL(string: result.fileUri))
    XCTAssertEqual(try Data(contentsOf: url), Data([7]))
    await network.deactivate()
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
  }

  func testLargeTransferMetadataAndFileUpload() async throws {
    let config = MagpieNativeSessionAdapter.transferConfiguration()
    XCTAssertEqual(config.httpMaximumConnectionsPerHost, 24)
    XCTAssertEqual(config.timeoutIntervalForRequest, 60)
    XCTAssertEqual(config.timeoutIntervalForResource, 86_400)
    XCTAssertEqual(config.networkServiceType, .responsiveData)
    XCTAssertNil(config.urlCache); XCTAssertNil(config.httpCookieStorage)
    let size: Int64 = 5 * 1024 * 1024 * 1024 + 13
    let parts = MagpieNativeSessionAdapter.downloadParts(size)
    XCTAssertEqual(parts.count, 6); XCTAssertEqual(parts.first?.lowerBound, 0)
    XCTAssertEqual(parts.last?.upperBound, size)
    for (left, right) in zip(parts, parts.dropFirst()) { XCTAssertEqual(left.upperBound, right.lowerBound) }
    XCTAssertTrue(MagpieNativeSessionAdapter.downloadParts(4 * 1024 * 1024 - 1).isEmpty)
    XCTAssertEqual(MagpieNativeSessionAdapter.transferFilename("../../.."), "attachment")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data().write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let file = try FileHandle(forWritingTo: url)
    let uploadBytes: Int64 = 129 * 1024 * 1024 + 1
    try file.truncate(atOffset: UInt64(uploadBytes)); try file.close()
    let events = RNTransferEvents()
    let network = adapter(events: events) { request in
      guard request.request.url?.path.hasPrefix("/api/attachments/upload/") == true else { return Self.bootstrap(request) }
      XCTAssertEqual(request.request.value(forHTTPHeaderField: "Content-Length"), String(uploadBytes))
      request.replyBytes(Data(), headers: [:], status: 204)
    }
    let state = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid", environmentId: "env")
    let result = try await network.uploadFromFile(.init(requestId: "upload", hostId: "host", generation: state.generation,
      url: "https://host.invalid/api/attachments/upload/fixture", fileUri: url.absoluteString))
    XCTAssertEqual(result.status, 204)
    let progress = await events.values.last
    XCTAssertEqual(progress?.direction, .upload); XCTAssertEqual(progress?.bytesTransferred, uploadBytes)
    XCTAssertEqual(progress?.totalBytes, uploadBytes)
    await network.deactivate()
  }

  func testConcurrentRangesWriteByOffsetAndReportProgress() async throws {
    let size = 4 * 1024 * 1024
    let started = expectation(description: "both ranges started before either completes")
    started.expectedFulfillmentCount = 2
    let barrier = RNBridgeHandshakeBarrier(started)
    let events = RNTransferEvents()
    let network = adapter(events: events) { request in
      guard request.request.url?.lastPathComponent == "parallel" else { return Self.bootstrap(request) }
      if request.request.httpMethod == "HEAD" {
        request.replyBytes(Data(), headers: ["Content-Length": String(size), "Accept-Ranges": "bytes", "ETag": "\"stable\""])
      } else { barrier.accept(request) }
    }
    let state = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid", environmentId: "env")
    let work = Task { try await network.downloadToTempFile(.init(requestId: "download", hostId: "host", generation: state.generation,
      url: "https://host.invalid/api/assets/parallel", suggestedFilename: "../Package.ipa")) }
    await fulfillment(of: [started], timeout: 4)
    let requests = barrier.take()
    guard requests.count == 2 else { work.cancel(); await network.deactivate(); return XCTFail("no concurrent ranges") }
    for request in requests {
      let range = try XCTUnwrap(request.request.value(forHTTPHeaderField: "Range"))
      let first = range.hasPrefix("bytes=0-")
      XCTAssertEqual(range, first ? "bytes=0-2097151" : "bytes=2097152-4194303")
      XCTAssertEqual(request.request.value(forHTTPHeaderField: "If-Range"), "\"stable\"")
      request.replyBytes(Data(repeating: first ? 11 : 23, count: size / 2), headers: [
        "Content-Length": String(size / 2), "ETag": "\"stable\"",
        "Content-Range": range.replacingOccurrences(of: "=", with: " ") + "/\(size)"], status: 206)
    }
    let result = try await work.value
    XCTAssertEqual(result.byteLength, size)
    let url = try XCTUnwrap(URL(string: result.fileUri))
    XCTAssertEqual(url.lastPathComponent, "Package.ipa")
    let file = try FileHandle(forReadingFrom: url)
    XCTAssertEqual(try file.read(upToCount: 1), Data([11]))
    try file.seek(toOffset: UInt64(size / 2)); XCTAssertEqual(try file.read(upToCount: 1), Data([23]))
    try file.close()
    let progress = await events.values.last
    XCTAssertEqual(progress?.bytesTransferred, Int64(size)); XCTAssertEqual(progress?.totalBytes, Int64(size))
    XCTAssertEqual(progress?.direction, .download); XCTAssertGreaterThan(progress?.bytesPerSecond ?? 0, 0)
    await network.deactivate()
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
  }

  func testRefusedOrChangedRangesFallBackToSingleDownload() async throws {
    for status in [200, 206] {
      let network = adapter { request in
        guard request.request.url?.lastPathComponent == "fallback" else { return Self.bootstrap(request) }
        if request.request.httpMethod == "HEAD" {
          request.replyBytes(Data(), headers: ["Content-Length": "4194304", "Accept-Ranges": "bytes", "ETag": "\"old\""])
        } else if let range = request.request.value(forHTTPHeaderField: "Range") {
          request.replyBytes(Data(), headers: ["ETag": "\"new\"", "Content-Range": range.replacingOccurrences(of: "=", with: " ") + "/4194304"], status: status)
        } else { request.replyBytes(Data([7, 8, 9]), headers: ["Content-Length": "3"]) }
      }
      let state = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid", environmentId: "env")
      let result = try await network.downloadToTempFile(.init(requestId: "fallback", hostId: "host", generation: state.generation,
        url: "https://host.invalid/api/assets/fallback", suggestedFilename: "file.pdf"))
      XCTAssertEqual(result.byteLength, 3)
      let url = try XCTUnwrap(URL(string: result.fileUri))
      XCTAssertEqual(try Data(contentsOf: url), Data([7, 8, 9]))
      await network.deactivate()
    }
  }

  func testCancelParallelDownloadRemovesPartialDirectory() async throws {
    let length: Int64 = 5 * 1024 * 1024 * 1024 + 13
    let started = expectation(description: "six active workers for a multi-GB file")
    started.expectedFulfillmentCount = 6
    let barrier = RNBridgeHandshakeBarrier(started)
    let network = adapter { request in
      guard request.request.url?.lastPathComponent == "cancel" else { return Self.bootstrap(request) }
      if request.request.httpMethod == "HEAD" {
        request.replyBytes(Data(), headers: ["Content-Length": String(length), "Accept-Ranges": "bytes"])
      } else { barrier.accept(request) }
    }
    let state = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid", environmentId: "env")
    let marker = UUID().uuidString + ".bin"
    let work = Task { try await network.downloadToTempFile(.init(requestId: "cancel", hostId: "host", generation: state.generation,
      url: "https://host.invalid/api/assets/cancel", suggestedFilename: marker)) }
    await fulfillment(of: [started], timeout: 4)
    let ranges = barrier.take().compactMap { $0.request.value(forHTTPHeaderField: "Range") }
    XCTAssertEqual(Set(ranges).count, 6)
    XCTAssertTrue(ranges.contains { $0.hasPrefix("bytes=0-") })
    XCTAssertTrue(ranges.contains { $0.hasSuffix("-\(length - 1)") })
    let root = await network.temporaryDirectory
    let directories = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    let partial = try XCTUnwrap(directories.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(marker).path) })
    await network.cancelFetch("cancel")
    do { _ = try await work.value; XCTFail("cancelled transfer succeeded") } catch {}
    XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
    await network.deactivate()
  }

  func testFetchUsesUTF8TextAndPreservesBinaryOrInvalidUTF8() async throws {
    let network = adapter { request in
      switch request.request.url!.lastPathComponent {
      case "text": request.replyBytes(Data("{\"text\":\"hello\"}".utf8), headers: ["content-type": "application/json; charset=utf-8"])
      case "binary": request.replyBytes(Data([0, 128, 255]), headers: ["content-type": "image/png"])
      case "invalid": request.replyBytes(Data([255]), headers: ["content-type": "text/plain"])
      default: Self.bootstrap(request)
      }
    }
    let state = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid/t3-local", environmentId: "env")
    for name in ["text", "binary", "invalid"] {
      let response = try await network.fetch(MagpieBridgeFetchRequest(requestId: name, hostId: "host", generation: state.generation,
        url: "https://host.invalid/t3-local/api/assets/" + name, method: "GET"))
      if name == "text" {
        XCTAssertEqual(response.bodyText, "{\"text\":\"hello\"}"); XCTAssertEqual(response.bodyBase64, "")
        XCTAssertEqual(response.dictionary["bodyText"] as? String, response.bodyText)
      } else {
        XCTAssertNil(response.bodyText); XCTAssertNil(response.dictionary["bodyText"])
        XCTAssertEqual(Data(base64Encoded: response.bodyBase64), name == "binary" ? Data([0, 128, 255]) : Data([255]))
      }
      XCTAssertEqual(response.dictionary["generation"] as? Int, state.generation)
    }
    await network.deactivate()
  }
  func testActivationStartsAllThreeRequestsBeforeAnyResponse() async throws {
    let started = expectation(description: "all verification requests in flight"); started.expectedFulfillmentCount = 3
    let barrier = RNBridgeHandshakeBarrier(started)
    let network = adapter { barrier.accept($0) }
    let activation = Task { try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid/t3-local", environmentId: "env") }
    await fulfillment(of: [started], timeout: 2)
    let before = await network.getHostState(); XCTAssertNil(before)
    let pending = barrier.take(); XCTAssertEqual(pending.count, 3)
    XCTAssertEqual(Set(pending.map { $0.request.url!.lastPathComponent }), ["hello", "environment", "sync"])
    for request in pending { Self.bootstrap(request) }
    let state = try await activation.value; XCTAssertEqual(state.environmentId, "env")
    await network.deactivate()
  }
  func testConcurrentActivationStillRejectsEachIdentityAndStaleGeneration() async throws {
    RNBridgeURLProtocol.stopped.assertForOverFulfill = false
    let pin = Fingerprint.encode(Data(repeating: 7, count: 32))
    let badPin = Fingerprint.encode(Data(repeating: 8, count: 32))
    let hello = #"{"protocol":1,"backend":"t3code","appVersion":"fixture","host":{"id":"host","name":"Fixture","role":"local"},"fingerprint":""# + pin + #""}"#
    let sync = #"{"host":{"id":"host","name":"Fixture","role":"local"},"actions":true,"terminal":false,"ok":true,"upstreamOk":true,"environmentId":"env","serverTimeMs":0}"#
    let rejectedResponses: [(String, String)] = [
      ("hello", hello.replacingOccurrences(of: #""id":"host""#, with: #""id":"foreign""#)),
      ("hello", hello.replacingOccurrences(of: pin, with: badPin)),
      ("environment", #"{"environmentId":"foreign","orchestrationProtocolVersion":2}"#),
      ("environment", #"{"environmentId":"env","orchestrationProtocolVersion":1}"#),
      ("sync", sync.replacingOccurrences(of: #""id":"host""#, with: #""id":"foreign""#)),
      ("sync", sync.replacingOccurrences(of: #""environmentId":"env""#, with: #""environmentId":"foreign""#)),
      ("sync", sync.replacingOccurrences(of: #""ok":true"#, with: #""ok":false"#))
    ]
    for (rejected, response) in rejectedResponses {
      let network = adapter { request in
        if request.request.url!.lastPathComponent == rejected { request.reply(response) }
        else { Self.bootstrap(request) }
      }
      do { _ = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid", environmentId: "env"); XCTFail("invalid identity accepted") }
      catch { XCTAssertEqual(error as? MagpieBridgeError, .identityRejected) }
      let state = await network.getHostState(); XCTAssertNil(state); await network.deactivate()
    }
    for status in [0, 200, 401, 502] {
      let network = adapter { request in
        guard request.request.url?.lastPathComponent == "sync" else { Self.bootstrap(request); return }
        if status == 0 { request.client?.urlProtocol(request, didFailWithError: URLError(.timedOut)) }
        else { request.reply(sync.replacingOccurrences(of: #""upstreamOk":true"#, with: #""upstreamOk":false"#), status: status) }
      }
      do { _ = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid", environmentId: "env"); XCTFail("accepted unhealthy host") }
      catch { XCTAssertEqual(error as? MagpieBridgeError, status == 200 ? .unavailable : status == 401 ? .permissionDenied : .transportFailed) }
      await network.deactivate()
    }
    let started = expectation(description: "generation pending"); started.expectedFulfillmentCount = 3
    let barrier = RNBridgeHandshakeBarrier(started); let network = adapter { barrier.accept($0) }
    let activation = Task { try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid", environmentId: "env") }
    await fulfillment(of: [started], timeout: 2); await network.deactivate()
    do { _ = try await activation.value; XCTFail("stale activation accepted") } catch {}
    let state = await network.getHostState(); XCTAssertNil(state)
  }
  @MainActor func testDictionaryEventsPreserveLegacySinkAndGenerationIsolation() async throws {
    RNBridgeURLProtocol.install(Self.bootstrap)
    let host = node()
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let state = try await coordinator.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid", environmentId: "env")
    var dictionaries: [[String: Any]] = [], legacy: [Data] = []
    coordinator.dictionaryEventSink = { _, value in dictionaries.append(value) }
    coordinator.eventSink = { _, value in legacy.append(value) }
    let event = MagpieBridgeSocketEvent(socketId: "socket", hostId: "host", generation: state.generation, data: "payload", isBinary: false)
    coordinator.receive("wsMessage", payload: event)
    XCTAssertEqual(dictionaries.count, 1); XCTAssertEqual(dictionaries[0]["data"] as? String, "payload")
    XCTAssertEqual(try JSONDecoder().decode(MagpieBridgeSocketEvent.self, from: legacy[0]).data, "payload")
    coordinator.receive("wsMessage", payload: MagpieBridgeSocketEvent(socketId: "old", hostId: "host", generation: state.generation - 1))
    coordinator.receive("wsMessage", payload: MagpieBridgeSocketEvent(socketId: "foreign", hostId: "other", generation: state.generation))
    XCTAssertEqual(dictionaries.count, 1); XCTAssertEqual(legacy.count, 1)
    coordinator.eventSink = nil
    coordinator.receive("wsClose", payload: MagpieBridgeSocketClose(socketId: "socket", hostId: "host", generation: state.generation, code: 1000, reason: nil))
    XCTAssertEqual(dictionaries.count, 2); XCTAssertEqual(legacy.count, 1)
    await coordinator.deactivate()
  }
  func testPrefixAndCanonicalBoundaries() throws {
    let asset = "/api/assets/photo%20one.png"
    for (suffix, prefix) in [("", ""), ("/", ""), ("/t3", "/t3"), ("/t3/", "/t3")] {
      let base = try XCTUnwrap(URL(string: "https://host.invalid" + suffix))
      XCTAssertEqual(try MagpieNativeSessionAdapter.relativeEncodedPath(prefix + asset, base: base), asset)
      if !prefix.isEmpty {
        XCTAssertThrowsError(try MagpieNativeSessionAdapter.relativeEncodedPath("/t30" + asset, base: base))
      }
    }
    for prefix in ["t3-local", "t3-cloud"] {
      let base = try MagpieNativeSessionAdapter.normalizedBase("https://host.invalid/" + prefix)
      XCTAssertEqual(try MagpieNativeSessionAdapter.endpointURL(base, "/api/assets/a").absoluteString, "https://host.invalid/" + prefix + "/api/assets/a")
    }
    for raw in ["https:" + "//user:synthetic@host.invalid/t3-local", "https://host.invalid/t3-local/../t3-cloud", "https://host.invalid/a%2fb"] {
      XCTAssertThrowsError(try MagpieNativeSessionAdapter.normalizedBase(raw))
    }
  }
  func testAuditedDelegatedThreadPathValidation() {
    let root = "/api/orchestration/threads/"
    for suffix in ["", "/history", "/transcript", "/bounded"] {
      XCTAssertTrue(MagpieNativeSessionAdapter.canonicalRequestPath(root + "thread%3Adelegated-task%3Acommand%253Amcp%253Aabc" + suffix))
    }
    for segment in ["a%252f", "a%255C", "a%252e", "a%2500", "a%2525", "%", "%ZZ", "%25", "%25ZZ", "..", ".", "a%253F", "a%2523", "a%251f", "a%257f", "a%25C0%25AF", "a%2f", "a%5c", "a%00", "a%2e"] {
      XCTAssertFalse(MagpieNativeSessionAdapter.canonicalRequestPath(root + segment + "/history"), segment)
    }
    XCTAssertFalse(MagpieNativeSessionAdapter.canonicalRequestPath("/api/projects/a%253Ab"))
    XCTAssertFalse(MagpieNativeSessionAdapter.canonicalRequestPath(root + "a%253Ab/other"))
    XCTAssertFalse(MagpieNativeSessionAdapter.canonicalRequestPath(root + "a%253Ab/history", websocket: true))
    XCTAssertFalse(MagpieNativeSessionAdapter.canonicalPath(root + "a%253Ab/history"))
  }
  func testDelegatedThreadReadsPreserveBytesAndPermissionsAcrossBasePrefixes() async throws {
    for prefix in ["", "/t3-local"] {
      let network = adapter { request in
        if request.request.url!.path.hasSuffix("/mobile/v1/sync") {
          request.reply(#"{"host":{"id":"host","name":"Fixture","role":"local"},"actions":false,"terminal":false,"ok":true,"upstreamOk":true,"environmentId":"env","serverTimeMs":0}"#)
        } else if request.request.url!.path.contains("/api/orchestration/threads/") {
          XCTAssertEqual(URLComponents(url: request.request.url!, resolvingAgainstBaseURL: false)!.percentEncodedPath,
            prefix + "/api/orchestration/threads/thread%3Adelegated-task%3Acommand%253Amcp%253Aabc" + (request.request.url!.path.hasSuffix("/history") ? "/history" : request.request.url!.path.hasSuffix("/bounded") ? "/bounded" : request.request.url!.path.hasSuffix("/transcript") ? "/transcript" : ""))
          request.reply("{}")
        } else { Self.bootstrap(request) }
      }
      let state = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid" + prefix, environmentId: "env")
      let root = "https://host.invalid" + prefix + "/api/orchestration/threads/"
      for suffix in ["", "/history", "/transcript", "/bounded"] {
        for method in ["GET", "HEAD"] {
          let response = try await network.fetch(MagpieBridgeFetchRequest(requestId: method + suffix, hostId: "host", generation: state.generation,
            url: root + "thread%3Adelegated-task%3Acommand%253Amcp%253Aabc" + suffix, method: method))
          XCTAssertEqual(response.status, 200)
        }
      }
      do {
        _ = try await network.fetch(MagpieBridgeFetchRequest(requestId: "write", hostId: "host", generation: state.generation,
          url: root + "a%253Ab/history", method: "POST"))
        XCTFail("read-only write was accepted")
      } catch { XCTAssertEqual(error as? MagpieBridgeError, .permissionDenied) }
      for segment in ["a%252f", "a%255c", "a%252e", "a%2500", "a%2525", "%", "%ZZ", ".."] {
        do {
          _ = try await network.fetch(MagpieBridgeFetchRequest(requestId: "invalid", hostId: "host", generation: state.generation,
            url: root + segment + "/history", method: "GET"))
          XCTFail("invalid path was accepted")
        } catch { XCTAssertEqual(error as? MagpieBridgeError, .invalidRequest) }
      }
      await network.deactivate()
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
  func testBadPinAndAuthorityChallengeAreRejected() async throws {
    try await Task.detached {
      XCTAssertFalse(Thread.isMainThread)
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
    }.value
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
  @MainActor func testVoiceOverlayResetsOnActivationAndDeactivation() async {
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in throw MagpieBridgeError.unavailable })
    var changes: [Bool] = []
    coordinator.onVoiceOverlayVisibilityChanged = { changes.append($0) }
    coordinator.setVoiceOverlayVisible(true)
    do {
      _ = try await coordinator.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid", environmentId: "env")
      XCTFail("missing host accepted")
    } catch { XCTAssertFalse(coordinator.voiceOverlayVisible) }
    coordinator.setVoiceOverlayVisible(true)
    await coordinator.deactivate()
    XCTAssertEqual(changes, [true, false, true, false])
    XCTAssertFalse(coordinator.voiceOverlayVisible)
  }

  @MainActor func testVoiceLevelsThrottlePeaksAndStopAfterPermissionOrError() async throws {
    let sampler = OmniVoiceLevelSampler()
    XCTAssertEqual(sampler.sample(0, at: 0), 0)
    XCTAssertNil(sampler.sample(1, at: 0.01))
    XCTAssertNil(sampler.sample(0, at: 0.03))
    let peak = try XCTUnwrap(sampler.sample(0, at: 0.034))
    XCTAssertGreaterThan(peak, 0.5)
    let decay = try XCTUnwrap(sampler.sample(0, at: 0.068))
    XCTAssertGreaterThan(decay, 0); XCTAssertLessThan(decay, peak)
    let driver = RNBridgeDictationDriver(), handle = MagpieSessionHandle(hostId: "host", generation: 2)
    let adapter = MagpieDictationBridgeAdapter(driver: driver)
    var events: [String] = []
    adapter.emit = { events.append($0.type) }
    for end in ["permission-ready", "error"] {
      try await adapter.start(requestId: end, locale: nil, handle: handle)
      driver.event?("level", nil, peak)
      driver.event?(end, nil, nil)
      driver.event?("level", nil, decay)
    }
    XCTAssertEqual(events, ["recording", "level", "permissionReady", "recording", "level", "error"])
  }

  @MainActor func testPeerSurfacesAndDictationUseVerifiedEnvironmentDuringPrimaryPreview() async throws {
    let host = node(), permissions = RNBridgePermissionState()
    let driver = RNBridgeDictationDriver()
    RNBridgeURLProtocol.install { request in
      if request.request.url!.path.hasSuffix("/mobile/v1/sync"), let bytes = try? JSONEncoder().encode(permissions.sync) {
        request.reply(String(decoding: bytes, as: UTF8.self))
      } else { Self.bootstrap(request) }
    }
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }, dictation: MagpieDictationBridgeAdapter(driver: driver))
    coordinator.preparePreview(.init(embeddedMode: "magpie-omni", hostId: "cloud", environmentId: "cloud-env",
      hostLabel: "Cloud", httpBaseUrl: "https://cloud.invalid/", wsUrl: "wss://cloud.invalid/ws", generation: 1,
      permissions: .init(readOnly: true, actions: false, terminal: false), initialThreadId: nil, bottomTabInset: 0, colorScheme: nil))
    let endpoint = try T3MobileCore.Endpoint("host.invalid")
    let connected = try await coordinator.connectPeer(host, endpoint: endpoint, sync: permissions.sync)
    XCTAssertTrue(connected)
    let peer = try XCTUnwrap(coordinator.publishedState()?.1.first)
    let request = MagpieDictationRequest(requestId: "speech", hostId: peer.hostId, environmentId: peer.environmentId, generation: peer.generation)
    var events: [MagpieBridgeDictationEvent] = []
    coordinator.eventSink = { name, data in
      if name == "dictationEvent", let event = try? JSONDecoder().decode(MagpieBridgeDictationEvent.self, from: data) { events.append(event) }
    }
    try await coordinator.dictationStart(request)
    XCTAssertEqual(events.first?.hostId, peer.hostId)
    XCTAssertEqual(events.first?.generation, peer.generation)
    XCTAssertThrowsError(try coordinator.dictationStop(.init(requestId: "speech", hostId: peer.hostId,
      environmentId: "cloud-env", generation: peer.generation)))
    let late = driver.event
    do {
      _ = try await coordinator.prepareWebSurface(.init(hostId: peer.hostId, generation: peer.generation, routePath: "/cloud-env/thread"))
      XCTFail("Peer proxy accepted a different environment")
    } catch { XCTAssertEqual(error as? MagpieBridgeError, .identityRejected) }
    let surface = try await coordinator.prepareWebSurface(.init(hostId: peer.hostId, generation: peer.generation, routePath: "/env/child%253A1"))
    XCTAssertEqual(URL(string: surface.url)?.host, "127.0.0.1")
    permissions.setActions(false)
    let reconnected = try await coordinator.connectPeer(host, endpoint: endpoint, sync: permissions.sync)
    XCTAssertTrue(reconnected)
    let readOnly = try XCTUnwrap(coordinator.publishedState()?.1.first)
    XCTAssertNotEqual(readOnly.generation, peer.generation)
    XCTAssertNil(driver.event)
    late?("final", "late", nil)
    XCTAssertEqual(events.map(\.type), ["recording"])
    XCTAssertThrowsError(try coordinator.dictationCancel(request))
    do {
      try await coordinator.dictationStart(.init(requestId: "new", hostId: readOnly.hostId,
        environmentId: readOnly.environmentId, generation: readOnly.generation))
      XCTFail("Read-only peer started dictation")
    } catch { XCTAssertEqual(error as? MagpieBridgeError, .permissionDenied) }
    await coordinator.removePeer(peer.hostId)
    do {
      _ = try await coordinator.prepareWebSurface(.init(hostId: peer.hostId, generation: readOnly.generation, routePath: "/env/thread"))
      XCTFail("Removed peer opened a surface")
    } catch { XCTAssertEqual(error as? MagpieBridgeError, .staleGeneration) }
    await coordinator.deactivate()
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
  @MainActor func testRNReconciliationRetainsMatchingGenerationAndUpgradesChangedPermissions() async throws {
    let host = node(), permissions = RNBridgePermissionState()
    RNBridgeURLProtocol.install { request in
      if request.request.url!.path.hasSuffix("/mobile/v1/sync"), let bytes = try? JSONEncoder().encode(permissions.sync) {
        request.reply(String(decoding: bytes, as: UTF8.self))
      } else { Self.bootstrap(request) }
    }
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let domain = "T3RNReconcileTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let endpoint = try T3MobileCore.Endpoint("host.invalid")
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, measure: { _ in
        permissions.health(endpoint: endpoint)
      })
    _ = await store.refresh(host, force: true)
    await store.reconcileReactNative()
    let first = try XCTUnwrap(store.rnInitialProps)
    try coordinator.notifyFirstPaint(.init(hostId: first.hostId, generation: first.generation))
    _ = await store.refresh(host, force: true)
    await store.reconcileReactNative()
    XCTAssertEqual(store.rnInitialProps, first); XCTAssertTrue(store.painted)
    permissions.setDisconnected(true)
    _ = await store.refresh(host, force: true)
    await store.reconcileReactNative()
    await store.retryConnection()
    XCTAssertEqual(store.rnInitialProps, first); XCTAssertTrue(store.painted)
    XCTAssertEqual(coordinator.getHostState(), first)
    permissions.setDisconnected(false)
    permissions.setActions(false)
    _ = await store.refresh(host, force: true)
    await store.reconcileReactNative()
    let changed = try XCTUnwrap(store.rnInitialProps)
    XCTAssertGreaterThan(changed.generation, first.generation)
    XCTAssertTrue(changed.permissions.readOnly); XCTAssertFalse(changed.permissions.actions)
    XCTAssertFalse(store.painted)
    XCTAssertThrowsError(try coordinator.notifyFirstPaint(.init(hostId: first.hostId, generation: first.generation)))
    try coordinator.notifyFirstPaint(.init(hostId: changed.hostId, generation: changed.generation))
    XCTAssertTrue(store.painted)
    permissions.setDisconnected(true, revoked: true)
    _ = await store.refresh(host, force: true)
    await store.reconcileReactNative()
    XCTAssertNil(store.rnInitialProps); XCTAssertFalse(store.painted)
    await coordinator.deactivate()
  }

  @MainActor func testExpoAppDelegateRespondsToWindowSelector() throws {
    let delegate = MagpieExpoAppDelegate()
    XCTAssertTrue(delegate.responds(to: #selector(getter: UIApplicationDelegate.window)))
    XCTAssertTrue(delegate.responds(to: #selector(setter: UIApplicationDelegate.window)))
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    delegate.window = window
    XCTAssertNotNil(delegate.window)
    delegate.window = nil
  }

  @MainActor func testWakeConnectionEmitsSameGenerationHostStateAndRetryWakesOnlineSession() async throws {
    let host = node(), state = RNBridgePermissionState()
    RNBridgeURLProtocol.install(Self.bootstrap)
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let domain = "T3WakeTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let endpoint = try T3MobileCore.Endpoint("host.invalid")
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, measure: { _ in state.health(endpoint: endpoint) })
    var changes: [MagpieHostInitialProps?] = []
    coordinator.eventSink = { name, data in
      if name == "hostStateChanged" { changes.append(try? JSONDecoder().decode(MagpieHostInitialProps.self, from: data)) }
    }
    coordinator.wakeConnection()
    XCTAssertTrue(changes.isEmpty)
    _ = await store.refresh(host)
    await store.reconcileReactNative()
    let props = try XCTUnwrap(store.rnInitialProps)
    try coordinator.notifyFirstPaint(.init(hostId: props.hostId, generation: props.generation))
    changes.removeAll()
    coordinator.wakeConnection()
    XCTAssertEqual(changes, [props])

    changes.removeAll()
    state.setDisconnected(true)
    await store.retryConnection()
    XCTAssertTrue(changes.isEmpty)
    XCTAssertTrue(store.painted)
    state.setDisconnected(false)
    await store.retryConnection()
    XCTAssertFalse(changes.isEmpty)
    XCTAssertTrue(changes.allSatisfy { $0 == props })
    XCTAssertNil(store.problem)
    XCTAssertTrue(store.ready && store.painted)
    XCTAssertEqual(store.rnInitialProps, props)
    XCTAssertEqual(coordinator.paintedSession?.generation, props.generation)

    changes.removeAll()
    await store.retryConnection()
    XCTAssertEqual(changes, [props])
    changes.removeAll()
    _ = await store.refresh(host, force: true)
    XCTAssertTrue(changes.isEmpty)
    state.setDisconnected(true)
    _ = await store.refresh(host, force: true)
    XCTAssertTrue(changes.isEmpty)
    state.setDisconnected(false)
    _ = await store.refresh(host, force: true)
    XCTAssertEqual(changes, [props])
    coordinator.eventSink = nil
    await coordinator.deactivate()
  }

  @MainActor func testEndpointChangeRetainsPaintAndRoutesOriginalSurfaceRequestsThroughNewPin() async throws {
    actor Route {
      var endpoint: T3MobileCore.Endpoint
      init(_ endpoint: T3MobileCore.Endpoint) { self.endpoint = endpoint }
      func select(_ next: T3MobileCore.Endpoint) { endpoint = next }
    }
    let first = node(), state = RNBridgePermissionState()
    let host = PairedHost(host: first.host, hosts: ["host.invalid", "alternate.invalid:8443"], fingerprint: first.fingerprint,
      deviceId: first.deviceId, token: first.token, family: nil)
    let original = try T3MobileCore.Endpoint(host.hosts[0]), alternate = try T3MobileCore.Endpoint(host.hosts[1])
    let route = Route(original)
    RNBridgeURLProtocol.install { request in
      if request.request.url?.path == "/api/projects" {
        XCTAssertEqual(request.request.url?.host, "alternate.invalid")
        XCTAssertEqual(request.request.url?.port, 8443)
        XCTAssertEqual(request.request.url?.query, "limit=5")
        request.reply("{}")
      } else { Self.bootstrap(request) }
    }
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      XCTAssertEqual(delegate.policy.fingerprint, host.fingerprint)
      XCTAssertTrue([original, alternate].contains(delegate.policy.endpoint))
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let domain = "T3EndpointTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, measure: { _ in state.health(endpoint: await route.endpoint) })
    _ = await store.refresh(host)
    await store.reconcileReactNative()
    let previous = try XCTUnwrap(store.rnInitialProps)
    try coordinator.notifyFirstPaint(.init(hostId: previous.hostId, generation: previous.generation))
    try coordinator.notifyRouteChanged(.init(hostId: previous.hostId, generation: previous.generation, threadId: "draft", route: "/env/draft"))
    var changes: [MagpieHostInitialProps?] = []
    coordinator.eventSink = { name, data in
      if name == "hostStateChanged" { changes.append(try? JSONDecoder().decode(MagpieHostInitialProps.self, from: data)) }
    }
    await route.select(alternate)
    _ = await store.refresh(host, force: true)
    await store.reconcileReactNative()
    let next = try XCTUnwrap(store.rnInitialProps)
    XCTAssertEqual(changes, [next])
    XCTAssertEqual(next.generation, previous.generation)
    XCTAssertEqual(coordinator.paintedSession?.generation, next.generation)
    XCTAssertEqual(next.httpBaseUrl, "https://alternate.invalid:8443/")
    XCTAssertEqual(next.wsUrl, "wss://alternate.invalid:8443/ws")
    XCTAssertEqual(coordinator.getHostState(), next)
    XCTAssertTrue(store.painted && store.ready)
    XCTAssertEqual(store.selection, "draft")
    let response = try await coordinator.fetch(.init(requestId: "retained", hostId: previous.hostId, generation: previous.generation,
      url: previous.httpBaseUrl + "api/projects?limit=5", method: "GET"))
    XCTAssertEqual(response.status, 200)
    let restored = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] }, bridgeCoordinator: MagpieOmniBridgeCoordinator())
    XCTAssertEqual(restored.rnInitialProps?.httpBaseUrl, next.httpBaseUrl)
    for raw in ["foreign.invalid", "alternate.invalid:9443"] {
      do {
        _ = try await coordinator.updateEndpoint(T3MobileCore.Endpoint(raw), sync: state.sync, current: next)
        XCTFail("Accepted an unpaired endpoint")
      } catch { XCTAssertEqual(error as? MagpieBridgeError, .identityRejected) }
    }
    RNBridgeURLProtocol.install { request in
      XCTAssertNil(request.request.value(forHTTPHeaderField: "Authorization"))
      request.reply(#"{"environmentId":"foreign","orchestrationProtocolVersion":2}"#)
    }
    do {
      _ = try await coordinator.updateEndpoint(original, sync: state.sync, current: next)
      XCTFail("Accepted a different environment")
    } catch { XCTAssertEqual(error as? MagpieBridgeError, .identityRejected) }
    XCTAssertEqual(coordinator.getHostState(), next)
    XCTAssertEqual(changes, [next])
    XCTAssertTrue(store.painted)
    coordinator.eventSink = nil
    await coordinator.deactivate()
  }

  @MainActor func testManualRetryReactivatesUnpaintedSurfaceButPreservesPaintedOfflineSession() async throws {
    let host = node(), state = RNBridgePermissionState()
    RNBridgeURLProtocol.install(Self.bootstrap)
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let domain = "T3RetryTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let endpoint = try T3MobileCore.Endpoint("host.invalid")
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, measure: { _ in state.health(endpoint: endpoint) })
    state.setDisconnected(true)
    await store.retryConnection()
    XCTAssertFalse(store.ready); XCTAssertNotNil(store.problem)
    state.setDisconnected(false)
    await store.retryConnection()
    XCTAssertNil(store.problem); XCTAssertTrue(store.ready)
    let previous = try XCTUnwrap(store.rnInitialProps)
    let stale = MagpieSessionHandle(hostId: previous.hostId, generation: previous.generation)
    await store.waitForFirstPaint(stale, timeout: .zero)
    XCTAssertTrue(store.paintTimedOut && store.ready)
    XCTAssertEqual(T3RootView.Recovery(store).phase, .timedOut)
    await store.retryConnection()
    let next = try XCTUnwrap(store.rnInitialProps)
    XCTAssertGreaterThan(next.generation, previous.generation)
    XCTAssertTrue(store.ready); XCTAssertFalse(store.paintTimedOut || store.retrying)
    XCTAssertThrowsError(try coordinator.notifyFirstPaint(stale))
    try coordinator.notifyFirstPaint(.init(hostId: next.hostId, generation: next.generation))
    state.setDisconnected(true)
    await store.retryConnection()
    XCTAssertNotNil(store.problem); XCTAssertTrue(store.painted); XCTAssertEqual(store.rnInitialProps, next)
    XCTAssertTrue(T3RootView.Recovery(store).canDismiss)
    XCTAssertFalse(T3RootView.Recovery(store).canPair)
    store.recoveryDismissed = true
    XCTAssertEqual(T3RootView.Recovery(store).presentation, .capsule)
    store.recoveryDismissed = false
    XCTAssertEqual(T3RootView.Recovery(store).presentation, .dialog)
    store.recoveryDismissed = true
    state.setDisconnected(false)
    await store.retryConnection()
    XCTAssertNil(store.problem); XCTAssertFalse(store.recoveryDismissed || store.retrying)
    XCTAssertTrue(store.painted && store.ready); XCTAssertEqual(store.rnInitialProps, next)
    await coordinator.deactivate()
  }

  @MainActor func testHealthyObserverSleepsUntilAnEventAndNetworkReturnInterruptsBackoff() async throws {
    let host = node(), state = RNBridgePermissionState()
    RNBridgeURLProtocol.install(Self.bootstrap)
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let domain = "T3ObserverTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let endpoint = try T3MobileCore.Endpoint("host.invalid")
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, measure: { _ in state.health(endpoint: endpoint) })
    store.automatic = false
    let observer = Task { await store.observeReactNative() }
    defer { observer.cancel() }
    for _ in 0..<200 where store.rnWaitID == nil { try await Task.sleep(for: .milliseconds(10)) }
    let waiting = try XCTUnwrap(store.rnWaitID)
    XCTAssertTrue(store.ready)
    try await Task.sleep(for: .milliseconds(2200))
    XCTAssertEqual(store.rnWaitID, waiting)
    XCTAssertEqual(T3DomainStore.rnBackoff, [3, 6, 12, 25, 60])
    state.setDisconnected(true)
    _ = await store.refresh(host, force: true)
    for _ in 0..<100 where store.rnWaitID == waiting || store.rnWaitID == nil { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertNotEqual(store.rnWaitID, waiting)
    XCTAssertEqual(store.sample?.lost, true)
    state.setDisconnected(false)
    await Task.yield()
    FastReconnectPolicy.networkReturned()
    for _ in 0..<100 where store.sample?.lost == true { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertEqual(store.sample?.probe?.upstreamOk, true)
    observer.cancel(); await observer.value
    XCTAssertNil(store.rnWaitID)
    await coordinator.deactivate()
  }

  @MainActor func testRNObserverWaitsForHealthAfterStartingOffline() async throws {
    let host = node(), state = RNBridgePermissionState()
    RNBridgeURLProtocol.install(Self.bootstrap)
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let domain = "T3OfflineObserverTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let endpoint = try T3MobileCore.Endpoint("host.invalid")
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, measure: { _ in state.health(endpoint: endpoint) })
    let entered = expectation(description: "observer entered without initial health")
    let activated = expectation(description: "observer activates after health arrives")
    var ended = false
    coordinator.eventSink = { name, data in
      if name == "hostStateChanged", data != Data("null".utf8) { activated.fulfill() }
    }
    let observer = Task { @MainActor in
      entered.fulfill()
      await store.observeReactNative()
      ended = true
    }
    defer { observer.cancel() }
    await fulfillment(of: [entered], timeout: 2)
    _ = await store.refresh(host, force: true)
    await fulfillment(of: [activated], timeout: 4)
    // The coordinator event precedes publication by the awaiting store task.
    for _ in 0..<100 where !store.ready { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(store.ready)
    XCTAssertFalse(ended)
    observer.cancel(); await observer.value
    XCTAssertNotNil(store.rnInitialProps)
    await coordinator.deactivate()
  }

  @MainActor func testLostFirstPaintTimesOutWithoutMarkingPaintedAndLatePaintRecovers() async throws {
    let host = node(), state = RNBridgePermissionState()
    RNBridgeURLProtocol.install(Self.bootstrap)
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let domain = "T3PaintTimeoutTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let endpoint = try T3MobileCore.Endpoint("host.invalid")
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, measure: { _ in state.health(endpoint: endpoint) })
    XCTAssertTrue(T3RootView.Recovery(store).awaitingFirstPaint)
    _ = await store.refresh(host, force: true)
    await store.reconcileReactNative()
    let props = try XCTUnwrap(store.rnInitialProps)
    let handle = MagpieSessionHandle(hostId: props.hostId, generation: props.generation)
    XCTAssertTrue(T3RootView.Recovery(store).awaitingFirstPaint)
    await store.waitForFirstPaint(.init(hostId: props.hostId, generation: props.generation - 1), timeout: .zero)
    XCTAssertFalse(store.paintTimedOut)
    let cancelled = Task { await store.waitForFirstPaint(handle, timeout: .seconds(60)) }
    cancelled.cancel(); await cancelled.value
    XCTAssertFalse(store.paintTimedOut)
    await store.waitForFirstPaint(handle, timeout: .zero)
    XCTAssertTrue(store.paintTimedOut); XCTAssertFalse(store.painted)
    XCTAssertFalse(T3RootView.Recovery(store).awaitingFirstPaint)
    XCTAssertEqual(T3RootView.Recovery(store).presentation, .dialog)
    XCTAssertEqual(store.rnInitialProps, props)
    try coordinator.notifyFirstPaint(handle)
    XCTAssertTrue(store.painted); XCTAssertFalse(store.paintTimedOut)
    XCTAssertFalse(T3RootView.Recovery(store).awaitingFirstPaint)
    XCTAssertEqual(T3RootView.Recovery(store).presentation, .hidden)
    await coordinator.deactivate()
  }

  @MainActor func testForegroundRestoresAcceptedPaintAfterObserverLoss() async throws {
    let host = node()
    let domain = "T3ResumePaint." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    _ = seedPreview(host, defaults: defaults)
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host })
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator)
    let props = try XCTUnwrap(store.rnInitialProps)
    let handle = MagpieSessionHandle(hostId: props.hostId, generation: props.generation)
    coordinator.onFirstPaint = nil
    await store.waitForFirstPaint(handle, timeout: .zero)
    XCTAssertTrue(store.paintTimedOut)
    store.setForeground(false)
    try coordinator.notifyFirstPaint(handle)
    XCTAssertFalse(store.painted)
    store.setForeground(true)
    XCTAssertTrue(store.painted)
    XCTAssertFalse(store.paintTimedOut)
    XCTAssertEqual(store.rnInitialProps, props)
    await coordinator.deactivate()
  }

  @MainActor func testFirstPaintCoverKeepsUnpairedAndOfflineActionsAvailable() async throws {
    let host = node()
    let domain = "T3FirstPaintCover." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    for pairs: [PairedHost] in [[], [host]] {
      let store = T3DomainStore(defaults: defaults, loadPairs: { pairs }, loadGrants: { [:] },
        bridgeCoordinator: MagpieOmniBridgeCoordinator(credentials: { _ in host }),
        measure: { _ in T3Health(probe: nil, sync: nil, lost: true) })
      XCTAssertEqual(T3RootView.Recovery(store).awaitingFirstPaint, !pairs.isEmpty)
      renderRoot(store)
      renderRoot(store, scheme: .dark, size: CGSize(width: 1194, height: 834))
      if !pairs.isEmpty { _ = await store.refresh(host, force: true) }
      XCTAssertFalse(T3RootView.Recovery(store).awaitingFirstPaint)
      XCTAssertEqual(T3RootView.Recovery(store).presentation, pairs.isEmpty ? .hidden : .dialog)
    }
  }

  @MainActor func testFirstPaintBeforePropsPublicationIsReused() async throws {
    let host = node(), state = RNBridgePermissionState()
    RNBridgeURLProtocol.install(Self.bootstrap)
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let domain = "T3EarlyPaintTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let endpoint = try T3MobileCore.Endpoint("host.invalid")
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, measure: { _ in state.health(endpoint: endpoint) })
    coordinator.eventSink = { name, data in
      if name == "hostStateChanged", let props = try? JSONDecoder().decode(MagpieHostInitialProps.self, from: data) {
        try? coordinator.notifyFirstPaint(.init(hostId: props.hostId, generation: props.generation))
      }
    }
    _ = await store.refresh(host, force: true)
    await store.reconcileReactNative()
    XCTAssertTrue(store.painted)
    await coordinator.deactivate()
    XCTAssertNil(coordinator.paintedSession)
  }

  private func seedPreview(_ host: PairedHost, defaults: UserDefaults) -> String {
    let identity = host.host.id + "|" + host.fingerprint + "|" + host.deviceId
    let key = "t3.rnPreview." + Fingerprint.digest(Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    let bytes = Data(#"{"version":1,"hostId":"host","environmentId":"env","hostLabel":"Fixture","httpBaseUrl":"https://host.invalid/","wsUrl":"wss://host.invalid/ws","permissions":{"readOnly":false,"actions":true,"terminal":false},"initialThreadId":"thread-a"}"#.utf8)
    defaults.set(bytes, forKey: key)
    return key
  }

  @MainActor func testColdRNPreviewDoesNotSelectThePrimaryHostsChatBeforePeersRegister() throws {
    let primary = node()
    let peer = PairedHost(host: HostIdentity(id: "peer", name: "Peer", role: .cloud), hosts: ["peer.invalid"],
      fingerprint: primary.fingerprint, deviceId: primary.deviceId, token: primary.token, family: nil)
    let domain = "T3RNPairedColdTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    _ = seedPreview(primary, defaults: defaults)
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in primary })
    let store = T3DomainStore(defaults: defaults, loadPairs: { [primary, peer] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, routes: T3Health.Routes(suiteName: domain))
    let preview = try XCTUnwrap(store.rnInitialProps)
    XCTAssertEqual(preview.hostId, primary.host.id)
    XCTAssertNil(preview.initialThreadId)
  }

  @MainActor func testColdRNPreviewStartsBeforeProbeAndRequiresAuthenticatedUpgrade() async throws {
    let host = node()
    let domain = "T3RNColdTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let key = seedPreview(host, defaults: defaults)
    let sessionCreated = expectation(description: "one pinned activation session")
    sessionCreated.assertForOverFulfill = true
    let started = expectation(description: "background authentication uses the winning route")
    started.expectedFulfillmentCount = 3
    let barrier = RNBridgeHandshakeBarrier(started)
    RNBridgeURLProtocol.install { request in barrier.accept(request) }
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      sessionCreated.fulfill()
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let endpoint = try T3MobileCore.Endpoint("host.invalid")
    let routes = T3Health.Routes(suiteName: domain)
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, routes: routes, measure: { _ in
        XCTFail("cold activation must not run a separate health handshake")
        return .unknown
      })
    let preview = try XCTUnwrap(store.rnInitialProps)
    XCTAssertThrowsError(try coordinator.notifyFirstPaint(.init(hostId: "foreign", generation: 1)))
    try coordinator.notifyFirstPaint(.init(hostId: host.host.id, generation: 1))
    XCTAssertTrue(store.painted); XCTAssertNil(coordinator.getHostState())
    coordinator.eventSink = { name, data in if name == "hostStateChanged" { XCTAssertNotEqual(data, Data("null".utf8)) } }
    XCTAssertEqual(preview.initialThreadId, "thread-a")
    XCTAssertEqual(preview.permissions, .init(readOnly: true, actions: false, terminal: false))
    XCTAssertFalse(store.ready); XCTAssertNil(store.sample)
    let observer = Task { await store.observeReactNative() }
    await fulfillment(of: [started, sessionCreated], timeout: 2)
    XCTAssertFalse(store.ready)
    let joined = expectation(description: "fleet joined activation")
    let concurrent = Task { @MainActor in
      joined.fulfill()
      return await store.refresh(host, force: true)
    }
    await fulfillment(of: [joined], timeout: 2)
    let authenticated = expectation(description: "cached host authenticated")
    coordinator.eventSink = { name, data in
      if name == "hostStateChanged", data != Data("null".utf8) { authenticated.fulfill() }
    }
    let requests = barrier.take()
    XCTAssertEqual(requests.count, 3)
    XCTAssertEqual(Set(requests.compactMap { $0.request.url?.path }), [Wire.hello, Wire.sync, "/.well-known/t3/environment"])
    for request in requests { Self.bootstrap(request) }
    await fulfillment(of: [authenticated], timeout: 2)
    let result = await concurrent.value
    XCTAssertEqual(result.health, .online)
    XCTAssertEqual(store.sample?.probe?.endpoint, endpoint)
    XCTAssertEqual(store.sample?.sync?.environmentId, "env")
    let prioritized = await routes.prioritized(["other.invalid", "host.invalid"], for: host.host.id)
    XCTAssertEqual(prioritized.first, "host.invalid")
    _ = await store.refresh(host)
    RNBridgeURLProtocol.install { request in
      XCTAssertEqual(request.request.url?.path, "/mobile/v1/magpie")
      request.reply("{}", status: 404)
    }
    let configuration = try await coordinator.magpieConfiguration(for: host)
    XCTAssertNil(configuration)
    // Do not cancel the observer between the host event and store publication.
    for _ in 0..<100 where !store.ready { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(store.ready)
    observer.cancel(); await observer.value
    let verified = try XCTUnwrap(store.rnInitialProps)
    XCTAssertTrue(store.ready); XCTAssertTrue(verified.permissions.actions)
    XCTAssertGreaterThan(verified.generation, preview.generation)
    XCTAssertTrue(store.hasPaintedSession)
    XCTAssertEqual(coordinator.paintedSession?.generation, verified.generation)
    XCTAssertTrue(store.painted); XCTAssertEqual(verified.initialThreadId, "thread-a")
    XCTAssertThrowsError(try coordinator.notifyFirstPaint(.init(hostId: host.host.id, generation: 1)))
    XCTAssertEqual(coordinator.getHostState(), verified)
    let disk = try XCTUnwrap(defaults.data(forKey: key))
    let text = String(decoding: disk, as: UTF8.self).lowercased()
    for forbidden in ["token", "cookie", "generation", "password", host.token] { XCTAssertFalse(text.contains(forbidden)) }
    let unpaired = T3DomainStore(defaults: defaults, loadPairs: { [] }, loadGrants: { [:] })
    XCTAssertNil(unpaired.rnInitialProps)
    await coordinator.deactivate()
  }

  @MainActor func testOnlyUnpaintedMatchingPreviewMayReportOneLateFrame() async throws {
    let host = node()
    let domain = "T3LatePaint." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    _ = seedPreview(host, defaults: defaults)
    RNBridgeURLProtocol.install(Self.bootstrap)
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, routes: .init(suiteName: domain), measure: { _ in
        XCTFail("unexpected fallback")
        return .unknown
      })
    let old = MagpieSessionHandle(hostId: "host", generation: 1)
    _ = await store.refresh(host, startingSession: true)
    let live = try XCTUnwrap(store.rnInitialProps)
    XCTAssertEqual(live.generation, 2)
    XCTAssertFalse(store.painted || store.hasPaintedSession)
    XCTAssertThrowsError(try coordinator.notifyFirstPaint(.init(hostId: "foreign", generation: 1)))
    XCTAssertThrowsError(try coordinator.notifyRouteChanged(.init(hostId: "host", generation: 1, threadId: "thread-1", route: "/env/thread-1")))
    try coordinator.notifyFirstPaint(old)
    XCTAssertTrue(store.painted && store.hasPaintedSession)
    XCTAssertEqual(coordinator.paintedSession?.generation, live.generation)
    XCTAssertThrowsError(try coordinator.notifyFirstPaint(old))
    await coordinator.deactivate()
    XCTAssertThrowsError(try coordinator.notifyFirstPaint(old))
    coordinator.preparePreview(.init(embeddedMode: live.embeddedMode, hostId: live.hostId, environmentId: "foreign",
      hostLabel: live.hostLabel, httpBaseUrl: live.httpBaseUrl, wsUrl: live.wsUrl, generation: 1,
      permissions: .init(readOnly: true, actions: false, terminal: false), initialThreadId: nil, bottomTabInset: 0, colorScheme: nil))
    try await coordinator.activateHost(hostId: "host", httpBaseUrl: live.httpBaseUrl, environmentId: "env")
    XCTAssertThrowsError(try coordinator.notifyFirstPaint(old))
    await coordinator.deactivate()
  }

  @MainActor func testColdRevocationPurgesPreviewWithoutProbingOtherAddresses() async throws {
    let host = node()
    let domain = "T3ColdRevoked." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let key = seedPreview(host, defaults: defaults)
    RNBridgeURLProtocol.install { request in
      if request.request.url?.path == Wire.sync { request.reply("{}", status: 401) }
      else { Self.bootstrap(request) }
    }
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, routes: .init(suiteName: domain), measure: { _ in
        XCTFail("revocation must not be retried as address loss")
        return .unknown
      })
    try coordinator.notifyFirstPaint(.init(hostId: "host", generation: 1))
    _ = await store.refresh(host, startingSession: true)
    XCTAssertNil(defaults.data(forKey: key))
    XCTAssertNil(store.rnInitialProps)
    XCTAssertNil(coordinator.getHostState())
    XCTAssertEqual(store.sample?.revoked, true)
    XCTAssertEqual(store.sample?.lost, false)
    _ = await store.refresh(host)
    XCTAssertFalse(store.ready || store.painted)
    let recovery = T3RootView.Recovery(store)
    XCTAssertEqual(recovery.phase, .revoked)
    XCTAssertTrue(recovery.canPair)
    XCTAssertFalse(recovery.canDismiss)
  }

  @MainActor func testColdRouteFailureFallsBackToVerifiedWinner() async throws {
    let paired = node()
    let host = PairedHost(host: paired.host, hosts: ["host.invalid", "stale.invalid"], fingerprint: paired.fingerprint,
      deviceId: paired.deviceId, token: paired.token, family: nil)
    let domain = "T3ColdFallback." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let routes = T3Health.Routes(suiteName: domain)
    await routes.record("stale.invalid", for: host.host.id)
    let fallback = expectation(description: "one address race after preferred route failed")
    let failed = expectation(description: "saved route requested first")
    RNBridgeURLProtocol.install { request in
      if request.request.url?.host == "stale.invalid", request.request.url?.path == Wire.sync {
        failed.fulfill()
        request.reply("{}", status: 502)
      } else { Self.bootstrap(request) }
    }
    let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in host }, sessionFactory: { config, delegate in
      config.protocolClasses = [RNBridgeURLProtocol.self]
      return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    })
    let endpoint = try T3MobileCore.Endpoint("host.invalid")
    let permissions = RNBridgePermissionState()
    let store = T3DomainStore(defaults: defaults, loadPairs: { [host] }, loadGrants: { [:] },
      bridgeCoordinator: coordinator, routes: routes, measure: { _ in
        fallback.fulfill()
        return permissions.health(endpoint: endpoint)
      })
    _ = await store.refresh(host, startingSession: true)
    await fulfillment(of: [failed, fallback], timeout: 2, enforceOrder: true)
    XCTAssertNil(coordinator.getHostState())
    await store.reconcileReactNative()
    XCTAssertTrue(store.ready)
    XCTAssertEqual(store.rnInitialProps?.httpBaseUrl, "https://host.invalid/")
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
    try coordinator.requestHostAction(.init(kind: .openHostSettings))
    XCTAssertTrue(store.hostSettings)
    XCTAssertFalse(store.pairing)
    store.hostSettings = false
    try coordinator.requestHostAction(.init(kind: .openPairing))
    XCTAssertTrue(store.pairing)
    observer.cancel(); await observer.value
    coordinator.eventSink = nil
    await store.retryConnection()
    XCTAssertEqual(store.rnInitialProps, props); XCTAssertTrue(store.painted)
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
  @MainActor func testVoiceFadeAndKeyboardPreserveBottomInsetAndRestoreTabBar() throws {
    let phone = CGRect(x: 0, y: 0, width: 390, height: 844)
    let floating = CGRect(x: 16, y: 752, width: 358, height: 54)
    XCTAssertEqual(T3ReactNativeContainerView.bottomTabInset(root: phone, window: phone, windowSafeBottom: 34,
      tabBar: floating, floatingBarHeight: 0, scale: 3), 92)
    XCTAssertEqual(T3ReactNativeContainerView.bottomTabInset(root: phone, window: phone, windowSafeBottom: 34,
      tabBar: nil, floatingBarHeight: 60, scale: 3), 94)
    let props = MagpieHostInitialProps(embeddedMode: "magpie-omni", hostId: "host", environmentId: "env", hostLabel: "Fixture",
      httpBaseUrl: "https://host.invalid/", wsUrl: "wss://host.invalid/ws", generation: 2,
      permissions: .init(readOnly: false, actions: true, terminal: false), initialThreadId: nil, bottomTabInset: 0, colorScheme: nil)
    let host = T3ReactNativeHost(rootView: UIView())
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    let tabs = UITabBarController(), owner = UIViewController()
    tabs.traitOverrides.horizontalSizeClass = .compact
    tabs.viewControllers = [owner]
    window.rootViewController = tabs
    window.makeKeyAndVisible()
    tabs.view.layoutIfNeeded()
    let container = T3ReactNativeContainerView(host: host, initialProps: props)
    owner.view.addSubview(container)
    defer { container.removeFromSuperview(); window.isHidden = true; window.rootViewController = nil }
    container.frame = owner.view.bounds.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: 84, right: 0))
    let bar = tabs.tabBar
    bar.frame = tabs.view.convert(CGRect(x: 0, y: window.bounds.maxY - 84, width: window.bounds.width, height: 84), from: window)
    container.updateSurfaceLayout()
    let stable = container.measuredBottomTabInset
    XCTAssertEqual(stable, 84, accuracy: 0.5)
    let surface = try XCTUnwrap(host.surfaceViewController.view)
    XCTAssertEqual(surface.convert(surface.bounds, to: window).maxY, window.bounds.maxY, accuracy: 0.5)
    let original = surface.frame
    host.setVoiceOverlayVisible(true)
    container.updateSurfaceLayout()
    XCTAssertEqual(bar.alpha, 0); XCTAssertFalse(bar.isHidden); XCTAssertFalse(bar.isUserInteractionEnabled)
    XCTAssertEqual(container.measuredBottomTabInset, stable); XCTAssertEqual(surface.frame, original)
    NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
    bar.frame.origin.y -= 260
    container.updateSurfaceLayout()
    XCTAssertEqual(host.initialProps?.bottomTabInset, Double(stable))
    bar.frame.origin.y += 400
    container.updateSurfaceLayout()
    XCTAssertEqual(container.measuredBottomTabInset, stable)
    bar.frame.origin.y -= 140
    NotificationCenter.default.post(name: UIResponder.keyboardDidHideNotification, object: nil)
    container.updateSurfaceLayout()
    XCTAssertEqual(container.measuredBottomTabInset, stable)
    host.updateAppearance(isForeground: false, colorScheme: "light")
    XCTAssertEqual(bar.alpha, 1); XCTAssertTrue(bar.isUserInteractionEnabled)
    host.updateAppearance(isForeground: true, colorScheme: "light")
    host.setVoiceOverlayVisible(true)
    container.detach()
    XCTAssertEqual(bar.alpha, 1); XCTAssertTrue(bar.isUserInteractionEnabled)
  }

  @MainActor func testPadSurfaceTracksBothOrientationsAndSidebarWithoutPhoneBar() throws {
    let props = MagpieHostInitialProps(embeddedMode: "magpie-omni", hostId: "host", environmentId: "env", hostLabel: "Fixture",
      httpBaseUrl: "https://host.invalid/", wsUrl: "wss://host.invalid/ws", generation: 2,
      permissions: .init(readOnly: false, actions: true, terminal: false), initialThreadId: nil, bottomTabInset: 83, colorScheme: nil)
    let host = T3ReactNativeHost(rootView: UIView())
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 834, height: 1194))
    let owner = UIViewController()
    window.rootViewController = owner
    window.makeKeyAndVisible()
    let container = T3ReactNativeContainerView(host: host, initialProps: props)
    owner.view.addSubview(container)
    defer { container.removeFromSuperview(); window.isHidden = true; window.rootViewController = nil }
    for size in [CGSize(width: 834, height: 1194), CGSize(width: 1194, height: 834)] {
      let bounds = CGRect(origin: .zero, size: size)
      window.frame = bounds
      owner.view.frame = bounds
      for sidebar in [CGFloat.zero, 310, 0] {
        let detail = CGRect(x: sidebar, y: 0, width: size.width - sidebar, height: size.height)
        XCTAssertEqual(T3ReactNativeContainerView.bottomOverlap(root: detail, window: bounds, windowSafeBottom: 20, tabBar: nil), 20)
        XCTAssertEqual(T3ReactNativeContainerView.bottomTabInset(root: detail, window: bounds, windowSafeBottom: 20,
          tabBar: nil, floatingBarHeight: 0, scale: 2), 20)
        var clipped = detail
        clipped.size.height -= 20
        XCTAssertEqual(T3ReactNativeContainerView.bottomTabInset(root: clipped, window: bounds, windowSafeBottom: 20,
          tabBar: nil, floatingBarHeight: 0, scale: 2), 0)
        container.frame = detail
        container.setNeedsLayout()
        container.layoutIfNeeded()
        XCTAssertEqual(host.surfaceViewController.view.frame, container.bounds)
        XCTAssertEqual(container.measuredBottomTabInset, window.safeAreaInsets.bottom, accuracy: 0.5)
        XCTAssertEqual(host.initialProps?.bottomTabInset, Double(container.measuredBottomTabInset))
      }
    }
  }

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
    let previous = T3ReactNativeHost.shared.initialProps
    T3ReactNativeHost.shared.prewarm(initialProps: updated)
    XCTAssertEqual(T3ReactNativeHost.shared.initialProps, previous, "XCTest must not start or mount a hidden surface")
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
  func testSocketTicketClockIncludesDeviceSleepWithoutExtendingTicketLifetime() throws {
    let start = ContinuousClock.now
    let clock = MagpieNativeSessionAdapter.ServerClock(serverTimeMs: 2_208_988_800_000, sampledAt: start)
    let ticket = String(repeating: "t", count: 32)
    let resumed = clock.milliseconds(at: start + .seconds(7200) + .milliseconds(125))
    XCTAssertEqual(resumed, 2_208_996_000_125, accuracy: 0.001)
    XCTAssertNoThrow(try MagpieNativeSessionAdapter.validateSocketTicket(ticket,
      expiresAt: "2040-01-01T02:00:30.125Z", serverTimeMs: resumed))
    for expiry in ["2040-01-01T00:00:30.000Z", "2040-01-01T02:01:00.126Z"] {
      XCTAssertThrowsError(try MagpieNativeSessionAdapter.validateSocketTicket(ticket,
        expiresAt: expiry, serverTimeMs: resumed))
    }
  }
  func testSocketFilterOnlyForwardsPermittedRequestsInMixedBatch() throws {
    let value = #"[{"_tag":"Request","id":"read-1","tag":"server.getConfig"},{"_tag":"Request","id":"denied-1","tag":"server.updateSettings"}]"#
    let result = try MagpieNativeSessionAdapter.filterSocketPayload(value, isBinary: false,
      permissions: MagpieHostPermissions(readOnly: true, actions: false, terminal: false))
    let forward = try XCTUnwrap(result.forward)
    let messages = try XCTUnwrap(JSONSerialization.jsonObject(with: forward) as? [[String: Any]])
    XCTAssertEqual(messages.count, 1)
    XCTAssertEqual(messages.first?["tag"] as? String, "server.getConfig")
    XCTAssertFalse(String(decoding: forward, as: UTF8.self).contains("server.updateSettings"))
    XCTAssertEqual(result.deniedTags, ["server.updateSettings"])
    XCTAssertEqual(result.deniedResponses.count, 1)
    let actual = try JSONSerialization.jsonObject(with: Data(XCTUnwrap(result.deniedResponses.first).utf8)) as? NSDictionary
    let expected = try JSONSerialization.jsonObject(with: Data(#"{"_tag":"Exit","requestId":"denied-1","exit":{"_tag":"Failure","cause":[{"_tag":"Die","defect":"Mobile permission denied"}]}}"#.utf8)) as? NSDictionary
    XCTAssertEqual(actual, expected)
  }
  func testSocketFilterReturnsOnlyFailuresForDeniedBatch() throws {
    let result = try MagpieNativeSessionAdapter.filterSocketPayload(
      #"[{"_tag":"Request","id":42,"tag":"secrets.answerRequest"},{"_tag":"Request","id":"other","tag":"untrusted.rpc"}]"#,
      isBinary: false, permissions: MagpieHostPermissions(readOnly: false, actions: true, terminal: true))
    XCTAssertNil(result.forward)
    XCTAssertEqual(result.deniedTags, ["secrets.answerRequest", "<unknown>"])
    XCTAssertEqual(result.deniedResponses.count, 2)
    let response = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.deniedResponses[0].utf8)) as? [String: Any])
    XCTAssertEqual(response["_tag"] as? String, "Exit")
    XCTAssertEqual(response["requestId"] as? Int, 42)
    XCTAssertEqual((response["exit"] as? [String: Any])?["_tag"] as? String, "Failure")
  }
  func testSocketFilterRejectsMalformedEnvelopesAndInvalidDeniedIDs() {
    let permissions = MagpieHostPermissions(readOnly: true, actions: false, terminal: false)
    for value in ["not json", "[]", "[{} , 1]", "null", "42", #""text""#] {
      XCTAssertThrowsError(try MagpieNativeSessionAdapter.filterSocketPayload(value, isBinary: false, permissions: permissions)) {
        XCTAssertEqual($0 as? MagpieBridgeError, .invalidRequest)
      }
    }
    for value in [#"{}"#, #"{"_tag":"Exit"}"#, #"{"_tag":"Request","tag":1}"#,
      #"{"_tag":"Request","tag":"secrets.answerRequest"}"#,
      #"{"_tag":"Request","tag":"secrets.answerRequest","id":true}"#,
      #"{"_tag":"Request","tag":"secrets.answerRequest","id":false}"#,
      #"{"_tag":"Request","tag":"secrets.answerRequest","id":null}"#,
      #"{"_tag":"Request","tag":"secrets.answerRequest","id":[]}"#,
      #"{"_tag":"Request","tag":"secrets.answerRequest","id":{}}"#] {
      XCTAssertThrowsError(try MagpieNativeSessionAdapter.filterSocketPayload(value, isBinary: false, permissions: permissions)) {
        XCTAssertEqual($0 as? MagpieBridgeError, .permissionDenied)
      }
    }
    XCTAssertThrowsError(try MagpieNativeSessionAdapter.filterSocketPayload("%%%", isBinary: true, permissions: permissions)) {
      XCTAssertEqual($0 as? MagpieBridgeError, .invalidRequest)
    }
  }
  func testSocketFilterPreservesControlsBinaryAndSingleObjectShape() throws {
    let permissions = MagpieHostPermissions(readOnly: true, actions: false, terminal: false)
    let value = #"[{"_tag":"Ping"},{"_tag":"Ack"},{"_tag":"Interrupt"},{"_tag":"Eof"},{"_tag":"Request","tag":"server.getConfig","id":0}]"#
    let result = try MagpieNativeSessionAdapter.filterSocketPayload(Data(value.utf8).base64EncodedString(), isBinary: true, permissions: permissions)
    let messages = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(result.forward)) as? [[String: Any]])
    XCTAssertEqual(messages.count, 5)
    XCTAssertTrue(result.deniedTags.isEmpty)
    XCTAssertTrue(result.deniedResponses.isEmpty)
    let single = try MagpieNativeSessionAdapter.filterSocketPayload(#"{"_tag":"Ping"}"#, isBinary: false, permissions: permissions)
    XCTAssertNotNil(try JSONSerialization.jsonObject(with: XCTUnwrap(single.forward)) as? [String: Any])
    let denied = try MagpieNativeSessionAdapter.filterSocketPayload(
      Data(#"{"_tag":"Request","id":0.5,"tag":"secrets.answerRequest"}"#.utf8).base64EncodedString(), isBinary: true, permissions: permissions)
    XCTAssertNil(denied.forward)
    let response = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(XCTUnwrap(denied.deniedResponses.first).utf8)) as? [String: Any])
    XCTAssertEqual(response["requestId"] as? Double, 0.5)
  }
  func testSocketFilterPreservesWriteAndTerminalPermissionBoundaries() throws {
    for permissions in [MagpieHostPermissions(readOnly: true, actions: true, terminal: true),
      MagpieHostPermissions(readOnly: false, actions: false, terminal: true),
      MagpieHostPermissions(readOnly: false, actions: true, terminal: false),
      MagpieHostPermissions(readOnly: false, actions: true, terminal: true)] {
      for tag in ["server.getConfig", "orchestration.dispatchCommand", "terminal.open", "untrusted.rpc"] {
        let value = "{\"_tag\":\"Request\",\"id\":1,\"tag\":\"\(tag)\"}"
        let result = try MagpieNativeSessionAdapter.filterSocketPayload(value, isBinary: false, permissions: permissions)
        let allowed = tag == "server.getConfig" || (permissions.actions && !permissions.readOnly &&
          (tag == "orchestration.dispatchCommand" || (tag == "terminal.open" && permissions.terminal)))
        XCTAssertEqual(result.forward != nil, allowed, tag)
        XCTAssertEqual(result.deniedResponses.count, allowed ? 0 : 1, tag)
      }
    }
  }
  func testReadOnlyAndTerminalPermissionGates() throws {
    let read = MagpieHostPermissions(readOnly: true, actions: false, terminal: false)
    let reads = ["threadHandoff.options", "peerLinks.threadHistoryPage", "peerLinks.threadItem",
                 "peerLinks.mirroredCatalog", "peerLinks.mirroredThread"]
    for tag in reads + ["threadHandoff.start", "threadHandoff.cancel", "threadHandoff.adopt"] {
      let message = #"{"_tag":"Request","tag":"\#(tag)"}"#
      let writable = MagpieHostPermissions(readOnly: false, actions: true, terminal: false)
      XCTAssertNoThrow(try MagpieNativeSessionAdapter.checkSocketPayload(message, isBinary: false, permissions: writable))
      if reads.contains(tag) {
        XCTAssertNoThrow(try MagpieNativeSessionAdapter.checkSocketPayload(message, isBinary: false, permissions: read))
      } else {
        XCTAssertThrowsError(try MagpieNativeSessionAdapter.checkSocketPayload(message, isBinary: false, permissions: read))
      }
    }
    XCTAssertNoThrow(try MagpieNativeSessionAdapter.checkSocketPayload("{\"_tag\":\"Request\",\"tag\":\"orchestration.subscribeShell\"}", isBinary: false, permissions: read))
    XCTAssertThrowsError(try MagpieNativeSessionAdapter.checkSocketPayload("{\"_tag\":\"Request\",\"tag\":\"orchestration.dispatchCommand\"}", isBinary: false, permissions: read))
    XCTAssertThrowsError(try MagpieNativeSessionAdapter.checkSocketPayload("{\"_tag\":\"Request\",\"tag\":\"terminal.open\"}", isBinary: false,
      permissions: MagpieHostPermissions(readOnly: false, actions: true, terminal: false)))
    for tag in ["subscribeAuthAccess", "peerLinks.subscribeThread", "subscribeProjectClones", "subscribeWorktreeSetup"] {
      let subscription = "{\"_tag\":\"Request\",\"tag\":\"\(tag)\"}"
      XCTAssertNoThrow(try MagpieNativeSessionAdapter.checkSocketPayload(subscription, isBinary: false, permissions: read), tag)
      XCTAssertNoThrow(try MagpieNativeSessionAdapter.checkSocketPayload(Data(subscription.utf8).base64EncodedString(), isBinary: true, permissions: read), tag)
    }
    XCTAssertThrowsError(try MagpieNativeSessionAdapter.checkSocketPayload("{\"_tag\":\"Request\",\"tag\":\"unknown.subscription\"}", isBinary: false, permissions: read))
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

extension T3RNBridgeTests {
  func testWindowsFileRPCAndInterruptPayloadsPreservePermissions() throws {
    for path in ["/api/assets/C%3A%5Cfolder%5Cimage%20one.png", "/api/assets/id/D%3A%2Fdir%2Ffile",
                 "/api/assets/payload_1.sig_2/D%3A%5Cdir%5Cfile.md"] {
      XCTAssertTrue(MagpieNativeSessionAdapter.canonicalRequestPath(path))
      XCTAssertEqual(MagpiePersistentMediaCache.webKey(path), path)
      XCTAssertFalse(MagpieNativeSessionAdapter.canonicalRequestPath(path, websocket: true))
    }
    for segment in ["a..b", ".hidden", "a.", "a.b.c", "..", "a%2eb", "a%25b", "a%00b"] {
      let path = "/api/assets/\(segment)/D%3A%5Cdir%5Cfile.md"
      XCTAssertFalse(MagpieNativeSessionAdapter.canonicalRequestPath(path), segment)
      XCTAssertNil(MagpiePersistentMediaCache.webKey(path), segment)
    }
    for suffix in ["..%5Cfile", "%2e%2e%5Cfile", "%255Cfile", "%00file", "dir%5C%5Cfile", "dir%2F..%2Ffile"] {
      XCTAssertFalse(MagpieNativeSessionAdapter.canonicalRequestPath("/api/assets/C%3A%5C" + suffix))
    }
    let reads = ["projects.readFile", "filesystem.getMetadata", "projects.searchEntries", "projects.listEntries"]
    for kind in reads + ["run.interrupt", "thread.stop"] {
      let tag = reads.contains(kind) ? kind : "orchestration.dispatchCommand"
      let payload = ["path": #"C:\fixture\image one.jpg"#, "type": kind]
      let message = try JSONSerialization.data(withJSONObject: ["_tag": "Request", "tag": tag, "id": "one", "payload": payload])
      for writable in [false, true] {
        let filtered = try MagpieNativeSessionAdapter.filterSocketPayload(String(decoding: message, as: UTF8.self), isBinary: false,
          permissions: .init(readOnly: !writable, actions: writable, terminal: false))
        XCTAssertEqual(filtered.forward != nil, writable || reads.contains(kind))
        if let data = filtered.forward {
          let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
          XCTAssertEqual(object["payload"] as? [String: String], payload)
        }
      }
    }
  }

  func testThreadDetailsRPCPermissionMatrix() throws {
    let reads = ["vcs.refreshStatus", "vcs.refreshBranch", "vcs.listRefs", "review.getBranchCommits", "review.getDiffPreview", "review.getDiffFileContents", "projects.readFile", "projects.listIgnoredFiles", "projects.searchContents", "workspace.taskFolder", "workspace.listFolders", "filesystem.getMetadata", "server.discoverSourceControl", "server.reportClientActivity", "preview.list", "subscribePreviewEvents", "subscribeDiscoveredLocalServers", "device.list", "device.detail", "subscribeDeviceState"]
    let writes = ["vcs.switchRef", "vcs.createRef", "vcs.pull", "vcs.init", "vcs.createWorktree", "vcs.removeWorktree", "worktreeSetup.cancel", "git.runStackedAction", "git.resolvePullRequest", "git.preparePullRequestThread", "pullRequests.comment", "pullRequests.replyToThread", "pullRequests.setThreadResolution", "pullRequests.setFilesViewed", "pullRequests.runAction", "pullRequests.generateReviewGuide", "pullRequests.invalidate", "issues.comment", "issues.setState", "preview.open", "preview.close", "preview.resize"]
    let denied = ["server.updateSettings", "provider.auth.start", "provider.install.start", "secrets.answerRequest", "plugins.install", "untrusted.rpc"]
    for readOnly in [false, true] {
      for actions in [false, true] {
        let permissions = MagpieHostPermissions(readOnly: readOnly, actions: actions, terminal: true)
        for tag in reads + writes + denied {
          let message = "{\"_tag\":\"Request\",\"id\":1,\"tag\":\"\(tag)\"}"
          let result = try MagpieNativeSessionAdapter.filterSocketPayload(message, isBinary: false, permissions: permissions)
          let allowed = reads.contains(tag) || (writes.contains(tag) && actions && !readOnly)
          XCTAssertEqual(result.forward != nil, allowed, tag)
          XCTAssertEqual(result.deniedResponses.count, allowed ? 0 : 1, tag)
        }
      }
    }
  }
}

private final class MagpieLoopbackNoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
extension T3RNBridgeTests {
  func testWebSurfaceCombinesListHeadersButRejectsDuplicateSecurityHeaders() throws {
    for header in ["Host", "Content-Length", "Origin", "Sec-Fetch-Site", "Authorization", "Upgrade", "Sec-WebSocket-Key", "Sec-WebSocket-Version", "Transfer-Encoding"] {
      XCTAssertThrowsError(try MagpieWebProxyServer.parseHeaders(["\(header): first", "\(header.lowercased()): second"]), header)
      XCTAssertThrowsError(try MagpieWebProxyServer.parseHeaders(["\(header): same", "\(header): same"]), header)
    }
    let headers = try MagpieWebProxyServer.parseHeaders([
      "Accept: text/html", "accept: application/json", "Cookie: first=one", "cookie: second=two",
      "Sec-WebSocket-Protocol: first", "sec-websocket-protocol: second"
    ])
    XCTAssertEqual(headers["accept"], "text/html, application/json")
    XCTAssertEqual(headers["cookie"], "first=one; second=two")
    XCTAssertEqual(headers["sec-websocket-protocol"], "first, second")
    for line in [" Host: invalid", "Host : invalid", "Accept: invalid\tvalue", "Accept: invalid\r\nvalue", "invalid"] {
      XCTAssertThrowsError(try MagpieWebProxyServer.parseHeaders([line]), line)
    }
  }
  func testWebSurfaceNoContentResponsesOmitLengthAndBody() throws {
    for status in [204, 304] {
      for method in ["GET", "HEAD"] {
        let response = MagpieProxyHTTPResponse(status: status, headers: ["Content-Length": "7", "Transfer-Encoding": "chunked", "X-Fixture": "present"], body: Data("payload".utf8))
        let wire = String(decoding: MagpieWebProxyServer.responseBytes(response, method: method), as: UTF8.self)
        XCTAssertTrue(wire.hasPrefix("HTTP/1.1 \(status) "))
        XCTAssertTrue(wire.contains("X-Fixture: present\r\n"))
        XCTAssertFalse(wire.lowercased().contains("content-length:"))
        XCTAssertFalse(wire.lowercased().contains("transfer-encoding:"))
        XCTAssertEqual(wire.components(separatedBy: "\r\n\r\n").last, "")
      }
    }
    let response = MagpieProxyHTTPResponse(status: 200, headers: [:], body: Data("payload".utf8))
    let get = String(decoding: MagpieWebProxyServer.responseBytes(response, method: "GET"), as: UTF8.self)
    let head = String(decoding: MagpieWebProxyServer.responseBytes(response, method: "HEAD"), as: UTF8.self)
    XCTAssertTrue(get.hasSuffix("Content-Length: 7\r\n\r\npayload"))
    XCTAssertTrue(head.hasSuffix("Content-Length: 7\r\n\r\n"))
  }
  func testWebSurfacePreservesUpstreamHTMLStatusAndErrorBody() async throws {
    let html = Data(#"<html><head><script src="/mobile/v1/shell.js"></script></head><body>fixture</body></html>"#.utf8)
    for status in [200, 401, 403, 502] {
      let proxy = MagpieWebProxyServer(environmentId: "env", generation: 1,
        http: { target, _, _, _ in
          XCTAssertEqual(target, "/")
          return MagpieProxyHTTPResponse(status: status, headers: ["content-type": "text/html; charset=utf-8"], body: html)
        }, socket: { _, _ in throw MagpieBridgeError.permissionDenied })
      defer { proxy.stop() }
      let entry = try await proxy.prepareSurface(routePath: "/env/thread", environmentId: "env", generation: 1)
      let config = URLSessionConfiguration.ephemeral
      config.httpCookieStorage = nil; config.httpShouldSetCookies = false
      let client = URLSession(configuration: config, delegate: MagpieLoopbackNoRedirect(), delegateQueue: nil)
      defer { client.invalidateAndCancel() }
      let (_, response) = try await client.data(from: entry)
      let entered = try XCTUnwrap(response as? HTTPURLResponse)
      XCTAssertEqual(entered.statusCode, 302)
      let cookie = String(try XCTUnwrap(entered.value(forHTTPHeaderField: "Set-Cookie")).split(separator: ";")[0])
      var request = URLRequest(url: URL(string: "http://127.0.0.1:\(entry.port!)/env/thread")!)
      request.setValue(cookie, forHTTPHeaderField: "Cookie")
      let (body, result) = try await client.data(for: request)
      XCTAssertEqual((result as? HTTPURLResponse)?.statusCode, status)
      XCTAssertEqual(body, status == 200 ? MagpieWebProxyServer.stripLegacyShell(html) : html)
    }
  }
  func testWebSurfaceRoutesAndRFC6455Frames() throws {
    for route in ["/env/thread", "/env/thread%3Achild", "/env/thread%253Achild"] {
      XCTAssertNoThrow(try MagpieWebProxyServer.validateRoute(route, environmentId: "env"))
    }
    for route in ["//evil.invalid/env", "/other/thread", "/env/..", "/env/a%2fb", "/env/a%255c", "/env/a%25253A", "/env/a?token=x", "/env/a#fragment", "/env/a%00", "/env/a\\b", "/env/%ZZ"] {
      XCTAssertThrowsError(try MagpieWebProxyServer.validateRoute(route, environmentId: "env"), route)
    }
    XCTAssertEqual(try MagpieWebProxyServer.acceptKey("dGhlIHNhbXBsZSBub25jZQ=="), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
    XCTAssertThrowsError(try MagpieWebProxyServer.acceptKey("invalid"))
    for count in [0, 5, 125, 126, 65535, 65536] {
      let frame = MagpieWebProxyServer.Frame(fin: true, opcode: 2, payload: Data(repeating: 0x62, count: count))
      let server = MagpieWebProxyServer.encodeFrame(frame)
      XCTAssertEqual(server[1] & 0x80, 0)
      var client = masked(frame)
      XCTAssertEqual(try MagpieWebProxyServer.decodeFrame(&client), frame)
      XCTAssertTrue(client.isEmpty)
    }
    var assembler = MagpieWebProxyServer.MessageAssembler()
    XCTAssertNil(try assembler.accept(.init(fin: false, opcode: 1, payload: Data("hel".utf8))))
    XCTAssertEqual(try assembler.accept(.init(fin: true, opcode: 9, payload: Data([1])))?.opcode, 9)
    XCTAssertEqual(try assembler.accept(.init(fin: true, opcode: 0, payload: Data("lo".utf8)))?.payload, Data("hello".utf8))
    XCTAssertThrowsError(try assembler.accept(.init(fin: true, opcode: 0, payload: Data())))
    for opcode in [UInt8(8), 9, 10] {
      let frame = MagpieWebProxyServer.Frame(fin: true, opcode: opcode, payload: opcode == 8 ? Data([3, 232]) : Data([1]))
      var client = masked(frame)
      XCTAssertEqual(try MagpieWebProxyServer.decodeFrame(&client), frame)
    }
    for bad in [Data([0x81, 0]), Data([0x09, 0x80, 0, 0, 0, 0]), Data([0x82, 0xff, 0xff, 0, 0, 0, 0, 0, 0, 0])] {
      var bytes = bad
      XCTAssertThrowsError(try MagpieWebProxyServer.decodeFrame(&bytes))
    }
    var partial = Data([0x81]); XCTAssertNil(try MagpieWebProxyServer.decodeFrame(&partial))
  }
  private func masked(_ frame: MagpieWebProxyServer.Frame) -> Data {
    var bytes = Array(MagpieWebProxyServer.encodeFrame(frame))
    let offset = bytes[1] == 126 ? 4 : bytes[1] == 127 ? 10 : 2
    bytes[1] |= 0x80
    let mask: [UInt8] = [1, 7, 13, 29]
    return Data(Array(bytes[..<offset]) + mask + frame.payload.enumerated().map { $0.element ^ mask[$0.offset % 4] })
  }
  func testPreviewHTTPPermissionAndTicketIsolation() async throws {
    for actions in [false, true] {
      let network = adapter { request in
        if !actions && request.request.url!.path.hasSuffix("/mobile/v1/sync") {
          request.reply(#"{"host":{"id":"host","name":"Fixture","role":"local"},"actions":false,"terminal":false,"ok":true,"upstreamOk":true,"environmentId":"env","serverTimeMs":0}"#)
        } else { Self.bootstrap(request) }
      }
      let base = "https://host.invalid/t3-local"
      let state = try await network.activateHost(hostId: "host", httpBaseUrl: base, environmentId: "env")
      let reads = [("GET", "/api/preview-stream"), ("HEAD", "/api/preview-stream/download?threadId=t&tabId=a&id=f")]
      let upload = ("POST", "/api/preview-stream/upload?threadId=t&tabId=a&chooser=f")
      for (method, path) in reads + (actions ? [upload] : []) {
        let response = try await network.fetch(.init(requestId: UUID().uuidString, hostId: "host", generation: state.generation, url: base + path, method: method))
        XCTAssertEqual(response.status, 200)
      }
      let denied = [("POST", "/api/auth/websocket-ticket/media"), ("GET", "/api/preview-stream-other"), ("DELETE", "/api/preview-stream/upload")]
      for (method, path) in denied + (actions ? [] : [upload]) {
        do {
          _ = try await network.fetch(.init(requestId: UUID().uuidString, hostId: "host", generation: state.generation, url: base + path, method: method))
          XCTFail("unauthorized preview request was forwarded")
        } catch { XCTAssertEqual(error as? MagpieBridgeError, .permissionDenied) }
      }
      await network.deactivate()
    }
  }
  func testProxySocketUsesCompletedUpgradeAndRejectsConflictingHandshakeMetadata() throws {
    let url = try XCTUnwrap(URL(string: "wss://host.invalid/ws"))
    let offered = ["t3.rpc"]
    let validate = MagpieNativeSessionAdapter.proxyNegotiatedProtocol(afterOpen:response:offered:)
    XCTAssertNil(try validate(nil, nil, []))
    XCTAssertEqual(try validate("t3.rpc", nil, offered), "t3.rpc")
    let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 101, httpVersion: "HTTP/1.1",
      headerFields: ["Sec-WebSocket-Protocol": "t3.rpc"]))
    XCTAssertEqual(try validate("t3.rpc", response, offered), "t3.rpc")
    XCTAssertThrowsError(try validate(nil, response, offered))
    XCTAssertThrowsError(try validate("other", nil, offered))
    for status in [200, 302, 401, 403, 500] {
      let denied = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
      XCTAssertThrowsError(try validate(nil, denied, []))
    }
  }
  func testPreviewSocketScopeQueryAndFrameTypes() throws {
    XCTAssertEqual(MagpieNativeSessionAdapter.hostLabel("T3 Code", reported: "Desk", fallback: "env"), "Desk")
    XCTAssertEqual(MagpieNativeSessionAdapter.hostLabel("Custom", reported: "Desk", fallback: "env"), "Custom")
    XCTAssertEqual(MagpieNativeSessionAdapter.hostLabel(" ", reported: nil, fallback: "env"), "env")
    let writable = MagpieHostPermissions(readOnly: false, actions: true, terminal: false)
    let read = MagpieHostPermissions(readOnly: true, actions: false, terminal: false)
    let base = try MagpieNativeSessionAdapter.normalizedBase("https://host.invalid/t3-local/")
    let target = "/api/preview-stream/ws?threadId=thread%3A1&tabId=tab&maxWidth=640&maxHeight=480&paused=false&interactive=true"
    let url = try MagpieNativeSessionAdapter.webSocketURL(base: base, target: target, permissions: writable)
    XCTAssertEqual(url.absoluteString, "wss://host.invalid/t3-local" + target)
    let passive = try MagpieNativeSessionAdapter.webSocketURL(base: base, target: target, permissions: read)
    XCTAssertTrue(passive.absoluteString.hasSuffix("interactive=false"))
    for bad in [target + "&tabId=other", target + "&wsTicket=injected", target + "&extra=true", "/api/preview-stream/ws?threadId=t", "/api/preview-stream/ws/other", "/ws/voice"] {
      XCTAssertThrowsError(try MagpieNativeSessionAdapter.webSocketURL(base: base, target: bad, permissions: writable))
    }
    let jpeg = Data([255, 216, 128, 0, 255, 217])
    let binary = MagpieWebProxyServer.Frame(fin: true, opcode: 2, payload: jpeg)
    XCTAssertEqual(MagpieWebProxyServer.encodeFrame(binary), Data([0x82, 6]) + jpeg)
    guard case .data(let data) = try MagpieWebProxyServer.previewMessage(binary, permissions: writable) else { return XCTFail("binary frame lost") }
    XCTAssertEqual(data, jpeg)
    XCTAssertThrowsError(try MagpieWebProxyServer.previewMessage(binary, permissions: read))
    let ack = MagpieWebProxyServer.Frame(fin: true, opcode: 1, payload: Data(#"{"type":"ack"}"#.utf8))
    guard case .string(let text) = try MagpieWebProxyServer.previewMessage(ack, permissions: read) else { return XCTFail("text frame lost") }
    XCTAssertEqual(text, #"{"type":"ack"}"#)
    let input = MagpieWebProxyServer.Frame(fin: true, opcode: 1, payload: Data(#"{"type":"takeControl"}"#.utf8))
    XCTAssertThrowsError(try MagpieWebProxyServer.previewMessage(input, permissions: read))
  }
  func testPreviewSurfaceOnlyAcceptsCurrentGenerationAndAuthorizedShell() async throws {
    let proxy = MagpieWebProxyServer(environmentId: "env", generation: 3,
      http: { _, _, _, _ in throw MagpieBridgeError.permissionDenied }, socket: { _, _ in throw MagpieBridgeError.permissionDenied })
    defer { proxy.stop() }
    let route = MagpieWebProxyServer.previewSurface
    do { _ = try await proxy.prepareSurface(routePath: route, environmentId: "env", generation: 2); XCTFail("stale preview") }
    catch { XCTAssertEqual(error as? MagpieBridgeError, .staleGeneration) }
    let entry = try await proxy.prepareSurface(routePath: route, environmentId: "env", generation: 3)
    let parts = try XCTUnwrap(URLComponents(url: entry, resolvingAgainstBaseURL: false))
    let authority = "127.0.0.1:\(entry.port!)"
    let request = MagpieWebProxyServer.Request(method: "GET", target: parts.percentEncodedPath + "?" + parts.percentEncodedQuery!, headers: ["host": authority], body: Data())
    let bootstrap = try await proxy.authorize(request)
    XCTAssertEqual(bootstrap?.headers["Location"], route)
    let cookie = String(try XCTUnwrap(bootstrap?.headers["Set-Cookie"]).split(separator: ";")[0])
    let headers = ["host": authority, "cookie": cookie, "origin": "http://" + authority]
    let shell = try await proxy.authorize(.init(method: "GET", target: route, headers: headers, body: Data()))
    XCTAssertEqual(shell?.status, 200)
    XCTAssertFalse(String(decoding: try XCTUnwrap(shell?.body), as: UTF8.self).contains(cookie))
    let socket = MagpieWebProxyServer.Request(method: "GET", target: "/api/preview-stream/ws?threadId=t&tabId=a", headers: headers, body: Data())
    let authorized = try await proxy.authorize(socket)
    XCTAssertNil(authorized)
    proxy.stop()
    do { _ = try await proxy.authorize(socket); XCTFail("retired preview accepted") }
    catch { XCTAssertEqual(error as? MagpieBridgeError, .staleGeneration) }
  }
  func testWebSurfaceEntryIsSingleUseAndHostOriginCookieAreRequired() async throws {
    let proxy = MagpieWebProxyServer(environmentId: "env", generation: 3,
      http: { _, _, _, _ in MagpieProxyHTTPResponse(status: 200, headers: [:], body: Data()) },
      socket: { _, _ in throw MagpieBridgeError.permissionDenied })
    defer { proxy.stop() }
    let entry = try await proxy.prepareSurface(routePath: "/env/thread%253Achild", environmentId: "env", generation: 3)
    let parts = URLComponents(url: entry, resolvingAgainstBaseURL: false)!
    let authority = "127.0.0.1:\(entry.port!)", origin = "http://" + authority
    let request = MagpieWebProxyServer.Request(method: "GET", target: parts.percentEncodedPath + "?" + parts.percentEncodedQuery!, headers: ["host": authority], body: Data())
    let response = try await proxy.authorize(request)
    XCTAssertEqual(response?.status, 302)
    XCTAssertEqual(response?.headers["Location"], "/env/thread%253Achild")
    let cookie = try XCTUnwrap(response?.headers["Set-Cookie"])
    XCTAssertTrue(cookie.contains("HttpOnly; SameSite=Strict; Path=/"))
    let reused = try await proxy.authorize(request); XCTAssertEqual(reused?.status, 403)
    let sid = String(cookie.split(separator: ";")[0])
    for headers in [["host": authority], ["host": "localhost:\(entry.port!)", "cookie": sid],
      ["host": authority, "origin": "https://foreign.invalid", "cookie": sid], ["host": authority, "cookie": "__magpie_sid=wrong"],
      ["host": authority, "origin": origin, "sec-fetch-site": "cross-site", "cookie": sid]] {
      let rejected = try await proxy.authorize(.init(method: "GET", target: "/assets/app.js", headers: headers, body: Data()))
      XCTAssertEqual(rejected?.status, 403)
    }
    let expiredURL = try await proxy.prepareSurface(routePath: "/env/thread", environmentId: "env", generation: 3)
    let expiredParts = URLComponents(url: expiredURL, resolvingAgainstBaseURL: false)!
    let expiredRequest = MagpieWebProxyServer.Request(method: "GET", target: expiredParts.percentEncodedPath + "?" + expiredParts.percentEncodedQuery!, headers: ["host": authority], body: Data())
    let expired = try await proxy.authorize(expiredRequest, now: ProcessInfo.processInfo.systemUptime + 31)
    XCTAssertEqual(expired?.status, 403)
    let allowed = try await proxy.authorize(.init(method: "GET", target: "/assets/app.js", headers: ["host": authority, "origin": origin, "cookie": sid], body: Data()))
    XCTAssertNil(allowed)
    proxy.stop()
    do { _ = try await proxy.authorize(request); XCTFail("stopped generation accepted") } catch {}
    do { _ = try await proxy.prepareSurface(routePath: "/env/thread", environmentId: "env", generation: 3); XCTFail("stopped generation restarted") } catch {}
  }
  func testWebSurfaceImageCacheSurvivesReactivationBehindEntryCookie() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let upstream = expectation(description: "exactly one authenticated GET per image")
    let authority = RNBridgeURLProtocol.loopbackAuthority
    let base = "https://" + authority + "/t3"
    let nativePath = "/api/assets/photo.png?version=1"
    let nativeBytes = Data([4, 5, 6])
    var nativeFileUri: String?
    let paths = ["/api/assets/one?version=1", "/api/attachments/two.png", "/attachments/three.png", nativePath]
    upstream.expectedFulfillmentCount = paths.count
    upstream.assertForOverFulfill = true
    for activation in 0..<2 {
      let network = adapter(mediaCache: .init(directory: directory), authority: authority) { request in
        let path = request.request.url!.path
        guard path.hasSuffix("/one") || path.hasSuffix(".png") else { return Self.bootstrap(request) }
        upstream.fulfill()
        XCTAssertEqual(request.request.httpMethod, "GET")
        XCTAssertTrue(path.hasPrefix("/t3/"))
        if path.hasSuffix("/photo.png") { XCTAssertEqual(request.request.url?.absoluteString, base + nativePath) }
        XCTAssertNotNil(request.request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.request.value(forHTTPHeaderField: "Cookie"))
        request.replyBytes(path.hasSuffix("/photo.png") ? nativeBytes : Data([1, 2, 3]), headers: ["content-type": "image/png", "etag": "\"image-v1\"",
          "cache-control": "private, max-age=3600"])
      }
      let state = try await network.activateHost(hostId: "host", httpBaseUrl: base, environmentId: "env")
      let lookup = MagpieBridgeCachedMediaRequest(hostId: "host", generation: state.generation,
        cacheKey: #"t3-file:["env","t1","C:\\fixture\\photo.png","rev1"]"#)
      if activation == 0 {
        let download = try await network.downloadToTempFile(.init(requestId: "photo", hostId: "host", generation: state.generation,
          url: base + nativePath, cacheKey: lookup.cacheKey))
        nativeFileUri = download.fileUri
      }
      let cached = try await network.getCachedMedia(lookup)
      XCTAssertEqual(cached?.fileUri, nativeFileUri)
      let file = try XCTUnwrap(URL(string: try XCTUnwrap(cached?.fileUri)))
      XCTAssertEqual(try Data(contentsOf: file), nativeBytes)
      let surface = try await network.prepareWebSurface(.init(hostId: "host", generation: state.generation, routePath: "/env/thread"))
      let entry = try XCTUnwrap(URL(string: surface.url))
      let config = URLSessionConfiguration.ephemeral
      config.httpCookieStorage = nil; config.httpShouldSetCookies = false; config.urlCache = nil
      let client = URLSession(configuration: config, delegate: MagpieLoopbackNoRedirect(), delegateQueue: nil)
      defer { client.invalidateAndCancel() }
      let (_, response) = try await client.data(from: entry)
      let entered = try XCTUnwrap(response as? HTTPURLResponse)
      let cookie = String(try XCTUnwrap(entered.value(forHTTPHeaderField: "Set-Cookie")).split(separator: ";")[0])
      for path in paths {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(entry.port!)" + path)))
        let (_, denied) = try await client.data(for: request)
        XCTAssertEqual((denied as? HTTPURLResponse)?.statusCode, 403)
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        let (body, reply) = try await client.data(for: request)
        let http = try XCTUnwrap(reply as? HTTPURLResponse)
        XCTAssertEqual(body, path == nativePath ? nativeBytes : Data([1, 2, 3]))
        XCTAssertEqual(http.statusCode, 200)
        XCTAssertEqual(http.value(forHTTPHeaderField: "Cache-Control"), "private, max-age=3600")
        XCTAssertEqual(http.value(forHTTPHeaderField: "ETag"), "\"image-v1\"")
      }
      await network.deactivate()
    }
    await fulfillment(of: [upstream], timeout: 3)
  }

  func testWebImagePolicyRejectsSensitivePartialAndControlResponses() {
    for headers in [["content-type": "text/html"], ["content-type": "application/json"],
                    ["content-type": "image/jpeg", "set-cookie": "fixture=local"],
                    ["content-type": "image/jpeg", "content-range": "bytes 0-1/4"],
                    ["content-type": "image/jpeg", "vary": "Cookie"],
                    ["content-type": "image/jpeg", "cache-control": "no-store"]] {
      let response = MagpieProxyHTTPResponse(status: 200, headers: headers, body: Data([1, 2]))
      XCTAssertFalse(MagpiePersistentMediaCache.permitsImage(response))
      let wire = MagpieWebProxyServer.responseBytes(response, method: "GET", target: "/api/assets/one")
      XCTAssertTrue(String(decoding: wire, as: UTF8.self).contains("Cache-Control: no-store\r\n"))
    }
    for target in ["/", "/api/auth/session", "/api/assets/../projects", "/api/attachments/upload/file", "/api/assets/%2f",
                   "/api/assets/%2e%2e/file", "/api/assets/photo.png?authorization=fixture", "/api/assets/photo.png?wsTicket=fixture"] {
      XCTAssertNil(MagpiePersistentMediaCache.webKey(target))
    }
    XCTAssertFalse(MagpieWebProxyServer.isSPANavigation("/attachments/photo.png", method: "GET"))
  }

  func testDetailsAfterBackgroundRenewEntryAndRejectRetiredCycleWhilePreviewContinues() async throws {
    let network = adapter { Self.bootstrap($0) }
    let state = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid", environmentId: "env")
    let request = MagpieWebSurfaceRequest(hostId: "host", generation: state.generation, routePath: "/env/thread")
    let preview = MagpieWebSurfaceRequest(hostId: "host", generation: state.generation, routePath: MagpieWebProxyServer.previewSurface)
    let video = try await network.prepareWebSurface(preview)
    let original = try await network.prepareWebSurface(request)
    let client = URLSession(configuration: .ephemeral, delegate: MagpieLoopbackNoRedirect(), delegateQueue: nil)
    defer { client.invalidateAndCancel() }
    func enter(_ entry: MagpieWebSurfaceResponse) async throws -> String {
      let (_, raw) = try await client.data(from: XCTUnwrap(URL(string: entry.url)))
      let response = try XCTUnwrap(raw as? HTTPURLResponse)
      XCTAssertEqual(response.statusCode, 302)
      return try XCTUnwrap(response.value(forHTTPHeaderField: "Set-Cookie"))
    }
    let firstCookie = try await enter(original)
    let resumed = try await network.prepareWebSurface(request, detailsCycle: 1)
    let resumedCookie = try await enter(resumed)
    XCTAssertNotEqual(firstCookie, resumedCookie)
    _ = try await enter(video)
    do {
      _ = try await network.prepareWebSurface(request, detailsCycle: 0)
      XCTFail("A retired cycle must not replace the current listener")
    } catch MagpieBridgeError.staleGeneration {}
    let reopened = try await network.prepareWebSurface(request, detailsCycle: 1)
    let reopenedCookie = try await enter(reopened)
    XCTAssertEqual(resumedCookie, reopenedCookie)
    await network.deactivate()
  }

  func testWebSurfaceHashedAssetsAuthenticateThroughEntryCookieAcrossBasePrefixes() async throws {
    for prefix in ["", "/t3-local"] {
      let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "")
      let assets = ["/assets/r109-" + suffix + ".js", "/assets/r109-" + suffix + ".css"]
      let upstream = expectation(description: "authenticated index and uncached hashed assets")
      upstream.expectedFulfillmentCount = 5
      let network = adapter { request in
        let url = request.request.url!
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)!.percentEncodedPath
        let local = String(path.dropFirst(prefix.count))
        if local == "/" || assets.contains(local) {
          upstream.fulfill()
          XCTAssertEqual(url.scheme, "https")
          XCTAssertEqual(url.host, "host.invalid")
          XCTAssertEqual(path, prefix + local)
          XCTAssertNil(request.request.value(forHTTPHeaderField: "Cookie"))
          // Model the plugin's device gate before looking up any static resource.
          guard request.request.value(forHTTPHeaderField: "Authorization") == "Bearer " + String(repeating: "s", count: 43) else {
            request.reply("unauthorized", status: 401)
            return
          }
          let type = local == "/" ? "text/html" : local.hasSuffix(".js") ? "application/javascript" : "text/css"
          request.replyBytes(Data((local == "/" ? "<html>fixture</html>" : "fixture-asset").utf8),
            headers: ["content-type": type, "cache-control": local.hasSuffix(".css") ? "private, max-age=3600" : "no-store"])
        } else { Self.bootstrap(request) }
      }
      let state = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid" + prefix, environmentId: "env")
      let surface = try await network.prepareWebSurface(.init(hostId: "host", generation: state.generation, routePath: "/env/thread"))
      XCTAssertFalse(surface.url.contains(node().token))
      let entry = try XCTUnwrap(URL(string: surface.url))
      let config = URLSessionConfiguration.ephemeral
      config.httpCookieStorage = nil; config.httpShouldSetCookies = false; config.urlCache = nil
      let client = URLSession(configuration: config, delegate: MagpieLoopbackNoRedirect(), delegateQueue: nil)
      defer { client.invalidateAndCancel() }
      let (_, entryResponse) = try await client.data(from: entry)
      let entered = try XCTUnwrap(entryResponse as? HTTPURLResponse)
      XCTAssertEqual(entered.statusCode, 302)
      let cookie = String(try XCTUnwrap(entered.value(forHTTPHeaderField: "Set-Cookie")).split(separator: ";")[0])
      let origin = "http://127.0.0.1:\(entry.port!)"
      let (_, deniedResponse) = try await client.data(from: URL(string: origin + assets[0])!)
      XCTAssertEqual((deniedResponse as? HTTPURLResponse)?.statusCode, 403)
      for path in ["/env/thread"] + assets + assets {
        var request = URLRequest(url: try XCTUnwrap(URL(string: origin + path)))
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        let (bytes, response) = try await client.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200, "authenticated hash asset must pass the upstream device gate")
        XCTAssertNil(http.value(forHTTPHeaderField: "Set-Cookie"))
        XCTAssertNil(http.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(http.value(forHTTPHeaderField: "WWW-Authenticate"))
        XCTAssertEqual(http.value(forHTTPHeaderField: "Cache-Control"), path.hasSuffix(".css") ? "private, max-age=3600" : "no-store")
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains(node().token))
        XCTAssertEqual(String(decoding: bytes, as: UTF8.self), path.hasPrefix("/assets/") ? "fixture-asset" : "<html>fixture</html>")
      }
      await fulfillment(of: [upstream], timeout: 3)
      // Neither upstream no-store nor private responses may enter the native LRU.
      await network.deactivate()
      do {
        _ = try await client.data(from: URL(string: origin + assets[0])!)
        XCTFail("revoked hash asset listener stayed open")
      } catch {}
    }
  }
  func testWebSurfaceHashedAssetFailuresStayDeniedAndUncached() async throws {
    let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    let denied = "/assets/denied-" + suffix + ".js", redirect = "/assets/redirect-" + suffix + ".css"
    let upstream = expectation(description: "each denial reaches the authenticated fixed upstream")
    upstream.expectedFulfillmentCount = 4
    let network = adapter { request in
      let url = request.request.url!
      if url.path == denied || url.path == redirect {
        XCTAssertEqual(url.host, "host.invalid")
        XCTAssertEqual(request.request.value(forHTTPHeaderField: "Authorization"), "Bearer " + String(repeating: "s", count: 43))
        upstream.fulfill()
        if url.path == denied { request.reply("unauthorized", status: 401) }
        else {
          let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": "https://other.invalid/assets/redirect.js"])!
          request.client?.urlProtocol(request, didReceive: response, cacheStoragePolicy: .notAllowed)
          request.client?.urlProtocolDidFinishLoading(request)
        }
      } else { Self.bootstrap(request) }
    }
    let state = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid", environmentId: "env")
    let surface = try await network.prepareWebSurface(.init(hostId: "host", generation: state.generation, routePath: "/env/thread"))
    let entry = URL(string: surface.url)!
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil; config.httpShouldSetCookies = false; config.urlCache = nil
    let client = URLSession(configuration: config, delegate: MagpieLoopbackNoRedirect(), delegateQueue: nil)
    defer { client.invalidateAndCancel() }
    let (_, entryResponse) = try await client.data(from: entry)
    let cookie = String(try XCTUnwrap((entryResponse as? HTTPURLResponse)?.value(forHTTPHeaderField: "Set-Cookie")).split(separator: ";")[0])
    for path in [denied, redirect, denied, redirect] {
      var request = URLRequest(url: URL(string: "http://127.0.0.1:\(entry.port!)" + path)!)
      request.setValue(cookie, forHTTPHeaderField: "Cookie")
      let (bytes, response) = try await client.data(for: request)
      let http = try XCTUnwrap(response as? HTTPURLResponse)
      XCTAssertEqual(http.statusCode, path == denied ? 401 : 403)
      XCTAssertEqual(http.value(forHTTPHeaderField: "Cache-Control"), "no-store")
      XCTAssertNil(http.value(forHTTPHeaderField: "Location"))
      XCTAssertNil(http.value(forHTTPHeaderField: "Authorization"))
      XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains(node().token))
    }
    await fulfillment(of: [upstream], timeout: 3)
    await network.deactivate()
  }
  func testWebSurfaceCacheRestrictionsAndSensitiveResponsesStayUncacheable() {
    for control in ["no-store", "private, max-age=3600"] {
      let response = MagpieProxyHTTPResponse(status: 200, headers: ["content-type": "application/javascript", "cache-control": control], body: Data("fixture".utf8))
      XCTAssertFalse(MagpieWebAssetCache.permits(response))
      let wire = String(decoding: MagpieWebProxyServer.responseBytes(response, method: "GET", target: "/assets/app-Abcd1234.js"), as: UTF8.self)
      XCTAssertTrue(wire.contains("Cache-Control: " + control + "\r\n"))
    }
    for target in ["/", "/api/auth/session", "/api/projects"] {
      let response = MagpieProxyHTTPResponse(status: 200, headers: ["cache-control": "private, max-age=3600"], body: Data("fixture".utf8))
      let wire = String(decoding: MagpieWebProxyServer.responseBytes(response, method: "GET", target: target), as: UTF8.self)
      XCTAssertTrue(wire.contains("Cache-Control: no-store\r\n"))
    }
    for headers in [
      ["content-type": "text/html"], ["content-type": "application/json"],
      ["content-type": "application/javascript", "set-cookie": "test-cookie-placeholder"],
      ["content-type": "text/css", "vary": "Authorization"],
      ["content-type": "text/css", "vary": "Cookie"],
      ["content-type": "text/css", "authorization": "test-header-placeholder"]
    ] {
      XCTAssertFalse(MagpieWebAssetCache.permits(.init(status: 200, headers: headers, body: Data("fixture".utf8))))
    }
  }
  func testWebDiagnosticFieldsCannotExposeRoutesOrArbitraryStrings() {
    let samples: [(String, MagpieWebDiagnostic.Route)] = [
      ("/__magpie_enter/sensitive?to=/private/thread", .bootstrap),
      ("/private/thread?token=test-redaction-placeholder", .index),
      ("/assets/sensitive-Abcd1234.js?token=test-redaction-placeholder", .immutableAsset),
      ("/api/auth/session?cookie=test-redaction-placeholder", .authSession),
      ("/ws?ticket=test-redaction-placeholder", .websocket),
      ("https://private.invalid/assets/sensitive-Abcd1234.js", .other),
      ("/assets/%2e%2e/private", .other), ("/api/private", .other)
    ]
    for (target, expected) in samples {
      let route = MagpieWebDiagnostic.Route.classify(target)
      XCTAssertEqual(route, expected)
      let event = MagpieWebDiagnostic(requestID: UUID(), generation: 7, route: route, phase: .upstream, source: .upstream, status: 401)
      XCTAssertTrue(event.summary.contains("status=401"))
      XCTAssertFalse(event.summary.contains(target))
      for secret in ["sensitive", "test-redaction-placeholder", "private", "token", "cookie", "ticket", "https:", "/"] {
        XCTAssertFalse(event.summary.contains(secret))
      }
    }
    let invalid = MagpieWebDiagnostic(requestID: UUID(), generation: 7, route: .other, phase: .localReject, source: .none, status: -1000)
    XCTAssertNil(invalid.status)
    XCTAssertTrue(invalid.summary.hasSuffix("status=none"))
  }
  func testWebSurfacePinnedHTTPPreservesBodiesStripsShellAndNeverExportsCredentials() async throws {
    let upstream = expectation(description: "SPA root, asset and API forwarded")
    upstream.expectedFulfillmentCount = 3
    let network = adapter { request in
      let path = URLComponents(url: request.request.url!, resolvingAgainstBaseURL: false)!.percentEncodedPath
      if path == "/t3-local/" || path == "/t3-local/assets/app.js" || path == "/t3-local/api/pull-requests/diff" {
        XCTAssertEqual(request.request.value(forHTTPHeaderField: "Authorization"), "Bearer " + String(repeating: "s", count: 43))
        XCTAssertNil(request.request.value(forHTTPHeaderField: "Cookie"))
        if path.hasSuffix("/diff") { XCTAssertEqual(request.request.httpMethod, "POST") }
        let body = path == "/t3-local/" ? #"<html><head><link rel="stylesheet" href="/mobile/v1/shell.css"><script src="/mobile/v1/shell.js"></script></head><body>official</body></html>"# : "fixture"
        request.replyBytes(Data(body.utf8), headers: ["content-type": path == "/t3-local/" ? "text/html" : "application/json", "set-cookie": "private=upstream", "x-content-type-options": "nosniff"])
        upstream.fulfill()
      } else { Self.bootstrap(request) }
    }
    let state = try await network.activateHost(hostId: "host", httpBaseUrl: "https://host.invalid/t3-local", environmentId: "env")
    let response = try await network.prepareWebSurface(.init(hostId: "host", generation: state.generation, routePath: "/env/thread%253Achild"))
    XCTAssertFalse(response.url.contains(node().token))
    let entry = URL(string: response.url)!
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil; config.httpShouldSetCookies = false
    config.urlCache = nil
    let client = URLSession(configuration: config, delegate: MagpieLoopbackNoRedirect(), delegateQueue: nil)
    defer { client.invalidateAndCancel() }
    let (_, enterResponse) = try await client.data(from: entry)
    let enter = try XCTUnwrap(enterResponse as? HTTPURLResponse)
    XCTAssertEqual(enter.statusCode, 302)
    let cookie = String(try XCTUnwrap(enter.value(forHTTPHeaderField: "Set-Cookie")).split(separator: ";")[0])
    let origin = "http://127.0.0.1:\(entry.port!)"
    for path in ["/env/thread%253Achild", "/assets/app.js", "/api/pull-requests/diff"] {
      var request = URLRequest(url: URL(string: origin + path)!)
      request.setValue(cookie, forHTTPHeaderField: "Cookie")
      if path.hasSuffix("/diff") { request.httpMethod = "POST"; request.httpBody = Data("{}".utf8); request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
      let (bytes, response) = try await client.data(for: request)
      let http = try XCTUnwrap(response as? HTTPURLResponse)
      XCTAssertEqual(http.statusCode, 200)
      XCTAssertNil(http.value(forHTTPHeaderField: "Set-Cookie"))
      XCTAssertNil(http.value(forHTTPHeaderField: "Authorization"))
      XCTAssertEqual(http.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff")
      XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains(node().token))
      if path.hasPrefix("/env/") { XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("/mobile/v1/shell.")) }
    }
    await fulfillment(of: [upstream], timeout: 3)
    for path in ["/api/auth/websocket-ticket/rpc", "/api/auth/websocket-ticket/media", "/mobile/v1/sync", "/api/settings"] {
      var request = URLRequest(url: URL(string: origin + path)!)
      request.setValue(cookie, forHTTPHeaderField: "Cookie")
      let (_, response) = try await client.data(for: request)
      XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 403)
    }
    await network.deactivate()
    let probe = URLRequest(url: URL(string: origin + "/assets/app.js")!, cachePolicy: .reloadIgnoringLocalCacheData)
    do {
      _ = try await client.data(for: probe)
      XCTFail("deactivated listener stayed open")
    } catch {}
  }
}


private actor MagpieLoopbackHTTPClient {
  private let connection: NWConnection
  private var buffered = Data()
  init(port: UInt16) {
    connection = NWConnection(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
    connection.start(queue: DispatchQueue(label: "app.magpieomni.proxy-test"))
  }
  deinit { connection.cancel() }
  func close() { connection.cancel() }
  func send(_ text: String) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      connection.send(content: Data(text.utf8), completion: .contentProcessed { error in
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
      })
    }
  }
  private func receive() async throws -> Data? {
    try await withCheckedThrowingContinuation { continuation in
      let deadline = DispatchWorkItem { [connection] in connection.cancel() }
      DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: deadline)
      connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, complete, error in
        deadline.cancel()
        if let data, !data.isEmpty { continuation.resume(returning: data) }
        else if let error { continuation.resume(throwing: error) }
        else if complete { continuation.resume(returning: nil) }
        else { continuation.resume(throwing: MagpieBridgeError.transportFailed) }
      }
    }
  }
  func response() async throws -> (head: String, body: Data) {
    let separator = Data("\r\n\r\n".utf8)
    while buffered.range(of: separator) == nil {
      guard let bytes = try await receive() else { throw MagpieBridgeError.transportFailed }
      buffered.append(bytes)
    }
    let boundary = buffered.range(of: separator)!
    let head = String(decoding: buffered[..<boundary.lowerBound], as: UTF8.self)
    buffered.removeSubrange(..<boundary.upperBound)
    let length = head.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("content-length:") })
      .flatMap { Int($0.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)) } ?? 0
    while buffered.count < length {
      guard let bytes = try await receive() else { throw MagpieBridgeError.transportFailed }
      buffered.append(bytes)
    }
    let body = Data(buffered.prefix(length)); buffered.removeFirst(length)
    return (head, body)
  }
  func reachedEOF() async throws -> Bool {
    guard let received = try await receive() else { return true }
    buffered.append(received)
    return false
  }
}

private final class MagpieTestListeners: @unchecked Sendable {
  private let lock = NSLock()
  private var listeners: [NWListener] = []
  func make(_ parameters: NWParameters) throws -> NWListener {
    let listener = try NWListener(using: parameters)
    lock.withLock { listeners.append(listener) }
    return listener
  }
  var latest: NWListener? { lock.withLock { listeners.last } }
  var count: Int { lock.withLock { listeners.count } }
}

private actor MagpieProxyUpstreamCounter {
  private var counts: [String: Int] = [:]
  private var held: CheckedContinuation<Void, Never>?
  private var entered: CheckedContinuation<Void, Never>?
  private var holding = false
  func hold() { holding = true }
  func waitForRequest() async {
    if !counts.isEmpty { return }
    await withCheckedContinuation { entered = $0 }
  }
  func release() { holding = false; held?.resume(); held = nil }
  func response(_ target: String) async -> MagpieProxyHTTPResponse {
    counts[target, default: 0] += 1; entered?.resume(); entered = nil
    if holding { await withCheckedContinuation { held = $0 } }
    let size = target.contains("/large-") ? 8 * 1024 * 1024 + 1 : target.contains("capacity-") ? 8 * 1024 * 1024 : 16
    var headers = ["content-type": target.hasPrefix("/assets/") ? "application/javascript" : target == "/" ? "text/html" : "application/json"]
    if target.contains("/private-") { headers["set-cookie"] = "test-cookie-placeholder" }
    return MagpieProxyHTTPResponse(status: target.contains("/missing-") ? 404 : 200, headers: headers, body: Data(repeating: 65, count: size))
  }
  func count(_ target: String) -> Int { counts[target, default: 0] }
}

extension T3RNBridgeTests {
  private func proxyFixture(_ upstream: MagpieProxyUpstreamCounter, assetNamespace: String = UUID().uuidString,
                            assetCache: MagpieWebAssetCache = .shared) async throws -> (MagpieWebProxyServer, UInt16, String) {
    let proxy = MagpieWebProxyServer(environmentId: "env", generation: 1, assetNamespace: assetNamespace, assetCache: assetCache,
      http: { target, _, _, _ in await upstream.response(target) }, socket: { _, _ in throw MagpieBridgeError.permissionDenied })
    let entry = try await proxy.prepareSurface(routePath: "/env/thread", environmentId: "env", generation: 1)
    let parts = URLComponents(url: entry, resolvingAgainstBaseURL: false)!
    let response = try await proxy.authorize(.init(method: "GET", target: parts.percentEncodedPath + "?" + parts.percentEncodedQuery!,
      headers: ["host": "127.0.0.1:\(entry.port!)"], body: Data()))
    let cookie = String(try XCTUnwrap(response?.headers["Set-Cookie"]).split(separator: ";")[0])
    return (proxy, UInt16(entry.port!), cookie)
  }
  private func proxyRequest(_ target: String, port: UInt16, cookie: String, close: Bool = false) -> String {
    "GET \(target) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nCookie: \(cookie)\r\n" + (close ? "Connection: close\r\n" : "") + "\r\n"
  }
  func testWebDiagnosticsDistinguishLocalDenialUpstream401AndCacheSources() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let events = RNBridgeDiagnostics(), namespace = UUID().uuidString
    let asset = "/assets/probe-Abcd1234.js"
    for _ in 0..<2 {
      let proxy = MagpieWebProxyServer(environmentId: "env", generation: 7, assetNamespace: namespace,
        assetCache: MagpieWebAssetCache(directory: directory), diagnostics: { events.append($0) },
        http: { target, _, _, _ in
          .init(status: target == "/api/auth/session" ? 401 : 200,
                headers: ["content-type": "application/javascript"], body: Data("fixture".utf8))
        }, socket: { _, _ in throw MagpieBridgeError.permissionDenied })
      let entry = try await proxy.prepareSurface(routePath: "/env/thread", environmentId: "env", generation: 7)
      let client = MagpieLoopbackHTTPClient(port: UInt16(entry.port!))
      let parts = URLComponents(url: entry, resolvingAgainstBaseURL: false)!
      try await client.send(proxyRequest(parts.percentEncodedPath + "?" + parts.percentEncodedQuery!, port: UInt16(entry.port!), cookie: ""))
      let entered = try await client.response()
      let cookieLine = try XCTUnwrap(entered.head.components(separatedBy: "\r\n").first { $0.hasPrefix("Set-Cookie:") })
      let cookie = cookieLine.dropFirst("Set-Cookie: ".count).split(separator: ";")[0]
      for target in [asset, asset, "/api/auth/session"] {
        try await client.send(proxyRequest(target, port: UInt16(entry.port!), cookie: String(cookie)))
        _ = try await client.response()
      }
      await client.close()
      let denied = MagpieLoopbackHTTPClient(port: UInt16(entry.port!))
      try await denied.send(proxyRequest(asset, port: UInt16(entry.port!), cookie: "invalid"))
      _ = try await denied.response()
      await denied.close(); proxy.stop()
    }
    let captured = events.snapshot
    XCTAssertEqual(captured.filter { $0.phase == .localResponse && $0.route == .bootstrap && $0.status == 302 }.count, 2)
    XCTAssertEqual(captured.filter { $0.phase == .localReject && $0.status == 403 }.count, 2)
    XCTAssertEqual(captured.filter { $0.phase == .upstream && $0.route == .authSession && $0.status == 401 }.count, 2)
    XCTAssertEqual(captured.filter { $0.phase == .upstream && $0.route == .immutableAsset && $0.status == 200 }.count, 1)
    XCTAssertEqual(captured.filter { $0.phase == .cacheHit && $0.source == .memory }.count, 1)
    XCTAssertEqual(captured.filter { $0.phase == .cacheHit && $0.source == .disk }.count, 2)
    XCTAssertEqual(Set(captured.map(\.requestID)).count, captured.count)
    XCTAssertTrue(captured.allSatisfy { $0.generation == 7 })
  }
  func testProxyRebuildsCancelledReadyListenerAndCoalescesConcurrentPreparation() async throws {
    let listeners = MagpieTestListeners()
    let proxy = MagpieWebProxyServer(environmentId: "env", generation: 1,
      makeListener: { try listeners.make($0) },
      http: { _, _, _, _ in .init(status: 200, headers: [:], body: Data()) },
      socket: { _, _ in throw MagpieBridgeError.permissionDenied })
    defer { proxy.stop() }
    let initial = try await proxy.prepareSurface(routePath: "/env/thread", environmentId: "env", generation: 1)
    XCTAssertNotNil(initial.port)
    let previous = try XCTUnwrap(URLComponents(url: initial, resolvingAgainstBaseURL: false))
    let bootstrap = try await proxy.authorize(.init(method: "GET", target: previous.percentEncodedPath + "?" + previous.percentEncodedQuery!,
      headers: ["host": "127.0.0.1:\(initial.port!)"], body: Data()))
    let cookie = String(try XCTUnwrap(bootstrap?.headers["Set-Cookie"]).split(separator: ";")[0])
    let old = try XCTUnwrap(listeners.latest)
    old.cancel()
    let cancelled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      if case .cancelled = old.state { return true }; return false
    }, object: nil)
    await fulfillment(of: [cancelled], timeout: 2)
    async let first = proxy.prepareSurface(routePath: "/env/thread", environmentId: "env", generation: 1)
    async let second = proxy.prepareSurface(routePath: "/env/thread-two", environmentId: "env", generation: 1)
    let (a, b) = try await (first, second)
    XCTAssertEqual(a.port, b.port); XCTAssertEqual(listeners.count, 2)
    XCTAssertFalse(listeners.latest === old)
    let authority = "127.0.0.1:\(a.port!)"
    let rejected = try await proxy.authorize(.init(method: "GET", target: "/env/thread",
      headers: ["host": authority, "cookie": cookie], body: Data()))
    XCTAssertEqual(rejected?.status, 403)
    for surface in [a, b] {
      let parts = try XCTUnwrap(URLComponents(url: surface, resolvingAgainstBaseURL: false))
      let restored = try await proxy.authorize(.init(method: "GET", target: parts.percentEncodedPath + "?" + parts.percentEncodedQuery!,
        headers: ["host": authority], body: Data()))
      XCTAssertEqual(restored?.status, 302)
    }
    proxy.stop()
    do {
      _ = try await proxy.prepareSurface(routePath: "/env/thread", environmentId: "env", generation: 1)
      XCTFail("revoked proxy restarted")
    } catch {}
  }

  func testProxyKeepAlivePipelinesRequestsAndClosesOnClientRequestOrForbidden() async throws {
    let (proxy, port, cookie) = try await proxyFixture(MagpieProxyUpstreamCounter())
    defer { proxy.stop() }
    let client = MagpieLoopbackHTTPClient(port: port)
    try await client.send(proxyRequest("/assets/app.js", port: port, cookie: cookie) + proxyRequest("/assets/style.css", port: port, cookie: cookie))
    for _ in 0..<2 {
      let result = try await client.response()
      XCTAssertTrue(result.head.contains("Connection: keep-alive"))
      XCTAssertEqual(result.body.count, 16)
    }
    try await client.send(proxyRequest("/assets/last.js", port: port, cookie: cookie, close: true))
    let last = try await client.response(); XCTAssertTrue(last.head.contains("Connection: close"))
    let closed = try await client.reachedEOF(); XCTAssertTrue(closed)
    await client.close()
    let rejected = MagpieLoopbackHTTPClient(port: port)
    try await rejected.send(proxyRequest("/assets/app.js", port: port, cookie: "invalid"))
    let denied = try await rejected.response()
    XCTAssertTrue(denied.head.hasPrefix("HTTP/1.1 403")); XCTAssertTrue(denied.head.contains("Connection: close"))
    XCTAssertTrue(denied.head.contains("Cache-Control: no-store"))
    let rejectedClosed = try await rejected.reachedEOF(); XCTAssertTrue(rejectedClosed)
    await rejected.close()
  }
  func testProxyCachesOnlySuccessfulAssetsAndStopImmediatelyClearsGeneration() async throws {
    let upstream = MagpieProxyUpstreamCounter()
    let (proxy, port, cookie) = try await proxyFixture(upstream)
    defer { proxy.stop() }
    let client = MagpieLoopbackHTTPClient(port: port)
    for target in ["/assets/app-Abcd1234.js", "/", "/api/projects", "/assets/missing-Abcd1234.js", "/assets/large-Abcd1234.js"] {
      for _ in 0..<2 {
        // Error replies close their connection, so use a new client for each error response.
        let current = target.contains("/missing-") ? MagpieLoopbackHTTPClient(port: port) : client
        try await current.send(proxyRequest(target, port: port, cookie: cookie))
        let result = try await current.response()
        let expected = target.hasPrefix("/assets/") && !target.contains("/missing-") ? "private, max-age=3600, immutable" : "no-store"
        XCTAssertTrue(result.head.contains("Cache-Control: " + expected))
        if target.contains("/missing-") { await current.close() }
      }
      let count = await upstream.count(target)
      XCTAssertEqual(count, target == "/assets/app-Abcd1234.js" ? 1 : 2)
    }
    XCTAssertEqual(proxy.cachedAssetBytes, 16)
    proxy.stop()
    XCTAssertEqual(proxy.cachedAssetBytes, 0)
    let stopped = try await client.reachedEOF(); XCTAssertTrue(stopped)
    await client.close()
    do { _ = try await proxy.prepareSurface(routePath: "/env/thread", environmentId: "env", generation: 1); XCTFail("stopped proxy restarted") } catch {}
  }
  func testProxyCoalescesConcurrentAssetRequests() async throws {
    let upstream = MagpieProxyUpstreamCounter()
    await upstream.hold()
    let (proxy, port, cookie) = try await proxyFixture(upstream)
    defer { proxy.stop() }
    let first = MagpieLoopbackHTTPClient(port: port), second = MagpieLoopbackHTTPClient(port: port)
    try await first.send(proxyRequest("/assets/shared-Abcd1234.js", port: port, cookie: cookie))
    await upstream.waitForRequest()
    try await second.send(proxyRequest("/assets/shared-Abcd1234.js", port: port, cookie: cookie))
    await upstream.release()
    _ = try await first.response(); _ = try await second.response()
    let count = await upstream.count("/assets/shared-Abcd1234.js"); XCTAssertEqual(count, 1)
    await first.close(); await second.close()
  }
  func testProxyColdDiskCacheRetainsOnlyPublicImmutableAssetsBehindAuthentication() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let namespace = UUID().uuidString, upstream = MagpieProxyUpstreamCounter()
    let asset = "/assets/cold-Abcd1234.js"
    let uncached = ["/api/projects", "/", "/assets/unhashed.js", "/assets/private-Abcd1234.js"]
    for _ in 0..<2 {
      // New proxy, memory cache and actor reproduce a second process using the same disk cache.
      let (proxy, port, cookie) = try await proxyFixture(upstream, assetNamespace: namespace,
        assetCache: MagpieWebAssetCache(directory: directory))
      defer { proxy.stop() }
      let client = MagpieLoopbackHTTPClient(port: port)
      for target in [asset] + uncached {
        for _ in 0..<2 {
          try await client.send(proxyRequest(target, port: port, cookie: cookie))
          let response = try await client.response()
          XCTAssertTrue(response.head.hasPrefix("HTTP/1.1 200")); XCTAssertEqual(response.body.count, 16)
        }
      }
      let rejected = MagpieLoopbackHTTPClient(port: port)
      try await rejected.send(proxyRequest(asset, port: port, cookie: "invalid"))
      let denied = try await rejected.response()
      XCTAssertTrue(denied.head.hasPrefix("HTTP/1.1 403"))
      await rejected.close(); await client.close()
    }
    let hits = await upstream.count(asset); XCTAssertEqual(hits, 1)
    for target in uncached {
      let hits = await upstream.count(target); XCTAssertEqual(hits, 4)
    }
  }
  func testProxyCacheHeadersAndUpstreamConcurrency() {
    XCTAssertEqual(MagpieNativeSessionAdapter.configuration().httpMaximumConnectionsPerHost, 24)
    for method in ["GET", "HEAD"] {
      for target in ["/assets/app.js", "/", "/api/projects", "/__magpie_enter/fixture", "/assets/../api/projects"] {
        let response = MagpieProxyHTTPResponse(status: 200, headers: [:], body: Data())
        let wire = String(decoding: MagpieWebProxyServer.responseBytes(response, method: method, target: target), as: UTF8.self)
        XCTAssertTrue(wire.contains("Cache-Control: " + (target == "/assets/app.js" ? "private, max-age=3600, immutable" : "no-store")))
      }
    }
  }
}
