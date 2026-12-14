import Foundation
import CryptoKit

/// Only explicit display projections cross this disk boundary; DTO credentials never do.
final class MagpieSWRCache: @unchecked Sendable {
    static let shared = MagpieSWRCache()
    struct Snapshot: Codable, Sendable {
        let version: Int
        let binding: String
        let state: StateDTO
        let providers: ProvidersResponseDTO?
        let usage30d: UsageDTO?
        let groups: GroupsResponseDTO?
    }
    private let directory: URL
    private let queue = DispatchQueue(label: "app.magpieomni.swr-cache", qos: .utility)
    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("magpie-swr", isDirectory: true)) {
        self.directory = directory
    }
    static func binding(url: String, fingerprint: String?) -> String {
        SHA256.hash(data: Data((url + "|" + (fingerprint ?? "")).utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }
    func load(id: UUID, binding: String) -> Snapshot? {
        queue.sync {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: file(id).path),
                  let size = attributes[.size] as? NSNumber, size.intValue <= 512 * 1024,
                  let data = try? Data(contentsOf: file(id)),
                  let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
                  snapshot.version == 1, snapshot.binding == binding else { return nil }
            return snapshot
        }
    }
    private static func object<T: Encodable>(_ value: T) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(value), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }
    private static func pick(_ object: [String: Any], _ keys: [String]) -> [String: Any] {
        Dictionary(keys.compactMap { key in object[key].map { (key, $0) } }, uniquingKeysWith: { _, latest in latest })
    }
    static func data(binding: String, state: StateDTO, providers: ProvidersResponseDTO?, usage30d: UsageDTO?, groups: GroupsResponseDTO?) throws -> Data {
        let stateObject = object(state)
        let agents = state.agents.map { agent -> [String: Any] in
            var row = pick(object(agent), ["id", "name", "icon", "wired", "stale", "menu", "cliMissing", "terminal", "openApp", "joined"])
            row["fields"] = [] as [String]
            return row
        }
        var displayState: [String: Any] = ["agents": agents]
        displayState["served"] = stateObject["served"]
        displayState["fx"] = (stateObject["fx"] as? [String: Any]).map { pick($0, ["rate"]) }
        displayState["settings"] = (stateObject["settings"] as? [String: Any]).map { pick($0, ["currency", "timeZone"]) }
        var result: [String: Any] = ["version": 1, "binding": binding, "state": displayState]
        if let providers {
            result["providers"] = ["providers": providers.providers.map { provider in
                pick(object(provider), ["id", "name", "icon", "off", "ready", "exposed"])
            }]
        }
        if let usage30d {
            let source = object(usage30d)
            var usage = pick(source, ["period", "since", "calls", "errors", "retried", "canceled", "input", "output", "cache_read", "cache_write", "reasoning", "cost", "unpriced"])
            usage["agents"] = (source["agents"] as? [[String: Any]])?.map {
                pick($0, ["id", "name", "calls", "errors", "input", "output", "cache_read", "cache_write", "reasoning", "cost"])
            }
            result["usage30d"] = usage
        }
        if let groups {
            result["groups"] = ["groups": groups.groups.map { group in
                pick(object(group), ["id", "ref", "name", "members", "routing", "disabled"])
            }]
        }
        return try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
    }
    func save(id: UUID, binding: String, state: StateDTO, providers: ProvidersResponseDTO?, usage30d: UsageDTO?, groups: GroupsResponseDTO?) {
        guard let data = try? Self.data(binding: binding, state: state, providers: providers, usage30d: usage30d, groups: groups), data.count <= 512 * 1024 else { return }
        let directory = directory, target = file(id)
        queue.async {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch { /* A cache failure never changes the live connection. */ }
        }
    }
    func remove(id: UUID) { queue.sync { _ = try? FileManager.default.removeItem(at: file(id)) } }
}
