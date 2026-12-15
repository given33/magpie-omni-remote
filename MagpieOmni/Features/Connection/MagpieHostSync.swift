import Foundation
import Observation
import SwiftData
import T3MobileCore

struct MagpieHostConfiguration: Decodable, Sendable {
    let version: Int
    let role: String
    let name: String
    let url: String
    let webKey: String

    static func normalizedURL(_ raw: String) -> String? {
        guard var parts = URLComponents(string: raw), parts.scheme?.lowercased() == "https",
              parts.host?.isEmpty == false, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else { return nil }
        parts.scheme = "https"; parts.host = parts.host?.lowercased()
        if parts.port == 443 { parts.port = nil }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        parts.path += "/"
        return parts.url?.absoluteString
    }
    func validatedURL() throws -> String {
        guard version == 1, FleetNode.Role(rawValue: role) != nil,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.count <= 256, !webKey.isEmpty, webKey.utf8.count <= 8192,
              let result = Self.normalizedURL(url) else { throw T3LinkError.response }
        return result
    }
}

extension T3PinnedTransport {
    func magpieConfiguration(_ node: PairedHost) async throws -> MagpieHostConfiguration? {
        let status = try await sync(node).value
        guard status.actions else { return nil }
        return try await request(MagpieHostConfiguration.self, "/mobile/v1/magpie", "GET", token: node.token).0.value
    }
}

/// Credentials travel only from the pinned native transport into Keychain.
@Observable @MainActor final class MagpieHostSync {
    typealias Fetch = @Sendable (PairedHost) async throws -> MagpieHostConfiguration?
    private(set) var syncing = false
    private(set) var notice: String?
    private let defaults: UserDefaults
    private let fetch: Fetch
    private let saveKey: (String, String) -> Bool
    private let readKey: (String) -> String?
    private let deleteKey: (String) -> Void
    private let now: () -> Date

    init(defaults: UserDefaults = .standard, fetch: @escaping Fetch = MagpieHostSync.fetchPinned,
         saveKey: @escaping (String, String) -> Bool = { KeychainStore.save($0, for: $1) },
         readKey: @escaping (String) -> String? = { KeychainStore.read(for: $0) },
         deleteKey: @escaping (String) -> Void = { KeychainStore.delete(for: $0) },
         now: @escaping () -> Date = Date.init) {
        self.defaults = defaults; self.fetch = fetch; self.saveKey = saveKey
        self.readKey = readKey; self.deleteKey = deleteKey; self.now = now
    }
    nonisolated static func fetchPinned(_ node: PairedHost) async throws -> MagpieHostConfiguration? {
        var failure: (any Error)?
        for address in node.hosts {
            do {
                let endpoint = try T3MobileCore.Endpoint(address)
                let transport = T3PinnedTransport(endpoint, pin: node.fingerprint)
                defer { transport.close() }
                return try await transport.magpieConfiguration(node)
            } catch T3LinkError.status(404) { return nil }
            catch is CancellationError { throw CancellationError() }
            catch { failure = error }
        }
        throw failure ?? T3LinkError.noEndpoint
    }
    func synchronize(nodes: [PairedHost], context: ModelContext, app: AppModel, manual: Bool = false) async {
        await synchronize(nodes: nodes, context: context, manual: manual,
                          activeID: { app.activeID }, activate: { connection in
            guard app.activeID == nil, !app.activationInFlight else { return false }
            return await app.activate(id: connection.id, name: connection.name, urlString: connection.urlString,
                                      fingerprint: connection.pinnedFingerprint, manual: false)
        })
    }
    func synchronize(nodes: [PairedHost], context: ModelContext, manual: Bool = false,
                     activeID: @MainActor () -> UUID?, activate: @MainActor (Connection) async -> Bool) async {
        while syncing {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        guard !Task.isCancelled else { return }
        syncing = true; notice = nil
        defer { syncing = false }
        var imported: [UUID] = []
        for node in nodes {
            guard !Task.isCancelled else { return }
            let digest = Fingerprint.digest(Data((node.host.id + ":" + node.fingerprint).utf8))
            let key = "omni.magpieSync." + digest.map { String(format: "%02x", $0) }.joined()
            let stamp = defaults.object(forKey: key) as? Date
            if !manual, let stamp, now().timeIntervalSince(stamp) < 6 * 3600 { continue }
            // Throttle attempts, including unconfigured/offline hosts, across launches.
            defaults.set(now(), forKey: key)
            do {
                guard let config = try await fetch(node) else { continue }
                try Task.checkCancellation()
                imported.append(try upsert(config, context: context).id)
            } catch T3LinkError.status(404) { continue }
            catch is CancellationError { defaults.removeObject(forKey: key); return }
            catch {
                if Task.isCancelled { defaults.removeObject(forKey: key); return }
                // Never expose endpoint or response bodies (which may contain credentials).
                notice = String(localized: "部分 T3 宿主的 Magpie 配置未能同步，请稍后重试。")
            }
        }
        guard !Task.isCancelled, activeID() == nil, !imported.isEmpty else { return }
        do {
            let all = try context.fetch(FetchDescriptor<Connection>(sortBy: [SortDescriptor(\.sortOrder)]))
            let candidates = all.filter { imported.contains($0.id) }
            // activate validates reachability and signs in; an offline desktop falls back to cloud.
            for role in [FleetNode.Role.desktop, .cloud] {
                for connection in candidates where connection.fleetRole == role.rawValue {
                    guard !Task.isCancelled, activeID() == nil else { return }
                    if await activate(connection) { return }
                }
            }
        } catch { notice = String(localized: "无法读取已同步的 Magpie 连接，请稍后重试。") }
    }
    @discardableResult
    func upsert(_ config: MagpieHostConfiguration, context: ModelContext) throws -> Connection {
        let url = try config.validatedURL()
        let all = try context.fetch(FetchDescriptor<Connection>(sortBy: [SortDescriptor(\.sortOrder)]))
        let existing = all.first { MagpieHostConfiguration.normalizedURL($0.urlString) == url }
        let connection = existing ?? Connection(name: config.name, urlString: url,
                                                sortOrder: (all.map(\.sortOrder).max() ?? -1) + 1)
        let account = connection.id.uuidString
        let previous = readKey(account)
        guard saveKey(config.webKey, account) else { throw T3LinkError.response }
        if existing == nil { context.insert(connection) }
        connection.name = config.name; connection.urlString = url; connection.fleetRole = config.role
        connection.configurationRevision = UUID()
        // Same pairing rule as FleetPanel: one desktop and one cloud share a family.
        // Keep existing families intact and pair only a unique ungrouped counterpart.
        if connection.familyID == nil {
            let peers = all.filter { $0.id != connection.id && $0.familyID == nil &&
                $0.fleetRole != config.role && FleetNode.Role(rawValue: $0.fleetRole ?? "") != nil }
            if peers.count == 1, let peer = peers.first {
                let family = UUID(); connection.familyID = family; peer.familyID = family
            }
        }
        do { try context.save() }
        catch {
            context.rollback()
            if let previous { _ = saveKey(previous, account) } else { deleteKey(account) }
            throw error
        }
        return connection
    }
}
