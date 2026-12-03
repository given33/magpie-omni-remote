import Foundation
import T3MobileCore
import UIKit
import XCTest
@testable import MagpieOmni

private final class ParseCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; calls += 1; return calls }
}

private final class SnapshotWriteRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var writes: [Data.WritingOptions] = []

    func record(_ options: Data.WritingOptions) {
        lock.withLock { writes.append(options) }
    }

    var options: [Data.WritingOptions] { lock.withLock { writes } }
}

final class PerformanceTests: XCTestCase {
    func testT3ResumeRequiresAppliedSnapshotAndMonotonicSequence() {
        var cursor = T3SubscriptionCursor()
        var fields: [String: T3Value] = ["threadId": "fixture"]
        cursor.applied(.integer(17)); cursor.configure(&fields)
        XCTAssertNil(fields["afterSequence"])
        cursor.install(.integer(0)); cursor.applied(.integer(18)); cursor.configure(&fields)
        XCTAssertEqual(fields["afterSequence"], .integer(18))
        XCTAssertEqual(fields["requestCompletionMarker"], .bool(true))
        cursor.applied(.integer(4)); XCTAssertNil(cursor.sequence)
        cursor.install(.integer(33)); cursor.install(.null); XCTAssertNil(cursor.sequence)
    }

    @MainActor func testConcurrentRenderHitsAndLRU() async throws {
        let cache = OmniRenderCache<Int>(capacity: 2, maxBytes: 16)
        let count = ParseCounter()
        await withTaskGroup(of: Int.self) { group in
            for _ in 0..<100 { group.addTask { await cache.value(for: "a") { count.next() } } }
            for await value in group { XCTAssertEqual(value, 1) }
        }
        _ = await cache.value(for: "b") { count.next() }
        let hit = await cache.value(for: "a") { count.next() }; XCTAssertEqual(hit, 1)
        _ = await cache.value(for: "c") { count.next() }
        XCTAssertNil(cache.peek(for: "b"))
        XCTAssertEqual(cache.peek(for: "a"), 1)
        let miss = await cache.value(for: "b") { count.next() }; XCTAssertEqual(miss, 4)
        let slots = await cache.count; XCTAssertEqual(slots, 2)
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        for _ in 0..<50 { if await cache.count == 0 { break }; try await Task.sleep(for: .milliseconds(5)) }
        let remaining = await cache.count; XCTAssertEqual(remaining, 0)
        XCTAssertNil(cache.peek(for: "b"))
    }

    func testWarmRenderValuesRespectByteBudgetAndVariant() async {
        let cache = OmniRenderCache<Int>(capacity: 4, maxBytes: 4)
        _ = await cache.value(for: "abc", variant: "a") { 1 }
        XCTAssertEqual(cache.peek(for: "abc", variant: "a"), 1)
        XCTAssertNil(cache.peek(for: "abc", variant: "b"))
        _ = await cache.value(for: "abc", variant: "b") { 2 }
        XCTAssertNil(cache.peek(for: "abc", variant: "a"))
        XCTAssertEqual(cache.peek(for: "abc", variant: "b"), 2)
    }

    func testTailWindowSharesStorageAndPagesToBeginning() {
        let rows = Array(0..<10_000)
        var window = WindowedHistorySlice()
        XCTAssertEqual(window.visible(rows).first, 9960)
        rows.withUnsafeBufferPointer { source in window.visible(rows).withUnsafeBufferPointer { tail in
            XCTAssertEqual(tail.baseAddress, source.baseAddress?.advanced(by: 9960))
        } }
        while window.limit < rows.count {
            let previous = window.limit
            window.earlier(count: rows.count)
            XCTAssertEqual(window.visible(rows).count, previous + 40)
        }
        XCTAssertEqual(Array(window.visible(rows)), rows)
        window.latest(); XCTAssertEqual(window.visible(rows + [10_000]).last, 10_000)
    }

