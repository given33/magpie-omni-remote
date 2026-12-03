import CryptoKit
import Foundation
import UIKit

/// A small thread-safe mirror of the most recent results so a first frame can read a warm
/// entry synchronously, without hopping onto the actor and without a blank leading frame.
private final class OmniRenderWarm<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Data: Value] = [:]

    func read(_ key: Data) -> Value? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    func write(_ key: Data, _ value: Value) {
        lock.lock(); defer { lock.unlock() }
        values[key] = value
    }

    func remove(_ key: Data) {
        lock.lock(); defer { lock.unlock() }
        values.removeValue(forKey: key)
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        values.removeAll()
    }
}

/// Each result type has its own byte budget. Concurrent misses share a parse.
actor OmniRenderCache<Value: Sendable> {
    private struct Entry { let value: Value; let cost: Int; var access: UInt64 }
    private var entries: [Data: Entry] = [:]
    private var pending: [Data: Task<Value, Never>] = [:]
    private var bytes = 0, tick: UInt64 = 0, generation: UInt64 = 0
    private let capacity: Int, maxBytes: Int
    private let warm = OmniRenderWarm<Value>()
    private var warning: NSObjectProtocol?
    init(capacity: Int = 128, maxBytes: Int = 4 << 20) {
        self.capacity = capacity; self.maxBytes = maxBytes
    }

    /// The cache key is shared by the actor path and the synchronous peek.
    static func key(for source: String, variant: String = "") -> Data {
        var hash = SHA256()
        hash.update(data: Data("\(variant.utf8.count):\(variant)".utf8)); hash.update(data: Data(source.utf8))
        return Data(hash.finalize())
    }

    /// Synchronous, allocation-light read for the very first frame. Never parses.
    nonisolated func peek(for source: String, variant: String = "") -> Value? {
        warm.read(Self.key(for: source, variant: variant))
    }

    func value(for source: String, variant: String = "", parse: @escaping @Sendable () -> Value) async -> Value {
        if warning == nil {
            let name = await MainActor.run { UIApplication.didReceiveMemoryWarningNotification }
            if warning == nil { warning = NotificationCenter.default.addObserver(forName: name,
                object: nil, queue: nil) { [weak self] _ in Task { await self?.clear() } } }
        }
        let key = Self.key(for: source, variant: variant)
        tick &+= 1
        if var hit = entries[key] { hit.access = tick; entries[key] = hit; return hit.value }
        if let work = pending[key] { return await work.value }
        let version = generation
        let work = Task.detached(priority: .userInitiated, operation: parse)
        pending[key] = work
        let value = await work.value
        guard version == generation else { return value }
        pending.removeValue(forKey: key)
        let cost = source.utf8.count + variant.utf8.count
        guard cost <= maxBytes, capacity > 0 else { return value }
        while entries.count >= capacity || bytes + cost > maxBytes {
            guard let oldest = entries.min(by: { $0.value.access < $1.value.access }) else { break }
            bytes -= oldest.value.cost; entries.removeValue(forKey: oldest.key)
            warm.remove(oldest.key)
        }
        tick &+= 1; entries[key] = Entry(value: value, cost: cost, access: tick); bytes += cost
        warm.write(key, value)
        return value
    }
    func clear() { generation &+= 1; pending.removeAll(); entries.removeAll(); bytes = 0; warm.clear() }
    var count: Int { entries.count }
}
