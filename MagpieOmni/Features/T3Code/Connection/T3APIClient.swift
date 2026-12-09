import Foundation
import T3MobileCore

extension T3PinnedTransport {
  func hello(_ expected: HostIdentity) async throws -> T3Timed<HelloResponse> {
    let (r, _) = try await request(HelloResponse.self, Wire.hello, "GET")
    try r.value.verify(expected, pin: policy.fingerprint)
    return r
  }
  func pair(_ link: PairLink, name: String) async throws -> PairedHost {
    _ = try await hello(link.host)
    let body = try JSONEncoder().encode(PairRequest(code: link.code, name: name))
    let (r, _) = try await request(PairResponse.self, Wire.pair, "POST", body: body)
    let p = r.value
    try p.verify(link.host)
    guard Wire.validSecret(p.token), !p.deviceId.isEmpty else { throw T3LinkError.response }
    return PairedHost(
      host: p.host, hosts: link.endpoints.map(\.authority), fingerprint: link.pin,
      deviceId: p.deviceId, token: p.token, family: p.family)
  }
  func sync(_ node: PairedHost) async throws -> T3Timed<SyncResponse> {
    _ = try await hello(node.host)
    let (r, _) = try await request(SyncResponse.self, Wire.sync, "GET", token: node.token)
    try r.value.verify(node.host)
    guard r.value.ok else { throw T3LinkError.response }
    return r
  }
  func relayStatus(_ node: PairedHost) async throws -> RelayStatusResponse {
    let (r, _) = try await request(RelayStatusResponse.self, Wire.relayStatus, "GET", token: node.token)
    return r.value
  }
  func checkpoint(_ node: PairedHost, _ value: HandoffRequest) async throws {
    _ = try await hello(node.host)
    let (r, _) = try await request(CheckpointResponse.self, Wire.checkpoint, "POST", token: node.token,
                                   body: JSONEncoder().encode(value))
    guard r.value.ok && r.value.handoffId == value.handoffId else { throw T3LinkError.response }
  }
  func claimedRoute(_ node: PairedHost, _ value: HandoffRequest) async throws -> String {
    _ = try await hello(node.host)
    let (r, _) = try await request(HandoffResponse.self, Wire.claims + value.handoffId, "GET", token: node.token)
    guard let route = r.value.route(for: value) else { throw T3LinkError.response }
    return route
  }
  func handoff(_ node: PairedHost, _ value: HandoffRequest) async throws -> String {
    _ = try await hello(node.host)
    let (r, _) = try await request(HandoffResponse.self, Wire.handoff, "POST", token: node.token,
                                   body: JSONEncoder().encode(value))
    guard let route = r.value.route(for: value) else { throw T3LinkError.response }
    return route
  }
  func unpair(_ node: PairedHost) async throws {
    _ = try await hello(node.host)
    let (r, _) = try await request(UnpairResponse.self, Wire.unpair, "POST", token: node.token)
    guard r.value.ok else { throw T3LinkError.response }
  }
  /// The bearer token stays in the pinned native request; the page receives only its scoped cookie.
  func webSession(_ node: PairedHost) async throws -> BrowserSession {
    _ = try await hello(node.host)
    let (result, response) = try await request(WebSessionResponse.self, Wire.webSession, "POST", token: node.token)
    try result.value.verify(node.host)
    return try BrowserSession(node: node, endpoint: policy.endpoint, meta: result.value, response: response)
  }
}
