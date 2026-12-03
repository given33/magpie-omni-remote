import Foundation

/// The borrower retains a lease until its request/socket finishes. Evicting an idle
/// pool entry cannot invalidate a session while another caller is still using it.
final class NodeSessionLease<Value: Sendable>: Sendable {
    let value: Value
    private let close: @Sendable (Value) -> Void
    init(_ value: Value, close: @escaping @Sendable (Value) -> Void) { self.value = value; self.close = close }
    deinit { close(value) }
}

final class NodeSessionPool<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [[String]: NodeSessionLease<Value>] = [:]
    private var order: [[String]] = []
    func acquire(_ key: [String], create: () -> Value, close: @escaping @Sendable (Value) -> Void) -> NodeSessionLease<Value> {
        lock.lock(); defer { lock.unlock() }
        order.removeAll { $0 == key }; order.append(key)
        if let lease = entries[key] { return lease }
        let lease = NodeSessionLease(create(), close: close)
        entries[key] = lease
        if order.count > 32 { entries.removeValue(forKey: order.removeFirst()) }
        return lease
    }
}
