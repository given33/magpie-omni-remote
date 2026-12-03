import Foundation

/// Exactly one producer and one consumer. A sealed batch applies backpressure until read.
/// An urgent event seals its batch before any later event can enter it.
actor StreamBatchCoalescer<Element: Sendable> {
    typealias Batches = AsyncThrowingStream<[Element], Error>
    private var items: [Element] = [], sealed = false
    private var end: Result<Void, Error>?
    private var reader: CheckedContinuation<[Element]?, Error>?
    private var writer: CheckedContinuation<Void, Never>?
    private var timer: Task<Void, Never>?
    private var serial: UInt = 0

    private func offer(_ value: Element, urgent: Bool) async {
        if sealed { await withCheckedContinuation { writer = $0 } }
        guard end == nil, !Task.isCancelled else { return }
        items.append(value)
        if urgent || items.count == 128 { seal() }
        else if timer == nil {
            let ticket = serial
            timer = Task {
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
                if ticket == serial { seal() }
            }
        }
    }
    private func seal() {
        serial &+= 1; timer?.cancel(); timer = nil
        sealed = !items.isEmpty
        deliver()
    }
    private func deliver() {
        guard let reader else { return }
        if sealed {
            let batch = items; items = []; sealed = false
            self.reader = nil; reader.resume(returning: batch)
            writer?.resume(); writer = nil
        } else if let end {
            self.reader = nil; reader.resume(with: end.map { nil })
        }
    }
    private func finish(_ result: Result<Void, Error>) {
        guard end == nil else { return }; end = result; seal()
        writer?.resume(); writer = nil
    }
    private func next() async throws -> [Element]? {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { reader = $0; deliver() }
    }
    private final class Lifetime: Sendable {
        let pipe: StreamBatchCoalescer
        let producer: Task<Void, Never>
        init(_ pipe: StreamBatchCoalescer, _ producer: Task<Void, Never>) { self.pipe = pipe; self.producer = producer }
        func cancel() { producer.cancel(); Task { [pipe] in await pipe.finish(.failure(CancellationError())) } }
        deinit { cancel() }
    }
    static func batches(_ source: AsyncThrowingStream<Element, Error>, urgent: @escaping @Sendable (Element) -> Bool) -> Batches {
        let pipe = Self()
        let producer = Task {
            do {
                for try await value in source { try Task.checkCancellation(); await pipe.offer(value, urgent: urgent(value)) }
                await pipe.finish(.success(()))
            } catch { await pipe.finish(.failure(error)) }
        }
        let lifetime = Lifetime(pipe, producer)
        return Batches(unfolding: {
            try await withTaskCancellationHandler { try await pipe.next() } onCancel: { lifetime.cancel() }
        })
    }
}
