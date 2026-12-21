import Foundation
import OSLog
import Security
import T3MobileCore

// The existing policy checks the leaf P-256 SPKI, authority and port. This delegate
// adds WebSocket lifecycle events while retaining the pinned transport's isolation.
final class MagpiePinnedSessionDelegate: NSObject, URLSessionWebSocketDelegate, URLSessionDataDelegate, URLSessionDownloadDelegate, @unchecked Sendable {
  let policy: T3PinPolicy
  private let workerLock = NSLock()
  private var proxyOpenings: [ObjectIdentifier: AsyncStream<String?>.Continuation] = [:]
  func openProxySocket(_ task: URLSessionWebSocketTask) async throws -> String? {
    let id = ObjectIdentifier(task)
    let (events, continuation) = AsyncStream<String?>.makeStream(bufferingPolicy: .bufferingNewest(1))
    workerLock.withLock { proxyOpenings[id] = continuation }
    let timeout = Task {
      try await Task.sleep(for: .seconds(10))
      continuation.finish()
    }
    defer {
      timeout.cancel()
      workerLock.withLock { proxyOpenings.removeValue(forKey: id) }?.finish()
    }
    try Task.checkCancellation()
    task.resume()
    for await negotiated in events {
      try Task.checkCancellation()
      return negotiated
    }
    throw MagpieBridgeError.transportFailed
  }
  private var rejectedTrust = false
  var trustFailed: Bool { workerLock.withLock { rejectedTrust } }
  private var workers: [ObjectIdentifier: FileTransferWorker] = [:]
  fileprivate func register(_ worker: FileTransferWorker, for task: URLSessionTask) {
    workerLock.withLock { workers[ObjectIdentifier(task)] = worker }
  }
  private func worker(_ task: URLSessionTask) -> FileTransferWorker? {
    workerLock.withLock { workers[ObjectIdentifier(task)] }
  }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                  completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
    completionHandler(worker(dataTask)?.receive(response) ?? .allow)
  }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    worker(dataTask)?.receive(data, task: dataTask)
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                  totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
    worker(task)?.sent(bytesSent)
  }
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                  totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
    worker(downloadTask)?.wrote(bytesWritten, total: totalBytesExpectedToWrite)
  }
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    worker(downloadTask)?.downloaded(downloadTask, location: location)
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    if task is URLSessionWebSocketTask {
      workerLock.withLock { proxyOpenings.removeValue(forKey: ObjectIdentifier(task)) }?.finish()
    }
    let completed = workerLock.withLock { workers.removeValue(forKey: ObjectIdentifier(task)) }
    completed?.complete(task, error: error)
  }
  var opened: @Sendable (URLSessionWebSocketTask) -> Void = { _ in }
  var closed: @Sendable (URLSessionWebSocketTask, Int) -> Void = { _, _ in }
  init(policy: T3PinPolicy) { self.policy = policy }
  func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    let decision = policy.decision(for: challenge)
    if decision.0 == .cancelAuthenticationChallenge { workerLock.withLock { rejectedTrust = true } }
    completionHandler(decision.0, decision.1)
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    let decision = policy.decision(for: challenge)
    if decision.0 == .cancelAuthenticationChallenge { workerLock.withLock { rejectedTrust = true } }
    completionHandler(decision.0, decision.1)
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }
  func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol negotiated: String?) {
    workerLock.withLock { proxyOpenings[ObjectIdentifier(webSocketTask)] }?.yield(negotiated)
    opened(webSocketTask)
  }
  func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                  didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
    closed(webSocketTask, closeCode.rawValue)
  }
}

private final class TransferMeter: @unchecked Sendable {
  typealias Report = @Sendable (Int64, Int64, Double) -> Void
  private let lock = NSLock()
  private let report: Report
  private var bytes: Int64 = 0
  private var lastBytes: Int64 = 0
  private var lastTime = ProcessInfo.processInfo.systemUptime
  private var rate: Double = 0

  init(report: @escaping Report) { self.report = report }

  func add(_ count: Int64, total: Int64) {
    lock.withLock {
      bytes += count
      let now = ProcessInfo.processInfo.systemUptime
      let elapsed = now - lastTime
      guard elapsed >= 0.1, total <= 0 || bytes < total else { return }
      rate = Double(bytes - lastBytes) / elapsed
      lastBytes = bytes
      lastTime = now
      report(bytes, max(0, total), rate)
    }
  }

  func restart() {
    lock.withLock {
      bytes = 0; lastBytes = 0; rate = 0; lastTime = ProcessInfo.processInfo.systemUptime
    }
  }

  func finish(_ size: Int64) -> Double {
    lock.withLock {
      let elapsed = ProcessInfo.processInfo.systemUptime - lastTime
      return elapsed > 0 && size > lastBytes ? Double(size - lastBytes) / elapsed : rate
    }
  }
}

private final class FileTransferWorker: @unchecked Sendable {
  enum Mode {
    case range(URL, Range<Int64>, HTTPURLResponse, Int64)
    case download(URL)
    case upload(Int64)
  }
  typealias Result = (Data, HTTPURLResponse)
  private let mode: Mode
  private let pin: MagpiePinnedSessionDelegate
  private let meter: TransferMeter
  private let expected: URL
  private var continuation: CheckedContinuation<Result, Error>?
  private var handle: FileHandle?
  private var written: Int64 = 0
  private var body = Data()
  private var failure: Error?
  private var moved = false
  private let startLock = NSLock()
  private var started = false
  private var cancelled = false

  init(_ mode: Mode, expected: URL, pin: MagpiePinnedSessionDelegate, meter: TransferMeter) {
    self.mode = mode; self.expected = expected; self.pin = pin; self.meter = meter
  }

  func run(_ task: URLSessionTask) async throws -> Result {
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        startLock.withLock {
          if cancelled {
            task.cancel()
            continuation.resume(throwing: CancellationError())
            return
          }
          self.continuation = continuation
          pin.register(self, for: task)
          started = true
          task.resume()
        }
      }
    } onCancel: {
      self.startLock.withLock {
        self.cancelled = true
        if self.started { task.cancel() }
      }
    }
  }

  func receive(_ response: URLResponse) -> URLSession.ResponseDisposition {
    do {
      let http = try MagpieNativeSessionAdapter.validateResponse(response, expected: expected)
      if case let .range(destination, part, head, length) = mode {
        let count = part.upperBound - part.lowerBound
        let range = "bytes \(part.lowerBound)-\(part.upperBound - 1)/\(length)"
        guard http.statusCode == 206, http.value(forHTTPHeaderField: "Content-Range") == range,
          http.expectedContentLength < 0 || http.expectedContentLength == count,
          (http.value(forHTTPHeaderField: "Content-Encoding") ?? "identity").lowercased() == "identity"
        else { throw MagpieBridgeError.transportFailed }
        for field in ["ETag", "Last-Modified"] {
          if let value = head.value(forHTTPHeaderField: field), http.value(forHTTPHeaderField: field) != value {
            throw MagpieBridgeError.transportFailed
          }
        }
        let file = try FileHandle(forWritingTo: destination)
        handle = file
        try file.seek(toOffset: UInt64(part.lowerBound))
      }
      return .allow
    } catch { failure = error; return .cancel }
  }

  func receive(_ data: Data, task: URLSessionDataTask) {
    do {
      switch mode {
      case let .range(_, part, _, length):
        guard let handle, Int64(data.count) <= part.upperBound - part.lowerBound - written else {
          throw MagpieBridgeError.transportFailed
        }
        try handle.write(contentsOf: data)
        written += Int64(data.count)
        meter.add(Int64(data.count), total: length)
      case .upload:
        guard body.count + data.count <= 1024 * 1024 else { throw MagpieBridgeError.transportFailed }
        body.append(data)
      case .download: throw MagpieBridgeError.transportFailed
      }
    } catch { failure = error; task.cancel() }
  }

  func sent(_ bytesSent: Int64) {
    if case let .upload(size) = mode { meter.add(bytesSent, total: size) }
  }

  func wrote(_ bytesWritten: Int64, total: Int64) {
    meter.add(bytesWritten, total: total)
  }

  func downloaded(_ downloadTask: URLSessionDownloadTask, location: URL) {
    do {
      let http = try MagpieNativeSessionAdapter.validateResponse(downloadTask.response, expected: expected)
      guard case let .download(destination) = mode, (200...299).contains(http.statusCode),
        http.statusCode != 206 || downloadTask.originalRequest?.value(forHTTPHeaderField: "Range") != nil,
        let size = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize,
        http.expectedContentLength < 0 || Int64(size) == http.expectedContentLength
      else { throw MagpieBridgeError.transportFailed }
      try FileManager.default.moveItem(at: location, to: destination)
      moved = true
    } catch { failure = error }
  }

  func complete(_ task: URLSessionTask, error: Error?) {
    defer { continuation = nil }
    do {
      try handle?.close()
      if let error = failure ?? error { throw error }
      let http = try MagpieNativeSessionAdapter.validateResponse(task.response, expected: expected)
      switch mode {
      case let .range(_, part, _, _):
        guard written == part.upperBound - part.lowerBound else { throw MagpieBridgeError.transportFailed }
      case .download: guard moved else { throw MagpieBridgeError.transportFailed }
      case .upload: break
      }
      continuation?.resume(returning: (body, http))
    } catch { continuation?.resume(throwing: error) }
  }
}

