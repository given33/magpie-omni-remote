import Foundation
import Security
import T3MobileCore

struct T3NotificationStatus: Decodable, Sendable {
  let enabled: Bool
  let barkServer: String
  let legacyAvailable: Bool
  let listening: Bool
  let deliveryFailed: Bool
}

extension T3PinnedTransport {
  func notifications(_ node: PairedHost, operation: String?, server: String, deviceKey: String) async throws -> T3NotificationStatus {
    let data = try operation.map { operation in
      try JSONEncoder().encode(["op": operation, "barkServer": server, "deviceKey": deviceKey])
    }
    let (response, _) = try await request(T3NotificationStatus.self, "/mobile/v1/task-notifications",
                                          operation == nil ? "GET" : "POST", token: node.token, body: data)
    return response.value
  }
}

struct T3Timed<Value> {
  let value: Value
  let latencyMs: Int
}
extension T3Timed: Sendable where Value: Sendable {}

enum T3LinkError: LocalizedError {
  case response, rpcRejected, checkpoint
  case status(Int)
  case pinRejected(String, Int)
  case probes([String])
  case noEndpoint
  var errorDescription: String? {
    switch self {
    case .checkpoint: return "目标尚未确认原生线程接力。请检查租约与同步状态。"
    case .rpcRejected: return "宿主拒绝了这次 RPC 操作。"
    case .response: return "主机返回了无效的会话。"
    case .status(401): return "设备未获授权或授权已撤销，请重新配对或检查 Family 授权。"
    case .status(403): return "请求被拒绝；配对码可能已失效。"
    case .status(429): return "请求过于频繁，请稍后重试。"
    case .status(let n): return "主机请求失败（\(n)）。"
    case let .pinRejected(domain, code): return "TLS 校验失败。请核对证书有效期和宿主安全码。[\(domain) \(code)]"
    case .probes(let attempts): return attempts.joined(separator: "\n\n")
    case .noEndpoint: return "没有可用的固定地址，请检查网络和主机。"
    }
  }
}
struct T3PinPolicy: Sendable {
  let endpoint: T3MobileCore.Endpoint, fingerprint: String
  func accepts(_ trust: SecTrust) -> Bool {
    guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
      let leaf = chain.first,
      let actual = Fingerprint.certificatePin(SecCertificateCopyData(leaf) as Data)
    else { return false }
    return actual == fingerprint
  }
  func decision(for challenge: URLAuthenticationChallenge)
    -> (URLSession.AuthChallengeDisposition, URLCredential?)
  {
    let space = challenge.protectionSpace
    let brackets = CharacterSet(charactersIn: "[]")
    guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
      space.proxyType == nil,
      space.host.lowercased().trimmingCharacters(in: brackets)
        == endpoint.origin.host?.lowercased().trimmingCharacters(in: brackets),
      space.port == (endpoint.origin.port ?? 443), let trust = space.serverTrust, accepts(trust)
    else {
      return (.cancelAuthenticationChallenge, nil)
    }
    return (.useCredential, URLCredential(trust: trust))
  }
}
final class T3PinnedTransport: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  let policy: T3PinPolicy
  private var session: URLSession!
  private static let pool = NodeSessionPool<T3PinnedTransport>()
  static func lease(_ node: PairedHost, _ endpoint: T3MobileCore.Endpoint) -> NodeSessionLease<T3PinnedTransport> {
    pool.acquire([node.host.id, node.deviceId, node.fingerprint, endpoint.authority],
                 create: { T3PinnedTransport(endpoint, pin: node.fingerprint) }, close: { $0.close() })
  }
  init(_ endpoint: T3MobileCore.Endpoint, pin: String) {
    policy = T3PinPolicy(endpoint: endpoint, fingerprint: pin)
    super.init()
    let c = URLSessionConfiguration.ephemeral
    c.httpCookieStorage = nil
    c.httpShouldSetCookies = false
    c.urlCredentialStorage = nil
    c.urlCache = nil
    c.timeoutIntervalForRequest = 5
    c.timeoutIntervalForResource = 8
    c.tlsMinimumSupportedProtocolVersion = .TLSv12
    session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
  }
  func close() { session.invalidateAndCancel() }
  // One transport is bound to a single authority and pin for its entire lifetime.
  private let lock = NSLock()
  private var rejectedTrust = false
  private func trustWasRejected() -> Bool {
    lock.lock(); defer { lock.unlock() }
    return rejectedTrust
  }
  private func respond(_ challenge: URLAuthenticationChallenge,
                       _ completion: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    let (disposition, credential) = policy.decision(for: challenge)
    if disposition == .cancelAuthenticationChallenge && challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
      lock.lock(); rejectedTrust = true; lock.unlock()
    }
    completion(disposition, credential)
  }
  func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    respond(challenge, completionHandler)
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    respond(challenge, completionHandler)
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }

  func request<T: Decodable>(
    _ type: T.Type, _ path: String, _ method: String, token: String? = nil,
    body: Data? = nil
  ) async throws -> (T3Timed<T>, HTTPURLResponse) {
    let u = policy.endpoint.origin.appendingPathComponent(String(path.dropFirst()))
    guard policy.endpoint.matches(u), u.scheme == "https" else { throw T3LinkError.response }
    var req = URLRequest(url: u)
    req.httpMethod = method
    req.httpBody = body
    if body != nil { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
    if let token {
      guard Wire.validSecret(token) else { throw T3LinkError.response }
      req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    }
    let start = ProcessInfo.processInfo.systemUptime
    let data: Data, response: URLResponse
    do { (data, response) = try await session.data(for: req) }
    catch {
      if trustWasRejected() {
        let underlying = error as NSError
        throw T3LinkError.pinRejected(underlying.domain, underlying.code)
      }
      throw error
    }
    guard let http = response as? HTTPURLResponse, http.url == u else { throw T3LinkError.response }
    guard http.statusCode == 200 else { throw T3LinkError.status(http.statusCode) }
    let value = try JSONDecoder().decode(type, from: data)
    return (
      T3Timed(value: value, latencyMs: Int((ProcessInfo.processInfo.systemUptime - start) * 1000)),
      http
    )
  }
  /// Uses the same certificate policy, ephemeral session and redirect rejection as RPC setup.
  func assetBytes(_ path: String, token: String, upload: Data? = nil, mimeType: String = "application/octet-stream") async throws -> Data {
    guard T3AssetPath.accepts(path, upload: upload != nil), Wire.validSecret(token),
          let url = URL(string: path, relativeTo: policy.endpoint.origin)?.absoluteURL,
          url.scheme == "https", policy.endpoint.matches(url) else { throw T3LinkError.response }
    var request = URLRequest(url: url)
    request.httpMethod = upload == nil ? "GET" : "POST"
    request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    if let upload { request.httpBody = upload; request.setValue(mimeType, forHTTPHeaderField: "Content-Type") }
    let (bytes, response) = try await session.bytes(for: request)
    guard let http = response as? HTTPURLResponse, http.url == url else { throw T3LinkError.response }
    guard (200...299).contains(http.statusCode) else { throw T3LinkError.status(http.statusCode) }
    let limit = upload == nil ? 2 * 1024 * 1024 : 64 * 1024
    guard response.expectedContentLength <= Int64(limit) else { throw T3LinkError.response }
    var data = Data()
    for try await byte in bytes {
      guard data.count < limit else { throw T3LinkError.response }
      data.append(byte)
    }
    return data
  }

  func socket(token: String) throws -> URLSessionWebSocketTask {
    guard Wire.validSecret(token), var parts = URLComponents(url: policy.endpoint.origin, resolvingAgainstBaseURL: false), parts.scheme == "https" else { throw T3LinkError.response }
    parts.scheme = "wss"; parts.path = "/ws"
    parts.queryItems = [URLQueryItem(name: "orchestrationProtocol", value: "2")]
    guard let url = parts.url else { throw T3LinkError.response }
    var request = URLRequest(url: url)
    request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    return session.webSocketTask(with: request)
  }
}
