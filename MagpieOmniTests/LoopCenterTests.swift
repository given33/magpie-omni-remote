import Foundation
import XCTest
@testable import MagpieOmni

private final class LoopTestCredentials: LoopCredentials {
    var values: [UUID: String] = [:]
    func read(_ id: UUID) -> String? { values[id] }
    func save(_ token: String, for id: UUID) -> Bool { values[id] = token; return true }
    func delete(_ id: UUID) { values.removeValue(forKey: id) }
}

private actor LoopTestAPI: LoopAPI {
    private(set) var submissions: [String] = []
    func submitWorkflow(endpoint: LoopEndpointConfig, token: String, title: String, goal: String, kind: LoopWorkflowKind) async throws -> LoopWorkflow {
        submissions.append(token)
        return LoopWorkflow(id: "one", title: title, goal: goal, status: "queued", targetRepo: "default", createdAt: "today", kind: kind, subTasks: [], summary: nil)
    }
    typealias Stream = AsyncThrowingStream<LoopSSEEvent, Error>
    let initial: LoopSnapshotDTO
    let firstStreamError: LoopAPIError?
    private(set) var fetches: [LoopNodeRole] = []
    private(set) var cursors: [Int] = []
    private(set) var cancelled: [LoopNodeRole] = []
    private var feeds: [LoopNodeRole: Stream.Continuation] = [:]

    init(_ initial: LoopSnapshotDTO, firstStreamError: LoopAPIError? = nil) {
        self.initial = initial
        self.firstStreamError = firstStreamError
    }
    func fetchSnapshot(endpoint: LoopEndpointConfig, token: String) async throws -> LoopSnapshotDTO {
        fetches.append(endpoint.role)
        var snapshot = initial
        snapshot.eventId = fetches.count * 100
        return snapshot
    }
    func streamEvents(endpoint: LoopEndpointConfig, token: String, lastEventID: Int) async throws -> Stream {
        cursors.append(lastEventID)
        if cursors.count == 1, let error = firstStreamError { throw error }
        let (stream, feed) = Stream.makeStream()
        feed.onTermination = { @Sendable [weak self] _ in Task { await self?.terminated(endpoint.role) } }
        feeds[endpoint.role] = feed
        return stream
    }
    private func terminated(_ role: LoopNodeRole) { cancelled.append(role) }
    func send(_ frame: LoopSSEEvent, to role: LoopNodeRole) { feeds[role]?.yield(frame) }
    func disconnect(_ role: LoopNodeRole) { feeds[role]?.finish() }
}

