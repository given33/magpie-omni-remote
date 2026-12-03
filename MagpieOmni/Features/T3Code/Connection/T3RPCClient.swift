import Foundation
import T3MobileCore

/// One generation owns one authenticated TCP connection. An Exit never resolves a request on its successor.
actor T3RPCClient {
    typealias Events = AsyncThrowingStream<T3Value, Error>
    private let lease: NodeSessionLease<T3PinnedTransport>
    private let socket: URLSessionWebSocketTask
    private let actions: Bool, terminal: Bool
    private var nextID: UInt64 = 0
    private var listeners: [String: Events.Continuation] = [:]
    private var reader: Task<Void, Never>?, heartbeat: Task<Void, Never>?
    private var awaitingPong = false, closed = false

    init(node: PairedHost, endpoint: T3MobileCore.Endpoint, sync: SyncResponse) throws {
        lease = T3PinnedTransport.lease(node, endpoint)
        socket = try lease.value.socket(token: node.token)
        actions = sync.actions; terminal = sync.terminal
    }
    func start() {
        guard reader == nil, !closed else { return }
        socket.maximumMessageSize = 32 * 1024 * 1024
        socket.resume()
        reader = Task { await readLoop() }
        heartbeat = Task {
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(15))
                    guard !awaitingPong else { throw URLError(.timedOut) }
                    awaitingPong = true
                    try await send(.init(.Ping))
                }
            } catch { close(error) }
        }
    }
    private func send(_ frame: T3RPCFrame) async throws {
        guard !closed else { throw URLError(.networkConnectionLost) }
        let bytes = try JSONEncoder().encode(frame)
        try await socket.send(.string(String(decoding: bytes, as: UTF8.self)))
    }
    func stream(_ method: T3Method, _ payload: T3Value = [:]) async throws -> Events {
        try Task.checkCancellation()
        guard method.permitted(actions: actions, terminal: terminal) else { throw T3LinkError.status(403) }
        nextID += 1
        let id = String(nextID), (stream, continuation) = Events.makeStream(bufferingPolicy: .bufferingOldest(256))
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.interrupt(id) } }
        do { try await send(.init(.Request, id: id, method: method, payload: payload)) }
        catch { listeners.removeValue(forKey: id)?.finish(throwing: error); throw error }
        return stream
    }
    func call(_ method: T3Method, _ payload: T3Value = [:]) async throws -> T3Value {
        let events = try await stream(method, payload)
        return try await withThrowingTaskGroup(of: T3Value.self) { group in
            group.addTask {
                for try await result in events { return result }
                try Task.checkCancellation(); throw T3LinkError.response
            }
            group.addTask { try await Task.sleep(for: .seconds(30)); throw URLError(.timedOut) }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw T3LinkError.response }
            return result
        }
    }
    private func interrupt(_ id: String) async {
        guard listeners.removeValue(forKey: id) != nil else { return }
        try? await send(.init(.Interrupt, requestId: id))
    }
    private func readLoop() async {
        do {
            while !Task.isCancelled {
                let bytes: Data
                switch try await socket.receive() {
                case .string(let text): bytes = Data(text.utf8)
                case .data(let data): bytes = data
                @unknown default: throw T3LinkError.response
                }
                for frame in try T3RPCFrame.frames(bytes) {
                    if frame._tag == .Pong { awaitingPong = false; continue }
                    if frame._tag == .Defect || frame._tag == .ClientProtocolError { throw T3LinkError.response }
                    guard let id = frame.requestId, let listener = listeners[id] else { continue }
                    switch frame._tag {
                    case .Chunk:
                        guard let values = frame.values else { throw T3LinkError.response }
                        for value in values {
                            if case .dropped = listener.yield(value) { throw URLError(.dataLengthExceedsMaximum) }
                        }
                        try await send(.init(.Ack, requestId: id))
                    case .Exit:
                        listeners.removeValue(forKey: id)
                        if frame.exit?._tag == "Success" {
                            listener.yield(frame.exit?.value ?? .null); listener.finish()
                        } else { listener.finish(throwing: T3LinkError.rpcRejected) }
                    default: throw T3LinkError.response
                    }
                }
            }
        } catch { close(error) }
    }
    func close(_ error: Error = CancellationError()) {
        guard !closed else { return }; closed = true
        reader?.cancel(); heartbeat?.cancel(); reader = nil; heartbeat = nil
        socket.cancel(with: .goingAway, reason: nil)
        let pending = listeners; listeners.removeAll(); for listener in pending.values { listener.finish(throwing: error) }
    }
}
