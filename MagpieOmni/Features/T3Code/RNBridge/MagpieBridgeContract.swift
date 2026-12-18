import Foundation

struct MagpieHostPermissions: Codable, Sendable, Equatable {
  let readOnly: Bool
  let actions: Bool
  let terminal: Bool
}
struct MagpieHostInitialProps: Codable, Sendable, Equatable {
  let embeddedMode: String
  let hostId: String
  let environmentId: String
  let hostLabel: String
  let httpBaseUrl: String
  let wsUrl: String
  let generation: Int
  let permissions: MagpieHostPermissions
  let initialThreadId: String?
  let bottomTabInset: Double
  let colorScheme: String?
}
struct MagpieSessionHandle: Codable, Sendable {
  let hostId: String
  let generation: Int
}
struct MagpieBridgeFetchRequest: Codable, Sendable {
  let requestId: String
  let hostId: String
  let generation: Int
  let url: String
  let method: String
  var headers: [String: String]? = nil
  var bodyBase64: String? = nil
  var timeoutMs: Double? = nil
}
struct MagpieBridgeFetchResponse: Codable, Sendable {
  let requestId: String
  let hostId: String
  let generation: Int
  let status: Int
  let headers: [String: String]
  let bodyBase64: String
  var bodyText: String? = nil
}
struct MagpieBridgeDownloadRequest: Codable, Sendable {
  let requestId: String
  let hostId: String
  let generation: Int
  let url: String
  var headers: [String: String]? = nil
  var suggestedFilename: String? = nil
  var cacheKey: String? = nil
}
struct MagpieBridgeCachedMediaRequest: Codable, Sendable {
  let hostId: String
  let generation: Int
  let cacheKey: String
}
struct MagpieBridgeCachedMediaResponse: Codable, Sendable {
  let fileUri: String
  let mimeType: String?
  let byteLength: Int
  var dictionary: [String: Any] {
    var result: [String: Any] = ["fileUri": fileUri, "byteLength": byteLength]
    if let mimeType { result["mimeType"] = mimeType }
    return result
  }
}
struct MagpieBridgeDownloadResponse: Codable, Sendable {
  let requestId: String
  let hostId: String
  let generation: Int
  let fileUri: String
  let mimeType: String?
  let byteLength: Int
}
struct MagpieBridgeTransferProgress: Codable, MagpieBridgeEventPayload {
  enum Direction: String, Codable, Sendable { case download, upload }
  let requestId: String
  let hostId: String
  let generation: Int
  let direction: Direction
  let bytesTransferred: Int64
  let totalBytes: Int64
  let bytesPerSecond: Double
  var dictionary: [String: Any] {
    ["requestId": requestId, "hostId": hostId, "generation": generation,
     "direction": direction.rawValue, "bytesTransferred": Double(bytesTransferred),
     "totalBytes": Double(totalBytes), "bytesPerSecond": bytesPerSecond]
  }
}
struct MagpieBridgeUploadRequest: Codable, Sendable {
  let requestId: String
  let hostId: String
  let generation: Int
  let url: String
  var method: String? = nil
  var headers: [String: String]? = nil
  let fileUri: String
  var mimeType: String? = nil
}
struct MagpieBridgeWSRequest: Codable, Sendable {
  let socketId: String
  let hostId: String
  let generation: Int
  let wsUrl: String
  var protocols: [String]? = nil
}
struct MagpieBridgeSocketEvent: Codable, Sendable {
  let socketId: String
  let hostId: String
  let generation: Int
  var data: String? = nil
  var isBinary: Bool? = nil
  var code: String? = nil
}
struct MagpieBridgeSocketClose: Codable, Sendable {
  let socketId: String
  let hostId: String
  let generation: Int
  let code: Int
  let reason: String?
}
struct MagpieBridgeDictationEvent: Codable, Sendable {
  let requestId: String
  let hostId: String
  let generation: Int
  let type: String
  var text: String? = nil
  var level: Double? = nil
  var code: String? = nil
}
struct MagpieDictationRequest: Codable, Sendable {
  let requestId: String
  let hostId: String
  let environmentId: String
  let generation: Int
  var locale: String? = nil
}
struct MagpieRouteChange: Codable, Sendable {
  let hostId: String
  let generation: Int
  let threadId: String
  let route: String
}
struct MagpieHostAction: Codable, Sendable {
  enum Kind: String, Codable, Sendable { case openPairing, retryConnection, openHostSettings, handoff }
  let kind: Kind
}
enum MagpieBridgeError: String, Error, LocalizedError, Sendable {
  case unavailable, invalidRequest, staleGeneration, identityRejected, permissionDenied
  case transportFailed, redirectRejected, pinRejected, cancelled, invalidFile
  var errorDescription: String? { "Magpie bridge: " + rawValue }
}

struct MagpieWebSurfaceRequest: Codable, Sendable {
  let hostId: String
  let generation: Int
  let routePath: String
}
struct MagpieWebSurfaceResponse: Codable, Sendable {
  let url: String
}

// Typed events cross actors before creating the Expo dictionary on MainActor.
protocol MagpieBridgeEventPayload: Encodable, Sendable {
  var hostId: String { get }
  var generation: Int { get }
  var dictionary: [String: Any] { get }
}
extension MagpieHostInitialProps: MagpieBridgeEventPayload {}
extension MagpieBridgeSocketEvent: MagpieBridgeEventPayload {
  var dictionary: [String: Any] {
    var result: [String: Any] = ["socketId": socketId, "hostId": hostId, "generation": generation]
    if let data { result["data"] = data }
    if let isBinary { result["isBinary"] = isBinary }
    if let code { result["code"] = code }
    return result
  }
}
extension MagpieBridgeSocketClose: MagpieBridgeEventPayload {
  var dictionary: [String: Any] {
    var result: [String: Any] = ["socketId": socketId, "hostId": hostId, "generation": generation, "code": code]
    if let reason { result["reason"] = reason }
    return result
  }
}
extension MagpieBridgeDictationEvent: MagpieBridgeEventPayload {
  var dictionary: [String: Any] {
    var result: [String: Any] = ["requestId": requestId, "hostId": hostId, "generation": generation, "type": type]
    if let text { result["text"] = text }
    if let level { result["level"] = level }
    if let code { result["code"] = code }
    return result
  }
}
extension MagpieBridgeFetchResponse {
  var dictionary: [String: Any] {
    var result: [String: Any] = ["requestId": requestId, "hostId": hostId, "generation": generation,
      "status": status, "headers": headers, "bodyBase64": bodyBase64]
    if let bodyText { result["bodyText"] = bodyText }
    return result
  }
}
extension MagpieBridgeDownloadResponse {
  var dictionary: [String: Any] {
    var result: [String: Any] = ["requestId": requestId, "hostId": hostId, "generation": generation,
      "fileUri": fileUri, "byteLength": byteLength]
    if let mimeType { result["mimeType"] = mimeType }
    return result
  }
}
extension MagpieWebSurfaceResponse {
  var dictionary: [String: Any] { ["url": url] }
}