    func testBurstAndTerminalFlushPreserveOrder() async throws {
        let (input, writer) = AsyncThrowingStream<Int, Error>.makeStream()
        let batches = StreamBatchCoalescer.batches(input, urgent: { $0 == 512 || $0 == 999 })
        for value in 0..<1000 { writer.yield(value) }; writer.finish()
        var received: [Int] = [], commits = 0, sawTerminalBoundary = false
        for try await batch in batches {
            commits += 1; sawTerminalBoundary = sawTerminalBoundary || batch.last == 512
            received += batch
        }
        XCTAssertEqual(received, Array(0..<1000)); XCTAssertLessThanOrEqual(commits, 100)
        XCTAssertTrue(sawTerminalBoundary)
    }

    func testSnapshotClosedSchemaIsolationProtectionAndPurge() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let recorder = SnapshotWriteRecorder()
        let cache = OmniSnapshotCache(directory: root, maxFiles: 2) { data, url, options in
            recorder.record(options)
            try data.write(to: url, options: options)
        }
        let marker = "synthetic-credential-marker"
        let one = OmniPreviewRow(.session, id: marker)
        cache.save("dsh:a", rows: [one]); cache.save("t3:a", rows: [])
        let first = await cache.load("dsh:a"), second = await cache.load("t3:a")
        XCTAssertEqual(first, [one]); XCTAssertEqual(second, [])
        let writes = recorder.options
        XCTAssertEqual(writes.count, 2)
        for options in writes + [OmniSnapshotCache.writeOptions] {
            XCTAssertTrue(options.contains(.atomic))
            XCTAssertTrue(options.contains(.completeFileProtectionUntilFirstUserAuthentication))
        }

        let fm = FileManager.default
        #if targetEnvironment(simulator)
        let probeURL = root.appending(path: "protection-probe")
        try Data([1]).write(to: probeURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let probeProtection = try fm.attributesOfItem(atPath: probeURL.path)[.protectionKey]
        try fm.removeItem(at: probeURL)
        #endif

        let snapshots = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        XCTAssertEqual(snapshots.count, 2)
        for url in snapshots {
            let data = try Data(contentsOf: url)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(marker))
            let objects = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            for row in objects { XCTAssertEqual(Set(row.keys), ["kind", "fingerprint", "active"]) }
            let attrs = try fm.attributesOfItem(atPath: url.path)
            #if targetEnvironment(simulator)
            if attrs[.protectionKey] == nil {
                XCTAssertNil(probeProtection, "Only accept a missing attribute when the control file also omits it")
                continue
            }
            #endif
            XCTAssertEqual(attrs[.protectionKey] as? FileProtectionType, .completeUntilFirstUserAuthentication)
        }
        for _ in 0..<20 { cache.save("dsh:a", rows: [one]) }
        cache.purge("dsh:a")
        let deleted = await cache.load("dsh:a"), sibling = await cache.load("t3:a")
        XCTAssertNil(deleted); XCTAssertEqual(sibling, [])
        for i in 0..<5 { cache.save("loop:\(i)", rows: Array(repeating: one, count: 300)) }
        let bounded = await cache.load("loop:4"); XCTAssertEqual(bounded?.count, OmniSnapshotCache.rowLimit)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 2)
    }

    @MainActor func testReconnectBackoffWakeAndReset() async throws {
        let retry = FastReconnectPolicy()
        XCTAssertEqual(retry.nextDelay(jitter: 1), 0.15, accuracy: 0.00001)
        XCTAssertEqual(retry.nextDelay(jitter: 0.8), 0.24, accuracy: 0.00001)
        for _ in 0..<10 { XCTAssertLessThanOrEqual(retry.nextDelay(jitter: 1.2), 10) }
        let start = ContinuousClock.now
        async let wake: Void = retry.wait(10)
        try await Task.sleep(for: .milliseconds(20)); FastReconnectPolicy.networkReturned()
        await wake
        XCTAssertLessThan(start.duration(to: .now), .seconds(1))
        XCTAssertEqual(retry.nextDelay(), 0.15)
    }
}
