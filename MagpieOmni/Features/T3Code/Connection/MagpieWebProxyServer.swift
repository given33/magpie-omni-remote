import Foundation
import Network
import CryptoKit
import Security
import OSLog

struct MagpieWebDiagnostic: Sendable, Equatable {
  enum Route: String, Sendable, CaseIterable {
    case bootstrap, index, immutableAsset, authSession, websocket, other
    static func classify(_ target: String) -> Self {
      guard target.hasPrefix("/"), !target.hasPrefix("//"),
        let url = URLComponents(string: target), url.host == nil,
        MagpieNativeSessionAdapter.canonicalPath(url.percentEncodedPath) else { return .other }
      let path = url.percentEncodedPath
      if path.hasPrefix("/__magpie_enter/") { return .bootstrap }
      if MagpieWebAssetCache.immutablePath(path) { return .immutableAsset }
      if path == "/api/auth/session" { return .authSession }
      if path == "/ws" || path == MagpieWebProxyServer.previewSocket { return .websocket }
      if MagpieWebProxyServer.isSPANavigation(path, method: "GET") { return .index }
      return .other
    }
  }
  enum Phase: String, Sendable, CaseIterable { case localResponse, localReject, upstream, upstreamFailure, cacheHit }
  enum Source: String, Sendable, CaseIterable { case none, upstream, memory, disk }
  let requestID: UUID
  let generation: Int
  let route: Route
  let phase: Phase
  let source: Source
  private(set) var status: Int?
  init(requestID: UUID, generation: Int, route: Route, phase: Phase, source: Source, status: Int?) {
    self.requestID = requestID; self.generation = generation; self.route = route
    self.phase = phase; self.source = source
    self.status = status.flatMap { (100...599).contains($0) ? $0 : nil }
  }
  var summary: String {
    "request=\(requestID.uuidString) generation=\(generation) route=\(route.rawValue) phase=\(phase.rawValue) source=\(source.rawValue) status=\(status.map(String.init) ?? "none")"
  }
  private static let enabled = ProcessInfo.processInfo.environment["MAGPIE_WEB_DIAGNOSTICS"] == "1"
  private static let log = Logger(subsystem: "app.magpieomni.remote", category: "web-surface")
  static func record(_ event: Self) {
    guard enabled else { return }
    log.debug("\(event.summary, privacy: .public)")
  }
}

struct MagpieProxyHTTPResponse: Sendable {
  let status: Int
  let headers: [String: String]
  let body: Data
  var cacheAllowed = true
}
struct MagpieProxySocket: Sendable {
  let task: URLSessionWebSocketTask
  let negotiatedProtocol: String?
  let permissions: MagpieHostPermissions
}

// The adapter can invalidate every native transport synchronously, even while
// the server actor is suspended in an upstream request or listener startup.
private final class MagpieProxyLifetime: @unchecked Sendable {
  private let lock = NSLock()
  private var valid = true
  private var listener: NWListener?
  private var connections: [UUID: NWConnection] = [:]
  private var sockets: [UUID: URLSessionWebSocketTask] = [:]
  private var assets: [String: MagpieProxyHTTPResponse] = [:]
  private var assetOrder: [String] = []
  private var assetBytes = 0
  private struct AssetFlight { let id: UUID; let task: Task<MagpieProxyHTTPResponse, Error> }
  private var inflightAssets: [String: AssetFlight] = [:]
  var cachedAssetBytes: Int { lock.withLock { assetBytes } }
  func asset(_ key: String) -> MagpieProxyHTTPResponse? { lock.withLock { valid ? assets[key] : nil } }
  func assetTask(_ key: String, create: () -> Task<MagpieProxyHTTPResponse, Error>) throws -> (id: UUID, task: Task<MagpieProxyHTTPResponse, Error>) {
    try lock.withLock {
      guard valid else { throw MagpieBridgeError.staleGeneration }
      if let pending = inflightAssets[key] { return (pending.id, pending.task) }
      let pending = AssetFlight(id: UUID(), task: create()); inflightAssets[key] = pending; return (pending.id, pending.task)
    }
  }
  func finishAsset(_ key: String, id: UUID, response: MagpieProxyHTTPResponse?) {
    lock.withLock {
      guard inflightAssets[key]?.id == id else { return }
      inflightAssets.removeValue(forKey: key)
      guard valid, let response, response.status == 200, response.body.count <= 8 * 1024 * 1024, assets[key] == nil else { return }
      while assetBytes + response.body.count > 64 * 1024 * 1024, !assetOrder.isEmpty {
        let oldest = assetOrder.removeFirst()
        assetBytes -= assets.removeValue(forKey: oldest)?.body.count ?? 0
      }
      assets[key] = response; assetOrder.append(key); assetBytes += response.body.count
    }
  }
  func clearAssets() {
    lock.withLock {
      for pending in inflightAssets.values { pending.task.cancel() }
      inflightAssets.removeAll(); assets.removeAll(); assetOrder.removeAll(); assetBytes = 0
    }
  }
  var isActive: Bool { lock.withLock { valid } }
  func install(_ listener: NWListener) -> Bool {
    lock.withLock { guard valid else { listener.cancel(); return false }; self.listener = listener; return true }
  }
  func add(_ connection: NWConnection, id: UUID) -> Bool {
    lock.withLock { guard valid else { connection.cancel(); return false }; connections[id] = connection; return true }
  }
  func add(_ socket: URLSessionWebSocketTask, id: UUID) -> Bool {
    lock.withLock { guard valid else { socket.cancel(with: .goingAway, reason: nil); return false }; sockets[id] = socket; return true }
  }
  func remove(_ id: UUID) {
    lock.withLock { connections.removeValue(forKey: id)?.cancel(); sockets.removeValue(forKey: id)?.cancel(with: .goingAway, reason: nil) }
  }
  func stop() {
    lock.withLock {
      valid = false; listener?.cancel(); listener = nil
      for connection in connections.values { connection.cancel() }
      for socket in sockets.values { socket.cancel(with: .goingAway, reason: nil) }
      connections.removeAll(); sockets.removeAll()
      for pending in inflightAssets.values { pending.task.cancel() }
      inflightAssets.removeAll(); assets.removeAll(); assetOrder.removeAll(); assetBytes = 0
    }
  }
}

