import Foundation
import T3MobileCore

@MainActor final class MagpieOmniBridgeCoordinator {
  static let shared = MagpieOmniBridgeCoordinator()
  var eventSink: (@MainActor (String, Data) -> Void)?
  var dictionaryEventSink: (@MainActor (String, [String: Any]) -> Void)?
  var onRouteChanged: (@MainActor (MagpieRouteChange) -> Void)?
  var onFirstPaint: (@MainActor (MagpieSessionHandle) -> Void)?
  var onHostAction: (@MainActor (MagpieHostAction.Kind) -> Void)?
  var onTransportInterrupted: (@MainActor () -> Void)?
  var onVoiceOverlayVisibilityChanged: (@MainActor (Bool) -> Void)?
  var onSessionSidebarEdgeChanged: (@MainActor (CGFloat) -> Void)?
  var onSessionWebPanelVisibilityChanged: (@MainActor (Bool) -> Void)?
  private(set) var sessionWebPanelVisible = false
  func setSessionWebPanelVisible(_ visible: Bool) {
    guard sessionWebPanelVisible != visible else { return }
    sessionWebPanelVisible = visible
    onSessionWebPanelVisibilityChanged?(visible)
  }
  private(set) var sessionSidebarEdge: CGFloat = 0
  func setSessionSidebarEdge(_ edge: Double) {
    guard edge.isFinite, edge >= 0, edge != sessionSidebarEdge else { return }
    sessionSidebarEdge = edge
    onSessionSidebarEdgeChanged?(edge)
  }
  func collapseSessionSidebar() {
    dictionaryEventSink?("collapseSessionSidebar", [:])
  }
  private(set) var voiceOverlayVisible = false
  func setVoiceOverlayVisible(_ visible: Bool) {
    voiceOverlayVisible = visible
    onVoiceOverlayVisibilityChanged?(visible)
  }
  private let credentialProvider: MagpieNativeSessionAdapter.CredentialProvider
  private let sessionFactory: MagpieNativeSessionAdapter.SessionFactory
  private let dictation: MagpieDictationBridgeAdapter
  private var activeState: MagpieHostInitialProps?
  private var preview: MagpieHostInitialProps?
  private var previewPaintDeadline: ContinuousClock.Instant?
  func preparePreview(_ props: MagpieHostInitialProps) {
    guard activeState == nil, props.generation == 1, props.permissions.readOnly,
          !props.permissions.actions, !props.permissions.terminal else { return }
    preview = props
    paintedSession = nil
    previewPaintDeadline = nil
  }
  func discardPreview() {
    preview = nil
    previewPaintDeadline = nil
    if activeState == nil { paintedSession = nil }
  }
  private(set) var paintedSession: MagpieSessionHandle?
  private var activationRevision = 0
  private struct Peer {
    let session: MagpieNativeSessionAdapter
    let state: MagpieHostInitialProps
    let node: PairedHost
  }
  private var peers: [String: Peer] = [:]
  private var connectingPeers: [String: Int] = [:]
  private var peerGeneration = 1_000_000_000
  private var socketOwners: [String: MagpieNativeSessionAdapter] = [:]
  private var requestOwners: [String: MagpieNativeSessionAdapter] = [:]
  private func session(for hostId: String, generation: Int) throws -> MagpieNativeSessionAdapter {
    if matches(hostId, generation) { return network }
    guard let peer = peers[hostId], peer.state.generation == generation else { throw MagpieBridgeError.staleGeneration }
    return peer.session
  }
  private func publication(_ state: MagpieHostInitialProps) -> [String: Any] {
    var body = state.dictionary
    body["pairedHosts"] = peers.values.map(\.state).sorted { $0.hostId < $1.hostId }.map(\.dictionary)
    return body
  }
  func publishedState() -> (MagpieHostInitialProps, [MagpieHostInitialProps])? {
    guard let state = activeState ?? (peers.isEmpty ? nil : preview) else { return nil }
    return (state, peers.values.map(\.state).sorted { $0.hostId < $1.hostId })
  }
  func removePeer(_ id: String) async {
    connectingPeers[id] = nil
    await detachPeer(id)?.deactivate()
  }
  func revokePeer(_ id: String) {
    connectingPeers[id] = nil
    guard let retired = detachPeer(id) else { return }
    Task { await retired.deactivate() }
  }
  private func detachPeer(_ id: String) -> MagpieNativeSessionAdapter? {
    guard let peer = peers.removeValue(forKey: id) else { return nil }
    if dictation.owns(hostId: id, generation: peer.state.generation) {
      dictation.cancelAll()
      setVoiceOverlayVisible(false)
    }
    socketOwners = socketOwners.filter { $0.value !== peer.session }
    if let state = activeState ?? preview { emitHostState(state) }
    return peer.session
  }
  func connectPeer(_ node: PairedHost, endpoint: T3MobileCore.Endpoint, sync: SyncResponse) async throws -> Bool {
    let id = node.host.id
    try sync.verify(node.host)
    guard let primary = activeState ?? preview, id != primary.hostId, sync.environmentId != primary.environmentId,
          sync.ok, sync.upstreamOk, try credentialProvider(id) == node else {
      await removePeer(id)
      return false
    }
    let base = try MagpieNativeSessionAdapter.normalizedBase(endpoint.origin.absoluteString)
    guard base.host != URL(string: primary.httpBaseUrl)?.host || base.port != URL(string: primary.httpBaseUrl)?.port,
          !peers.values.contains(where: { $0.state.hostId != id && ($0.state.environmentId == sync.environmentId || $0.state.httpBaseUrl == base.absoluteString) }) else {
      await removePeer(id)
      return false
    }
    if let peer = peers[id], peer.node == node, peer.state.environmentId == sync.environmentId, peer.state.httpBaseUrl == base.absoluteString,
       peer.state.permissions.actions == sync.actions, peer.state.permissions.terminal == (sync.actions && sync.terminal) { return true }
    peerGeneration += 2
    let attempt = peerGeneration
    connectingPeers[id] = attempt
    defer { if connectingPeers[id] == attempt { connectingPeers[id] = nil } }
    await detachPeer(id)?.deactivate()
    guard !Task.isCancelled, connectingPeers[id] == attempt else { return false }
    let adapter = MagpieNativeSessionAdapter(credentials: credentialProvider, sessionFactory: sessionFactory,
      initialGeneration: attempt, directEmit: { [weak self] name, payload in await self?.receive(name, payload: payload) })
    let verified = try await adapter.activateVerifiedHost(hostId: id, httpBaseUrl: base.absoluteString,
      expectedEnvironment: sync.environmentId, initialThreadId: nil, bottomTabInset: 0, colorScheme: nil, startupNode: node)
    guard !Task.isCancelled, connectingPeers[id] == attempt, let current = activeState ?? preview,
          current.hostId == primary.hostId, current.environmentId == primary.environmentId,
          base.host != URL(string: current.httpBaseUrl)?.host || base.port != URL(string: current.httpBaseUrl)?.port,
          peers[id] == nil, !peers.values.contains(where: { $0.state.environmentId == verified.state.environmentId || $0.state.httpBaseUrl == verified.state.httpBaseUrl })
    else { await adapter.deactivate(); return false }
    peers[id] = Peer(session: adapter, state: verified.state, node: node)
    emitHostState(current)
    return true
  }
  private lazy var network = MagpieNativeSessionAdapter(credentials: credentialProvider, sessionFactory: sessionFactory,
    directEmit: { [weak self] name, payload in await self?.receive(name, payload: payload) })
  init(credentials: @escaping MagpieNativeSessionAdapter.CredentialProvider = { try MagpieNativeSessionAdapter.storedCredential($0) },
      sessionFactory: @escaping MagpieNativeSessionAdapter.SessionFactory = { URLSession(configuration: $0, delegate: $1, delegateQueue: nil) },
      dictation: MagpieDictationBridgeAdapter? = nil) {
    credentialProvider = credentials
    self.sessionFactory = sessionFactory
    self.dictation = dictation ?? MagpieDictationBridgeAdapter()
    self.dictation.emit = { [weak self] event in
      self?.receive("dictationEvent", payload: event)
    }
  }
  func receive(_ name: String, payload: any MagpieBridgeEventPayload) {
    // Only activateHost may publish a verified host; an earlier actor activation
    // can finish emitting after another MainActor activation has already started.
    guard name != "hostStateChanged", (try? session(for: payload.hostId, generation: payload.generation)) != nil else { return }
    if name == "wsError", matches(payload.hostId, payload.generation) { onTransportInterrupted?() }
    if name == "wsClose" || name == "wsError", let socketId = payload.dictionary["socketId"] as? String { socketOwners[socketId] = nil }
    dictionaryEventSink?(name, payload.dictionary)
    if let eventSink, let data = try? JSONEncoder().encode(payload) { eventSink(name, data) }
  }
  private func emitHostState(_ state: MagpieHostInitialProps?) {
    dictionaryEventSink?("hostStateChanged", state.map(publication) ?? [:])
    if let eventSink { eventSink("hostStateChanged", (try? JSONEncoder().encode(state)) ?? Data("null".utf8)) }
  }
  func wakeConnection() {
    guard let activeState else { return }
    emitHostState(activeState)
  }
  private func matches(_ hostId: String, _ generation: Int) -> Bool {
    activeState?.hostId == hostId && activeState?.generation == generation
  }
  @discardableResult func activateHost(hostId: String, httpBaseUrl: String, environmentId: String?,
      initialThreadId: String? = nil, bottomTabInset: Double = 0, colorScheme: String? = nil,
      startupNode: PairedHost? = nil, savedRoute: String? = nil,
      accept: (@MainActor (MagpieNativeSessionAdapter.Activation) -> Bool)? = nil) async throws -> MagpieHostInitialProps {
    activationRevision += 1
    let revision = activationRevision
    let upgrading = preview?.hostId == hostId && preview?.environmentId == environmentId && activeState == nil
    activeState = nil
    MagpieSessionLiveActivity.shared.clear()
    if !upgrading {
      dictation.cancelAll()
      setVoiceOverlayVisible(false)
      setSessionWebPanelVisible(false)
      discardPreview(); emitHostState(nil)
      connectingPeers.removeAll()
      let retired = Array(peers.keys).compactMap { detachPeer($0) }
      for session in retired { await session.deactivate() }
      guard activationRevision == revision else { throw MagpieBridgeError.staleGeneration }
    }
    let activation = try await network.activateVerifiedHost(hostId: hostId, httpBaseUrl: httpBaseUrl,
      expectedEnvironment: environmentId, initialThreadId: initialThreadId, bottomTabInset: bottomTabInset,
      colorScheme: colorScheme, startupNode: startupNode, savedRoute: savedRoute)
    guard activationRevision == revision else { throw MagpieBridgeError.staleGeneration }
    guard !Task.isCancelled, accept?(activation) ?? true else {
      await network.deactivate()
      throw MagpieBridgeError.staleGeneration
    }
    let state = activation.state
    if upgrading, let preview, preview.environmentId == state.environmentId {
      if paintedSession?.hostId == hostId, paintedSession?.generation == preview.generation {
        paintedSession = MagpieSessionHandle(hostId: hostId, generation: state.generation)
      } else {
        previewPaintDeadline = .now.advanced(by: .seconds(1))
      }
    }
    preview = nil
    activeState = state
    emitHostState(state)
    return state
  }
  func updateEndpoint(_ endpoint: T3MobileCore.Endpoint, sync: SyncResponse, current: MagpieHostInitialProps) async throws -> MagpieHostInitialProps {
    guard activeState == current else { throw MagpieBridgeError.staleGeneration }
    let revision = activationRevision
    let next = try await network.updateEndpoint(endpoint, sync: sync, current: current)
    guard activationRevision == revision, activeState == current else { throw MagpieBridgeError.staleGeneration }
    activeState = next
    emitHostState(next)
    return next
  }
  func deactivate() async {
    activationRevision += 1; activeState = nil; dictation.cancelAll()
    discardPreview()
    connectingPeers.removeAll()
    let previous = Array(peers.values)
    peers.removeAll()
    socketOwners.removeAll()
    requestOwners.removeAll()
    setVoiceOverlayVisible(false)
    setSessionWebPanelVisible(false)
    MagpieSessionLiveActivity.shared.clear()
    emitHostState(nil)
    await network.deactivate()
    for peer in previous { await peer.session.deactivate() }
  }
  func getHostState() -> MagpieHostInitialProps? { activeState }
  func magpieConfiguration(for node: PairedHost) async throws -> MagpieHostConfiguration? {
    guard let current = activeState, current.hostId == node.host.id else { return try await MagpieHostSync.fetchPinned(node) }
    return try await network.magpieConfiguration(for: node, current: current)
  }
  func fetch(_ request: MagpieBridgeFetchRequest) async throws -> MagpieBridgeFetchResponse {
    do {
      let owner = try session(for: request.hostId, generation: request.generation)
      guard requestOwners[request.requestId] == nil else { throw MagpieBridgeError.invalidRequest }
      requestOwners[request.requestId] = owner
      defer { requestOwners[request.requestId] = nil }
      let result = try await owner.fetch(request)
      _ = try session(for: request.hostId, generation: request.generation)
      return result
    } catch let error as MagpieBridgeError { throw error }
    catch { throw MagpieBridgeError.transportFailed }
  }
  func cancelFetch(_ requestId: String) async { await requestOwners[requestId]?.cancelFetch(requestId) }
  func getCachedMedia(_ request: MagpieBridgeCachedMediaRequest) async throws -> MagpieBridgeCachedMediaResponse? {
    guard matches(request.hostId, request.generation) else { throw MagpieBridgeError.staleGeneration }
    let result = try await network.getCachedMedia(request)
    guard matches(request.hostId, request.generation) else { throw MagpieBridgeError.staleGeneration }
    return result
  }
  func downloadToTempFile(_ request: MagpieBridgeDownloadRequest) async throws -> MagpieBridgeDownloadResponse {
    do {
      let owner = try session(for: request.hostId, generation: request.generation)
      guard requestOwners[request.requestId] == nil else { throw MagpieBridgeError.invalidRequest }
      requestOwners[request.requestId] = owner
      defer { requestOwners[request.requestId] = nil }
      let result = try await owner.downloadToTempFile(request)
      _ = try session(for: request.hostId, generation: request.generation)
      return result
    } catch let error as MagpieBridgeError { throw error }
    catch { throw MagpieBridgeError.transportFailed }
  }
  func uploadFromFile(_ request: MagpieBridgeUploadRequest) async throws -> MagpieBridgeFetchResponse {
    do {
      let owner = try session(for: request.hostId, generation: request.generation)
      guard requestOwners[request.requestId] == nil else { throw MagpieBridgeError.invalidRequest }
      requestOwners[request.requestId] = owner
      defer { requestOwners[request.requestId] = nil }
      let result = try await owner.uploadFromFile(request)
      _ = try session(for: request.hostId, generation: request.generation)
      return result
    } catch let error as MagpieBridgeError { throw error }
    catch { throw MagpieBridgeError.transportFailed }
  }
  private var detailsCycle = 0
  func backgroundSessionDetails() {
    detailsCycle += 1
    setSessionWebPanelVisible(false)
  }
  func prepareWebSurface(_ request: MagpieWebSurfaceRequest) async throws -> MagpieWebSurfaceResponse {
    let owner = try session(for: request.hostId, generation: request.generation)
    let cycle = detailsCycle
    let response = try await owner.prepareWebSurface(request, detailsCycle: cycle)
    guard cycle == detailsCycle || request.routePath == MagpieWebProxyServer.previewSurface else {
      throw MagpieBridgeError.staleGeneration
    }
    guard try session(for: request.hostId, generation: request.generation) === owner else { throw MagpieBridgeError.staleGeneration }
    return response
  }
  func wsOpen(_ request: MagpieBridgeWSRequest) async throws {
    guard socketOwners[request.socketId] == nil else { throw MagpieBridgeError.invalidRequest }
    let owner = try session(for: request.hostId, generation: request.generation)
    socketOwners[request.socketId] = owner
    do { try await owner.wsOpen(request) }
    catch {
      socketOwners[request.socketId] = nil
      if matches(request.hostId, request.generation), !Task.isCancelled,
         T3Health.failure(error).lost || (error as? MagpieBridgeError) == .transportFailed {
        onTransportInterrupted?()
      }
      throw (error as? MagpieBridgeError) ?? MagpieBridgeError.transportFailed
    }
  }
  func wsSend(_ socketId: String, data: String, isBinary: Bool) async throws {
    guard let owner = socketOwners[socketId] else { throw MagpieBridgeError.staleGeneration }
    try await owner.wsSend(socketId, data: data, isBinary: isBinary)
  }
  func wsClose(_ socketId: String, code: Int?, reason: String?) async {
    await socketOwners.removeValue(forKey: socketId)?.wsClose(socketId, code: code ?? 1000)
  }
  private func dictationHandle(_ request: MagpieDictationRequest) throws -> MagpieSessionHandle {
    let state = activeState?.hostId == request.hostId ? activeState : peers[request.hostId]?.state
    guard let state, state.generation == request.generation, state.environmentId == request.environmentId else {
      throw MagpieBridgeError.staleGeneration
    }
    guard state.permissions.actions, !state.permissions.readOnly else { throw MagpieBridgeError.permissionDenied }
    return MagpieSessionHandle(hostId: state.hostId, generation: state.generation)
  }
  func dictationStart(_ request: MagpieDictationRequest) async throws {
    let handle = try dictationHandle(request)
    try await dictation.start(requestId: request.requestId, locale: request.locale, handle: handle)
    _ = try dictationHandle(request)
  }
  func dictationStop(_ request: MagpieDictationRequest) throws {
    _ = try dictationHandle(request)
    dictation.stop(request)
  }
  func dictationCancel(_ request: MagpieDictationRequest) throws {
    _ = try dictationHandle(request)
    dictation.cancel(request)
  }
  func updateTaskActivity(_ update: MagpieTaskUpdate) async throws {
    guard matches(update.hostId, update.generation), activeState?.environmentId == update.environmentId else {
      throw MagpieBridgeError.staleGeneration
    }
    await MagpieSessionLiveActivity.shared.publish(update)
  }
  func notifyRouteChanged(_ request: MagpieRouteChange) throws {
    guard let state = activeState, matches(request.hostId, request.generation),
      Wire.route(request.route) == request.route,
      Wire.threadID(request.route, environment: state.environmentId) == request.threadId else { throw MagpieBridgeError.invalidRequest }
    onRouteChanged?(request)
  }
  func notifyFirstPaint(_ incoming: MagpieSessionHandle) throws {
    let request: MagpieSessionHandle
    if matches(incoming.hostId, incoming.generation) ||
        (preview?.hostId == incoming.hostId && preview?.generation == incoming.generation) {
      request = incoming
    } else if let state = activeState, state.hostId == incoming.hostId, incoming.generation == 1,
              let deadline = previewPaintDeadline, deadline >= .now {
      request = MagpieSessionHandle(hostId: state.hostId, generation: state.generation)
    } else { throw MagpieBridgeError.staleGeneration }
    previewPaintDeadline = nil
    paintedSession = request
    onFirstPaint?(request)
  }
  func requestHostAction(_ request: MagpieHostAction) throws {
    if request.kind == .handoff, activeState?.permissions.actions != true { throw MagpieBridgeError.permissionDenied }
    onHostAction?(request.kind)
  }
}

