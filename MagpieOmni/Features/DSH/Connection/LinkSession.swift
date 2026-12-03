import Foundation
import Combine
import Network
import DSHCore

/// One logical-stream frame from the desktop (DSH remote.mux protocol).
struct MuxFrame: Sendable {
    enum Kind: Sendable { case item(JSON), end, error(code: String, message: String) }
    let streamID: String
    let kind: Kind
}

/// Keeps one paired desktop connected: finds the address that answers, checks
/// the token, holds the WebSocket, pings it and reconnects with backoff. It
/// knows nothing about sessions; the store opens streams in `onOpen` and calls
/// `markOnline()` when the `$events` ready frame arrives.
@MainActor final class LinkSession: ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting(attempt: Int)
        case online
        case waiting(retryIn: Int, reason: String)
        case unpaired
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var endpoint: DSHCore.Endpoint?
    @Published private(set) var lastError: String?
    private(set) var desktop: PairedDesktop
    private(set) var canWrite = false
    private(set) var canUseTerminal = false

    var onOpen: (() async -> Void)?
    var onFrames: (([MuxFrame]) -> Void)?
    /// A connection ended; data on screen is now stale until the next snapshot.
    var onClose: (() -> Void)?
    /// The preferred endpoint changed; persist the desktop.
    var onDesktopUpdate: ((PairedDesktop) -> Void)?

    private let lease: NodeSessionLease<PinnedTransport>
    var transport: PinnedTransport { lease.value }
    private var socket: URLSessionWebSocketTask?
    private var supervisor: Task<Void, Never>?
    private var sleeper: Task<Void, Never>?
    private let retry = FastReconnectPolicy()

    init(desktop: PairedDesktop) {
        self.desktop = desktop
        lease = PinnedTransport.lease(desktop)
    }

    var isOnline: Bool { phase == .online }

    func start() {
        guard phase != .unpaired else { return }
        if supervisor != nil { retryNow(); return }
        supervisor = Task { [weak self] in await self?.supervise() }
    }

    func stop() {
        supervisor?.cancel(); supervisor = nil
        sleeper?.cancel()
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
        endpoint = nil; canWrite = false
        onClose?()
        if phase != .unpaired { phase = .idle }
    }

    /// Skip the remaining backoff (pull to refresh, app became active, network back).
    func retryNow() { sleeper?.cancel() }

    /// Drop the current socket; the supervisor reconnects and every stream is reopened.
    func restart() { socket?.cancel(with: .goingAway, reason: nil) }

    func markOnline() { retry.reset(); phase = .online; lastError = nil }

    /// Tell the desktop to forget this phone, then stop.
    func forget() async {
        if let endpoint { await LinkClient(transport: transport, base: endpoint.baseURL, token: desktop.token).unpair() }
        stop()
    }

    func send(_ value: JSON) async throws {
        guard let socket else { throw LinkError.unreachable }
        let text = String(decoding: try value.encoded(), as: UTF8.self)
        try await socket.send(.string(text))
    }

    func open(_ streamID: String, endpoint: String, args: JSON = .object([:])) async throws {
        try await send(.object(["type": .string("open"), "streamId": .string(streamID), "endpoint": .string(endpoint),
                                "payload": .object(["args": args])]))
    }

    func cancel(_ streamID: String) async {
        guard !streamID.isEmpty else { return }
        try? await send(.object(["type": .string("cancel"), "streamId": .string(streamID)]))
    }

    func rpc(_ method: String, args: JSON) async throws -> JSON {
        guard let endpoint else { throw LinkError.unreachable }
        return try await LinkClient(transport: transport, base: endpoint.baseURL, token: desktop.token).rpc(method, args: args)
    }

    func uploadFile(_ url: URL, sessionID: String) async throws -> String {
        guard let endpoint else { throw LinkError.unreachable }
        return try await LinkClient(transport: transport, base: endpoint.baseURL, token: desktop.token)
            .uploadFile(url, sessionID: sessionID)
    }

    // MARK: - Supervision

    private func supervise() async {
        var failures = 0
        while !Task.isCancelled {
            phase = .connecting(attempt: failures + 1)
            do {
                try await connectOnce()
                failures = 0
            } catch LinkError.unpaired {
                if Task.isCancelled { return }
                socket = nil; endpoint = nil
                phase = .unpaired; supervisor = nil
                onClose?()
                return
            } catch {
                if Task.isCancelled { return }
                socket = nil; endpoint = nil
                if phase == .online { failures = 0 }
                failures += 1
                canWrite = false
                onClose?()
                let message = (error as? LocalizedError)?.errorDescription ?? LinkError.unreachable.errorDescription!
                lastError = message
                let delay = retry.nextDelay()
                phase = .waiting(retryIn: Int(delay.rounded(.up)), reason: message)
                await pause(delay)
            }
        }
    }

    private func pause(_ seconds: Double) async {
        let t = Task { await retry.wait(seconds) }
        sleeper = t
        await t.value
        sleeper = nil
    }

    private func connectOnce() async throws {
        guard let found = await EndpointRace.first(desktop.candidates, desktopID: desktop.id, transport: transport) else {
            throw LinkError.unreachable
        }
        try Task.checkCancellation()
        let client = LinkClient(transport: transport, base: found.baseURL, token: desktop.token)
        let capabilities = try await client.checkSession(expectedDesktopID: desktop.id)
        try Task.checkCancellation()
        canWrite = capabilities.actions
        canUseTerminal = capabilities.terminal
        let task = client.webSocket()
        socket = task
        endpoint = found
        task.resume()
        if desktop.preferred != found {
            desktop.preferred = found
            onDesktopUpdate?(desktop)
        }
        await onOpen?()
        try await receive(task)
    }

    private func receive(_ task: URLSessionWebSocketTask) async throws {
        let pinger = Task { [weak task] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let task, !Task.isCancelled else { return }
                let alive = await Self.ping(task, timeout: 10)
                if !alive { task.cancel(with: .goingAway, reason: nil); return }
            }
        }
        let handshake = Task { [weak self, weak task] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, let self, self.phase != .online else { return }
            task?.cancel(with: .goingAway, reason: nil)
        }
        defer { pinger.cancel(); handshake.cancel() }
        do {
            let batches = StreamBatchCoalescer.batches(Self.frames(task)) { frame in
                guard case .item(let value) = frame.kind else { return true }
                return value["type"].string != "assistant-stream" || value["frame"]["type"].string != "chunk"
            }
            for try await batch in batches {
                guard socket === task else { return }; onFrames?(batch)
            }
        } catch {
            let reason = task.closeReason.flatMap { String(data: $0, encoding: .utf8) }
            if task.closeCode.rawValue == 4401 || reason == "unpaired" { throw LinkError.unpaired }
            throw error
        }
    }

    private nonisolated static func frames(_ socket: URLSessionWebSocketTask) -> AsyncThrowingStream<MuxFrame, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingOldest(256)) { output in
            let reader = Task {
                do {
                    while !Task.isCancelled {
                        let data: Data
                        switch try await socket.receive() {
                        case .data(let bytes): data = bytes
                        case .string(let text): data = Data(text.utf8)
                        @unknown default: continue
                        }
                        if let frame = try await decode(data), case .dropped = output.yield(frame) {
                            throw URLError(.dataLengthExceedsMaximum)
                        }
                    }
                    output.finish()
                } catch { output.finish(throwing: error) }
            }
            output.onTermination = { @Sendable _ in reader.cancel(); socket.cancel(with: .goingAway, reason: nil) }
        }
    }

    /// Parsed off the main actor: a 100-message snapshot can be a few MB.
    private nonisolated static func decode(_ data: Data) async throws -> MuxFrame? {
        let envelope = try JSON.parse(data)
        let id = envelope["streamId"].string
        switch envelope["type"].string {
        case "item": return MuxFrame(streamID: id, kind: .item(envelope["value"]))
        case "end": return MuxFrame(streamID: id, kind: .end)
        case "error": return MuxFrame(streamID: id, kind: .error(code: envelope["error"]["code"].string, message: envelope["error"]["message"].string))
        default: return nil
        }
    }

    private nonisolated static func ping(_ task: URLSessionWebSocketTask, timeout: Double) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = Once()
            task.sendPing { error in once.run { continuation.resume(returning: error == nil) } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { once.run { continuation.resume(returning: false) } }
        }
    }
}

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard !done else { return }
        done = true; body()
    }
}
