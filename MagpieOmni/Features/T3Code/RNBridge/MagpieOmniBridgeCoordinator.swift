import Foundation
import T3MobileCore

@MainActor final class MagpieOmniBridgeCoordinator {
  static let shared = MagpieOmniBridgeCoordinator()
  var eventSink: (@MainActor (String, Data) -> Void)?
  var onRouteChanged: (@MainActor (MagpieRouteChange) -> Void)?
  var onFirstPaint: (@MainActor (MagpieSessionHandle) -> Void)?
  var onHostAction: (@MainActor (MagpieHostAction.Kind) -> Void)?
  private let credentialProvider: MagpieNativeSessionAdapter.CredentialProvider
  private let sessionFactory: MagpieNativeSessionAdapter.SessionFactory
  private let dictation: MagpieDictationBridgeAdapter
  private var activeState: MagpieHostInitialProps?
  private var activationRevision = 0
  private lazy var network = MagpieNativeSessionAdapter(credentials: credentialProvider, sessionFactory: sessionFactory) { [weak self] name, data in
    await self?.receive(name, data: data)
  }
  init(credentials: @escaping MagpieNativeSessionAdapter.CredentialProvider = { try MagpieNativeSessionAdapter.storedCredential($0) },
      sessionFactory: @escaping MagpieNativeSessionAdapter.SessionFactory = { URLSession(configuration: $0, delegate: $1, delegateQueue: nil) },
      dictation: MagpieDictationBridgeAdapter? = nil) {
    credentialProvider = credentials
    self.sessionFactory = sessionFactory
    self.dictation = dictation ?? MagpieDictationBridgeAdapter()
    self.dictation.emit = { [weak self] event in
      guard let self, self.matches(event.hostId, event.generation), let data = try? JSONEncoder().encode(event) else { return }
      self.eventSink?("dictationEvent", data)
    }
  }
  private func receive(_ name: String, data: Data) {
    // Only activateHost may publish a verified host; an earlier actor activation
    // can finish emitting after another MainActor activation has already started.
    guard name != "hostStateChanged", let handle = try? JSONDecoder().decode(MagpieSessionHandle.self, from: data),
      matches(handle.hostId, handle.generation) else { return }
    eventSink?(name, data)
  }
  private func matches(_ hostId: String, _ generation: Int) -> Bool {
    activeState?.hostId == hostId && activeState?.generation == generation
  }
  @discardableResult func activateHost(hostId: String, httpBaseUrl: String, environmentId: String,
      initialThreadId: String? = nil, bottomTabInset: Double = 0, colorScheme: String? = nil) async throws -> MagpieHostInitialProps {
    activationRevision += 1
    let revision = activationRevision
    activeState = nil; dictation.cancelAll()
    eventSink?("hostStateChanged", Data("null".utf8))
    let state = try await network.activateHost(hostId: hostId, httpBaseUrl: httpBaseUrl, environmentId: environmentId,
      initialThreadId: initialThreadId, bottomTabInset: bottomTabInset, colorScheme: colorScheme)
    guard activationRevision == revision else { throw MagpieBridgeError.staleGeneration }
    activeState = state
    eventSink?("hostStateChanged", try JSONEncoder().encode(state))
    return state
  }
  func deactivate() async {
    activationRevision += 1; activeState = nil; dictation.cancelAll()
    eventSink?("hostStateChanged", Data("null".utf8))
    await network.deactivate()
  }
  func getHostState() -> MagpieHostInitialProps? { activeState }
  func fetch(_ request: MagpieBridgeFetchRequest) async throws -> MagpieBridgeFetchResponse {
    do {
      let result = try await network.fetch(request)
      guard matches(request.hostId, request.generation) else { throw MagpieBridgeError.staleGeneration }
      return result
    } catch let error as MagpieBridgeError { throw error }
    catch { throw MagpieBridgeError.transportFailed }
  }
  func cancelFetch(_ requestId: String) async { await network.cancelFetch(requestId) }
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
  func wsOpen(_ request: MagpieBridgeWSRequest) async throws {
    do { try await network.wsOpen(request) }
    catch let error as MagpieBridgeError { throw error }
    catch { throw MagpieBridgeError.transportFailed }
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
  func notifyFirstPaint(_ request: MagpieSessionHandle) throws {
    guard matches(request.hostId, request.generation) else { throw MagpieBridgeError.staleGeneration }
    onFirstPaint?(request)
  }
  func requestHostAction(_ request: MagpieHostAction) throws {
    if request.kind == .handoff, activeState?.permissions.actions != true { throw MagpieBridgeError.permissionDenied }
    onHostAction?(request.kind)
  }
}

#if canImport(ExpoModulesCore)
@preconcurrency import ExpoModulesCore

private func magpieDecode<T: Decodable>(_ type: T.Type, _ value: [String: Any]) throws -> T {
  do { return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value)) }
  catch { throw MagpieBridgeError.invalidRequest }
}
private func magpieEncode<T: Encodable>(_ value: T) throws -> [String: Any] {
  do { return try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] ?? [:] }
  catch { throw MagpieBridgeError.transportFailed }
}
// Expo emits through a thread-safe AppContext. This final module adds no mutable
// storage; all session and event-sink state belongs to the MainActor coordinator.
public final class MagpieOmniBridgeModule: Module, @unchecked Sendable {
  public func definition() -> ModuleDefinition {
    Name("MagpieOmniBridge")
    Events("hostStateChanged", "wsOpen", "wsMessage", "wsClose", "wsError", "dictationEvent")
    OnCreate { [weak self] in
      Task { @MainActor [weak self] in
        MagpieOmniBridgeCoordinator.shared.eventSink = { [weak self] name, data in
          if name == "hostStateChanged", data == Data("null".utf8) {
            self?.appContext?.eventEmitter?.sendEvent(withName: name, body: NSNull())
          } else if let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            self?.sendEvent(name, body)
          }
        }
      }
    }
    OnDestroy {
      Task { @MainActor in
        MagpieOmniBridgeCoordinator.shared.eventSink = nil
        await MagpieOmniBridgeCoordinator.shared.deactivate()
      }
    }
    AsyncFunction("getHostState") { () async throws -> [String: Any]? in
      guard let state = await MagpieOmniBridgeCoordinator.shared.getHostState() else { return nil }
      return try magpieEncode(state)
    }
    AsyncFunction("fetch") { (value: [String: Any]) async throws -> [String: Any] in
      let input = try magpieDecode(MagpieBridgeFetchRequest.self, value)
      return try magpieEncode(await MagpieOmniBridgeCoordinator.shared.fetch(input))
    }
    AsyncFunction("cancelFetch") { (id: String) async in await MagpieOmniBridgeCoordinator.shared.cancelFetch(id) }
    AsyncFunction("downloadToTempFile") { (value: [String: Any]) async throws -> [String: Any] in
      let input = try magpieDecode(MagpieBridgeDownloadRequest.self, value)
      return try magpieEncode(await MagpieOmniBridgeCoordinator.shared.downloadToTempFile(input))
    }
    AsyncFunction("uploadFromFile") { (value: [String: Any]) async throws -> [String: Any] in
      let input = try magpieDecode(MagpieBridgeUploadRequest.self, value)
      return try magpieEncode(await MagpieOmniBridgeCoordinator.shared.uploadFromFile(input))
    }
    AsyncFunction("wsOpen") { (value: [String: Any]) async throws in
      let input = try magpieDecode(MagpieBridgeWSRequest.self, value)
      try await MagpieOmniBridgeCoordinator.shared.wsOpen(input)
    }
    AsyncFunction("wsSend") { (id: String, data: String, binary: Bool) async throws in try await MagpieOmniBridgeCoordinator.shared.wsSend(id, data: data, isBinary: binary) }
    AsyncFunction("wsClose") { (id: String, code: Int?, reason: String?) async in await MagpieOmniBridgeCoordinator.shared.wsClose(id, code: code, reason: reason) }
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