#if canImport(ExpoModulesCore)
@preconcurrency internal import ExpoModulesCore

private func magpieDecode<T: Decodable>(_ type: T.Type, _ value: [String: Any]) throws -> T {
  do { return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value)) }
  catch { throw MagpieBridgeError.invalidRequest }
}
// Expo emits through a thread-safe AppContext. This final module adds no mutable
// storage; all session and event-sink state belongs to the MainActor coordinator.
final class MagpieOmniBridgeModule: Module, @unchecked Sendable {
  func definition() -> ModuleDefinition {
    Name("MagpieOmniBridge")
    Events("hostStateChanged", "wsOpen", "wsMessage", "wsClose", "wsError", "dictationEvent", "transferProgress", "collapseSessionSidebar")
    OnCreate { [weak self] in
      Task { @MainActor [weak self] in
        MagpieOmniBridgeCoordinator.shared.dictionaryEventSink = { [weak self] name, body in
          if name == "hostStateChanged", body.isEmpty {
            self?.appContext?.eventEmitter?.sendEvent(withName: name, body: NSNull())
          } else { self?.sendEvent(name, body) }
        }
      }
    }
    OnDestroy {
      Task { @MainActor in
        MagpieOmniBridgeCoordinator.shared.dictionaryEventSink = nil
        await MagpieOmniBridgeCoordinator.shared.deactivate()
      }
    }
    AsyncFunction("getHostState") { () async throws -> [String: Any]? in
      guard let (state, paired) = await MagpieOmniBridgeCoordinator.shared.publishedState() else { return nil }
      var result = state.dictionary
      result["pairedHosts"] = paired.map(\.dictionary)
      return result
    }
    AsyncFunction("fetch") { (value: [String: Any]) async throws -> [String: Any] in
      let input = try magpieDecode(MagpieBridgeFetchRequest.self, value)
      return try await MagpieOmniBridgeCoordinator.shared.fetch(input).dictionary
    }
    AsyncFunction("cancelFetch") { (id: String) async in await MagpieOmniBridgeCoordinator.shared.cancelFetch(id) }
    AsyncFunction("getCachedMedia") { (value: [String: Any]) async throws -> [String: Any]? in
      let input = try magpieDecode(MagpieBridgeCachedMediaRequest.self, value)
      return try await MagpieOmniBridgeCoordinator.shared.getCachedMedia(input)?.dictionary
    }
    AsyncFunction("downloadToTempFile") { (value: [String: Any]) async throws -> [String: Any] in
      let input = try magpieDecode(MagpieBridgeDownloadRequest.self, value)
      return try await MagpieOmniBridgeCoordinator.shared.downloadToTempFile(input).dictionary
    }
    AsyncFunction("uploadFromFile") { (value: [String: Any]) async throws -> [String: Any] in
      let input = try magpieDecode(MagpieBridgeUploadRequest.self, value)
      return try await MagpieOmniBridgeCoordinator.shared.uploadFromFile(input).dictionary
    }
    AsyncFunction("prepareWebSurface") { (value: [String: Any]) async throws -> [String: Any] in
      let input = try magpieDecode(MagpieWebSurfaceRequest.self, value)
      return try await MagpieOmniBridgeCoordinator.shared.prepareWebSurface(input).dictionary
    }
    AsyncFunction("wsOpen") { (value: [String: Any]) async throws in
      let input = try magpieDecode(MagpieBridgeWSRequest.self, value)
      try await MagpieOmniBridgeCoordinator.shared.wsOpen(input)
    }
    AsyncFunction("wsSend") { (id: String, data: String, binary: Bool) async throws in try await MagpieOmniBridgeCoordinator.shared.wsSend(id, data: data, isBinary: binary) }
    AsyncFunction("wsClose") { (id: String, code: Int?, reason: String?) async in await MagpieOmniBridgeCoordinator.shared.wsClose(id, code: code, reason: reason) }
    AsyncFunction("setSessionSidebarEdge") { (edge: Double) async in
      await MagpieOmniBridgeCoordinator.shared.setSessionSidebarEdge(edge)
    }
    AsyncFunction("setSessionWebPanelVisible") { (visible: Bool) async in
      await MagpieOmniBridgeCoordinator.shared.setSessionWebPanelVisible(visible)
    }
    AsyncFunction("setVoiceOverlayVisible") { (visible: Bool) async in
      await MagpieOmniBridgeCoordinator.shared.setVoiceOverlayVisible(visible)
    }
    AsyncFunction("dictationStart") { (value: [String: Any]) async throws in
      let input = try magpieDecode(MagpieDictationRequest.self, value)
      try await MagpieOmniBridgeCoordinator.shared.dictationStart(input)
    }
    AsyncFunction("dictationStop") { (value: [String: Any]) async throws in
      let input = try magpieDecode(MagpieDictationRequest.self, value)
      try await MagpieOmniBridgeCoordinator.shared.dictationStop(input)
    }
    AsyncFunction("dictationCancel") { (value: [String: Any]) async throws in
      let input = try magpieDecode(MagpieDictationRequest.self, value)
      try await MagpieOmniBridgeCoordinator.shared.dictationCancel(input)
    }
    AsyncFunction("updateTaskActivity") { (value: [String: Any]) async throws in
      let update = try magpieDecode(MagpieTaskUpdate.self, value)
      try await MagpieOmniBridgeCoordinator.shared.updateTaskActivity(update)
    }
    AsyncFunction("notifyRouteChanged") { (value: [String: Any]) async throws in
      let input = try magpieDecode(MagpieRouteChange.self, value)
      try await MagpieOmniBridgeCoordinator.shared.notifyRouteChanged(input)
    }
    AsyncFunction("notifyFirstPaint") { (value: [String: Any]) async throws in
      let input = try magpieDecode(MagpieSessionHandle.self, value)
      try await MagpieOmniBridgeCoordinator.shared.notifyFirstPaint(input)
    }
    AsyncFunction("requestHostAction") { (value: [String: Any]) async throws in
      let input = try magpieDecode(MagpieHostAction.self, value)
      try await MagpieOmniBridgeCoordinator.shared.requestHostAction(input)
    }
  }
}
#endif
