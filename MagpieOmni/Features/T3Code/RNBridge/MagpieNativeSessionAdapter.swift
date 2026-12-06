import Foundation
import Security
import T3MobileCore

// The existing policy checks the leaf P-256 SPKI, authority and port. This delegate
// adds WebSocket lifecycle events while retaining the pinned transport's isolation.
final class MagpiePinnedSessionDelegate: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
  let policy: T3PinPolicy
  var opened: @Sendable (URLSessionWebSocketTask) -> Void = { _ in }
  var closed: @Sendable (URLSessionWebSocketTask, Int) -> Void = { _, _ in }
  init(policy: T3PinPolicy) { self.policy = policy }
  func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    let decision = policy.decision(for: challenge)
    completionHandler(decision.0, decision.1)
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    let decision = policy.decision(for: challenge)
    completionHandler(decision.0, decision.1)
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }
  func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
    opened(webSocketTask)
  }
  func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                  didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
    closed(webSocketTask, closeCode.rawValue)
  }
}

actor MagpieNativeSessionAdapter {
  typealias CredentialProvider = @Sendable (String) throws -> PairedHost
  typealias EventSink = @Sendable (String, Data) async -> Void
  typealias SessionFactory = @Sendable (URLSessionConfiguration, MagpiePinnedSessionDelegate) -> URLSession
  private let sessionFactory: SessionFactory
  private let credentials: CredentialProvider
  private let emit: EventSink
  private var generation = 0
  private var state: MagpieHostInitialProps?
  private var selectedHost: PairedHost?
  private var base: URL?
  private var serverClock: (milliseconds: Double, uptime: TimeInterval)?
  private var session: URLSession?
  private var delegate: MagpiePinnedSessionDelegate?
  private var tasks: [String: URLSessionTask] = [:]
  private var cancelledRequests = Set<String>()
  private struct SocketEntry {
    let request: MagpieBridgeWSRequest
    let task: URLSessionWebSocketTask
  }
  private var sockets: [String: SocketEntry] = [:]
  private var pendingSockets: [String: Task<Void, Error>] = [:]
  private var receiveLoops: [String: Task<Void, Never>] = [:]
  private var temporaryFiles = Set<URL>()
  private let temporaryDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("MagpieRN-" + UUID().uuidString, isDirectory: true)

  static func storedCredential(_ id: String) throws -> PairedHost {
    if let host = try T3SecretStore.load().first(where: { $0.host.id == id }) { return host }
    if let host = try T3SecretStore.familyGrants().values.first(where: { $0.host.id == id }) { return host }
    throw MagpieBridgeError.unavailable
  }
  init(credentials: @escaping CredentialProvider = { try storedCredential($0) }, sessionFactory: @escaping SessionFactory = { URLSession(configuration: $0, delegate: $1, delegateQueue: nil) },
     emit: @escaping EventSink = { _, _ in }) {
    self.sessionFactory = sessionFactory
    self.credentials = credentials
    self.emit = emit
  }
  static func configuration() -> URLSessionConfiguration {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.timeoutIntervalForRequest = 30
    config.timeoutIntervalForResource = 120
    config.tlsMinimumSupportedProtocolVersion = .TLSv12
    return config
  }
  static func normalizedBase(_ raw: String) throws -> URL {
    guard var parts = URLComponents(string: raw), parts.scheme == "https",
      parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
      let host = parts.host, !host.isEmpty, canonicalPath(parts.percentEncodedPath) else {
      throw MagpieBridgeError.invalidRequest
    }
    _ = try T3MobileCore.Endpoint("https://" + (host.contains(":") && !host.hasPrefix("[") ? "[" + host + "]" : host)
      + (parts.port.map { ":" + String($0) } ?? ""))
    parts.path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    parts.path = parts.path.isEmpty ? "/" : "/" + parts.path + "/"
    guard let url = parts.url else { throw MagpieBridgeError.invalidRequest }
    return url
  }
  static func canonicalPath(_ path: String) -> Bool {
    guard let decoded = path.removingPercentEncoding,
      !decoded.contains("\\"), !decoded.contains("//"),
      decoded.rangeOfCharacter(from: .controlCharacters) == nil,
      path.range(of: "%2f|%5c|%25", options: [.regularExpression, .caseInsensitive]) == nil else { return false }
    return !decoded.split(separator: "/").contains { $0 == "." || $0 == ".." }
  }
  static func endpointURL(_ base: URL, _ path: String) throws -> URL {
    guard path.hasPrefix("/"), !path.hasPrefix("//"), canonicalPath(path),
      !path.contains("?"), !path.contains("#") else { throw MagpieBridgeError.invalidRequest }
    return base.appendingPathComponent(String(path.dropFirst()))
  }
  func getHostState() -> MagpieHostInitialProps? { state }
  func currentGeneration() -> Int { generation }
  private func cancelCurrent() {
    for task in tasks.values { task.cancel() }
    tasks.removeAll(); cancelledRequests.removeAll()
    for task in pendingSockets.values { task.cancel() }
    pendingSockets.removeAll()
    for entry in sockets.values { entry.task.cancel(with: .goingAway, reason: nil) }
    sockets.removeAll()
    for loop in receiveLoops.values { loop.cancel() }
    receiveLoops.removeAll()
    session?.invalidateAndCancel()
    session = nil; delegate = nil; state = nil; selectedHost = nil; base = nil; serverClock = nil
    for file in temporaryFiles { try? FileManager.default.removeItem(at: file) }
    temporaryFiles.removeAll()
    try? FileManager.default.removeItem(at: temporaryDirectory)
  }
  func deactivate() { generation += 1; cancelCurrent() }
  func activateHost(hostId: String, httpBaseUrl: String, environmentId: String,
                    initialThreadId: String? = nil, bottomTabInset: Double = 0,
                    colorScheme: String? = nil) async throws -> MagpieHostInitialProps {
    generation += 1
    let active = generation
    cancelCurrent()
    do {
      let node = try credentials(hostId)
      let scopedBase = try Self.normalizedBase(httpBaseUrl)
      let authority = scopedBase.scheme! + "://" + scopedBase.host!
        + (scopedBase.port.map { ":" + String($0) } ?? "")
      let endpoint = try T3MobileCore.Endpoint(authority)
      guard node.hosts.contains(where: { (try? T3MobileCore.Endpoint($0)) == endpoint }) else { throw MagpieBridgeError.identityRejected }
      // Keep the same authority/pin identity as T3PinnedTransport; URLSession here
      // additionally owns the generation-scoped upload/download/socket registry.
      let transport = T3PinnedTransport(endpoint, pin: node.fingerprint)
      let pinDelegate = MagpiePinnedSessionDelegate(policy: transport.policy)
      transport.close()
      pinDelegate.opened = { [weak self] socket in Task { await self?.socketOpened(socket, generation: active) } }
      pinDelegate.closed = { [weak self] socket, code in Task { await self?.socketClosed(socket, code: code, generation: active) } }
      delegate = pinDelegate
      session = sessionFactory(Self.configuration(), pinDelegate)
      selectedHost = node; base = scopedBase
      let hello: HelloResponse = try await decode(path: Wire.hello, method: "GET", authenticated: false, generation: active)
      try hello.verify(node.host, pin: node.fingerprint)
      struct Descriptor: Decodable { let environmentId: String; let orchestrationProtocolVersion: Int }
      let descriptor: Descriptor = try await decode(path: "/.well-known/t3/environment", method: "GET", authenticated: false, generation: active)
      guard descriptor.environmentId == environmentId, descriptor.orchestrationProtocolVersion == 2 else { throw MagpieBridgeError.identityRejected }
      let sync: SyncResponse = try await decode(path: Wire.sync, method: "GET", authenticated: true, generation: active)
      try sync.verify(node.host)
      guard sync.ok, sync.upstreamOk, sync.environmentId == environmentId, generation == active else { throw MagpieBridgeError.identityRejected }
      serverClock = (Double(sync.serverTimeMs), ProcessInfo.processInfo.systemUptime)
      let permissions = MagpieHostPermissions(readOnly: !sync.actions, actions: sync.actions, terminal: sync.actions && sync.terminal)
      var ws = URLComponents(url: try Self.endpointURL(scopedBase, "/ws"), resolvingAgainstBaseURL: false)!
      ws.scheme = "wss"
      let props = MagpieHostInitialProps(embeddedMode: "magpie-omni", hostId: hostId, environmentId: environmentId,
        hostLabel: node.host.name, httpBaseUrl: scopedBase.absoluteString, wsUrl: ws.url!.absoluteString,
        generation: active, permissions: permissions, initialThreadId: initialThreadId,
        bottomTabInset: bottomTabInset, colorScheme: colorScheme)
      state = props
      await send("hostStateChanged", props)
      return props
    } catch {
      if generation == active { cancelCurrent() }
      throw MagpieBridgeError.identityRejected
    }
  }
  private func ensure(_ hostId: String, _ expected: Int) throws -> MagpieHostInitialProps {
    guard expected == generation, let state, state.hostId == hostId else { throw MagpieBridgeError.staleGeneration }
    return state
  }
  private func credential() throws -> PairedHost {
    guard let selectedHost else { throw MagpieBridgeError.unavailable }
    let current = try credentials(selectedHost.host.id)
    guard current.host.id == selectedHost.host.id, current.deviceId == selectedHost.deviceId,
      current.fingerprint == selectedHost.fingerprint, Wire.validSecret(current.token) else { throw MagpieBridgeError.identityRejected }
    return current
  }
  private func checkedURL(_ raw: String, websocket: Bool = false) throws -> URL {
    guard let base else { throw MagpieBridgeError.unavailable }
    let trimmedPrefix = base.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let prefix = trimmedPrefix.isEmpty ? "" : "/" + trimmedPrefix
    guard let url = URL(string: raw), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      url.scheme == (websocket ? "wss" : "https"), url.host?.lowercased() == base.host?.lowercased(),
      (url.port ?? 443) == (base.port ?? 443), url.user == nil, url.password == nil, url.fragment == nil,
      Self.canonicalPath(parts.percentEncodedPath),
      prefix.isEmpty || url.path == prefix || url.path.hasPrefix(prefix + "/"),
      !(parts.queryItems ?? []).contains(where: { ["token", "access_token", "cookie", "authorization", "dpop", "bearer"].contains($0.name.lowercased()) })
    else { throw MagpieBridgeError.invalidRequest }
    return url
  }
  private static let allowedHeaders: Set<String> = ["accept", "accept-language", "content-type", "range", "x-t3-orchestration-protocol"]
  private static let replyHeaders: Set<String> = ["content-type", "content-length", "content-range", "content-disposition", "etag", "last-modified", "cache-control", "accept-ranges"]
  private func makeRequest(url: URL, method: String, headers: [String: String]?, body: Data? = nil,
                           authenticated: Bool = true, timeoutMs: Double? = nil) throws -> URLRequest {
    guard ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"].contains(method) else { throw MagpieBridgeError.invalidRequest }
    var request = URLRequest(url: url)
    request.httpMethod = method; request.httpBody = body
    request.timeoutInterval = min(120, max(1, (timeoutMs ?? 30_000) / 1000))
    for (key, value) in headers ?? [:] {
      guard Self.allowedHeaders.contains(key.lowercased()), !value.contains("\r"), !value.contains("\n") else { throw MagpieBridgeError.invalidRequest }
      request.setValue(value, forHTTPHeaderField: key)
    }
    if authenticated { request.setValue("Bearer " + (try credential()).token, forHTTPHeaderField: "Authorization") }
    return request
  }
  private func checkPermission(_ url: URL, method: String, permissions: MagpieHostPermissions) throws {
    guard let base else { throw MagpieBridgeError.unavailable }
    let prefix = base.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let path = String(url.path.dropFirst(prefix.isEmpty ? 0 : prefix.count + 1))
    if path == "/.well-known/t3/environment", method == "GET" { return }
    if path.contains("terminal") && !permissions.terminal { throw MagpieBridgeError.permissionDenied }
    if !["GET", "HEAD"].contains(method), (!permissions.actions || permissions.readOnly),
      !["/api/auth/websocket-ticket/rpc", "/api/auth/websocket-ticket/media", "/api/pull-requests/diff"].contains(path) {
      throw MagpieBridgeError.permissionDenied
    }
    if path.hasPrefix("/mobile/") { throw MagpieBridgeError.permissionDenied }
    if path.hasPrefix("/api/") {
      let allowed = path.range(of: "^/api/(auth/session$|orchestration(/|$)|projects(/|$)|pull-requests/diff$|attachments(/|$)|assets(/|$)|voice/(status|models|cloud/openrouter/models|transcribe|post-process)(/|$))", options: .regularExpression) != nil
      guard allowed else { throw MagpieBridgeError.permissionDenied }
    } else if !path.hasPrefix("/assets/") { throw MagpieBridgeError.permissionDenied }
  }
  static func validateResponse(_ response: URLResponse?, expected: URL) throws -> HTTPURLResponse {
    guard let http = response as? HTTPURLResponse, http.url == expected else { throw MagpieBridgeError.transportFailed }
    guard !(300...399).contains(http.statusCode) else { throw MagpieBridgeError.redirectRejected }
    return http
  }
  private func data(_ request: URLRequest, id: String, generation expected: Int, upload: URL? = nil) async throws -> (Data, HTTPURLResponse) {
    try Task.checkCancellation()
    guard generation == expected, let session, tasks[id] == nil, !cancelledRequests.contains(id) else { throw MagpieBridgeError.staleGeneration }
    defer { if generation == expected { tasks.removeValue(forKey: id) } }
    let pair: (Data, URLResponse) = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let completion: @Sendable (Data?, URLResponse?, Error?) -> Void = { bytes, response, error in
          if error != nil { continuation.resume(throwing: MagpieBridgeError.transportFailed) }
          else if let response { continuation.resume(returning: (bytes ?? Data(), response)) }
          else { continuation.resume(throwing: MagpieBridgeError.transportFailed) }
        }
        let task: URLSessionTask
        if let upload { task = session.uploadTask(with: request, fromFile: upload, completionHandler: completion) }
        else { task = session.dataTask(with: request, completionHandler: completion) }
        tasks[id] = task; task.resume()
      }
    } onCancel: { Task { await self.cancelFetch(id) } }
    guard generation == expected, !cancelledRequests.contains(id) else { throw MagpieBridgeError.staleGeneration }
    return (pair.0, try Self.validateResponse(pair.1, expected: request.url!))
  }
  private func decode<T: Decodable>(path: String, method: String, authenticated: Bool, generation: Int) async throws -> T {
    guard let base else { throw MagpieBridgeError.unavailable }
    let request = try makeRequest(url: Self.endpointURL(base, path), method: method, headers: nil, authenticated: authenticated)
    let result = try await data(request, id: UUID().uuidString, generation: generation)
    guard result.1.statusCode == 200 else { throw MagpieBridgeError.transportFailed }
    do { return try JSONDecoder().decode(T.self, from: result.0) }
    catch { throw MagpieBridgeError.transportFailed }
  }
  func cancelFetch(_ requestId: String) { cancelledRequests.insert(requestId); tasks.removeValue(forKey: requestId)?.cancel() }
  private func response(_ request: MagpieBridgeFetchRequest, _ data: Data, _ http: HTTPURLResponse) -> MagpieBridgeFetchResponse {
    var headers: [String: String] = [:]
    for (key, value) in http.allHeaderFields {
      if let key = key as? String, let value = value as? String, Self.replyHeaders.contains(key.lowercased()) { headers[key.lowercased()] = value }
    }
    return MagpieBridgeFetchResponse(requestId: request.requestId, hostId: request.hostId, generation: request.generation,
      status: http.statusCode, headers: headers, bodyBase64: data.base64EncodedString())
  }
  func fetch(_ input: MagpieBridgeFetchRequest) async throws -> MagpieBridgeFetchResponse {
    let state = try ensure(input.hostId, input.generation)
    let url = try checkedURL(input.url)
    try checkPermission(url, method: input.method, permissions: state.permissions)
    // Ticket material is consumed inside this actor, never returned to JavaScript.
    if url.path.contains("/api/auth/websocket-ticket") { throw MagpieBridgeError.permissionDenied }
    let body: Data?
    if let encoded = input.bodyBase64 {
      guard let bytes = Data(base64Encoded: encoded), bytes.count <= 32 * 1024 * 1024 else { throw MagpieBridgeError.invalidRequest }
      body = bytes
    } else { body = nil }
    let request = try makeRequest(url: url, method: input.method, headers: input.headers, body: body, authenticated: !url.path.hasSuffix("/.well-known/t3/environment"), timeoutMs: input.timeoutMs)
    let result = try await data(request, id: input.requestId, generation: input.generation)
    _ = try ensure(input.hostId, input.generation)
    return response(input, result.0, result.1)
  }
  func uploadFromFile(_ input: MagpieBridgeUploadRequest) async throws -> MagpieBridgeFetchResponse {
    let state = try ensure(input.hostId, input.generation)
    let url = try checkedURL(input.url)
    let method = input.method ?? "POST"
    try checkPermission(url, method: method, permissions: state.permissions)
    guard let file = URL(string: input.fileUri), file.isFileURL else { throw MagpieBridgeError.invalidFile }
    let resolved = file.resolvingSymlinksInPath().standardizedFileURL
    let roots = [FileManager.default.temporaryDirectory, URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents"), URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches")]
    guard roots.contains(where: { resolved.path.hasPrefix($0.resolvingSymlinksInPath().standardizedFileURL.path + "/") }),
      let size = try? resolved.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 128 * 1024 * 1024 else { throw MagpieBridgeError.invalidFile }
    var headers = input.headers ?? [:]
    if let mime = input.mimeType { headers["content-type"] = mime }
    let request = try makeRequest(url: url, method: method, headers: headers)
    let result = try await data(request, id: input.requestId, generation: input.generation, upload: resolved)
    _ = try ensure(input.hostId, input.generation)
    let meta = MagpieBridgeFetchRequest(requestId: input.requestId, hostId: input.hostId, generation: input.generation, url: input.url, method: method)
    return response(meta, result.0, result.1)
  }
  func downloadToTempFile(_ input: MagpieBridgeDownloadRequest) async throws -> MagpieBridgeDownloadResponse {
    let state = try ensure(input.hostId, input.generation)
    let url = try checkedURL(input.url)
    try checkPermission(url, method: "GET", permissions: state.permissions)
    let request = try makeRequest(url: url, method: "GET", headers: input.headers)
    guard let session, tasks[input.requestId] == nil else { throw MagpieBridgeError.invalidRequest }
    try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    let destination = temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { if generation == input.generation { tasks.removeValue(forKey: input.requestId) } }
    let result: (URL, URLResponse) = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let task = session.downloadTask(with: request) { location, response, error in
          guard error == nil, let location, let response else { continuation.resume(throwing: MagpieBridgeError.transportFailed); return }
          do {
            _ = try Self.validateResponse(response, expected: url)
            guard let size = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 128 * 1024 * 1024 else { throw MagpieBridgeError.invalidFile }
            try FileManager.default.moveItem(at: location, to: destination)
            continuation.resume(returning: (destination, response))
          } catch { continuation.resume(throwing: MagpieBridgeError.transportFailed) }
        }
        tasks[input.requestId] = task; task.resume()
      }
    } onCancel: { Task { await self.cancelFetch(input.requestId) } }
    guard input.generation == generation, !cancelledRequests.contains(input.requestId) else { try? FileManager.default.removeItem(at: destination); throw MagpieBridgeError.staleGeneration }
    let http = try Self.validateResponse(result.1, expected: url)
    guard (200...299).contains(http.statusCode) else { try? FileManager.default.removeItem(at: destination); throw MagpieBridgeError.transportFailed }
    temporaryFiles.insert(destination)
    return MagpieBridgeDownloadResponse(requestId: input.requestId, hostId: input.hostId, generation: input.generation,
      fileUri: destination.absoluteString, mimeType: http.mimeType,
      byteLength: (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
  }
  private func send<T: Encodable>(_ event: String, _ value: T) async {
    if let data = try? JSONEncoder().encode(value) { await emit(event, data) }
  }
  func wsOpen(_ input: MagpieBridgeWSRequest) async throws {
    _ = try ensure(input.hostId, input.generation)
    guard sockets[input.socketId] == nil, pendingSockets[input.socketId] == nil else { throw MagpieBridgeError.invalidRequest }
    let work = Task { try await openSocket(input) }
    pendingSockets[input.socketId] = work
    defer { pendingSockets.removeValue(forKey: input.socketId) }
    try await work.value
  }
  private func openSocket(_ input: MagpieBridgeWSRequest) async throws {
    guard let base else { throw MagpieBridgeError.unavailable }
    let supplied = try checkedURL(input.wsUrl, websocket: true)
    let rpc = try Self.endpointURL(base, "/ws")
    let speech = try Self.endpointURL(base, "/ws/voice")
    guard supplied.path == rpc.path || supplied.path == speech.path else { throw MagpieBridgeError.invalidRequest }
    let use = supplied.path == rpc.path ? "rpc" : "media"
    let ticketURL = try Self.endpointURL(base, "/api/auth/websocket-ticket/" + use)
    let ticketRequest = try makeRequest(url: ticketURL, method: "POST", headers: nil)
    let result = try await data(ticketRequest, id: "ws-ticket-" + input.socketId, generation: input.generation)
    struct Ticket: Decodable { let ticket: String; let expiresAt: String }
    guard result.1.statusCode == 200, let ticket = try? JSONDecoder().decode(Ticket.self, from: result.0),
      !ticket.ticket.isEmpty, ticket.ticket.utf8.count <= 4096,
      var parts = URLComponents(url: supplied, resolvingAgainstBaseURL: false) else { throw MagpieBridgeError.transportFailed }
    _ = try ensure(input.hostId, input.generation)
    guard let clock = serverClock else { throw MagpieBridgeError.unavailable }
    let serverNow = clock.milliseconds + (ProcessInfo.processInfo.systemUptime - clock.uptime) * 1000
    try Self.validateSocketTicket(ticket.ticket, expiresAt: ticket.expiresAt, serverTimeMs: serverNow)
    try Task.checkCancellation()
    parts.queryItems = (parts.queryItems ?? []).filter { !["wsTicket", "dpop"].contains($0.name) }
      + [URLQueryItem(name: "wsTicket", value: ticket.ticket)]
    guard let url = parts.url, let session else { throw MagpieBridgeError.unavailable }
    var request = URLRequest(url: url)
    if let protocols = input.protocols, !protocols.isEmpty {
      guard protocols.allSatisfy({ $0.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil }) else { throw MagpieBridgeError.invalidRequest }
      request.setValue(protocols.joined(separator: ", "), forHTTPHeaderField: "Sec-WebSocket-Protocol")
    }
    let task = session.webSocketTask(with: request)
    sockets[input.socketId] = SocketEntry(request: input, task: task)
    task.resume()
    receiveLoops[input.socketId] = Task { await receive(input.socketId, generation: input.generation) }
  }
  private func socketOpened(_ socket: URLSessionWebSocketTask, generation expected: Int) async {
    guard expected == generation, let entry = sockets.values.first(where: { $0.task === socket }) else { return }
    await send("wsOpen", MagpieBridgeSocketEvent(socketId: entry.request.socketId, hostId: entry.request.hostId, generation: expected))
  }
  private func socketClosed(_ socket: URLSessionWebSocketTask, code: Int, generation expected: Int) async {
    guard expected == generation, let entry = sockets.values.first(where: { $0.task === socket }) else { return }
    sockets.removeValue(forKey: entry.request.socketId)
    receiveLoops.removeValue(forKey: entry.request.socketId)?.cancel()
    await send("wsClose", MagpieBridgeSocketClose(socketId: entry.request.socketId, hostId: entry.request.hostId, generation: expected, code: code, reason: nil))
  }
  private func receive(_ id: String, generation expected: Int) async {
    while expected == generation, let entry = sockets[id], !Task.isCancelled {
      do {
        let message = try await entry.task.receive()
        guard expected == generation, sockets[id]?.task === entry.task else { return }
        var event = MagpieBridgeSocketEvent(socketId: id, hostId: entry.request.hostId, generation: expected)
        switch message {
        case .string(let text): event.data = text; event.isBinary = false
        case .data(let bytes): event.data = bytes.base64EncodedString(); event.isBinary = true
        @unknown default: throw MagpieBridgeError.transportFailed
        }
        await send("wsMessage", event)
      } catch {
        guard expected == generation, sockets[id]?.task === entry.task else { return }
        await send("wsError", MagpieBridgeSocketEvent(socketId: id, hostId: entry.request.hostId, generation: expected, code: "transportFailed"))
        wsClose(id, code: 1011); return
      }
    }
  }
  func wsSend(_ id: String, data: String, isBinary: Bool) async throws {
    guard let entry = sockets[id] else { throw MagpieBridgeError.unavailable }
    let state = try ensure(entry.request.hostId, entry.request.generation)
    guard data.utf8.count <= 2 * 1024 * 1024 else { throw MagpieBridgeError.invalidRequest }
    if URL(string: entry.request.wsUrl)?.path.hasSuffix("/ws/voice") == true {
      guard state.permissions.actions && !state.permissions.readOnly else { throw MagpieBridgeError.permissionDenied }
      if !isBinary {
        guard let bytes = data.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
          let kind = object["type"] as? String, ["start", "finish"].contains(kind) else { throw MagpieBridgeError.invalidRequest }
      }
    } else { try Self.checkSocketPayload(data, isBinary: isBinary, permissions: state.permissions) }
    do {
      if isBinary {
        guard let bytes = Data(base64Encoded: data) else { throw MagpieBridgeError.invalidRequest }
        try await entry.task.send(.data(bytes))
      } else { try await entry.task.send(.string(data)) }
    } catch { throw MagpieBridgeError.transportFailed }
    _ = try ensure(entry.request.hostId, entry.request.generation)
  }
  func wsClose(_ id: String, code: Int = 1000) {
    pendingSockets.removeValue(forKey: id)?.cancel()
    cancelFetch("ws-ticket-" + id)
    receiveLoops.removeValue(forKey: id)?.cancel()
    sockets.removeValue(forKey: id)?.task.cancel(with: URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure, reason: nil)
  }
  static func validateSocketTicket(_ ticket: String, expiresAt: String, serverTimeMs: Double) throws {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    guard ticket.range(of: "^[A-Za-z0-9_-]{32}$", options: .regularExpression) != nil,
      let expiry = formatter.date(from: expiresAt) else { throw MagpieBridgeError.transportFailed }
    let lifetime = expiry.timeIntervalSince1970 * 1000 - serverTimeMs
    guard lifetime > 0 && lifetime <= 60_000 else { throw MagpieBridgeError.transportFailed }
  }
  static func checkSocketPayload(_ value: String, isBinary: Bool, permissions: MagpieHostPermissions) throws {
    let bytes = isBinary ? Data(base64Encoded: value) : value.data(using: .utf8)
    guard let bytes, let object = try? JSONSerialization.jsonObject(with: bytes) else { throw MagpieBridgeError.invalidRequest }
    let messages: [[String: Any]]
    if let batch = object as? [[String: Any]], !batch.isEmpty { messages = batch }
    else if let message = object as? [String: Any] { messages = [message] }
    else { throw MagpieBridgeError.invalidRequest }
    for payload in messages {
      if let control = payload["_tag"] as? String, ["Ping", "Ack", "Interrupt", "Eof"].contains(control) { continue }
      guard payload["_tag"] as? String == "Request", let tag = payload["tag"] as? String else { throw MagpieBridgeError.permissionDenied }
      if terminalRPC.contains(tag) {
        guard permissions.actions && !permissions.readOnly && permissions.terminal else { throw MagpieBridgeError.permissionDenied }
      } else if !readRPC.contains(tag) {
        guard permissions.actions && !permissions.readOnly && writeRPC.contains(tag) else { throw MagpieBridgeError.permissionDenied }
      }
    }
  }
  private static let readRPC: Set<String> = [
    "orchestration.getTurnDiff",
    "orchestration.getFullThreadDiff",
    "orchestration.searchThreads",
    "orchestration.searchThread",
    "orchestration.searchThreadStream",
    "orchestration.getArchivedShellSnapshot",
    "orchestration.getThreadFamily",
    "orchestration.getThreadTitles",
    "orchestration.getThreadLinkMetadata",
    "orchestration.getWorktreeThreadIds",
    "orchestration.getOlderSettledThreads",
    "orchestration.getThreadProjection",
    "orchestration.getWorkflowScript",
    "orchestration.getNativeChildWork",
    "orchestration.getTurnItem",
    "orchestration.subscribeShell",
    "orchestration.subscribeThread",
    "orchestration.subscribeCommandOutput",
    "orchestration.subscribePromptSuggestion",
    "server.getConfig",
    "server.getSettings",
    "server.probe",
    "subscribeServerConfig",
    "subscribeServerLifecycle",
    "projects.listEntries",
    "projects.searchEntries",
    "subscribeVcsStatus",
    "subscribeVcsBranch",
    "scheduledTasks.subscribe",
    "server.getNpmRelease",
    "server.getProviderRuntimeModeLimits",
    "server.getStorageCleanupReport",
    "server.getDatabaseStorage",
    "server.getUsageSummary",
    "server.getHostResources",
    "server.getProcessResourceHistory",
    "server.getResourceTelemetryHistory",
    "subscribeResourceTelemetry",
    "workflows.subscribe",
    "workflows.counts",
    "workflows.get",
    "workflows.about",
    "workflows.getDefinition",
    "peerLinks.names",
    "peerLinks.list",
    "pullRequests.list",
    "pullRequests.listStats",
    "pullRequests.filterOptions",
    "pullRequests.summary",
    "pullRequests.routing",
    "pullRequests.routingIdentity",
    "pullRequests.stack",
    "pullRequests.linkedThreads",
    "pullRequests.detail",
    "pullRequests.preview",
    "pullRequests.checks",
    "pullRequests.activity",
    "pullRequests.reviewGuide",
    "pullRequests.threadComments",
    "pullRequests.diffFileContents",
    "pullRequests.filesViewed",
    "pullRequests.changeBreakdown",
    "pullRequests.subscribeRefreshes",
    "pullRequests.subscribeLinkedThreadRefreshes",
    "pullRequests.reviewerCandidates",
    "pullRequests.labelCandidates",
    "issues.list",
    "issues.detail",
    "issues.comments",
    "issues.templates",
    "issues.candidates",
    "issues.linkedThreads",
    "issueTrackers.list",
  ]
  private static let writeRPC: Set<String> = [
    "scheduledTasks.upsert",
    "scheduledTasks.setEnabled",
    "scheduledTasks.delete",
    "scheduledTasks.runNow",
    "orchestration.dispatchCommand",
    "orchestration.launchThread",
    "orchestration.forceStopThread",
    "orchestration.stopWorkflow",
    "assets.createUrl",
    "assets.persistChatAttachments",
    "attachments.createUploadUrl",
    "attachments.delete",
    "projects.ensureScratch",
    "projects.createNew",
    "projects.createFromThread",
    "projects.mutate",
  ]
  private static let terminalRPC: Set<String> = [
    "terminal.open",
    "terminal.attach",
    "terminal.observe",
    "terminal.write",
    "terminal.resize",
    "terminal.clear",
    "terminal.close",
    "subscribeTerminalMetadata",
  ]
}
