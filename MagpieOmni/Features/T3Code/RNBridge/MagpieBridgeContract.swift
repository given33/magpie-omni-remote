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
}
struct MagpieBridgeDownloadRequest: Codable, Sendable {
  let requestId: String
  let hostId: String
  let generation: Int
  let url: String
  var headers: [String: String]? = nil
  var suggestedFilename: String? = nil
}
struct MagpieBridgeDownloadResponse: Codable, Sendable {
  let requestId: String
  let hostId: String
  let generation: Int
  let fileUri: String
  let mimeType: String?
  let byteLength: Int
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
