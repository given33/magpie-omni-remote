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
    guard name != "hostStateChanged", matches(payload.hostId, payload.generation) else { return }
    if name == "wsError" { onTransportInterrupted?() }
    dictionaryEventSink?(name, payload.dictionary)
    if let eventSink, let data = try? JSONEncoder().encode(payload) { eventSink(name, data) }
  }
  private func emitHostState(_ state: MagpieHostInitialProps?) {
    dictionaryEventSink?("hostStateChanged", state?.dictionary ?? [:])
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
    activeState = nil; dictation.cancelAll()
    setVoiceOverlayVisible(false)
    if !upgrading { discardPreview(); emitHostState(nil) }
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
    activationRevision += 1; activeState = nil; discardPreview(); dictation.cancelAll()
    setVoiceOverlayVisible(false)
    emitHostState(nil)
    await network.deactivate()
  }
  func getHostState() -> MagpieHostInitialProps? { activeState }
  func magpieConfiguration(for node: PairedHost) async throws -> MagpieHostConfiguration? {
    guard let current = activeState, current.hostId == node.host.id else { return try await MagpieHostSync.fetchPinned(node) }
    return try await network.magpieConfiguration(for: node, current: current)
  }
  func fetch(_ request: MagpieBridgeFetchRequest) async throws -> MagpieBridgeFetchResponse {
    do {
      let result = try await network.fetch(request)
      guard matches(request.hostId, request.generation) else { throw MagpieBridgeError.staleGeneration }
      return result
    } catch let error as MagpieBridgeError { throw error }
    catch { throw MagpieBridgeError.transportFailed }
  }
  func cancelFetch(_ requestId: String) async { await network.cancelFetch(requestId) }
  func getCachedMedia(_ request: MagpieBridgeCachedMediaRequest) async throws -> MagpieBridgeCachedMediaResponse? {
    guard matches(request.hostId, request.generation) else { throw MagpieBridgeError.staleGeneration }
    let result = try await network.getCachedMedia(request)
    guard matches(request.hostId, request.generation) else { throw MagpieBridgeError.staleGeneration }
    return result
  }
  func downloadToTempFile(_ request: MagpieBridgeDownloadRequest) async throws -> MagpieBridgeDownloadResponse {
    do {
      let result = try await network.downloadToTempFile(request)
      guard matches(request.hostId, request.generation) else { throw MagpieBridgeError.staleGeneration }
      return result
    } catch let error as MagpieBridgeError { throw error }
    catch { throw MagpieBridgeError.transportFailed }
  }
  func uploadFromFile(_ request: MagpieBridgeUploadRequest) async throws -> MagpieBridgeFetchResponse {
    do {
      let result = try await network.uploadFromFile(request)
      guard matches(request.hostId, request.generation) else { throw MagpieBridgeError.staleGeneration }
      return result
    } catch let error as MagpieBridgeError { throw error }
    catch { throw MagpieBridgeError.transportFailed }
  }
  func prepareWebSurface(_ request: MagpieWebSurfaceRequest) async throws -> MagpieWebSurfaceResponse {
    guard matches(request.hostId, request.generation) else { throw MagpieBridgeError.staleGeneration }
    let response = try await network.prepareWebSurface(request)
    guard matches(request.hostId, request.generation) else { throw MagpieBridgeError.staleGeneration }
    return response
  }
  func wsOpen(_ request: MagpieBridgeWSRequest) async throws {
    do { try await network.wsOpen(request) }
    catch {
      if matches(request.hostId, request.generation), !Task.isCancelled,
         T3Health.failure(error).lost || (error as? MagpieBridgeError) == .transportFailed {
        onTransportInterrupted?()
      }
      throw (error as? MagpieBridgeError) ?? MagpieBridgeError.transportFailed
    }
  }
  func wsSend(_ socketId: String, data: String, isBinary: Bool) async throws { try await network.wsSend(socketId, data: data, isBinary: isBinary) }
  func wsClose(_ socketId: String, code: Int?, reason: String?) async { await network.wsClose(socketId, code: code ?? 1000) }
  func dictationStart(_ request: MagpieDictationRequest) async throws {
    guard let state = activeState, state.permissions.actions, !state.permissions.readOnly else { throw MagpieBridgeError.permissionDenied }
    try await dictation.start(requestId: request.requestId, locale: request.locale, handle: MagpieSessionHandle(hostId: state.hostId, generation: state.generation))
  }
  func dictationStop(_ requestId: String) { dictation.stop(requestId) }
  func dictationCancel(_ requestId: String) { dictation.cancel(requestId) }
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
    Events("hostStateChanged", "wsOpen", "wsMessage", "wsClose", "wsError", "dictationEvent", "transferProgress")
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
      guard let state = await MagpieOmniBridgeCoordinator.shared.getHostState() else { return nil }
      return state.dictionary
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
    AsyncFunction("setVoiceOverlayVisible") { (visible: Bool) async in
      await MagpieOmniBridgeCoordinator.shared.setVoiceOverlayVisible(visible)
    }
    AsyncFunction("dictationStart") { (value: [String: Any]) async throws in
      let input = try magpieDecode(MagpieDictationRequest.self, value)
      try await MagpieOmniBridgeCoordinator.shared.dictationStart(input)
    }
    AsyncFunction("dictationStop") { (id: String) async in await MagpieOmniBridgeCoordinator.shared.dictationStop(id) }
    AsyncFunction("dictationCancel") { (id: String) async in await MagpieOmniBridgeCoordinator.shared.dictationCancel(id) }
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