private final class MagpieListenerStartup: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<UInt16, Error>?
  init(_ continuation: CheckedContinuation<UInt16, Error>) { self.continuation = continuation }
  func finish(_ result: Result<UInt16, Error>) {
    let pending = lock.withLock { let value = continuation; continuation = nil; return value }
    pending?.resume(with: result)
  }
}

actor MagpieWebProxyServer {
  typealias HTTPForward = @Sendable (String, String, [String: String], Data) async throws -> MagpieProxyHTTPResponse
  typealias SocketForward = @Sendable ([String], String) async throws -> MagpieProxySocket
  private nonisolated let lifetime = MagpieProxyLifetime()
  private let environmentId: String
  private let generation: Int
  private let assetCache: MagpieWebAssetCache
  private let assetNamespace: String
  private let httpForward: HTTPForward
  private let socketForward: SocketForward
  private let diagnostics: @Sendable (MagpieWebDiagnostic) -> Void
  private let makeListener: @Sendable (NWParameters) throws -> NWListener
  private var listener: NWListener?
  private var startup: Task<UInt16, Error>?
  private var port: UInt16?
  private var sessionCookie: String?
  private struct Entry { let expires: TimeInterval; let route: String }
  private var entries: [String: Entry] = [:]
  private let queue = DispatchQueue(label: "app.magpieomni.web-loopback")
  static let maximumPayload = 16 * 1024 * 1024
  static let previewSurface = "/__magpie_preview_stream"
  static let previewSocket = "/api/preview-stream/ws"

  init(environmentId: String, generation: Int, assetNamespace: String? = nil, assetCache: MagpieWebAssetCache = .shared,
       diagnostics: @escaping @Sendable (MagpieWebDiagnostic) -> Void = { MagpieWebDiagnostic.record($0) },
       makeListener: @escaping @Sendable (NWParameters) throws -> NWListener = { try NWListener(using: $0) }, http: @escaping HTTPForward, socket: @escaping SocketForward) {
    self.environmentId = environmentId; self.generation = generation
    self.assetNamespace = assetNamespace ?? environmentId; self.assetCache = assetCache
    self.makeListener = makeListener
    httpForward = http; socketForward = socket; self.diagnostics = diagnostics
  }
  nonisolated func stop() {
    lifetime.stop()
    Task { await clearAuthentication() }
  }
  private func clearAuthentication() {
    startup?.cancel(); startup = nil; listener = nil; port = nil
    entries.removeAll(); sessionCookie = nil
    lifetime.clearAssets()
  }
  static func validateRoute(_ route: String, environmentId: String) throws {
    if route == previewSurface { return }
    guard route.hasPrefix("/"), !route.contains("?"), !route.contains("#"), !route.contains("\\"),
      !route.unicodeScalars.contains(where: { $0.value <= 32 || $0.value == 127 }) else { throw MagpieBridgeError.invalidRequest }
    let segments = route.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
    guard segments.count == 2 else { throw MagpieBridgeError.invalidRequest }
    for segment in segments {
      var decoded = String(segment)
      for depth in 0...2 {
        guard !decoded.isEmpty, decoded != ".", decoded != "..", !decoded.contains(".."),
          decoded.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\?#").union(.controlCharacters)) == nil else { throw MagpieBridgeError.invalidRequest }
        if !decoded.contains("%") { break }
        // Only delegated thread colons may carry a second encoding layer.
        if depth > 0 && decoded.replacingOccurrences(of: "%3A", with: "", options: .caseInsensitive).contains("%") { throw MagpieBridgeError.invalidRequest }
        guard depth < 2, let next = decoded.removingPercentEncoding, next != decoded else { throw MagpieBridgeError.invalidRequest }
        decoded = next
      }
    }
    guard segments[0].removingPercentEncoding == environmentId else { throw MagpieBridgeError.identityRejected }
  }
  private static func randomValue() throws -> String {
    var bytes = [UInt8](repeating: 0, count: 32)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw MagpieBridgeError.transportFailed }
    return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
  static func constantTimeEqual(_ left: String, _ right: String) -> Bool {
    let a = Array(left.utf8), b = Array(right.utf8)
    guard a.count == b.count else { return false }
    var difference: UInt8 = 0
    for index in a.indices { difference |= a[index] ^ b[index] }
    return difference == 0
  }
  func prepareSurface(routePath: String, environmentId: String, generation: Int) async throws -> URL {
    guard lifetime.isActive, generation == self.generation, environmentId == self.environmentId else { throw MagpieBridgeError.staleGeneration }
    try Self.validateRoute(routePath, environmentId: environmentId)
    let port = try await start()
    guard lifetime.isActive else { throw MagpieBridgeError.staleGeneration }
    guard let listener, case .ready = listener.state, listener.port?.rawValue == port else {
      throw MagpieBridgeError.transportFailed
    }
    if sessionCookie == nil { sessionCookie = try Self.randomValue() }
    let now = ProcessInfo.processInfo.systemUptime
    entries = entries.filter { $0.value.expires > now }
    let code = try Self.randomValue()
    entries[code] = Entry(expires: now + 30, route: routePath)
    var url = URLComponents(string: "http://127.0.0.1:\(port)/__magpie_enter/\(code)")!
    url.queryItems = [URLQueryItem(name: "to", value: routePath)]
    return url.url!
  }
  private func start() async throws -> UInt16 {
    guard lifetime.isActive else { throw MagpieBridgeError.staleGeneration }
    if let listener {
      switch listener.state {
      case .ready:
        if let port { return port }
      case .setup: break
      case .waiting, .failed, .cancelled: listenerStopped(listener)
      @unknown default: listenerStopped(listener)
      }
    }
    if let startup {
      let pendingListener = listener
      let port = try await startup.value
      guard lifetime.isActive, let pendingListener, self.listener === pendingListener,
            case .ready = pendingListener.state else { throw MagpieBridgeError.transportFailed }
      self.port = port
      return port
    }
    let lifetime = lifetime, queue = queue
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: 0)!)
    let listener = try makeListener(parameters)
    guard lifetime.install(listener) else { throw MagpieBridgeError.staleGeneration }
    self.listener = listener
    listener.newConnectionHandler = { [weak self] connection in
      let id = UUID()
      guard lifetime.add(connection, id: id) else { return }
      connection.start(queue: queue)
      Task { await self?.serve(connection, id: id) }
    }
    let startup = Task<UInt16, Error> { [weak self] in
      try await withCheckedThrowingContinuation { continuation in
        let pending = MagpieListenerStartup(continuation)
        listener.stateUpdateHandler = { [weak self, weak listener] state in
          guard let listener else {
            pending.finish(.failure(MagpieBridgeError.transportFailed)); return
          }
          switch state {
          case .ready:
            if let port = listener.port { pending.finish(.success(port.rawValue)) }
            else { pending.finish(.failure(MagpieBridgeError.transportFailed)) }
          // A suspended loopback listener can enter waiting while still advertising its old port.
          case .waiting, .failed, .cancelled:
            pending.finish(.failure(MagpieBridgeError.transportFailed))
            Task { await self?.listenerStopped(listener) }
          default: break
          }
        }
        listener.start(queue: queue)
      }
    }
    self.startup = startup
    do {
      let port = try await startup.value
      guard lifetime.isActive, self.listener === listener else { throw MagpieBridgeError.staleGeneration }
      guard case .ready = listener.state else { throw MagpieBridgeError.transportFailed }
      self.port = port; self.startup = nil; return port
    } catch {
      listenerStopped(listener)
      throw error
    }
  }
  private func listenerStopped(_ stopped: NWListener) {
    // A late cancellation from an old listener must not clear its replacement.
    guard listener === stopped else { return }
    // Keep the terminal callback installed: a concurrent prepare may observe .failed before
    // its queued callback has resolved the original startup continuation.
    stopped.cancel()
    listener = nil; port = nil; startup = nil
    entries.removeAll(); sessionCookie = nil
  }

  struct Request: Sendable {
    let method: String
    let target: String
    let headers: [String: String]
    let body: Data
  }
  private static func receive(_ connection: NWConnection, timeout: TimeInterval? = nil) async throws -> Data {
    try await withCheckedThrowingContinuation { continuation in
      let deadline = DispatchWorkItem { connection.cancel() }
      if let timeout { DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline) }
      connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, complete, error in
        deadline.cancel()
        if error != nil || (complete && (data?.isEmpty ?? true)) { continuation.resume(throwing: MagpieBridgeError.transportFailed) }
        else { continuation.resume(returning: data ?? Data()) }
      }
    }
  }
  private static func send(_ bytes: Data, to connection: NWConnection) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      connection.send(content: bytes, completion: .contentProcessed { error in
        if error != nil { continuation.resume(throwing: MagpieBridgeError.transportFailed) }
        else { continuation.resume() }
      })
    }
  }
  static func parseHeaders(_ lines: [String]) throws -> [String: String] {
    let singleValueHeaders: Set<String> = ["host", "content-length", "origin", "sec-fetch-site", "authorization", "upgrade", "sec-websocket-key", "sec-websocket-version", "transfer-encoding"]
    var headers: [String: String] = [:]
    for line in lines {
      guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else { throw MagpieBridgeError.invalidRequest }
      let key = line[..<colon].lowercased(), value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      guard key.range(of: "^[a-z0-9-]+$", options: .regularExpression) != nil,
        !value.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { throw MagpieBridgeError.invalidRequest }
      if let previous = headers[key] {
        guard !singleValueHeaders.contains(key) else { throw MagpieBridgeError.invalidRequest }
        headers[key] = previous + (key == "cookie" ? "; " : ", ") + value
      } else { headers[key] = value }
    }
    return headers
  }
  private static func readRequest(_ connection: NWConnection, initial: Data) async throws -> (Request, Data) {
    var bytes = initial
    let separator = Data("\r\n\r\n".utf8)
    while bytes.range(of: separator) == nil {
      guard bytes.count < 64 * 1024 else { throw MagpieBridgeError.invalidRequest }
      bytes.append(try await receive(connection, timeout: 15))
    }
    let boundary = bytes.range(of: separator)!
    guard bytes.distance(from: bytes.startIndex, to: boundary.lowerBound) <= 64 * 1024 else { throw MagpieBridgeError.invalidRequest }
    guard let text = String(data: bytes[..<boundary.lowerBound], encoding: .utf8) else { throw MagpieBridgeError.invalidRequest }
    let lines = text.components(separatedBy: "\r\n")
    let first = lines[0].split(separator: " ")
    guard first.count == 3, first[2] == "HTTP/1.1" else { throw MagpieBridgeError.invalidRequest }
    let headers = try parseHeaders(Array(lines.dropFirst()))
    guard headers["transfer-encoding"] == nil else { throw MagpieBridgeError.invalidRequest }
    let length = headers["content-length"].flatMap(Int.init) ?? 0
    guard length >= 0, length <= maximumPayload, headers["content-length"] == nil || Int(headers["content-length"]!) != nil else { throw MagpieBridgeError.invalidRequest }
    var remainder = Data(bytes[boundary.upperBound...])
    while remainder.count < length { remainder.append(try await receive(connection, timeout: 15)) }
    let body = Data(remainder.prefix(length)); remainder.removeFirst(length)
    return (Request(method: String(first[0]), target: String(first[1]), headers: headers, body: body), remainder)
  }
  // Pure policy is also exercised by XCTest without a real upstream endpoint.
  func authorize(_ request: Request, now: TimeInterval = ProcessInfo.processInfo.systemUptime) throws -> MagpieProxyHTTPResponse? {
    guard lifetime.isActive, let port else { throw MagpieBridgeError.staleGeneration }
    let authority = "127.0.0.1:\(port)", origin = "http://" + authority
    guard request.headers["host"] == authority, request.headers["origin"].map({ $0 == origin }) ?? true,
      request.headers["sec-fetch-site"] != "cross-site" else { return Self.forbidden }
    guard request.target.hasPrefix("/"), !request.target.hasPrefix("//"), !request.target.contains("#"), !request.target.contains("\\"),
      !request.target.unicodeScalars.contains(where: { $0.value <= 32 || $0.value == 127 }),
      let url = URLComponents(string: request.target), url.host == nil, url.fragment == nil else { return Self.forbidden }
    if url.path.hasPrefix("/__magpie_enter/") {
      let supplied = String(url.path.dropFirst("/__magpie_enter/".count))
      let matching = entries.keys.first { Self.constantTimeEqual($0, supplied) }
      guard request.method == "GET", let code = matching, let entry = entries.removeValue(forKey: code),
        entry.expires > now, let cookie = sessionCookie,
        url.queryItems?.count == 1, let target = url.queryItems?.first, target.name == "to", target.value == entry.route,
        (try? Self.validateRoute(entry.route, environmentId: environmentId)) != nil else { return Self.forbidden }
      return MagpieProxyHTTPResponse(status: 302, headers: ["Location": entry.route, "Set-Cookie": "__magpie_sid=\(cookie); HttpOnly; SameSite=Strict; Path=/", "Cache-Control": "no-store"], body: Data())
    }
    let cookies = request.headers["cookie", default: ""].split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("__magpie_sid=") }
    guard cookies.count == 1, let cookie = sessionCookie, Self.constantTimeEqual(String(cookies[0].dropFirst("__magpie_sid=".count)), cookie) else { return Self.forbidden }
    if url.percentEncodedPath == Self.previewSurface {
      guard request.method == "GET", url.query == nil else { return Self.forbidden }
      return MagpieProxyHTTPResponse(status: 200, headers: ["Content-Type": "text/html; charset=utf-8", "Referrer-Policy": "no-referrer",
        "Content-Security-Policy": "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self' ws://\(authority); img-src blob: data:; media-src blob:; frame-ancestors 'none'"],
        body: Data("<!doctype html><html><body></body></html>".utf8))
    }
    return nil
  }
  private static var forbidden: MagpieProxyHTTPResponse { MagpieProxyHTTPResponse(status: 403, headers: [:], body: Data("Forbidden".utf8)) }
  static func isSPANavigation(_ path: String, method: String) -> Bool {
    guard ["GET", "HEAD"].contains(method) else { return false }
    return !["/api/", "/assets/", "/attachments/", "/.well-known/", "/mobile/", "/ws", "/favicon", "/manifest.webmanifest", "/apple-touch-icon", "/icon-", "/third-party-licenses.json"].contains(where: path.hasPrefix)
  }
  static func stripLegacyShell(_ body: Data) -> Data {
    guard var text = String(data: body, encoding: .utf8) else { return body }
    for pattern in [#"<link\b[^>]*href=["']/mobile/v1/shell\.css["'][^>]*>"#, #"<script\b[^>]*src=["']/mobile/v1/shell\.js["'][^>]*>\s*</script>"#] {
      text = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
    }
    return Data(text.utf8)
  }
  static func isStaticAsset(_ target: String) -> Bool {
    let path = target.components(separatedBy: "?")[0]
    guard path.hasPrefix("/assets/"), path.range(of: #"^/assets/[A-Za-z0-9_./-]+$"#, options: .regularExpression) != nil else { return false }
    return !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
  }
  nonisolated var cachedAssetBytes: Int { lifetime.cachedAssetBytes }
  private func diagnose(_ id: UUID, target: String, phase: MagpieWebDiagnostic.Phase, source: MagpieWebDiagnostic.Source = .none, status: Int? = nil) {
    diagnostics(MagpieWebDiagnostic(requestID: id, generation: generation, route: .classify(target), phase: phase, source: source, status: status))
  }
  private func forwardHTTP(_ request: Request, spa: Bool, id: UUID) async throws -> MagpieProxyHTTPResponse {
    let media = MagpiePersistentMediaCache.webKey(request.target) != nil
    guard request.method == "GET", media || MagpieWebAssetCache.immutablePath(request.target), request.body.isEmpty,
      request.headers["range"] == nil, request.headers["authorization"] == nil,
      request.headers["proxy-authorization"] == nil else {
      let response = try await httpForward(spa ? "/" : request.target, request.method, request.headers, request.body)
      diagnose(id, target: request.target, phase: .upstream, source: .upstream, status: response.status)
      return response
    }
    if !media, let cached = lifetime.asset(request.target) {
      diagnose(id, target: request.target, phase: .cacheHit, source: .memory, status: cached.status)
      return cached
    }
    if !media, let cached = await assetCache.read(namespace: assetNamespace, path: request.target) {
      guard lifetime.isActive else { throw MagpieBridgeError.staleGeneration }
      diagnose(id, target: request.target, phase: .cacheHit, source: .disk, status: cached.status)
      return cached
    }
    let forward = httpForward
    let pending = try lifetime.assetTask(request.target) {
      Task { try await forward(request.target, request.method, request.headers, request.body) }
    }
    do {
      let response = try await pending.task.value
      diagnose(id, target: request.target, phase: .upstream, source: .upstream, status: response.status)
      let cacheable = !media && MagpieWebAssetCache.permits(response)
      lifetime.finishAsset(request.target, id: pending.id, response: cacheable ? response : nil)
      guard lifetime.isActive else { throw MagpieBridgeError.staleGeneration }
      if cacheable { await assetCache.write(namespace: assetNamespace, path: request.target, response: response) }
      guard lifetime.isActive else { throw MagpieBridgeError.staleGeneration }
      return response
    } catch {
      lifetime.finishAsset(request.target, id: pending.id, response: nil)
      throw error
    }
  }
  private func serve(_ connection: NWConnection, id: UUID) async {
    defer { lifetime.remove(id) }
    var buffered = Data()
    var requestID = UUID(), target = ""
    do {
      while lifetime.isActive && !Task.isCancelled {
        target = ""
        let (request, remainder) = try await Self.readRequest(connection, initial: buffered)
        buffered = remainder
        requestID = UUID(); target = request.target
        let clientClose = request.headers["connection", default: ""].lowercased().split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == "close" }
        if let local = try authorize(request) {
          diagnose(requestID, target: target, phase: local.status >= 400 ? .localReject : .localResponse, status: local.status)
          let keepAlive = !clientClose && local.status < 400
          try await reply(local, request: request, keepAlive: keepAlive, to: connection)
          if keepAlive { continue }
          return
        }
        let path = request.target.components(separatedBy: "?")[0]
        if request.headers["upgrade"]?.lowercased() == "websocket" {
          guard path == "/ws" || path == Self.previewSocket else { throw MagpieBridgeError.invalidRequest }
          try await relaySocket(request, initial: remainder, connection: connection, id: id, requestID: requestID); return
        }
        let spa = Self.isSPANavigation(path, method: request.method)
        var response = try await forwardHTTP(request, spa: spa, id: requestID)
        guard lifetime.isActive else { return }
        if spa, response.status == 200, response.headers.first(where: { $0.key.lowercased() == "content-type" })?.value.lowercased().contains("text/html") == true {
          response = MagpieProxyHTTPResponse(status: 200, headers: response.headers, body: Self.stripLegacyShell(response.body))
        }
        let keepAlive = !clientClose && response.status >= 200 && response.status < 400
        try await reply(response, request: request, keepAlive: keepAlive, to: connection)
        if !keepAlive { return }
      }
    } catch {
      let upstreamFailure = [MagpieBridgeError.transportFailed, .redirectRejected, .pinRejected].contains(error as? MagpieBridgeError ?? .invalidRequest)
      if !target.isEmpty || (error as? MagpieBridgeError) != .transportFailed {
        diagnose(requestID, target: target, phase: upstreamFailure ? .upstreamFailure : .localReject, status: upstreamFailure ? nil : 403)
      }
      if lifetime.isActive {
        try? await Self.send(Self.responseBytes(Self.forbidden, method: "GET"), to: connection)
      }
    }
  }
  private func reply(_ response: MagpieProxyHTTPResponse, request: Request, keepAlive: Bool, to connection: NWConnection) async throws {
    try await Self.send(Self.responseBytes(response, method: request.method, target: request.target, keepAlive: keepAlive), to: connection)
  }
  static func responseBytes(_ response: MagpieProxyHTTPResponse, method: String, target: String = "/", keepAlive: Bool = false) -> Data {
    let hasBody = response.status != 204 && response.status != 304
    let reason = [200: "OK", 201: "Created", 204: "No Content", 206: "Partial Content", 302: "Found", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 500: "Internal Server Error"][response.status] ?? "Response"
    let upstreamCacheControl = response.headers.first { $0.key.lowercased() == "cache-control" }?.value
    let cacheControl: String
    let type = response.headers.first { $0.key.lowercased() == "content-type" }?.value.lowercased() ?? ""
    if method == "GET", MagpiePersistentMediaCache.webKey(target) != nil, MagpiePersistentMediaCache.permitsImage(response) {
      cacheControl = "private, max-age=3600"
    } else if response.status != 200 || !["GET", "HEAD"].contains(method) || !isStaticAsset(target)
        || type.contains("html") || type.contains("json") || response.headers.keys.contains(where: { $0.lowercased() == "set-cookie" }) {
      cacheControl = "no-store"
    } else if let upstreamCacheControl,
      upstreamCacheControl.lowercased().contains("no-store") || upstreamCacheControl.lowercased().contains("private") {
      cacheControl = upstreamCacheControl.contains("\r") || upstreamCacheControl.contains("\n") ? "no-store" : upstreamCacheControl
    } else {
      cacheControl = "private, max-age=3600, immutable"
    }
    let connection = keepAlive && response.status >= 200 && response.status < 400 ? "keep-alive" : "close"
    var head = "HTTP/1.1 \(response.status) \(reason)\r\nConnection: \(connection)\r\nCache-Control: \(cacheControl)\r\n"
    for (key, value) in response.headers where !["content-length", "connection", "transfer-encoding", "cache-control", "keep-alive"].contains(key.lowercased()) {
      guard !key.contains("\r"), !key.contains("\n"), !value.contains("\r"), !value.contains("\n") else { continue }
      head += "\(key): \(value)\r\n"
    }
    if hasBody {
      let upstreamLength = response.headers.first(where: { $0.key.lowercased() == "content-length" }).flatMap { Int($0.value) }
      let length = method == "HEAD" ? max(0, upstreamLength ?? response.body.count) : response.body.count
      head += "Content-Length: \(length)\r\n"
    }
    head += "\r\n"
    var bytes = Data(head.utf8)
    if hasBody && method != "HEAD" { bytes.append(response.body) }
    return bytes
  }

  struct Frame: Equatable, Sendable { let fin: Bool; let opcode: UInt8; let payload: Data }
  static func acceptKey(_ key: String) throws -> String {
    guard let decoded = Data(base64Encoded: key), decoded.count == 16 else { throw MagpieBridgeError.invalidRequest }
    return Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
  }
  static func decodeFrame(_ buffer: inout Data) throws -> Frame? {
    let bytes = Array(buffer.prefix(14))
    guard bytes.count >= 2 else { return nil }
    let fin = bytes[0] & 0x80 != 0, opcode = bytes[0] & 0x0f
    guard bytes[0] & 0x70 == 0, [0, 1, 2, 8, 9, 10].contains(opcode), bytes[1] & 0x80 != 0 else { throw MagpieBridgeError.invalidRequest }
    var length = UInt64(bytes[1] & 0x7f), offset = 2
    if length == 126 {
      guard bytes.count >= 4 else { return nil }
      length = UInt64(bytes[2]) << 8 | UInt64(bytes[3]); offset = 4
      guard length >= 126 else { throw MagpieBridgeError.invalidRequest }
    } else if length == 127 {
      guard bytes.count >= 10 else { return nil }
      length = 0
      for byte in bytes[2..<10] { length = (length << 8) | UInt64(byte) }
      offset = 10
      guard length >= 65536 else { throw MagpieBridgeError.invalidRequest }
    }
    guard length <= maximumPayload, opcode < 8 || (fin && length <= 125), opcode != 8 || length != 1 else { throw MagpieBridgeError.invalidRequest }
    guard buffer.count >= offset + 4 + Int(length) else { return nil }
    let mask = Array(bytes[offset..<offset + 4]); offset += 4
    let payload = Data(buffer.dropFirst(offset).prefix(Int(length)).enumerated().map { $0.element ^ mask[$0.offset % 4] })
    buffer.removeFirst(offset + Int(length))
    return Frame(fin: fin, opcode: opcode, payload: payload)
  }
  static func encodeFrame(_ frame: Frame) -> Data {
    var bytes: [UInt8] = [(frame.fin ? 0x80 : 0) | frame.opcode]
    let count = frame.payload.count
    if count < 126 { bytes.append(UInt8(count)) }
    else if count <= 65535 { bytes += [126, UInt8(count >> 8), UInt8(count & 255)] }
    else { bytes.append(127); for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8((UInt64(count) >> shift) & 255)) } }
    var result = Data(bytes); result.append(frame.payload); return result
  }
  struct MessageAssembler: Sendable {
    private var opcode: UInt8?
    private var bytes = Data()
    mutating func accept(_ frame: Frame) throws -> Frame? {
      if frame.opcode >= 8 { return frame }
      if frame.opcode == 0 { guard opcode != nil else { throw MagpieBridgeError.invalidRequest } }
      else { guard opcode == nil else { throw MagpieBridgeError.invalidRequest }; opcode = frame.opcode }
      guard bytes.count + frame.payload.count <= MagpieWebProxyServer.maximumPayload else { throw MagpieBridgeError.invalidRequest }
      bytes.append(frame.payload)
      guard frame.fin else { return nil }
      let result = Frame(fin: true, opcode: opcode!, payload: bytes)
      if result.opcode == 1, String(data: bytes, encoding: .utf8) == nil { throw MagpieBridgeError.invalidRequest }
      opcode = nil; bytes = Data(); return result
    }
  }
  static func previewMessage(_ frame: Frame, permissions: MagpieHostPermissions) throws -> URLSessionWebSocketTask.Message {
    if permissions.readOnly || !permissions.actions {
      guard frame.opcode == 1, frame.payload.count <= 1024,
        let object = try JSONSerialization.jsonObject(with: frame.payload) as? [String: Any],
        let type = object["type"] as? String, ["ack", "pause", "resume", "frameCap"].contains(type) else { throw MagpieBridgeError.permissionDenied }
    }
    if frame.opcode == 2 { return .data(frame.payload) }
    guard frame.opcode == 1, let text = String(data: frame.payload, encoding: .utf8) else { throw MagpieBridgeError.invalidRequest }
    return .string(text)
  }
  private func relaySocket(_ request: Request, initial: Data, connection: NWConnection, id: UUID, requestID: UUID) async throws {
    guard request.method == "GET", request.headers["connection", default: ""].lowercased().split(separator: ",").contains(where: { $0.trimmingCharacters(in: .whitespaces) == "upgrade" }),
      request.headers["sec-websocket-version"] == "13", let key = request.headers["sec-websocket-key"],
      let url = URLComponents(string: request.target),
      !(url.queryItems ?? []).contains(where: { $0.name.range(of: "token|ticket|cookie|authorization|dpop|bearer|secret", options: .caseInsensitive.union(.regularExpression)) != nil }) else { throw MagpieBridgeError.invalidRequest }
    let accept = try Self.acceptKey(key)
    let protocols = request.headers["sec-websocket-protocol", default: ""].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    let socket = try await socketForward(protocols, request.target)
    diagnose(requestID, target: request.target, phase: .upstream, source: .upstream, status: 101)
    guard lifetime.add(socket.task, id: id) else { return }
    var header = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n"
    if let selected = socket.negotiatedProtocol {
      guard protocols.contains(selected) else { throw MagpieBridgeError.transportFailed }
      header += "Sec-WebSocket-Protocol: \(selected)\r\n"
    }
    try await Self.send(Data((header + "\r\n").utf8), to: connection)
    let receiver = Task {
      do {
        while lifetime.isActive && !Task.isCancelled {
          let message = try await socket.task.receive()
          let frame: Frame
          switch message {
          case .string(let text): frame = Frame(fin: true, opcode: 1, payload: Data(text.utf8))
          case .data(let data): frame = Frame(fin: true, opcode: 2, payload: data)
          @unknown default: throw MagpieBridgeError.transportFailed
          }
          guard frame.payload.count <= Self.maximumPayload else { throw MagpieBridgeError.invalidRequest }
          try await Self.send(Self.encodeFrame(frame), to: connection)
        }
      } catch {
        let code = socket.task.closeCode.rawValue
        if url.percentEncodedPath == Self.previewSocket, (4000...4999).contains(code), lifetime.isActive {
          var payload = Data([UInt8(code >> 8), UInt8(code & 255)])
          if let reason = socket.task.closeReason, reason.count <= 123 { payload.append(reason) }
          try? await Self.send(Self.encodeFrame(Frame(fin: true, opcode: 8, payload: payload)), to: connection)
        }
        lifetime.remove(id)
      }
    }
    defer { receiver.cancel(); socket.task.cancel(with: .goingAway, reason: nil) }
    var buffer = initial, assembler = MessageAssembler()
    while lifetime.isActive && !Task.isCancelled {
      guard let decoded = try Self.decodeFrame(&buffer) else {
        buffer.append(try await Self.receive(connection)); continue
      }
      guard let frame = try assembler.accept(decoded) else { continue }
      if frame.opcode == 8 {
        if frame.payload.count >= 2 {
          let code = Int(frame.payload[0]) << 8 | Int(frame.payload[1])
          guard code >= 1000, code < 5000, ![1004, 1005, 1006, 1015].contains(code), String(data: frame.payload.dropFirst(2), encoding: .utf8) != nil else { throw MagpieBridgeError.invalidRequest }
        }
        try await Self.send(Self.encodeFrame(frame), to: connection); return
      }
      if frame.opcode == 9 { try await Self.send(Self.encodeFrame(Frame(fin: true, opcode: 10, payload: frame.payload)), to: connection); continue }
      if frame.opcode == 10 { continue }
      if url.percentEncodedPath == Self.previewSocket {
        try await socket.task.send(Self.previewMessage(frame, permissions: socket.permissions))
        continue
      }
      let filtered = try MagpieNativeSessionAdapter.filterSocketPayload(frame.opcode == 2 ? frame.payload.base64EncodedString() : String(decoding: frame.payload, as: UTF8.self), isBinary: frame.opcode == 2, permissions: socket.permissions)
      for denied in filtered.deniedResponses { try await Self.send(Self.encodeFrame(Frame(fin: true, opcode: 1, payload: Data(denied.utf8))), to: connection) }
      if let forward = filtered.forward {
        try await socket.task.send(frame.opcode == 2 ? .data(forward) : .string(String(decoding: forward, as: UTF8.self)))
      }
    }
  }
}
