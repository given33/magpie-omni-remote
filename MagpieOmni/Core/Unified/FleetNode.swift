import Foundation

// Transport adapters exchange native values. Each domain owns its credentials and protocol.
enum OmniDomain: String, CaseIterable, Identifiable, Codable, Sendable {
    case magpie, dsh, t3code
    var id: Self { self }
    var title: String { switch self { case .magpie: "Magpie"; case .dsh: "DSH"; case .t3code: "T3 Code" } }
    var icon: String { switch self { case .magpie: "bird"; case .dsh: "terminal"; case .t3code: "chevron.left.forwardslash.chevron.right" } }
}

struct FleetNode: Identifiable, Equatable, Sendable {
    enum Role: String, Sendable { case desktop, cloud }
    enum Health: String, Sendable { case online, degraded, offline, probing }
    let id: UUID
    let name: String
    let role: Role
    let service: OmniDomain
    let endpoints: [URL]
    let familyID: UUID?
    let pinnedFingerprint: String?
    var health: Health = .probing
    var latencyMs: Int?

    static func permits(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host?.isEmpty == false &&
            url.user == nil && url.password == nil && url.query == nil && url.fragment == nil
    }
}

struct ProbeResult: Sendable {
    var health: FleetNode.Health
    var latencyMs: Int?
}

extension FleetNode.Health {
    /// 统一的中文状态文案：界面不再直接展示后端枚举值。
    var label: String {
        switch self {
        case .online: String(localized: "在线")
        case .degraded: String(localized: "降级")
        case .offline: String(localized: "离线")
        case .probing: String(localized: "探测中")
        }
    }
}

protocol OmniServiceAdapter: Sendable {
    var domain: OmniDomain { get }
    func probe(_ node: FleetNode) async -> ProbeResult
    @MainActor func activate(_ node: FleetNode) async -> Bool
}

actor MagpieProbeSessions {
    private var clients: [UUID: (URL, String?, MagpieAPIClient)] = [:]

    func client(for node: FleetNode, at url: URL) throws -> MagpieAPIClient {
        if let (origin, pin, client) = clients[node.id], origin == url, pin == node.pinnedFingerprint { return client }
        let client = try MagpieAPIClient.configured(id: node.id, url: url, fingerprint: node.pinnedFingerprint)
        if clients.count >= 32, let first = clients.keys.first { clients.removeValue(forKey: first) }
        clients[node.id] = (url, node.pinnedFingerprint, client)
        return client
    }
}

struct MagpieFleetAdapter: OmniServiceAdapter {
    let domain = OmniDomain.magpie
    let app: AppModel
    let sessions = MagpieProbeSessions()

    @MainActor func probe(_ node: FleetNode) async -> ProbeResult {
        let clock = ContinuousClock()
        let start = clock.now
        guard let url = node.endpoints.first else { return .init(health: .degraded) }
        if app.activationInFlight && node.id == app.activatingID {
            // Let the foreground login own this node. Other nodes continue probing concurrently.
            for _ in 0..<20 where app.activationInFlight && node.id == app.activatingID {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return .init(health: .degraded) }
            }
            if app.activationInFlight && node.id == app.activatingID { return .init(health: .degraded) }
        }
        if node.id == app.activeID, app.isConnected, app.activeURL == url,
           app.activeFingerprint == node.pinnedFingerprint, let success = app.lastConnectionSuccess,
           success.duration(to: .now) < .seconds(10) { return .init(health: .online) }
        do {
            let client = try await sessions.client(for: node, at: url)
            if !client.hasCookie { try await client.signIn(timeout: 5) }
            _ = try await client.send(.get("/api/state"), as: StateDTO.self, timeout: 5)
            let elapsed = start.duration(to: clock.now).components
            return .init(health: .online, latencyMs: Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000))
        } catch APIError.offline {
            return .init(health: .offline)
        } catch {
            // Trust, authorization and incompatible responses require operator attention.
            return .init(health: .degraded)
        }
    }

    @MainActor func activate(_ node: FleetNode) async -> Bool {
        guard let url = node.endpoints.first else { return false }
        return await app.activate(id: node.id, name: node.name, urlString: url.absoluteString, fingerprint: node.pinnedFingerprint, manual: false)
    }
}
