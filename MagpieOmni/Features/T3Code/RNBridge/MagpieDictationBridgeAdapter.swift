import Foundation
import Combine

@MainActor protocol MagpieDictationDriver: AnyObject {
  var event: (@MainActor (String, String?, Double?) -> Void)? { get set }
  var partial: (@MainActor (String) -> Void)? { get set }
  func start(locale: String) async
  func stop()
  func cancel()
}
@MainActor final class MagpieLocalDictationDriver: MagpieDictationDriver {
  private let speech = LocalDictation()
  private var observation: AnyCancellable?
  private var revision = 0
  var event: (@MainActor (String, String?, Double?) -> Void)?
  var partial: (@MainActor (String) -> Void)?
  init() {
    speech.event = { [weak self] kind, text, level in self?.event?(kind, text, level) }
  }
  func start(locale: String) async {
    revision += 1
    let active = revision
    speech.text = ""
    observation = speech.$text.dropFirst().sink { [weak self] text in
      Task { @MainActor [weak self] in
        guard let self, self.revision == active else { return }
        self.partial?(text)
      }
    }
    await speech.start(locale: locale, freshGestureAfterPermissions: true)
  }
  func stop() { speech.stop() }
  func cancel() { revision += 1; observation = nil; speech.cancel() }
}
@MainActor final class MagpieDictationBridgeAdapter {
  private let driver: any MagpieDictationDriver
  private var requestId: String?
  private var handle: MagpieSessionHandle?
  private var revision = 0
  var emit: @MainActor (MagpieBridgeDictationEvent) -> Void = { _ in }
  init(driver: any MagpieDictationDriver) { self.driver = driver }
  convenience init() { self.init(driver: MagpieLocalDictationDriver()) }
  func start(requestId: String, locale: String?, handle: MagpieSessionHandle) async throws {
    guard !requestId.isEmpty else { throw MagpieBridgeError.invalidRequest }
    cancelAll()
    self.requestId = requestId; self.handle = handle
    let active = revision
    driver.event = { [weak self] kind, text, level in
      guard let self, self.revision == active, self.requestId == requestId else { return }
      let mapped = kind == "permission-ready" ? "permissionReady" : kind
      guard ["recording", "level", "partial", "final", "error", "permissionReady"].contains(mapped) else { return }
      self.emit(MagpieBridgeDictationEvent(requestId: requestId, hostId: handle.hostId, generation: handle.generation,
        type: mapped, text: ["partial", "final"].contains(mapped) ? text : nil, level: level,
        code: mapped == "error" ? "dictationFailed" : nil))
      if ["final", "error", "permissionReady"].contains(mapped) {
        self.requestId = nil; self.handle = nil
      }
    }
    driver.partial = { [weak self] text in
      guard let self, self.revision == active, self.requestId == requestId, !text.isEmpty else { return }
      self.emit(MagpieBridgeDictationEvent(requestId: requestId, hostId: handle.hostId, generation: handle.generation, type: "partial", text: text))
    }
    await driver.start(locale: locale ?? "")
  }
  func owns(hostId: String, generation: Int) -> Bool {
    handle?.hostId == hostId && handle?.generation == generation
  }
  func stop(_ request: MagpieDictationRequest) {
    if requestId == request.requestId, owns(hostId: request.hostId, generation: request.generation) { driver.stop() }
  }
  func cancel(_ request: MagpieDictationRequest) {
    if requestId == request.requestId, owns(hostId: request.hostId, generation: request.generation) { cancelAll() }
  }
  func cancelAll() {
    revision += 1; requestId = nil; handle = nil
    driver.event = nil; driver.partial = nil; driver.cancel()
  }
}
