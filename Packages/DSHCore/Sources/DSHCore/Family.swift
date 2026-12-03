import Foundation

/// Public metadata returned by the authenticated mobile sync endpoint. Capabilities
/// are additive; peers that omit them still support the original status RPC.
public struct DSHSyncState: Codable, Sendable {
    public struct Peer: Codable, Sendable {
        public let id: String?
        public let role: String?
    }
    public let activeSession: String?
    public let peer: Peer?
    public let capabilities: [String]?
    public var supportsFailover: Bool { capabilities?.contains("failover-v1") == true }
    public let actions: Bool?
    public let terminal: Bool?
}

public struct FamilyGrant: Codable, Sendable {
    public let familyID: String
    public let endpoint: String
    public let fingerprint: String
    public let desktop: PairResponse.Desktop
    public let token: String

    public func destination(for owner: String) throws -> PairedDesktop {
        guard familyID == owner, desktop.id != owner,
              desktop.id.range(of: "^[a-zA-Z0-9_-]{8,64}$", options: .regularExpression) != nil,
              [fingerprint, token].allSatisfy({ $0.range(of: "^[a-zA-Z0-9_-]{43}$", options: .regularExpression) != nil }),
              let route = Endpoint(endpoint), route.kind == .other else { throw PairingError.malformed }
        let offer = PairingOffer(desktopID: desktop.id, desktopName: desktop.name, endpoints: [route], fingerprint: fingerprint, code: "", expiresAt: nil)
        return PairedDesktop(offer: offer, response: PairResponse(desktop: desktop, token: token), preferred: route).preparedCloudGrant()
    }
}

public struct RelayStatus: Decodable, Sendable {
    public let role: String
    public let `protocol`: Int
    public let autoFailover: Bool?
    public let failoverProtocol: Int?
    public let capabilities: [String]?
    public let state: String?
    public let activeSession: String?
    public let peer: DSHSyncState.Peer?

    public func supportsFailover(to target: String) -> Bool {
        role == target && `protocol` == 1 && autoFailover == true && (failoverProtocol == 1 || capabilities?.contains("failover-v1") == true)
    }

    public func canFollow(_ session: String, role target: String, running: Bool) -> Bool {
        guard role == target, `protocol` == 1, peer?.role == nil || peer?.role == (target == "desktop" ? "cloud" : "desktop"), activeSession == nil || activeSession == session else { return false }
        return ["accepted", "running", "auto-taking-over"].contains(state ?? "") || (!running && state == "idle")
    }
}

/// Only accepted claims or synchronised idle sessions may cross the boundary.
public enum RelayClaimStep: Equatable, Sendable {
    case verifySession, awaitReceipt, rejected
    public static func afterRequest(_ state: String) -> Self {
        switch state {
        case "idle", "finished", "accepted": .verifySession
        case "requested", "sealing", "yielded": .awaitReceipt
        default: .rejected
        }
    }
}