actor MagpieNativeSessionAdapter {
  private static let bridgeLog = Logger(subsystem: "app.magpieomni.remote", category: "t3bridge")
  typealias CredentialProvider = @Sendable (String) throws -> PairedHost
  typealias EventSink = @Sendable (String, Data) async -> Void
  typealias DirectEventSink = @Sendable (String, any MagpieBridgeEventPayload) async -> Void
  typealias SessionFactory = @Sendable (URLSessionConfiguration, MagpiePinnedSessionDelegate) -> URLSession
  private let sessionFactory: SessionFactory
  private let credentials: CredentialProvider
  private let emit: EventSink
  private let directEmit: DirectEventSink?
  private var webProxy: MagpieWebProxyServer?
  private var previewProxy: MagpieWebProxyServer?
  private var detailsCycle = 0
  private var generation = 1
  private var state: MagpieHostInitialProps?
  private var selectedHost: PairedHost?
  private var base: URL?
  private var previousEndpoints = Set<T3MobileCore.Endpoint>()
  private struct Descriptor: Decodable, Sendable { let environmentId: String; let orchestrationProtocolVersion: Int; let label: String? }
  struct Activation: Sendable {
    let state: MagpieHostInitialProps
    let probe: Probe
    let sync: SyncResponse
  }
  struct ServerClock: Sendable {
    let serverTimeMs: Int64
    let sampledAt: ContinuousClock.Instant

    func milliseconds(at instant: ContinuousClock.Instant) -> Double {
      let elapsed = sampledAt.duration(to: instant).components
      return Double(serverTimeMs) + Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
    }
  }
  private var serverClock: ServerClock?
  private var session: URLSession?
  private var transferSession: URLSession?
  private struct PendingTransfer: Sendable {
    let cancel: @Sendable () -> Void
    let wait: @Sendable () async -> Void
  }
  private var transfers: [String: PendingTransfer] = [:]
  private let mediaCache: MagpiePersistentMediaCache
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
  private(set) var temporaryDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("MagpieRN-" + UUID().uuidString, isDirectory: true)

  static func storedCredential(_ id: String) throws -> PairedHost {
    if let host = try T3SecretStore.load().first(where: { $0.host.id == id }) { return host }
    if let host = try T3SecretStore.familyGrants().values.first(where: { $0.host.id == id }) { return host }
    throw MagpieBridgeError.unavailable
  }
  init(credentials: @escaping CredentialProvider = { try storedCredential($0) }, sessionFactory: @escaping SessionFactory = { URLSession(configuration: $0, delegate: $1, delegateQueue: nil) },
     mediaCache: MagpiePersistentMediaCache = .shared, initialGeneration: Int = 1,
     directEmit: DirectEventSink? = nil, emit: @escaping EventSink = { _, _ in }) {
    generation = initialGeneration
    self.mediaCache = mediaCache
    self.sessionFactory = sessionFactory
    self.credentials = credentials
    self.emit = emit
    self.directEmit = directEmit
  }
  static func configuration() -> URLSessionConfiguration {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.httpMaximumConnectionsPerHost = 24
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.timeoutIntervalForRequest = 30
    config.timeoutIntervalForResource = 120
    config.tlsMinimumSupportedProtocolVersion = .TLSv12
    return config
  }
  static func transferConfiguration() -> URLSessionConfiguration {
    let config = configuration()
    config.timeoutIntervalForRequest = 60
    config.timeoutIntervalForResource = 86_400
    config.networkServiceType = .responsiveData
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
  private static func auditedThreadSegment(_ path: String, websocket: Bool) -> String? {
    guard !websocket,
      let route = path.range(of: "^/api/orchestration/threads/[^/]+(?:/(?:transcript|bounded|history))?$", options: .regularExpression)
    else { return nil }
    return String(path[route].dropFirst("/api/orchestration/threads/".count).split(separator: "/")[0])
  }
  static func canonicalRequestPath(_ path: String, websocket: Bool = false) -> Bool {
    if !websocket, path.hasPrefix("/api/assets/"),
      path.range(of: #"^/api/assets/(?:[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)?/)?[A-Za-z](?:%3[aA]|:)%(?:5[cC]|2[fF])[^/]+$"#, options: .regularExpression) != nil {
      guard path.range(of: "%25|%2e", options: [.regularExpression, .caseInsensitive]) == nil,
        let encoded = path.split(separator: "/").last, let drivePath = String(encoded).removingPercentEncoding else { return false }
      return String(drivePath.dropFirst(3)).components(separatedBy: CharacterSet(charactersIn: "/\\")).allSatisfy { segment in
        !segment.isEmpty && !segment.hasSuffix(".") && !segment.hasSuffix(" ")
          && segment.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: ":?#"))) == nil
      }
    }
    guard let segment = auditedThreadSegment(path, websocket: websocket) else { return canonicalPath(path) }
    guard segment.range(of: "%(?:2f|5c|00|2e)|%25(?:2f|5c|00|2e|25)", options: [.regularExpression, .caseInsensitive]) == nil,
      let decoded = segment.removingPercentEncoding, !decoded.isEmpty, decoded != ".", decoded != "..",
      decoded.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\?#")) == nil,
      !decoded.unicodeScalars.contains(where: { $0.value <= 0x1f || $0.value == 0x7f })
    else { return false }
    if decoded.contains("%") {
      guard decoded.range(of: "%(?![0-9A-Fa-f]{2})", options: .regularExpression) == nil,
        decoded.removingPercentEncoding != nil else { return false }
      let bytes = Array(decoded.utf8)
      for index in bytes.indices where bytes[index] == 0x25 {
        guard index + 2 < bytes.count,
          let byte = UInt8(String(decoding: bytes[(index + 1)...(index + 2)], as: UTF8.self), radix: 16),
          byte > 0x1f, byte != 0x7f, ![0x2f, 0x5c, 0x2e, 0x3f, 0x23, 0x25].contains(byte)
        else { return false }
      }
    }
    return true
  }
  static func endpointURL(_ base: URL, _ path: String) throws -> URL {
    guard path.hasPrefix("/"), !path.hasPrefix("//"), canonicalPath(path),
      !path.contains("?"), !path.contains("#") else { throw MagpieBridgeError.invalidRequest }
    return base.appendingPathComponent(String(path.dropFirst()))
  }
  func getHostState() -> MagpieHostInitialProps? { state }
  func currentGeneration() -> Int { generation }
  private func cancelCurrent() async {
    webProxy?.stop(); webProxy = nil
    previewProxy?.stop(); previewProxy = nil
    for task in tasks.values { task.cancel() }
    for task in transfers.values { task.cancel() }
    transfers.removeAll()
    transferSession?.invalidateAndCancel(); transferSession = nil
    tasks.removeAll(); cancelledRequests.removeAll()
    for task in pendingSockets.values { task.cancel() }
    pendingSockets.removeAll()
    for entry in sockets.values { entry.task.cancel(with: .goingAway, reason: nil) }
    sockets.removeAll()
    for loop in receiveLoops.values { loop.cancel() }
    receiveLoops.removeAll()
    session?.invalidateAndCancel()
    previousEndpoints.removeAll()
    session = nil; delegate = nil; state = nil; selectedHost = nil; base = nil; serverClock = nil
    let retired = temporaryDirectory
    temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("MagpieRN-" + UUID().uuidString, isDirectory: true)
    await Self.removePartialDownload(retired)
  }
  func deactivate() async { generation += 1; await cancelCurrent() }
  private func pinnedDelegate(_ endpoint: T3MobileCore.Endpoint, node: PairedHost) -> MagpiePinnedSessionDelegate {
    let active = generation
    let pinDelegate = MagpiePinnedSessionDelegate(policy: T3PinPolicy(endpoint: endpoint, fingerprint: node.fingerprint))
    pinDelegate.opened = { [weak self] socket in Task { await self?.socketOpened(socket, generation: active) } }
    pinDelegate.closed = { [weak self] socket, code in Task { await self?.socketClosed(socket, code: code, generation: active) } }
    return pinDelegate
  }
  func updateEndpoint(_ endpoint: T3MobileCore.Endpoint, sync: SyncResponse, current: MagpieHostInitialProps) async throws -> MagpieHostInitialProps {
    guard state == current, let oldEndpoint = delegate?.policy.endpoint, let base else { throw MagpieBridgeError.staleGeneration }
    let node = try credential()
    try sync.verify(node.host)
    let permissions = MagpieHostPermissions(readOnly: !sync.actions, actions: sync.actions, terminal: sync.actions && sync.terminal)
    guard sync.ok, sync.upstreamOk, sync.environmentId == current.environmentId, permissions == current.permissions,
      node.token == selectedHost?.token, node.hosts.contains(where: { (try? T3MobileCore.Endpoint($0)) == endpoint }),
      selectedHost?.hosts.contains(where: { (try? T3MobileCore.Endpoint($0)) == endpoint }) == true
    else { throw MagpieBridgeError.identityRejected }
    if oldEndpoint == endpoint { return current }
    let scopedBase = try Self.normalizedBase(endpoint.origin.absoluteString + base.path)
    let pinDelegate = pinnedDelegate(endpoint, node: node)
    let candidate = sessionFactory(Self.configuration(), pinDelegate)
    var installed = false
    defer { if !installed { candidate.invalidateAndCancel() } }
    let url = try Self.endpointURL(scopedBase, "/.well-known/t3/environment")
    let request = try makeRequest(url: url, method: "GET", headers: nil, authenticated: false, timeoutMs: 5_000)
    let (bytes, response) = try await candidate.data(for: request)
    let http = try Self.validateResponse(response, expected: url)
    guard http.statusCode == 200 else { throw T3LinkError.status(http.statusCode) }
    let descriptor = try JSONDecoder().decode(Descriptor.self, from: bytes)
    try Task.checkCancellation()
    guard state == current, try credential() == node else { throw MagpieBridgeError.staleGeneration }
    guard descriptor.environmentId == current.environmentId, descriptor.orchestrationProtocolVersion == 2 else {
      throw MagpieBridgeError.identityRejected
    }
    var socketURL = URLComponents(url: try Self.endpointURL(scopedBase, "/ws"), resolvingAgainstBaseURL: false)!
    socketURL.scheme = "wss"
    let next = MagpieHostInitialProps(embeddedMode: current.embeddedMode, hostId: current.hostId,
      environmentId: current.environmentId, hostLabel: current.hostLabel, httpBaseUrl: scopedBase.absoluteString,
      wsUrl: socketURL.url!.absoluteString, generation: current.generation, permissions: permissions,
      initialThreadId: current.initialThreadId, bottomTabInset: current.bottomTabInset, colorScheme: current.colorScheme)
    let closing = Array(sockets.values)
    sockets.removeAll()
    for entry in closing {
      receiveLoops.removeValue(forKey: entry.request.socketId)?.cancel()
      entry.task.cancel(with: .goingAway, reason: nil)
    }
    session?.getAllTasks { tasks in
      for case let socket as URLSessionWebSocketTask in tasks { socket.cancel(with: .goingAway, reason: nil) }
    }
    session?.finishTasksAndInvalidate()
    if let retiring = transferSession {
      let pending = Array(transfers.values)
      Task {
        for work in pending { await work.wait() }
        retiring.finishTasksAndInvalidate()
      }
    }
    previousEndpoints.insert(oldEndpoint)
    delegate = pinDelegate
    session = candidate
    transferSession = nil
    installed = true
    self.base = scopedBase
    serverClock = ServerClock(serverTimeMs: sync.serverTimeMs, sampledAt: .now)
    state = next
    for entry in closing {
      await send("wsClose", MagpieBridgeSocketClose(socketId: entry.request.socketId, hostId: current.hostId,
        generation: current.generation, code: 1001, reason: nil))
    }
    return next
  }
  func activateHost(hostId: String, httpBaseUrl: String, environmentId: String,
                    initialThreadId: String? = nil, bottomTabInset: Double = 0,
                    colorScheme: String? = nil) async throws -> MagpieHostInitialProps {
    try await activateVerifiedHost(hostId: hostId, httpBaseUrl: httpBaseUrl, expectedEnvironment: environmentId,
      initialThreadId: initialThreadId, bottomTabInset: bottomTabInset, colorScheme: colorScheme).state
  }
  func activateVerifiedHost(hostId: String, httpBaseUrl: String, expectedEnvironment: String?,
      initialThreadId: String?, bottomTabInset: Double, colorScheme: String?,
      startupNode: PairedHost? = nil, savedRoute: String? = nil) async throws -> Activation {
    generation += 1
    let active = generation
    await cancelCurrent()
    guard generation == active else { throw MagpieBridgeError.staleGeneration }
    do {
      let node = try credentials(hostId)
      guard node.host.id == hostId, startupNode == nil || startupNode == node else { throw MagpieBridgeError.identityRejected }
      let scopedBase = try Self.normalizedBase(httpBaseUrl)
      let authority = scopedBase.scheme! + "://" + scopedBase.host!
        + (scopedBase.port.map { ":" + String($0) } ?? "")
      let endpoint = try T3MobileCore.Endpoint(authority)
      guard node.hosts.contains(where: { (try? T3MobileCore.Endpoint($0)) == endpoint }) else { throw MagpieBridgeError.identityRejected }
      let pinDelegate = pinnedDelegate(endpoint, node: node)
      delegate = pinDelegate
      session = sessionFactory(Self.configuration(), pinDelegate)
      selectedHost = node; base = scopedBase
      let start = ProcessInfo.processInfo.systemUptime
      let timeout = startupNode != nil && node.hosts.count > 1 ? 1_500.0 : 5_000.0
      async let helloRequest: HelloResponse = decode(path: Wire.hello, method: "GET", authenticated: false, generation: active, timeoutMs: timeout)
      async let descriptorRequest: Descriptor = decode(path: "/.well-known/t3/environment", method: "GET", authenticated: false, generation: active, timeoutMs: timeout)
      async let syncRequest: SyncResponse = decode(path: Wire.sync, method: "GET", authenticated: true, generation: active, timeoutMs: timeout)
      let (sync, hello, descriptor) = try await (syncRequest, helloRequest, descriptorRequest)
      try Task.checkCancellation()
      try hello.verify(node.host, pin: node.fingerprint)
      try sync.verify(node.host)
      let environmentId = expectedEnvironment ?? sync.environmentId
      guard descriptor.environmentId == environmentId, descriptor.orchestrationProtocolVersion == 2 else { throw MagpieBridgeError.identityRejected }
      guard sync.ok, !environmentId.isEmpty, sync.environmentId == environmentId, generation == active,
        try credential() == node else { throw MagpieBridgeError.identityRejected }
      guard sync.upstreamOk else { throw MagpieBridgeError.unavailable }
      let verified = ProcessInfo.processInfo.systemUptime
      serverClock = ServerClock(serverTimeMs: sync.serverTimeMs, sampledAt: .now)
      let probe = Probe(endpoint: endpoint, latencyMs: Int((verified - start) * 1000), upstreamOk: sync.upstreamOk)
      let permissions = MagpieHostPermissions(readOnly: !sync.actions, actions: sync.actions, terminal: sync.actions && sync.terminal)
      var ws = URLComponents(url: try Self.endpointURL(scopedBase, "/ws"), resolvingAgainstBaseURL: false)!
      ws.scheme = "wss"
      let props = MagpieHostInitialProps(embeddedMode: "magpie-omni", hostId: hostId, environmentId: environmentId,
        hostLabel: Self.hostLabel(node.host.name, reported: descriptor.label, fallback: environmentId),
        httpBaseUrl: scopedBase.absoluteString, wsUrl: ws.url!.absoluteString,
        generation: active, permissions: permissions,
        initialThreadId: savedRoute.flatMap { Wire.threadID($0, environment: environmentId) } ?? initialThreadId,
        bottomTabInset: bottomTabInset, colorScheme: colorScheme)
      state = props
      await send("hostStateChanged", props)
      return Activation(state: props, probe: probe, sync: sync)
    } catch {
      guard generation == active else { throw MagpieBridgeError.staleGeneration }
      let rejected = delegate?.trustFailed == true
      await cancelCurrent()
      guard generation == active else { throw MagpieBridgeError.staleGeneration }
      if Task.isCancelled { throw MagpieBridgeError.cancelled }
      if rejected { throw MagpieBridgeError.identityRejected }
      if let failure = error as? MagpieBridgeError, [.transportFailed, .unavailable, .permissionDenied].contains(failure) { throw failure }
      if T3Health.failure(error).lost { throw MagpieBridgeError.transportFailed }
      throw MagpieBridgeError.identityRejected
    }
  }
  static func hostLabel(_ name: String, reported: String?, fallback: String) -> String {
    for value in [name, reported ?? ""] {
      let label = value.trimmingCharacters(in: .whitespacesAndNewlines)
      if !label.isEmpty, label.lowercased() != "t3 code" { return label }
    }
    return fallback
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
  func magpieConfiguration(for node: PairedHost, current: MagpieHostInitialProps) async throws -> MagpieHostConfiguration? {
    guard state == current, current.hostId == node.host.id, try credential() == node,
          let serverClock, serverClock.sampledAt.duration(to: .now) < .seconds(3) else {
      return try await MagpieHostSync.fetchPinned(node)
    }
    guard current.permissions.actions else { return nil }
    do {
      let config: MagpieHostConfiguration = try await decode(path: "/mobile/v1/magpie", method: "GET",
        authenticated: true, generation: current.generation)
      guard state == current, try credential() == node else { throw MagpieBridgeError.staleGeneration }
      return config
    } catch T3LinkError.status(404) { return nil }
  }
  static func relativeEncodedPath(_ path: String, base: URL) throws -> String {
    guard let prefix = URLComponents(url: base, resolvingAgainstBaseURL: false)?.percentEncodedPath else {
      throw MagpieBridgeError.invalidRequest
    }
    let encodedPrefix = prefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let encodedBoundary = encodedPrefix.isEmpty ? "" : "/" + encodedPrefix
    guard encodedBoundary.isEmpty || path == encodedBoundary || path.hasPrefix(encodedBoundary + "/")
    else { throw MagpieBridgeError.invalidRequest }
    return String(path.dropFirst(encodedBoundary.count))
  }
  private func checkedURL(_ raw: String, websocket: Bool = false) throws -> URL {
    guard let base else { throw MagpieBridgeError.unavailable }
    let trimmedPrefix = base.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let prefix = trimmedPrefix.isEmpty ? "" : "/" + trimmedPrefix
    guard let url = URL(string: raw), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      url.scheme == (websocket ? "wss" : "https"), url.user == nil, url.password == nil, url.fragment == nil,
      prefix.isEmpty || url.path == prefix || url.path.hasPrefix(prefix + "/"),
      !(parts.queryItems ?? []).contains(where: { ["token", "access_token", "cookie", "authorization", "dpop", "bearer"].contains($0.name.lowercased()) })
    else { throw MagpieBridgeError.invalidRequest }
    let relativePath = try Self.relativeEncodedPath(parts.percentEncodedPath, base: base)
    let validPath = relativePath.hasPrefix("/api/assets/") || Self.auditedThreadSegment(relativePath, websocket: websocket) != nil
      ? Self.canonicalRequestPath(relativePath, websocket: websocket)
      : Self.canonicalPath(parts.percentEncodedPath)
    guard validPath else { throw MagpieBridgeError.invalidRequest }
    if url.host?.lowercased() == base.host?.lowercased(), (url.port ?? 443) == (base.port ?? 443) { return url }
    guard previousEndpoints.contains(where: {
      $0.origin.host?.lowercased() == url.host?.lowercased() && ($0.origin.port ?? 443) == (url.port ?? 443)
    }) else { throw MagpieBridgeError.invalidRequest }
    parts.host = base.host
    parts.port = base.port
    guard let routed = parts.url else { throw MagpieBridgeError.invalidRequest }
    return routed
  }
  private static let allowedHeaders: Set<String> = ["accept", "accept-language", "content-type", "range", "if-range", "if-none-match", "if-modified-since", "x-t3-orchestration-protocol"]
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
    let media = ["/api/assets/", "/api/attachments/", "/attachments/", "/assets/"].contains(where: path.hasPrefix)
    if !media && path.contains("terminal") && !permissions.terminal { throw MagpieBridgeError.permissionDenied }
    if media, !["GET", "HEAD"].contains(method), url.absoluteString.components(separatedBy: "?")[0]
      .range(of: "%5c|%2f", options: [.regularExpression, .caseInsensitive]) != nil { throw MagpieBridgeError.permissionDenied }
    if !["GET", "HEAD"].contains(method), (!permissions.actions || permissions.readOnly),
      !["/api/auth/websocket-ticket/rpc", "/api/auth/websocket-ticket/media", "/api/pull-requests/diff"].contains(path) {
      throw MagpieBridgeError.permissionDenied
    }
    if path.hasPrefix("/mobile/") { throw MagpieBridgeError.permissionDenied }
    if path == "/api/preview-stream" || path.hasPrefix("/api/preview-stream/") {
      guard ["GET", "HEAD"].contains(method) || (method == "POST" && ["/api/preview-stream", "/api/preview-stream/upload"].contains(path)) else { throw MagpieBridgeError.permissionDenied }
      return
    }
    if path.hasPrefix("/api/") {
      let allowed = path.range(of: "^/api/(auth/session$|orchestration(/|$)|projects(/|$)|pull-requests/diff$|attachments(/|$)|assets(/|$)|voice/(status|models|cloud/openrouter/models|transcribe|post-process)(/|$))", options: .regularExpression) != nil
      guard allowed else { throw MagpieBridgeError.permissionDenied }
    } else if !path.hasPrefix("/assets/") && !(path.hasPrefix("/attachments/") && ["GET", "HEAD"].contains(method)) {
      throw MagpieBridgeError.permissionDenied
    }
  }
  static func validateResponse(_ response: URLResponse?, expected: URL) throws -> HTTPURLResponse {
    guard let http = response as? HTTPURLResponse, http.url == expected else { throw MagpieBridgeError.transportFailed }
    guard !(300...399).contains(http.statusCode) else { throw MagpieBridgeError.redirectRejected }
    return http
  }
  private func data(_ request: URLRequest, id: String, generation expected: Int) async throws -> (Data, HTTPURLResponse) {
    try Task.checkCancellation()
    guard generation == expected, let session, tasks[id] == nil, transfers[id] == nil, !cancelledRequests.contains(id) else { throw MagpieBridgeError.staleGeneration }
    defer { if generation == expected { tasks.removeValue(forKey: id) } }
    let pair: (Data, URLResponse) = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let completion: @Sendable (Data?, URLResponse?, Error?) -> Void = { bytes, response, error in
          if let error { continuation.resume(throwing: error) }
          else if let response { continuation.resume(returning: (bytes ?? Data(), response)) }
          else { continuation.resume(throwing: MagpieBridgeError.transportFailed) }
        }
        let task = session.dataTask(with: request, completionHandler: completion)
        tasks[id] = task; task.resume()
      }
    } onCancel: { Task { await self.cancelFetch(id) } }
    guard generation == expected, !cancelledRequests.contains(id) else { throw MagpieBridgeError.staleGeneration }
    return (pair.0, try Self.validateResponse(pair.1, expected: request.url!))
  }
  private func decode<T: Decodable & Sendable>(path: String, method: String, authenticated: Bool, generation: Int,
      timeoutMs: Double = 5_000) async throws -> T {
    guard let base else { throw MagpieBridgeError.unavailable }
    let request = try makeRequest(url: Self.endpointURL(base, path), method: method, headers: nil, authenticated: authenticated, timeoutMs: timeoutMs)
    let result = try await data(request, id: UUID().uuidString, generation: generation)
    if result.1.statusCode == 401 { throw MagpieBridgeError.permissionDenied }
    guard result.1.statusCode == 200 else { throw T3LinkError.status(result.1.statusCode) }
    return try JSONDecoder().decode(T.self, from: result.0)
  }
  func prepareWebSurface(_ request: MagpieWebSurfaceRequest, detailsCycle: Int = 0) async throws -> MagpieWebSurfaceResponse {
    let current = try ensure(request.hostId, request.generation)
    try MagpieWebProxyServer.validateRoute(request.routePath, environmentId: current.environmentId)
    let preview = request.routePath == MagpieWebProxyServer.previewSurface
    // A suspended listener can still report ready after its connections have died. Retire it
    // before issuing the next single-use entry. Picture in Picture has a separate lifetime.
    if !preview {
      guard detailsCycle >= self.detailsCycle else { throw MagpieBridgeError.staleGeneration }
      if detailsCycle != self.detailsCycle {
        self.detailsCycle = detailsCycle
        webProxy?.stop(); webProxy = nil
      }
    }
    let proxy: MagpieWebProxyServer
    if let existing = preview ? previewProxy : webProxy {
      proxy = existing
    } else {
      let node = try credential()
      proxy = MagpieWebProxyServer(environmentId: current.environmentId, generation: request.generation,
        assetNamespace: current.hostId + "|" + current.httpBaseUrl + "|" + node.fingerprint,
        http: { [weak self] target, method, headers, body in
          guard let self else { throw MagpieBridgeError.unavailable }
          return try await self.forwardWebHTTP(target, method: method, headers: headers, body: body, handle: request)
        }, socket: { [weak self] protocols, target in
          guard let self else { throw MagpieBridgeError.unavailable }
          return try await self.openWebSocket(protocols: protocols, target: target, handle: request)
        })
      if preview { previewProxy = proxy } else { webProxy = proxy }
    }
    let url = try await proxy.prepareSurface(routePath: request.routePath, environmentId: current.environmentId, generation: request.generation)
    guard preview || detailsCycle == self.detailsCycle else { throw MagpieBridgeError.staleGeneration }
    _ = try ensure(request.hostId, request.generation)
    return MagpieWebSurfaceResponse(url: url.absoluteString)
  }
  private func forwardWebHTTP(_ target: String, method: String, headers: [String: String], body: Data,
                             handle: MagpieWebSurfaceRequest) async throws -> MagpieProxyHTTPResponse {
    let current = try ensure(handle.hostId, handle.generation)
    guard let base, var parts = URLComponents(url: base, resolvingAgainstBaseURL: false),
      let local = URLComponents(string: target), local.host == nil, local.fragment == nil else { throw MagpieBridgeError.invalidRequest }
    parts.percentEncodedPath = parts.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
      .split(separator: "/").map(String.init).reduce("") { $0 + "/" + $1 } + local.percentEncodedPath
    parts.percentEncodedQuery = local.percentEncodedQuery
    guard let raw = parts.url else { throw MagpieBridgeError.invalidRequest }
    let url = try checkedURL(raw.absoluteString)
    let path = local.percentEncodedPath
    let rootStatic = path == "/" || path.range(of: #"^/(favicon(?:-[0-9x]+)?\.(?:ico|png|svg)|manifest\.webmanifest|apple-touch-icon(?:-[0-9x]+)?\.png|icon-[0-9x]+\.png|third-party-licenses\.json)$"#, options: .regularExpression) != nil
    if rootStatic {
      guard ["GET", "HEAD"].contains(method) else { throw MagpieBridgeError.permissionDenied }
    } else {
      try checkPermission(url, method: method, permissions: current.permissions)
    }
    guard !path.hasPrefix("/mobile/"), !path.hasPrefix("/api/auth/websocket-ticket") else { throw MagpieBridgeError.permissionDenied }
    let safe = headers.filter { Self.allowedHeaders.contains($0.key.lowercased()) }
    let cacheCandidate = method == "GET" && MagpieWebAssetCache.immutablePath(target)
    // The paired host authenticates static assets too; cache eligibility never grants anonymous access.
    let request = try makeRequest(url: url, method: method, headers: safe, body: body.isEmpty ? nil : body)
    let mediaKey = method == "GET" && body.isEmpty && headers["range"] == nil && headers["authorization"] == nil
      && headers["proxy-authorization"] == nil ? MagpiePersistentMediaCache.webKey(target) : nil
    let namespace = try mediaKey.map { _ in try mediaNamespace(handle.hostId, handle.generation) }
    if let namespace, let mediaKey, let cached = await mediaCache.readWeb(namespace: namespace, key: mediaKey) {
      _ = try ensure(handle.hostId, handle.generation)
      return cached
    }
    let result = try await data(request, id: "web-" + UUID().uuidString, generation: handle.generation)
    // URLSession transparently decodes compression. Never forward its old byte length/encoding,
    // upstream cookies, authority or authentication response headers to the loopback origin.
    let allowed = Set(["content-type", "content-range", "accept-ranges", "content-disposition", "content-security-policy", "x-content-type-options", "x-frame-options", "referrer-policy", "cache-control", "etag", "last-modified"])
    var responseHeaders: [String: String] = [:]
    for (key, value) in result.1.allHeaderFields {
      guard let key = key as? String, let value = value as? String, allowed.contains(key.lowercased()) || (method == "HEAD" && key.lowercased() == "content-length") else { continue }
      responseHeaders[key.lowercased()] = value
    }
    var upstreamHeaders: [String: String] = [:]
    for (key, value) in result.1.allHeaderFields {
      if let key = key as? String, let value = value as? String { upstreamHeaders[key] = value }
    }
    let upstream = MagpieProxyHTTPResponse(status: result.1.statusCode, headers: upstreamHeaders, body: result.0)
    let imageAllowed = mediaKey != nil && MagpiePersistentMediaCache.permitsImage(upstream)
    if let namespace, let mediaKey, imageAllowed {
      await mediaCache.storeWeb(namespace: namespace, key: mediaKey, response: upstream)
      _ = try ensure(handle.hostId, handle.generation)
    }
    return MagpieProxyHTTPResponse(status: result.1.statusCode, headers: responseHeaders, body: result.0,
                                  cacheAllowed: imageAllowed || (cacheCandidate && MagpieWebAssetCache.permits(upstream)))
  }
  static func webSocketURL(base: URL, target: String, permissions: MagpieHostPermissions) throws -> URL {
    guard let local = URLComponents(string: target), local.scheme == nil, local.host == nil, local.fragment == nil,
      ["/ws", MagpieWebProxyServer.previewSocket].contains(local.percentEncodedPath),
      var parts = URLComponents(url: try Self.endpointURL(base, local.percentEncodedPath), resolvingAgainstBaseURL: false) else { throw MagpieBridgeError.invalidRequest }
    parts.scheme = "wss"
    parts.percentEncodedQuery = local.percentEncodedQuery
    if local.percentEncodedPath == MagpieWebProxyServer.previewSocket {
      var names = Set<String>()
      for item in local.queryItems ?? [] {
        guard names.insert(item.name).inserted, let value = item.value else { throw MagpieBridgeError.invalidRequest }
        switch item.name {
        case "threadId", "tabId":
          guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value.utf8.count <= 4096,
            value.rangeOfCharacter(from: .controlCharacters) == nil else { throw MagpieBridgeError.invalidRequest }
        case "maxWidth", "maxHeight":
          guard value.range(of: #"^[1-9][0-9]{0,5}$"#, options: .regularExpression) != nil else { throw MagpieBridgeError.invalidRequest }
        case "interactive", "paused":
          guard ["true", "false"].contains(value) else { throw MagpieBridgeError.invalidRequest }
        default: throw MagpieBridgeError.invalidRequest
        }
      }
      guard names.contains("threadId"), names.contains("tabId") else { throw MagpieBridgeError.invalidRequest }
      if permissions.readOnly || !permissions.actions {
        parts.percentEncodedQueryItems = (parts.percentEncodedQueryItems ?? []).filter { $0.name.removingPercentEncoding != "interactive" }
          + [URLQueryItem(name: "interactive", value: "false")]
      }
    }
    guard let url = parts.url else { throw MagpieBridgeError.invalidRequest }
    return url
  }
  // URLSession reports the upgrade through didOpenWithProtocol even when task.response is absent.
  static func proxyNegotiatedProtocol(afterOpen negotiated: String?, response: URLResponse?, offered: [String]) throws -> String? {
    if let response {
      guard let http = response as? HTTPURLResponse, http.statusCode == 101 else { throw MagpieBridgeError.transportFailed }
      if let header = http.value(forHTTPHeaderField: "Sec-WebSocket-Protocol"), header != negotiated {
        throw MagpieBridgeError.transportFailed
      }
    }
    if let negotiated, !offered.contains(negotiated) { throw MagpieBridgeError.transportFailed }
    return negotiated
  }
  private func openWebSocket(protocols: [String], target: String, handle: MagpieWebSurfaceRequest) async throws -> MagpieProxySocket {
    let current = try ensure(handle.hostId, handle.generation)
    guard let base, let delegate else { throw MagpieBridgeError.unavailable }
    let url = try Self.webSocketURL(base: base, target: target, permissions: current.permissions)
    let input = MagpieBridgeWSRequest(socketId: "web-" + UUID().uuidString, hostId: handle.hostId,
      generation: handle.generation, wsUrl: url.absoluteString, protocols: protocols)
    let task = try await makeSocketTask(input, webSurface: true)
    task.maximumMessageSize = MagpieWebProxyServer.maximumPayload
    do {
      guard self.delegate === delegate else { throw MagpieBridgeError.staleGeneration }
      let negotiated = try await delegate.openProxySocket(task)
      _ = try ensure(handle.hostId, handle.generation)
      guard self.delegate === delegate else { throw MagpieBridgeError.staleGeneration }
      let selected = try Self.proxyNegotiatedProtocol(afterOpen: negotiated, response: task.response, offered: protocols)
      return MagpieProxySocket(task: task, negotiatedProtocol: selected, permissions: current.permissions)
    } catch { task.cancel(with: .goingAway, reason: nil); throw error }
  }
  func cancelFetch(_ requestId: String) {
    cancelledRequests.insert(requestId)
    tasks.removeValue(forKey: requestId)?.cancel()
    transfers[requestId]?.cancel()
  }
  private func response(_ request: MagpieBridgeFetchRequest, _ data: Data, _ http: HTTPURLResponse) -> MagpieBridgeFetchResponse {
    var headers: [String: String] = [:]
    for (key, value) in http.allHeaderFields {
      if let key = key as? String, let value = value as? String, Self.replyHeaders.contains(key.lowercased()) { headers[key.lowercased()] = value }
    }
    let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
    let isText = contentType.hasPrefix("text/") || contentType.contains("application/json")
      || contentType.contains("+json") || contentType.contains("application/javascript") || contentType.contains("application/ecmascript")
    let text = isText ? String(data: data, encoding: .utf8) : nil
    return MagpieBridgeFetchResponse(requestId: request.requestId, hostId: request.hostId, generation: request.generation,
      status: http.statusCode, headers: headers, bodyBase64: text == nil ? data.base64EncodedString() : "", bodyText: text)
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
  private func report(_ progress: MagpieBridgeTransferProgress) async {
    guard generation == progress.generation, transfers[progress.requestId] != nil,
      !cancelledRequests.contains(progress.requestId) else { return }
    await send("transferProgress", progress)
  }

  private func transfer<Value: Sendable>(id: String, state: MagpieHostInitialProps, direction: MagpieBridgeTransferProgress.Direction,
      operation: @escaping @Sendable (URLSession, MagpiePinnedSessionDelegate, TransferMeter) async throws -> Value,
      size: (Value) -> Int64?) async throws -> Value {
    try Task.checkCancellation()
    guard let delegate, tasks[id] == nil, transfers[id] == nil,
      !cancelledRequests.contains(id) else { throw MagpieBridgeError.invalidRequest }
    let channel = transferSession ?? sessionFactory(Self.transferConfiguration(), delegate)
    transferSession = channel
    let progress: @Sendable (Int64, Int64, Double) -> MagpieBridgeTransferProgress = { bytes, total, rate in
      MagpieBridgeTransferProgress(requestId: id, hostId: state.hostId, generation: state.generation,
        direction: direction, bytesTransferred: bytes, totalBytes: total, bytesPerSecond: rate)
    }
    let meter = TransferMeter { [weak self] bytes, total, rate in
      Task { await self?.report(progress(bytes, total, rate)) }
    }
    let work = Task { try await operation(channel, delegate, meter) }
    transfers[id] = PendingTransfer(cancel: { work.cancel() }, wait: { _ = await work.result })
    defer {
      if generation == state.generation { transfers.removeValue(forKey: id); cancelledRequests.remove(id) }
    }
    let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    try Task.checkCancellation()
    _ = try ensure(state.hostId, state.generation)
    guard !work.isCancelled else { throw CancellationError() }
    if let count = size(result) {
      await send("transferProgress", progress(count, count, meter.finish(count)))
    }
    try Task.checkCancellation()
    _ = try ensure(state.hostId, state.generation)
    guard !work.isCancelled else { throw CancellationError() }
    return result
  }

  private static func uploadSource(_ uri: String) async throws -> (URL, Int) {
    guard let file = URL(string: uri), file.isFileURL else { throw MagpieBridgeError.invalidFile }
    let resolved = file.resolvingSymlinksInPath().standardizedFileURL
    let roots = [FileManager.default.temporaryDirectory, URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents"), URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches")]
    guard roots.contains(where: { resolved.path.hasPrefix($0.resolvingSymlinksInPath().standardizedFileURL.path + "/") }),
      let info = try? resolved.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
      info.isRegularFile == true, let size = info.fileSize else { throw MagpieBridgeError.invalidFile }
    return (resolved, size)
  }

  func uploadFromFile(_ input: MagpieBridgeUploadRequest) async throws -> MagpieBridgeFetchResponse {
    _ = try ensure(input.hostId, input.generation)
    let (resolved, size) = try await Self.uploadSource(input.fileUri)
    let state = try ensure(input.hostId, input.generation)
    let url = try checkedURL(input.url)
    let method = input.method ?? "POST"
    try checkPermission(url, method: method, permissions: state.permissions)
    var headers = input.headers ?? [:]
    if let mime = input.mimeType { headers["content-type"] = mime }
    var request = try makeRequest(url: url, method: method, headers: headers, timeoutMs: 60_000)
    request.setValue(String(size), forHTTPHeaderField: "Content-Length")
    let result = try await transfer(id: input.requestId, state: state, direction: .upload, operation: { [request] session, pin, meter in
      let worker = FileTransferWorker(.upload(Int64(size)), expected: url, pin: pin, meter: meter)
      return try await worker.run(session.uploadTask(with: request, fromFile: resolved))
    }, size: { (200...299).contains($0.1.statusCode) ? Int64(size) : nil })
    _ = try ensure(input.hostId, input.generation)
    let meta = MagpieBridgeFetchRequest(requestId: input.requestId, hostId: input.hostId, generation: input.generation, url: input.url, method: method)
    return response(meta, result.0, result.1)
  }
  static func transferFilename(_ suggested: String?) -> String {
    let basename = (suggested ?? "").replacingOccurrences(of: "\\", with: "/").components(separatedBy: "/").last ?? ""
    var name = basename.components(separatedBy: .controlCharacters).joined(separator: "_")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    while name.utf8.count > 255 { name.removeFirst() }
    return name.allSatisfy { $0 == "." } ? "attachment" : name
  }

  static func downloadParts(_ length: Int64) -> [Range<Int64>] {
    guard length >= 4 * 1024 * 1024 else { return [] }
    let workers = min(6, max(2, length / (4 * 1024 * 1024)))
    let width = (length - 1) / workers + 1
    return (0..<workers).map { index in
      let start = index * width
      return start..<(start + min(width, length - start))
    }
  }

  private static func download(_ request: URLRequest, url: URL, destination: URL, probeSize: Bool, session: URLSession,
      pin: MagpiePinnedSessionDelegate, meter: TransferMeter) async throws -> FileTransferWorker.Result {
    if probeSize && request.value(forHTTPHeaderField: "Range") == nil {
      var probe = request
      probe.httpMethod = "HEAD"
      if let (_, response) = try? await session.data(for: probe),
        let head = try? validateResponse(response, expected: url), head.statusCode == 200,
        head.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased().split(separator: ",").contains(where: {
          $0.trimmingCharacters(in: .whitespaces) == "bytes"
        }) == true, let length = Int64(head.value(forHTTPHeaderField: "Content-Length") ?? ""),
        length >= 4 * 1024 * 1024 {
        try Task.checkCancellation()
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw MagpieBridgeError.invalidFile }
        do {
          try await withThrowingTaskGroup(of: Void.self) { group in
            for part in downloadParts(length) {
              group.addTask {
                try Task.checkCancellation()
                var shard = request
                shard.setValue("bytes=\(part.lowerBound)-\(part.upperBound - 1)", forHTTPHeaderField: "Range")
                if let etag = head.value(forHTTPHeaderField: "ETag"), etag.hasPrefix("\""), etag.hasSuffix("\"") {
                  shard.setValue(etag, forHTTPHeaderField: "If-Range")
                }
                let worker = FileTransferWorker(.range(destination, part, head, length), expected: url, pin: pin, meter: meter)
                _ = try await worker.run(session.dataTask(with: shard))
              }
            }
            while try await group.next() != nil {}
          }
          guard let size = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize,
            Int64(size) == length else { throw MagpieBridgeError.invalidFile }
          return (Data(), head)
        } catch {
          try Task.checkCancellation()
          try FileManager.default.removeItem(at: destination)
          meter.restart()
        }
      }
    }
    try Task.checkCancellation()
    let worker = FileTransferWorker(.download(destination), expected: url, pin: pin, meter: meter)
    return try await worker.run(session.downloadTask(with: request))
  }

  private func mediaNamespace(_ hostId: String, _ generation: Int) throws -> String {
    _ = try ensure(hostId, generation)
    return hostId + "|" + (try credential()).fingerprint
  }

  func getCachedMedia(_ input: MagpieBridgeCachedMediaRequest) async throws -> MagpieBridgeCachedMediaResponse? {
    let namespace = try mediaNamespace(input.hostId, input.generation)
    guard MagpiePersistentMediaCache.validKey(input.cacheKey) else { throw MagpieBridgeError.invalidRequest }
    let file = await mediaCache.read(namespace: namespace, key: input.cacheKey)
    try Task.checkCancellation()
    _ = try ensure(input.hostId, input.generation)
    guard let file else { return nil }
    return MagpieBridgeCachedMediaResponse(fileUri: file.url.absoluteString, mimeType: file.mimeType, byteLength: file.byteLength)
  }

  func downloadToTempFile(_ input: MagpieBridgeDownloadRequest) async throws -> MagpieBridgeDownloadResponse {
    let state = try ensure(input.hostId, input.generation)
    let url = try checkedURL(input.url)
    try checkPermission(url, method: "GET", permissions: state.permissions)
    var request = try makeRequest(url: url, method: "GET", headers: input.headers, timeoutMs: 60_000)
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    let cacheKey = input.cacheKey
    let namespace = try mediaNamespace(input.hostId, input.generation)
    guard let base, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw MagpieBridgeError.invalidRequest }
    let relativePath = try Self.relativeEncodedPath(parts.percentEncodedPath, base: base)
    let target = relativePath + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
    let webKey = MagpiePersistentMediaCache.webKey(target)
    if let cacheKey {
      guard MagpiePersistentMediaCache.validKey(cacheKey), request.value(forHTTPHeaderField: "Range") == nil,
        webKey != nil || MagpieWebProxyServer.isStaticAsset(target) else { throw MagpieBridgeError.invalidRequest }
    }
    let directory = temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let destination = directory.appendingPathComponent(Self.transferFilename(input.suggestedFilename ?? url.lastPathComponent))
    do {
      let file: MagpiePersistentMediaCache.File = try await transfer(id: input.requestId, state: state, direction: .download, operation: { [request, mediaCache] session, pin, meter in
        let load: @Sendable () async throws -> (MagpiePersistentMediaCache.File, HTTPURLResponse) = {
          try Task.checkCancellation()
          try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
          let probe = cacheKey == nil && !MagpiePersistentMediaCache.imageName(destination.lastPathComponent)
            && !MagpiePersistentMediaCache.imageName(url.lastPathComponent)
          do {
            let result = try await Self.download(request, url: url, destination: destination, probeSize: probe,
              session: session, pin: pin, meter: meter)
            guard let size = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw MagpieBridgeError.invalidFile }
            return (.init(url: destination, mimeType: result.1.mimeType, byteLength: size), result.1)
          } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
          }
        }
        if let cacheKey {
          let file = try await mediaCache.resolve(namespace: namespace, key: cacheKey, webKey: webKey, download: load)
          if file.url != destination { try? FileManager.default.removeItem(at: directory) }
          return file
        }
        return try await load().0
      }, size: { Int64($0.byteLength) })
      return MagpieBridgeDownloadResponse(requestId: input.requestId, hostId: input.hostId, generation: input.generation,
        fileUri: file.url.absoluteString, mimeType: file.mimeType, byteLength: file.byteLength)
    } catch {
      if cacheKey == nil { await Self.removePartialDownload(directory) }
      throw error
    }
  }
  private static func removePartialDownload(_ directory: URL) async {
    try? FileManager.default.removeItem(at: directory)
  }
  private func send<T: MagpieBridgeEventPayload>(_ event: String, _ value: T) async {
    if let directEmit { await directEmit(event, value) }
    else if let data = try? JSONEncoder().encode(value) { await emit(event, data) }
  }
  func wsOpen(_ input: MagpieBridgeWSRequest) async throws {
    _ = try ensure(input.hostId, input.generation)
    guard sockets[input.socketId] == nil, pendingSockets[input.socketId] == nil else { throw MagpieBridgeError.invalidRequest }
    let work = Task { try await openSocket(input) }
    pendingSockets[input.socketId] = work
    defer { pendingSockets.removeValue(forKey: input.socketId) }
    do { try await work.value }
    catch {
      let nsError = error as NSError
      Self.bridgeLog.error("ws_open_failed domain=\(nsError.domain, privacy: .public) code=\(nsError.code)")
      throw error
    }
  }
  private func makeSocketTask(_ input: MagpieBridgeWSRequest, webSurface: Bool = false) async throws -> URLSessionWebSocketTask {
    guard let base, let session else { throw MagpieBridgeError.unavailable }
    let supplied = try checkedURL(input.wsUrl, websocket: true)
    let rpc = try Self.endpointURL(base, "/ws")
    let speech = try Self.endpointURL(base, "/ws/voice")
    let preview = try Self.endpointURL(base, MagpieWebProxyServer.previewSocket)
    guard supplied.path == rpc.path || supplied.path == speech.path || (webSurface && supplied.path == preview.path) else { throw MagpieBridgeError.invalidRequest }
    let use = supplied.path == rpc.path ? "rpc" : "media"
    let ticketURL = try Self.endpointURL(base, "/api/auth/websocket-ticket/" + use)
    let ticketRequest = try makeRequest(url: ticketURL, method: "POST", headers: nil)
    let result = try await data(ticketRequest, id: "ws-ticket-" + input.socketId, generation: input.generation)
    struct Ticket: Decodable { let ticket: String; let expiresAt: String }
    guard result.1.statusCode == 200, let ticket = try? JSONDecoder().decode(Ticket.self, from: result.0),
      !ticket.ticket.isEmpty, ticket.ticket.utf8.count <= 4096,
      var parts = URLComponents(url: supplied, resolvingAgainstBaseURL: false) else {
      Self.bridgeLog.error("ws_ticket_failed statusCode=\(result.1.statusCode)")
      throw MagpieBridgeError.transportFailed
    }
    _ = try ensure(input.hostId, input.generation)
    guard let clock = serverClock else { throw MagpieBridgeError.unavailable }
    let serverNow = clock.milliseconds(at: .now)
    do { try Self.validateSocketTicket(ticket.ticket, expiresAt: ticket.expiresAt, serverTimeMs: serverNow) }
    catch {
      Self.bridgeLog.error("ws_ticket_invalid statusCode=\(result.1.statusCode)")
      throw error
    }
    try Task.checkCancellation()
    parts.percentEncodedQueryItems = (parts.percentEncodedQueryItems ?? []).filter { !["wsTicket", "dpop"].contains($0.name.removingPercentEncoding ?? $0.name) }
      + [URLQueryItem(name: "wsTicket", value: ticket.ticket)]
    guard let url = parts.url, self.session === session else { throw MagpieBridgeError.unavailable }
    var request = URLRequest(url: url)
    if let protocols = input.protocols, !protocols.isEmpty {
      guard protocols.allSatisfy({ $0.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil }) else { throw MagpieBridgeError.invalidRequest }
      request.setValue(protocols.joined(separator: ", "), forHTTPHeaderField: "Sec-WebSocket-Protocol")
    }
    let task = session.webSocketTask(with: request)
    task.maximumMessageSize = 32 * 1024 * 1024
    return task
  }
  private func openSocket(_ input: MagpieBridgeWSRequest) async throws {
    let original = session
    let task = try await makeSocketTask(input)
    guard !Task.isCancelled, session === original, generation == input.generation else {
      task.cancel(with: .goingAway, reason: nil)
      throw MagpieBridgeError.staleGeneration
    }
    sockets[input.socketId] = SocketEntry(request: input, task: task)
    task.resume()
    receiveLoops[input.socketId] = Task { await receive(input.socketId, generation: input.generation) }
  }
  private func socketOpened(_ socket: URLSessionWebSocketTask, generation expected: Int) async {
    guard expected == generation, let entry = sockets.values.first(where: { $0.task === socket }) else { return }
    Self.bridgeLog.info("ws_opened statusCode=\((socket.response as? HTTPURLResponse)?.statusCode ?? -1)")
    await send("wsOpen", MagpieBridgeSocketEvent(socketId: entry.request.socketId, hostId: entry.request.hostId, generation: expected))
  }
  private func socketClosed(_ socket: URLSessionWebSocketTask, code: Int, generation expected: Int) async {
    guard expected == generation, let entry = sockets.values.first(where: { $0.task === socket }) else { return }
    Self.bridgeLog.info("ws_closed closeCode=\(code)")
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
        case .data(let bytes):
          event.data = await Self.encodeSocketData(bytes)
          guard expected == generation, sockets[id]?.task === entry.task else { return }
          event.isBinary = true
        @unknown default: throw MagpieBridgeError.transportFailed
        }
        await send("wsMessage", event)
      } catch {
        guard expected == generation, sockets[id]?.task === entry.task else { return }
        let nsError = error as NSError
        let statusCode = (entry.task.response as? HTTPURLResponse)?.statusCode ?? -1
        Self.bridgeLog.error("ws_receive_failed domain=\(nsError.domain, privacy: .public) code=\(nsError.code) statusCode=\(statusCode)")
        await send("wsError", MagpieBridgeSocketEvent(socketId: id, hostId: entry.request.hostId, generation: expected, code: "transportFailed"))
        guard sockets[id]?.task === entry.task else { return }
        wsClose(id, code: 1011); return
      }
    }
  }
  private static func encodeSocketData(_ data: Data) async -> String { data.base64EncodedString() }
  func wsSend(_ id: String, data: String, isBinary: Bool) async throws {
    guard let entry = sockets[id] else { throw MagpieBridgeError.unavailable }
    let state = try ensure(entry.request.hostId, entry.request.generation)
    guard data.utf8.count <= 2 * 1024 * 1024 else { throw MagpieBridgeError.invalidRequest }
    let forward: Data?
    let deniedResponses: [String]
    if URL(string: entry.request.wsUrl)?.path.hasSuffix("/ws/voice") == true {
      guard state.permissions.actions && !state.permissions.readOnly else { throw MagpieBridgeError.permissionDenied }
      if !isBinary {
        guard let bytes = data.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
          let kind = object["type"] as? String, ["start", "finish"].contains(kind) else { throw MagpieBridgeError.invalidRequest }
      }
      guard let bytes = isBinary ? Data(base64Encoded: data) : data.data(using: .utf8) else { throw MagpieBridgeError.invalidRequest }
      forward = bytes
      deniedResponses = []
    } else {
      let filtered = try Self.filterSocketPayload(data, isBinary: isBinary, permissions: state.permissions)
      forward = filtered.forward
      deniedResponses = filtered.deniedResponses
      for tag in filtered.deniedTags {
        Self.bridgeLog.info("ws_rpc_denied tag=\(tag, privacy: .public)")
      }
    }
    if let forward {
      do {
        if isBinary { try await entry.task.send(.data(forward)) }
        else { try await entry.task.send(.string(String(decoding: forward, as: UTF8.self))) }
      } catch { throw MagpieBridgeError.transportFailed }
    }
    _ = try ensure(entry.request.hostId, entry.request.generation)
    for response in deniedResponses {
      await send("wsMessage", MagpieBridgeSocketEvent(socketId: id, hostId: entry.request.hostId,
        generation: entry.request.generation, data: response, isBinary: false))
    }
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
        guard permissions.actions && !permissions.readOnly && permissions.terminal else {
          bridgeLog.error("ws_rpc_rejected tag=\(tag, privacy: .public)")
          throw MagpieBridgeError.permissionDenied
        }
      } else if !readRPC.contains(tag) {
        guard permissions.actions && !permissions.readOnly && writeRPC.contains(tag) else {
          let diagnosticTag = writeRPC.contains(tag) || diagnosticOnlyRPC.contains(tag) ? tag : "<unknown>"
          bridgeLog.error("ws_rpc_rejected tag=\(diagnosticTag, privacy: .public)")
          throw MagpieBridgeError.permissionDenied
        }
      }
    }
  }
  static func filterSocketPayload(_ value: String, isBinary: Bool, permissions: MagpieHostPermissions) throws
    -> (forward: Data?, deniedResponses: [String], deniedTags: [String]) {
    let bytes = isBinary ? Data(base64Encoded: value) : value.data(using: .utf8)
    guard let bytes, let object = try? JSONSerialization.jsonObject(with: bytes) else { throw MagpieBridgeError.invalidRequest }
    let messages: [[String: Any]]
    let isBatch: Bool
    if let batch = object as? [[String: Any]], !batch.isEmpty { messages = batch; isBatch = true }
    else if let message = object as? [String: Any] { messages = [message]; isBatch = false }
    else { throw MagpieBridgeError.invalidRequest }
    var permitted: [[String: Any]] = []
    var deniedResponses: [String] = []
    var deniedTags: [String] = []
    for payload in messages {
      if let control = payload["_tag"] as? String, ["Ping", "Ack", "Interrupt", "Eof"].contains(control) {
        permitted.append(payload)
        continue
      }
      guard payload["_tag"] as? String == "Request", let tag = payload["tag"] as? String else { throw MagpieBridgeError.permissionDenied }
      let allowed: Bool
      if terminalRPC.contains(tag) { allowed = permissions.actions && !permissions.readOnly && permissions.terminal }
      else if readRPC.contains(tag) { allowed = true }
      else { allowed = writeRPC.contains(tag) && permissions.actions && !permissions.readOnly }
      if allowed {
        permitted.append(payload)
        continue
      }
      let requestId: Any
      if let id = payload["id"] as? String { requestId = id }
      else if let id = payload["id"] as? NSNumber, CFGetTypeID(id) != CFBooleanGetTypeID() { requestId = id }
      else { throw MagpieBridgeError.permissionDenied }
      let response: [String: Any] = ["_tag": "Exit", "requestId": requestId,
        "exit": ["_tag": "Failure", "cause": [["_tag": "Die", "defect": "Mobile permission denied"]]]]
      let responseBytes = try JSONSerialization.data(withJSONObject: response)
      deniedResponses.append(String(decoding: responseBytes, as: UTF8.self))
      let diagnosticTag = terminalRPC.contains(tag) || writeRPC.contains(tag) || diagnosticOnlyRPC.contains(tag) ? tag : "<unknown>"
      deniedTags.append(diagnosticTag)
    }
    let forward: Data?
    if permitted.isEmpty { forward = nil }
    else { forward = try JSONSerialization.data(withJSONObject: isBatch ? permitted : permitted[0] as Any) }
    return (forward, deniedResponses, deniedTags)
  }
  // Pinned WS_METHODS names are safe diagnostics only; they grant no RPC permission.
  private static let diagnosticOnlyRPC: Set<String> = [
    "projects.writeFile",
    "shell.openInEditor",
    "filesystem.browse",
    "workspace.scanFolders",
    "workspace.addTaskFolderRepository",
    "workspace.layoutCommands",
    "workspace.approveLayoutCommands",
    "agentSessions.scan",
    "agentSessions.import",
    "mcpApps.callTool",
    "mcpApps.toolInfo",
    "mcpApps.readResource",
    "mcpApps.updateModelContext",
    "provider.uploadFeedback",
    "provider.mcpSignIn.start",
    "provider.mcpSignIn.complete",
    "provider.auth.start",
    "provider.consumeResetCredit",
    "provider.auth.complete",
    "provider.chatgpt.reconnect-profile",
    "provider.chatgpt.import-profile",
    "provider.chatgpt.handoff.subscribe",
    "provider.auth.respond",
    "provider.auth.cancel",
    "provider.auth.removeMethod",
    "provider.auth.logout",
    "provider.auth.subscribe",
    "provider.install.start",
    "provider.install.cancel",
    "provider.install.subscribe",
    "provider.install.remove",
    "preview.adjust",
    "preview.clearProfile",
    "preview.reportProfiles",
    "preview.reportStatus",
    "preview.stopLocalServer",
    "device.configure",
    "device.testHost",
    "device.easAccount",
    "device.simlockIdentity",
    "device.open",
    "device.close",
    "device.shutdown",
    "device.action",
    "server.refreshProviders",
    "server.updateProvider",
    "server.updateServer",
    "server.updateServerWithProgress",
    "server.commitDesktopUpdate",
    "server.upsertKeybinding",
    "server.removeKeybinding",
    "server.runStorageCleanup",
    "server.reclaimDatabaseSpace",
    "peerLinks.link",
    "peerLinks.unlink",
    "peerLinks.answerRequest",
    "peerLinks.pairClient",
    "peerLinks.pairLink",
    "server.updateSettings",
    "server.checkSecretSource",
    "server.searchAcpRegistry",
    "server.prepareAcpRegistryAgent",
    "server.uninstallAcpRegistryManagedBinary",
    "server.acceptAcpRegistryUrlAuth",
    "server.listAcpRegistrySessions",
    "server.importAcpRegistrySession",
    "server.deleteAcpRegistrySession",
    "server.listAcpRegistryProviders",
    "server.setAcpRegistryProvider",
    "server.disableAcpRegistryProvider",
    "server.logoutAcpRegistry",
    "server.getTraceDiagnostics",
    "server.getProcessDiagnostics",
    "server.retryResourceTelemetry",
    "server.checkOtlpEndpoint",
    "server.listTextGeneratorModels",
    "server.prepareTriage",
    "server.signalProcess",
    "server.refreshUsageRates",
    "workflows.answer",
    "workflows.resume",
    "workflows.cancel",
    "workflows.saveDefinition",
    "workflows.deleteDefinition",
    "scheduledTasks.rotateWebhookToken",
    "secrets.answerRequest",
    "agentFeedback.answerRequest",
    "guestShare.create",
    "scheduledTasks.listWebhookDeliveries",
    "scheduledTasks.getWebhookDelivery",
    "cloud.getRelayClientStatus",
    "cloud.installRelayClient",
    "pullRequests.update",
    "pullRequests.updateComment",
    "pullRequests.submitReview",
    "pullRequests.setReaction",
    "pullRequests.reportState",
    "pullRequests.requestReviewers",
    "pullRequests.setLabels",
    "issues.create",
    "issues.update",
    "issues.react",
    "issueTrackers.connect",
    "issueTrackers.bindProject",
    "sourceControl.lookupRepository",
    "sourceControl.cloneRepository",
    "sourceControl.publishRepository",
    "sourceControl.signInStart",
    "sourceControl.signInWait",
    "sourceControl.signInCancel",
    "sourceControl.appAccess",
    "sourceControl.starred",
    "sourceControl.star",
    "projectClone.start",
    "projectClone.cancel",
    "projectClone.retry",
  ]
  private static let readRPC: Set<String> = [
    "vcs.refreshStatus",
    "vcs.refreshBranch",
    "vcs.listRefs",
    "review.getBranchCommits",
    "review.getDiffPreview",
    "review.getDiffFileContents",
    "projects.readFile",
    "projects.listIgnoredFiles",
    "projects.searchContents",
    "workspace.taskFolder",
    "workspace.listFolders",
    "filesystem.getMetadata",
    "server.discoverSourceControl",
    "server.reportClientActivity",
    "preview.list",
    "subscribePreviewEvents",
    "subscribeDiscoveredLocalServers",
    "device.list",
    "device.detail",
    "subscribeDeviceState",
    "subscribeAuthAccess",
    "peerLinks.subscribeThread",
    "subscribeProjectClones",
    "subscribeWorktreeSetup",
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
    "peerLinks.mirroredCatalog",
    "peerLinks.mirroredThread",
    "peerLinks.threadItem",
    "peerLinks.threadHistoryPage",
    "threadHandoff.options",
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
    "threadHandoff.start",
    "threadHandoff.cancel",
    "threadHandoff.adopt",
    "vcs.switchRef",
    "vcs.createRef",
    "vcs.pull",
    "vcs.init",
    "vcs.createWorktree",
    "vcs.removeWorktree",
    "worktreeSetup.cancel",
    "git.runStackedAction",
    "git.resolvePullRequest",
    "git.preparePullRequestThread",
    "pullRequests.comment",
    "pullRequests.replyToThread",
    "pullRequests.setThreadResolution",
    "pullRequests.setFilesViewed",
    "pullRequests.runAction",
    "pullRequests.generateReviewGuide",
    "pullRequests.invalidate",
    "issues.comment",
    "issues.setState",
    "preview.open",
    "preview.close",
    "preview.resize",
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
