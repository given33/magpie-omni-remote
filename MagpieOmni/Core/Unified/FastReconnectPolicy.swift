import Foundation
import Network

/// One path observer per process. A foreground or satisfied-path transition wakes all waiters.
@MainActor final class FastReconnectPolicy {
    private static let monitor: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            if path.status == .satisfied { Task { @MainActor in networkReturned() } }
        }
        monitor.start(queue: DispatchQueue(label: "omni.reconnect.path"))
        return monitor
    }()
    private static var epoch: UInt = 0
    private static var sleepers: [UUID: Task<Void, Never>] = [:]
    private var observedEpoch = FastReconnectPolicy.epoch
    private var attempt = 0
    init() { _ = Self.monitor }

    static func networkReturned() {
        epoch &+= 1
        for task in sleepers.values { task.cancel() }
    }
    func reset() { attempt = 0; observedEpoch = Self.epoch }
    func nextDelay(jitter: Double = .random(in: 0.8...1.2)) -> Double {
        if observedEpoch != Self.epoch { reset() }
        defer { attempt = min(attempt + 1, 7) }
        return attempt == 0 ? 0.15 : min(10, 0.15 * pow(2, Double(attempt)) * jitter)
    }
    func wait(_ seconds: Double) async {
        let id = UUID()
        let task = Task { do { try await Task.sleep(for: .seconds(seconds)) } catch {} }
        Self.sleepers[id] = task
        defer { Self.sleepers.removeValue(forKey: id) }
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
}
