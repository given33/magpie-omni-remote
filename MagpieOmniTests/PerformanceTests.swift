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

/// Holds every response until the test has observed the complete concurrent request fan-out.
private final class PrefetchRequestBarrier: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [PrefetchURLProtocol] = []
    private var response: (@Sendable (URLRequest) -> (Int, String))?
    let started: XCTestExpectation

    init(count: Int) {
        started = XCTestExpectation(description: "all independent requests started before any response")
        started.expectedFulfillmentCount = count
    }

    func accept(_ request: PrefetchURLProtocol) {
        let reply = lock.withLock {
            pending.append(request)
            return response
        }
        started.fulfill()
        if let reply { request.reply(reply(request.request)) }
    }

    var paths: [String] { lock.withLock { pending.compactMap { $0.request.url?.path } } }

    func release(_ response: @escaping @Sendable (URLRequest) -> (Int, String)) {
        let requests = lock.withLock {
            self.response = response
            return pending
        }
        for request in requests { request.reply(response(request.request)) }
    }
}

private final class PrefetchURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fixtures: [String: PrefetchRequestBarrier] = [:]

    static func install(_ fixture: PrefetchRequestBarrier, host: String) {
        lock.withLock { fixtures[host] = fixture }
    }
    static func remove(host: String) { _ = lock.withLock { fixtures.removeValue(forKey: host) } }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host?.hasSuffix(".invalid") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let fixture = Self.lock.withLock { Self.fixtures[request.url?.host ?? ""] }
        if let fixture { fixture.accept(self) }
        else { client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)) }
    }
    override func stopLoading() {}
    func reply(_ result: (Int, String)) {
        let response = HTTPURLResponse(url: request.url!, statusCode: result.0, httpVersion: "HTTP/1.1",
                                       headerFields: ["content-type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(result.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class PerformanceTests: XCTestCase {
    @MainActor private func fixtureClient(_ barrier: PrefetchRequestBarrier) -> MagpieAPIClient {
        let host = UUID().uuidString.lowercased() + ".invalid"
        PrefetchURLProtocol.install(barrier, host: host)
        addTeardownBlock { PrefetchURLProtocol.remove(host: host) }
        return MagpieAPIClient(baseURL: URL(string: "https://" + host)!, key: "fixture", sessionFactory: { config, delegate in
            XCTAssertEqual(config.httpMaximumConnectionsPerHost, 12)
            XCTAssertNil(config.urlCache)
            XCTAssertNil(config.urlCredentialStorage)
            config.protocolClasses = [PrefetchURLProtocol.self]
            return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        })
    }

    @MainActor private func connectedApp(client: MagpieAPIClient, prefetch: Bool = false) async throws -> AppModel {
        let domain = "PrefetchTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        addTeardownBlock { UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain) }
        let app = AppModel(defaults: defaults, prefetchOnActivation: prefetch, loadConnection: { _, _, _ in (client, StateDTO()) })
        let activated = await app.activate(id: UUID(), name: "Fixture", urlString: client.baseURL.absoluteString)
        XCTAssertTrue(activated)
        return app
    }

    @MainActor func testAgentsShareActivationPrefetchAndRefreshOnlyOnDemand() async throws {
        let barrier = PrefetchRequestBarrier(count: 6), client = fixtureClient(barrier)
        let app = try await connectedApp(client: client, prefetch: true)
        let model = AgentsViewModel()
        let panels = Task { await model.loadPanels(client: client, app: app) }
        await fulfillment(of: [barrier.started], timeout: 2)
        barrier.release { request in
            switch request.url?.path {
            case "/api/usage": return (200, #"{"calls":1}"#)
            case "/api/usage/quotas": return (200, "[]")
            case "/api/groups": return (200, #"{"groups":[]}"#)
            default: return (200, "{}")
            }
        }
        await panels.value
        await model.loadPanels(client: client, app: app)
        XCTAssertEqual(barrier.paths.count, 6)
        XCTAssertNotNil(app.prefetchedUsage30d)
        XCTAssertNotNil(app.prefetchedQuotas)
        XCTAssertNotNil(app.prefetchedGroups)
        await model.loadPanels(client: client, app: app, force: true)
        XCTAssertEqual(Array(barrier.paths.dropFirst(6)).sorted(), ["/api/groups", "/api/usage", "/api/usage/quotas"])
    }

    @MainActor func testAgentsRequestOnlyMissingPanel() async throws {
        let barrier = PrefetchRequestBarrier(count: 1), client = fixtureClient(barrier)
        let app = try await connectedApp(client: client)
        app.prefetchedUsage30d = UsageDTO(calls: 1)
        app.prefetchedQuotas = []
        let model = AgentsViewModel()
        let load = Task { await model.loadPanels(client: client, app: app) }
        await fulfillment(of: [barrier.started], timeout: 2)
        barrier.release { _ in (200, #"{"groups":[]}"#) }
        await load.value
        XCTAssertEqual(barrier.paths, ["/api/groups"])
        XCTAssertNotNil(app.prefetchedGroups)
    }

    @MainActor func testAgentsPanelsFanOutAndRenderMemoryCacheBeforeResponses() async throws {
        let barrier = PrefetchRequestBarrier(count: 3), client = fixtureClient(barrier)
        let app = try await connectedApp(client: client)
        app.prefetchedUsage30d = try JSONDecoder().decode(UsageDTO.self, from: Data(#"{"agents":[{"id":"cached-agent","calls":3}]}"#.utf8))
        app.prefetchedQuotas = [QuotaItemDTO(provider: "fixture", name: "cached-quota")]
        app.prefetchedGroups = try JSONDecoder().decode(GroupsResponseDTO.self, from: Data(#"{"groups":[{"id":"cached","ref":"cached","name":"Cached"}]}"#.utf8))
        let model = AgentsViewModel()
        let task = Task { await model.loadPanels(client: client, app: app, force: true) }
        await fulfillment(of: [barrier.started], timeout: 2)
        XCTAssertEqual(Set(barrier.paths), ["/api/usage", "/api/usage/quotas", "/api/groups"])
        XCTAssertEqual(model.usageAgents.first?.id, "cached-agent")
        XCTAssertEqual(model.quotas.first?.name, "cached-quota")
        XCTAssertEqual(model.groups.first?.id, "cached")
        barrier.release { request in
            switch request.url?.path {
            case "/api/usage": return (200, #"{"agents":[{"id":"fresh-agent","calls":7}]}"#)
            case "/api/usage/quotas": return (200, #"[{"provider":"fixture","name":"fresh-quota"}]"#)
            default: return (200, #"{"groups":[{"id":"fresh","ref":"fresh","name":"Fresh"}]}"#)
            }
        }
        await task.value
        XCTAssertEqual(model.usageAgents.first?.id, "fresh-agent")
        XCTAssertEqual(app.prefetchedUsage30d?.agents?.first?.id, "fresh-agent")
        XCTAssertEqual(app.prefetchedQuotas?.first?.name, "fresh-quota")
        XCTAssertEqual(app.prefetchedGroups?.groups.first?.id, "fresh")
    }

    @MainActor func testUsageAndLedgerFanOutAndRenderMemoryCacheBeforeResponses() async throws {
        let barrier = PrefetchRequestBarrier(count: 3), client = fixtureClient(barrier)
        let app = try await connectedApp(client: client)
        app.prefetchedUsageToday = UsageDTO(calls: 3)
        app.prefetchedQuotas = [QuotaItemDTO(provider: "fixture", name: "cached")]
        let model = UsageViewModel()
        let task = Task { await model.load(client: client, resetLedger: true, app: app) }
        await fulfillment(of: [barrier.started], timeout: 2)
        XCTAssertEqual(Set(barrier.paths), ["/api/usage", "/api/usage/quotas", "/api/usage/requests"])
        XCTAssertEqual(model.usage?.calls, 3)
        XCTAssertEqual(model.quotas.first?.name, "cached")
        barrier.release { request in
            switch request.url?.path {
            case "/api/usage": return (200, #"{"calls":7}"#)
            case "/api/usage/quotas": return (200, #"[{"provider":"fixture","name":"fresh"}]"#)
            default: return (200, #"{"rows":[],"total":0}"#)
            }
        }
        await task.value
        XCTAssertEqual(model.usage?.calls, 7)
        XCTAssertEqual(app.prefetchedUsageToday?.calls, 7)
        XCTAssertEqual(app.prefetchedQuotas?.first?.name, "fresh")
        XCTAssertNotNil(model.ledger)
        XCTAssertFalse(model.isLoading)
        XCTAssertFalse(model.isLedgerLoading)
    }

    @MainActor func testDisconnectClearsEveryMemoryPrefetchAndRejectsLateResponses() async throws {
        let barrier = PrefetchRequestBarrier(count: 3), client = fixtureClient(barrier)
        let app = try await connectedApp(client: client)
        app.prefetchedUsage30d = UsageDTO(calls: 1)
        app.prefetchedUsageToday = UsageDTO(calls: 2)
        app.prefetchedQuotas = []
        app.prefetchedGroups = GroupsResponseDTO(groups: [])
        app.prefetchedProviders = ProvidersResponseDTO(providers: [])
        app.prefetchedGatewayDays = ["2026-01-01"]
        let model = AgentsViewModel()
        let task = Task { await model.loadPanels(client: client, app: app, force: true) }
        await fulfillment(of: [barrier.started], timeout: 2)
        app.disconnect()
        barrier.release { request in
            switch request.url?.path {
            case "/api/usage": return (200, #"{"calls":99}"#)
            case "/api/usage/quotas": return (200, "[]")
            default: return (200, #"{"groups":[]}"#)
            }
        }
        await task.value
        XCTAssertNil(app.prefetchedUsage30d)
        XCTAssertNil(app.prefetchedUsageToday)
        XCTAssertNil(app.prefetchedQuotas)
        XCTAssertNil(app.prefetchedGroups)
        XCTAssertNil(app.prefetchedProviders)
        XCTAssertNil(app.prefetchedGatewayDays)
        XCTAssertNil(app.client)
        XCTAssertFalse(app.activationInFlight)
    }

    @MainActor func testGroupProviderAndRoutingCachesRemainVisibleWhenRefreshFails() async throws {
        let barrier = PrefetchRequestBarrier(count: 4), client = fixtureClient(barrier)
        let app = try await connectedApp(client: client)
        app.prefetchedGroups = try JSONDecoder().decode(GroupsResponseDTO.self, from: Data(#"{"groups":[{"id":"cached","ref":"cached","name":"Cached"}]}"#.utf8))
        app.prefetchedProviders = try JSONDecoder().decode(ProvidersResponseDTO.self, from: Data(#"{"providers":[{"id":"cached","name":"Cached"}]}"#.utf8))
        app.prefetchedGatewayDays = ["2026-01-01"]
        let groups = GroupsViewModel(), providers = ProvidersViewModel(), routing = RoutingViewModel()
        let task = Task {
            async let groupLoad: Void = groups.load(client: client, app: app)
            async let providerLoad: Void = providers.load(client: client, app: app)
            async let dayLoad: Void = routing.loadAvailableDays(client: client, app: app)
            _ = await (groupLoad, providerLoad, dayLoad)
        }
        await fulfillment(of: [barrier.started], timeout: 2)
        XCTAssertEqual(groups.groups.first?.id, "cached")
        XCTAssertEqual(providers.providers.first?.id, "cached")
        XCTAssertEqual(routing.availableDays, ["2026-01-01"])
        XCTAssertFalse(groups.isLoading)
        XCTAssertFalse(providers.isLoading)
        barrier.release { _ in (403, #"{"error":"fixture failure"}"#) }
        await task.value
        XCTAssertNil(groups.errorMessage)
        XCTAssertNil(providers.errorMessage)
        XCTAssertEqual(groups.groups.first?.id, "cached")
        XCTAssertEqual(providers.providers.first?.id, "cached")
        XCTAssertEqual(app.prefetchedGatewayDays, ["2026-01-01"])
    }

    @MainActor func testFailedPanelRefreshKeepsCachedSiblings() async throws {
        let barrier = PrefetchRequestBarrier(count: 3), client = fixtureClient(barrier)
        let app = try await connectedApp(client: client)
        app.prefetchedUsage30d = UsageDTO(calls: 3)
        app.prefetchedQuotas = [QuotaItemDTO(provider: "fixture", name: "cached")]
        app.prefetchedGroups = GroupsResponseDTO(groups: [])
        let model = AgentsViewModel()
        let task = Task { await model.loadPanels(client: client, app: app, force: true) }
        await fulfillment(of: [barrier.started], timeout: 2)
        barrier.release { request in
            request.url?.path == "/api/usage" ? (200, #"{"calls":7}"#) : (403, #"{"error":"fixture failure"}"#)
        }
        await task.value
        XCTAssertEqual(app.prefetchedUsage30d?.calls, 7)
        XCTAssertEqual(model.quotas.first?.name, "cached")
        XCTAssertEqual(app.prefetchedQuotas?.first?.name, "cached")
        XCTAssertNotNil(app.prefetchedGroups)
        XCTAssertFalse(model.isLoadingPanels)
    }

    @MainActor func testNewActivationClearsCachesBeforeItCommitsAndRejectsPreviousToken() async throws {
        let barrier = PrefetchRequestBarrier(count: 3), client = fixtureClient(barrier)
        let app = try await connectedApp(client: client)
        app.prefetchedUsage30d = UsageDTO(calls: 1)
        app.prefetchedUsageToday = UsageDTO(calls: 2)
        app.prefetchedQuotas = []
        app.prefetchedGroups = GroupsResponseDTO(groups: [])
        app.prefetchedProviders = ProvidersResponseDTO(providers: [])
        app.prefetchedGatewayDays = ["2026-01-01"]
        let oldToken = app.activationToken
        let model = AgentsViewModel()
        let task = Task { await model.loadPanels(client: client, app: app, force: true) }
        await fulfillment(of: [barrier.started], timeout: 2)
        // Reusing the same fixture client proves token isolation independently of object identity.
        let activated = await app.activate(id: UUID(), name: "Next", urlString: client.baseURL.absoluteString)
        XCTAssertTrue(activated)
        XCTAssertFalse(app.acceptsPrefetch(from: client, token: oldToken))
        barrier.release { request in
            switch request.url?.path {
            case "/api/usage": return (200, #"{"calls":99}"#)
            case "/api/usage/quotas": return (200, "[]")
            default: return (200, #"{"groups":[]}"#)
            }
        }
        await task.value
        XCTAssertNil(app.prefetchedUsage30d)
        XCTAssertNil(app.prefetchedUsageToday)
        XCTAssertNil(app.prefetchedQuotas)
        XCTAssertNil(app.prefetchedGroups)
        XCTAssertNil(app.prefetchedProviders)
        XCTAssertNil(app.prefetchedGatewayDays)
    }

    @MainActor func testActivationDoesNotAwaitFX() async throws {
        let barrier = PrefetchRequestBarrier(count: 1), client = fixtureClient(barrier)
        let domain = "PrefetchFXTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let snapshot = try JSONDecoder().decode(StateDTO.self, from: Data(#"{"agents":[],"settings":{"currency":"cny"}}"#.utf8))
        let app = AppModel(defaults: defaults, loadConnection: { _, _, _ in (client, snapshot) })
        let activated = expectation(description: "activation completes without FX response")
        let task = Task {
            let success = await app.activate(id: UUID(), name: "Fixture", urlString: client.baseURL.absoluteString)
            XCTAssertTrue(success)
            activated.fulfill()
        }
        await fulfillment(of: [activated, barrier.started], timeout: 2)
        XCTAssertTrue(app.isConnected)
        XCTAssertFalse(app.activationInFlight)
        app.disconnect()
        barrier.release { _ in (200, #"{"currency":"cny","fx":{"rate":7.2}}"#) }
        await task.value
        XCTAssertNil(app.cachedFXRate)
        XCTAssertNil(app.state)
    }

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
        for index in 0..<5 { cache.save("t3:\(index)", rows: Array(repeating: one, count: 300)) }
        let bounded = await cache.load("t3:4"); XCTAssertEqual(bounded?.count, OmniSnapshotCache.rowLimit)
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