@MainActor
final class LoopCenterTests: XCTestCase {
    private let key = "example/mobile#42"
    func testLoopIslandAndShellDetailLinks() throws {
        let attributes = OmniLoopAttributes(workflowId: "build-42", title: "Build", nodeLabel: "阿里云主控")
        XCTAssertEqual(OmniLoopLink(url: try XCTUnwrap(attributes.link)), .workflow("build-42"))
        let pr = OmniLoopLink.pr(key)
        XCTAssertEqual(OmniLoopLink(url: try XCTUnwrap(pr.url)), pr)
        for invalid in ["magpieomni://loop/workflow/", "magpieomni://loop/workflow/a%2Fb", "dshmobile://loop/pr/x",
                        "magpieomni://loop/pr/../x", "magpieomni://loop/pr/x?unexpected"] {
            XCTAssertNil(OmniLoopLink(url: try XCTUnwrap(URL(string: invalid))))
        }
    }
    @MainActor func testSharedVoiceReleaseAndSlideCancellation() {
        var hold = OmniHeldTranscript()
        XCTAssertNil(hold.final("early")); XCTAssertNil(hold.release(cancelled: true)); XCTAssertNil(hold.final("late"))
        hold = OmniHeldTranscript()
        XCTAssertNil(hold.final("draft")); XCTAssertEqual(hold.release(cancelled: false), "draft"); XCTAssertNil(hold.final("duplicate"))
        hold = OmniHeldTranscript()
        XCTAssertNil(hold.release(cancelled: false)); XCTAssertEqual(hold.final("late"), "late")
        XCTAssertEqual(OmniVoiceInput.append(" new ", to: "existing"), "existing\nnew")
        XCTAssertEqual(OmniVoiceInput.append(" ", to: "existing"), "existing")
    }
    func testBudgetAndProactiveSwitchProjection() throws {
        var state = try fixture()
        try state.apply(frame(11, "token_usage", key, ["domain":"prs", "tokenBudget":10, "status":"budget-paused",
            "tokenUsage":["inputTokens":8,"outputTokens":3,"totalTokens":11]]))
        XCTAssertEqual(state.prs[key]?.tokenBudget, 10); XCTAssertEqual(state.prs[key]?.tokenUsage?.totalTokens, 11)
        XCTAssertEqual(state.prs[key]?.status, "budget-paused")
        try state.apply(frame(12, "route_switch", "loop-hard-backend", ["reason":"proactive_quota_watermark", "newMember":"standby",
            "group":["tier":"hard", "status":"ready", "activeMember":"standby", "members":[:]] as [String: Any]]))
        XCTAssertEqual(state.magpieAutoRouting?.switches.last?.displayReason, "主动配额水位切换")
    }
    private func fixture() throws -> LoopSnapshotDTO {
        let url = try XCTUnwrap(Bundle(for: LoopCenterTests.self).url(forResource: "LoopSnapshotV2", withExtension: "json"))
        var json = try String(contentsOf: url, encoding: .utf8)
        for (placeholder, digit) in [("BASE_SHA", "a"), ("HEAD_SHA", "b"), ("MERGE_SHA", "c")] {
            json = json.replacingOccurrences(of: placeholder, with: String(repeating: digit, count: 40))
        }
        return try LoopSnapshotDTO.decode(Data(json.utf8))
    }
    private func frame(_ id: Int, _ type: String, _ key: String, _ data: [String: Any]) throws -> LoopSSEEvent {
        let object: [String: Any] = ["id": id, "type": type, "key": key, "at": "2026-12-01T00:00:00.253119+00:00", "data": data]
        return LoopSSEEvent(id: id, event: type, data: String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self))
    }
    private func endpoint(_ role: LoopNodeRole) throws -> LoopEndpointConfig {
        LoopEndpointConfig(id: UUID(), name: role.title, role: role, url: try LoopAPIClient.validate("https://" + role.node + ".invalid"))
    }
    private func defaults() throws -> UserDefaults {
        let suite = "loop-fixture-" + UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }
    private func eventually(_ predicate: () async -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while !(await predicate()) {
            if ContinuousClock.now >= deadline { XCTFail("Expected state was not observed", file: file, line: line); return }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func testWorkflowDAGAndRouteSwitchReplayOldSnapshot() throws {
        var snapshot = try fixture()
        XCTAssertNil(snapshot.workflows)
        XCTAssertNil(snapshot.magpieAutoRouting)
        let task: [String: Any] = ["id": "a", "title": "Scan", "description": "Read rules", "dependsOn": [],
            "difficultyTier": "fast", "assignedHost": "dsh", "assignedModel": "deepseek-4.1-flash",
            "magpieRouteGroup": "loop-fast-triage", "status": "done", "attempts": 1, "acceptanceCriteria": ["read"], "evidence": ["checked"]]
        var child = task
        child["id"] = "b"; child["dependsOn"] = ["a"]
        let wf: [String: Any] = ["id": "wf", "kind": "general_task", "title": "Plan", "goal": "Collect facts", "status": "running",
            "targetRepo": "default", "createdAt": "today", "subTasks": [child, task]]
        try snapshot.apply(frame(11, "workflow", "wf", wf))
        let group: [String: Any] = ["tier": "fast", "status": "ready", "activeMember": "secondary", "members": ["secondary": ["status": "healthy", "failures": 0, "cooldownUntil": 0]]]
        try snapshot.apply(frame(12, "route_switch", "loop-fast-triage", ["oldMember": "primary", "newMember": "secondary", "reason": "429", "group": group]))
        let reloaded = try LoopSnapshotDTO.decode(JSONEncoder().encode(snapshot))
        XCTAssertEqual(reloaded.workflows?["wf"]?.layers.map { $0.map(\.id) }, [["a"], ["b"]])
        XCTAssertEqual(reloaded.magpieAutoRouting?.groups["loop-fast-triage"]?.activeMember, "secondary")
        XCTAssertEqual(reloaded.magpieAutoRouting?.switches.last?.reason, "429")
    }

    func testWriteCredentialIsNodeBound() async throws {
        let reader = LoopTestCredentials(), writer = LoopTestCredentials(), api = LoopTestAPI(try fixture())
        let store = LoopStore(defaults: try defaults(), credentials: reader, writeCredentials: writer, api: api)
        defer { store.stop() }
        let node = try endpoint(.primary), readValue = UUID().uuidString, writeValue = UUID().uuidString
        try store.save(node, input: readValue, writer: writeValue)
        try await store.submitWorkflow(title: "Test", goal: "Check", kind: .scheduled_goal)
        let used = await api.submissions
        XCTAssertEqual(used, [writeValue]); XCTAssertEqual(reader.read(node.id), readValue)
        try store.save(node, input: "", removeWriter: true)
        XCTAssertFalse(store.canSubmitWorkflow); XCTAssertNil(writer.read(node.id))
    }

    func testServerProjectionFixtureAndTabs() throws {
        let s = try fixture()
        XCTAssertEqual(s.schemaVersion, 2)
        XCTAssertEqual(s.eventId, 10)
        XCTAssertEqual(Set(s.upstreams.keys), Set(LoopSnapshotDTO.projects))
        XCTAssertEqual(LoopTier.allCases.compactMap { s.routing[$0.rawValue]?.model },
                       ["gemini-4-neon", "gpt-6.2-astra", "gpt-6.1-sol", "deepseek-4.1-flash"])
        XCTAssertEqual(s.routing["hard"]?.averageMs, 75)
        XCTAssertEqual(Set(s.decisions.map(\.callId)).count, 1)
        let pr = try XCTUnwrap(s.prs[key]); XCTAssertEqual(pr.difficultyTier, .hard)
        XCTAssertEqual(pr.harmCheck?.reviewedHeadSha, pr.head)
        XCTAssertEqual(pr.evidenceSummary?.commentId, 812); XCTAssertEqual(pr.evidenceSummary?.reviewedBaseSha, pr.base)
        XCTAssertEqual(pr.orchestrationSteps?.map(\.status), ["started", "approved"])
        XCTAssertEqual(pr.memory?.release, "v1.2"); XCTAssertEqual(pr.worktreeStatus, "released")
        XCTAssertEqual(s.reviews.first?.data.findings?["code_correctness"], "Checks passed")
        for node in LoopNodeRole.allCases { XCTAssertEqual(s.deployments[node.node]?["magpie"]?.revision, pr.mergeSha) }
        XCTAssertEqual(s.lessons["smoke-timeout"]?.days.count, 3)
        XCTAssertEqual(s.promotionCandidates["smoke-timeout"]?.target, "docs/code-standards.md")
        XCTAssertEqual(s.digests["2026-11-30"]?.status, "sent")
        XCTAssertEqual(TabStore.defaultPinned, [.agents, .sessions, .library, .providers])
        XCTAssertEqual(TabStore(defaults: try defaults()).unpinnedTabs.first, .loop)
        XCTAssertEqual(MorePage.loop.rawValue, AppPage.loop.rawValue)
    }

    func testSSEFramingAndTruncatedTail() throws {
        var parser = LoopSSEParser()
        let wire = ": heartbeat\r\n\r\nid: 11\r\nevent: pr\rdata: {\"a\":\r\ndata: 2}\n\n: keepalive\n\nid: 12\nevent: pr\ndata: partial"
        let frames = try wire.utf8.compactMap { try parser.consume($0) }
        XCTAssertEqual(frames, [LoopSSEEvent(id: 11, event: "pr", data: "{\"a\":\n2}")])
    }

    func testPartialPRNullsDuplicateAndGap() throws {
        var s = try fixture()
        let next = try frame(11, "pr", key, ["head": "new-head", "status": "preflight", "evidenceSummary": NSNull(), "difficultyTier": NSNull()])
        try s.apply(next); try s.apply(next)
        XCTAssertEqual(s.prs[key]?.head, "new-head")
        XCTAssertNil(s.prs[key]?.evidenceSummary); XCTAssertNil(s.prs[key]?.difficultyTier)
        XCTAssertEqual(s.prs[key]?.memory?.release, "v1.2"); XCTAssertEqual(s.prs[key]?.steps?.last?.id, 11)
        XCTAssertEqual(s.prs[key]?.steps?.count, 3)
        XCTAssertThrowsError(try s.apply(frame(13, "pr", key, [:]))); XCTAssertEqual(s.eventId, 11)
        XCTAssertThrowsError(try s.apply(LoopSSEEvent(id: 12, event: "lesson", data: next.data)))
    }

    func testAllJournalCollectionsAndLimits() throws {
        var s = try fixture()
        func object<T: Encodable>(_ value: T) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        }
        var decision = try object(XCTUnwrap(s.decisions.first)); decision.removeValue(forKey: "id"); decision.removeValue(forKey: "at")
        let review = try object(XCTUnwrap(s.reviews.first).data)
        for _ in 0..<205 {
            try s.apply(frame(s.eventId + 1, "decision", key, decision))
            try s.apply(frame(s.eventId + 1, "review", key, review))
        }
        decision["status"] = "approved"; decision["durationMs"] = 125
        try s.apply(frame(s.eventId + 1, "decision", key, decision))
        XCTAssertEqual(s.routing["hard"]?.calls, 206); XCTAssertEqual(s.routing["hard"]?.averageMs, 100)
        XCTAssertEqual(s.routing["hard"]?.lastRouteGroup, "loop-hard-backend")
        XCTAssertEqual(s.decisions.count, 200); XCTAssertEqual(s.reviews.count, 200); XCTAssertEqual(s.prs[key]?.orchestrationSteps?.count, 100)
        try s.apply(frame(s.eventId + 1, "deploy", key, ["node": "hk-mirror", "service": "magpie", "revision": "previous", "status": "rolled-back"]))
        XCTAssertEqual(s.deployments["hk-mirror"]?["magpie"]?.pr, key)
        var memory = try object(XCTUnwrap(s.upstreams["magpie"])); memory["release"] = "v2"
        try s.apply(frame(s.eventId + 1, "upstream", "magpie", memory)); XCTAssertEqual(s.upstreams["magpie"]?.release, "v2")
        try s.apply(frame(s.eventId + 1, "lesson", "repeat", ["days": ["2026-11-28", "2026-11-29", "2026-11-30"], "detail": "smoke", "promote": true]))
        XCTAssertEqual(s.promotionCandidates["repeat"]?.firstQualifiedOn, "2026-11-30")
        try s.apply(frame(s.eventId + 1, "digest", "2026-12-01", ["status": "unconfigured", "summary": "No delivery"]))
        XCTAssertEqual(s.digests["2026-12-01"]?.status, "unconfigured")
    }

    func testEndpointPolicyHeadersAndStatus() throws {
        for bad in ["http://example.invalid", "https://example.invalid/?q=x", "https://example.invalid/#",
                    "https://example.invalid:pass" + "@example.invalid", "http://localhost.example.invalid"] {
            XCTAssertThrowsError(try LoopAPIClient.validate(bad), bad)
        }
        for good in ["https://example.invalid", "https://example.invalid/prefix", "http://127.0.0.1:18401", "http://localhost"] { XCTAssertNoThrow(try LoopAPIClient.validate(good)) }
        let node = try endpoint(.primary)
        let token = UUID().uuidString
        let request = try LoopAPIClient.request(endpoint: node, token: token, lastEventID: 9)
        XCTAssertEqual(request.url?.path, "/api/v1/loop/events"); XCTAssertEqual(request.value(forHTTPHeaderField: "Last-Event-ID"), "9")
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
        let snap = try LoopAPIClient.request(endpoint: node, token: token)
        XCTAssertEqual(snap.url?.path, "/api/v1/loop/snapshot"); XCTAssertNil(snap.value(forHTTPHeaderField: "Last-Event-ID"))
        for (code, error) in [(400, LoopAPIError.cursorAhead), (401, .unauthorized), (302, .http(302))] {
            let response = try XCTUnwrap(HTTPURLResponse(url: node.url, statusCode: code, httpVersion: nil, headerFields: nil))
            XCTAssertThrowsError(try LoopAPIClient.check(response, streaming: true)) { XCTAssertEqual($0 as? LoopAPIError, error) }
        }
    }

    func testCursorAheadRefetchesThenReconnectsAtLastAppliedEvent() async throws {
        let api = LoopTestAPI(try fixture(), firstStreamError: .cursorAhead)
        let store = LoopStore(defaults: try defaults(), credentials: LoopTestCredentials(), api: api)
        defer { store.stop() }
        try store.save(endpoint(.primary), input: UUID().uuidString)
        try await eventually { store.online }
        let first = await api.cursors; XCTAssertEqual(first, [100, 200])
        try await api.send(frame(201, "pr", key, ["ci": "pending"]), to: .primary)
        try await eventually { store.snapshot?.prs[self.key]?.ci == "pending" }
        await api.disconnect(.primary)
        try await eventually { await api.cursors.count == 3 }
        let cursors = await api.cursors; XCTAssertEqual(cursors, [100, 200, 201])
        let fetches = await api.fetches; XCTAssertEqual(fetches, [.primary, .primary])
    }

    func testUnauthorizedStopsUntilExplicitRefresh() async throws {
        let api = LoopTestAPI(try fixture(), firstStreamError: .unauthorized)
        let store = LoopStore(defaults: try defaults(), credentials: LoopTestCredentials(), api: api)
        defer { store.stop() }
        try store.save(endpoint(.primary), input: UUID().uuidString)
        try await eventually { store.state == .unauthorized }
        XCTAssertEqual(store.message, LoopAPIError.unauthorized.localizedDescription)
        let fetches = await api.fetches; XCTAssertEqual(fetches.count, 1)
        store.refresh(); try await eventually { store.online }
    }

    func testSwitchIsolatesStreamsSecretsAndCountdown() async throws {
        let api = LoopTestAPI(try fixture()), vault = LoopTestCredentials(), defaults = try defaults()
        let store = LoopStore(defaults: defaults, credentials: vault, api: api)
        defer { store.stop() }
        let primary = try endpoint(.primary), mirror = try endpoint(.mirror), token = UUID().uuidString
        try store.save(primary, input: token); try await eventually { store.online }
        let target = try XCTUnwrap(LoopClock.date(try XCTUnwrap(store.snapshot?.nextIpaAt)))
        XCTAssertEqual(store.ipaCountdown(at: target.addingTimeInterval(-604_800)), "7天 0时 0分")
        XCTAssertEqual(store.ipaCountdown(at: target), "已到计划时间")
        XCTAssertEqual(LoopClock.nextIPA(after: target).flatMap(LoopClock.date), target.addingTimeInterval(604_800))
        try store.save(mirror, input: UUID().uuidString)
        XCTAssertNil(store.snapshot); XCTAssertNil(store.latencyMs)
        try await eventually { store.online }; try await eventually { await api.cancelled.contains(.primary) }
        try await api.send(frame(201, "pr", key, ["ci": "stale"]), to: .primary)
        try await api.send(frame(201, "pr", key, ["ci": "mirror-only"]), to: .mirror)
        try await eventually { store.snapshot?.prs[self.key]?.ci == "mirror-only" }
        store.select(.primary); XCTAssertNil(store.snapshot)
        try await eventually { store.online }; try await eventually { await api.cancelled.contains(.mirror) }
        let cursors = await api.cursors; XCTAssertEqual(cursors, [100, 200, 300])
        let stored = try XCTUnwrap(defaults.data(forKey: "magpie.loop.nodes.v2"))
        XCTAssertFalse(String(decoding: stored, as: UTF8.self).contains(token))
        XCTAssertTrue(vault.read(primary.id) == token)
        let changed = LoopEndpointConfig(id: primary.id, name: primary.name, role: .primary, url: mirror.url)
        XCTAssertThrowsError(try store.save(changed, input: ""))
        try store.delete(.primary); XCTAssertNil(vault.read(primary.id)); XCTAssertNil(store.snapshot)
        XCTAssertEqual(LoopStore(defaults: defaults, credentials: vault, api: api).endpoints, [mirror])
    }
}
