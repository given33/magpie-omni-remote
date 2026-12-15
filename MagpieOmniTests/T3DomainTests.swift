import CryptoKit
import Foundation
import T3MobileCore
import XCTest
@testable import MagpieOmni

final class T3DomainTests: XCTestCase {
    @MainActor private func bridge(_ fixtures: [(PairedHost, SyncResponse)]) throws -> MagpieOmniBridgeCoordinator {
        let answers = try Dictionary(uniqueKeysWithValues: fixtures.map { node, sync in
            let hello: T3Value = ["protocol": .integer(1), "backend": "t3code", "appVersion": "fixture",
                "host": ["id": .string(node.host.id), "role": .string(node.host.role.rawValue), "name": .string(node.host.name)],
                "fingerprint": .string(node.fingerprint)]
            let descriptor: T3Value = ["environmentId": .string(sync.environmentId), "orchestrationProtocolVersion": .integer(2)]
            return (node.hosts[0], [Wire.hello: try JSONEncoder().encode(hello), Wire.sync: try JSONEncoder().encode(sync),
                "/.well-known/t3/environment": try JSONEncoder().encode(descriptor)])
        })
        RNBridgeURLProtocol.install { request in
            guard let url = request.request.url, let name = url.host, let data = answers[name]?[url.path] else {
                request.reply("{}", status: 404)
                return
            }
            request.replyBytes(data, headers: ["content-type": "application/json"])
        }
        return MagpieOmniBridgeCoordinator(credentials: { id in
            guard let fixture = fixtures.first(where: { $0.0.host.id == id }) else { throw MagpieBridgeError.unavailable }
            return fixture.0
        }, sessionFactory: { config, delegate in
            config.protocolClasses = [RNBridgeURLProtocol.self]
            return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        })
    }

    @MainActor func testImmediateRecoveryWithoutCheckpointAndNoSwitchOnSecurityErrors() async throws {
        let (desk, _) = try fixture(.local, .cloud), (cloud, sync) = try fixture(.cloud, .local)
        let endpoint = try T3MobileCore.Endpoint(cloud.hosts[0])
        let failures: [Error] = [T3LinkError.status(502), URLError(.timedOut), T3LinkError.status(401),
                                 T3LinkError.pinRejected("fixture", 1), PairError.identity]
        for (index, error) in failures.enumerated() {
            let domain = "T3DomainTests." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: domain)); defer { defaults.removePersistentDomain(forName: domain) }
            let failure = T3Health.failure(error)
            let store = T3DomainStore(defaults: defaults, loadPairs: { [desk] }, loadGrants: { [desk.host.id: cloud] },
                bridgeCoordinator: try bridge([(cloud, sync)]), measure: { node in
                    node == desk ? failure : T3Health(probe: Probe(endpoint: endpoint, latencyMs: 5, upstreamOk: true), sync: sync, lost: false)
                })
            store.automatic = true; store.selection = "local-thread"
            _ = await store.refresh(desk); await store.recoverUnavailableHost()
            XCTAssertEqual(store.activeHostID, index < 2 ? cloud.host.id : desk.host.id)
            XCTAssertEqual(failure.revoked, index == 2)
            if index < 2 { XCTAssertNil(store.selection) }
        }
    }
    @MainActor func testConcurrentRefreshSharesTheProbeAndReusesItsFreshSuccess() async throws {
        actor Measurement {
            var calls = 0
            private var resume: CheckedContinuation<Void, Never>?
            func sample(endpoint: T3MobileCore.Endpoint, started: XCTestExpectation) async -> T3Health {
                calls += 1
                if calls == 1 {
                    await withCheckedContinuation { continuation in
                        resume = continuation
                        started.fulfill()
                    }
                }
                return T3Health(probe: Probe(endpoint: endpoint, latencyMs: 8, upstreamOk: true), sync: nil, lost: false)
            }
            func finish() { resume?.resume(); resume = nil }
        }
        let counter = Measurement(), endpoint = try T3MobileCore.Endpoint("desk.invalid")
        let started = expectation(description: "first measurement suspended")
        let joined = expectation(description: "second caller entered refresh")
        let node = PairedHost(host: HostIdentity(id: "desk", name: "Fixture", role: .local), hosts: ["desk.invalid"],
                              fingerprint: Fingerprint.encode(Data(repeating: 9, count: 32)),
                              deviceId: "device", token: UUID().uuidString, family: nil)
        let suite = "T3DomainTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = T3DomainStore(defaults: defaults, loadPairs: { [node] }, loadGrants: { [:] }, measure: { _ in
            await counter.sample(endpoint: endpoint, started: started)
        })
        let first = Task { await store.refresh(node, force: true) }
        await fulfillment(of: [started], timeout: 2)
        let second = Task { @MainActor in
            joined.fulfill()
            return await store.refresh(node, force: true)
        }
        await fulfillment(of: [joined], timeout: 2)
        await counter.finish()
        let results = await [first.value, second.value]
        XCTAssertTrue(results.allSatisfy { $0.health == .online })
        _ = await store.refresh(node)
        let calls = await counter.calls
        XCTAssertEqual(calls, 1)
    }

    func testFastRoutePersistsOnlyDigestsAndPrioritizesColdStartWinner() async throws {
        let domain = "FastRouteTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let id = "fixture-node", first = "https://first.invalid", winner = "https://winner.invalid"
        let routes = T3Health.Routes(suiteName: domain)
        await routes.record(winner, for: id)
        let digest: (String) -> String = {
            SHA256.hash(data: Data($0.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let stored = try XCTUnwrap(defaults.persistentDomain(forName: domain))
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored["t3.fastRoute." + digest(id)] as? String, digest(winner))
        XCTAssertFalse(String(describing: stored).contains(id))
        XCTAssertFalse(String(describing: stored).contains(winner))
        XCTAssertFalse(String(describing: stored).contains("https://"))
        let cold = T3Health.Routes(suiteName: domain)
        let addresses = await cold.prioritized([first, winner], for: id)
        XCTAssertEqual(addresses, [winner, first])
        let removed = await cold.prioritized([first], for: id)
        XCTAssertEqual(removed, [first])
        let isolated = await cold.prioritized([first, winner], for: "another-node")
        XCTAssertEqual(isolated, [first, winner])
    }

    func testPairLinksPinAndIdentity() throws {
        let pin = "XNJS-wzokyQ2-vjM0QQJgbie5K1rn-niorfnGqyyfNM"
        let url = "t3mobile://pair?v=1&id=desk&name=Desk&role=local&hosts=host.invalid&pin=" + pin + "&code=" + String(repeating: "a", count: 24)
        let pair = try PairLink(url)
        XCTAssertEqual(pair.safetyCode, "5CD2 52FB 0CE8 9324")
        XCTAssertEqual(pair.endpoints.first?.origin.scheme, "https")
        XCTAssertThrowsError(try PairLink(url + "&role=cloud"))
        XCTAssertThrowsError(try T3MobileCore.Endpoint("http://host.invalid"))
        XCTAssertNil(Fingerprint.spki(rawPoint: Data(repeating: 0, count: 65)))
        XCTAssertNil(Fingerprint.certificatePin(Data([0x30, 0])))
    }
    func testEffectRPCBatchCorrelationAndControlFrames() throws {
        let frame = T3RPCFrame(.Request, id: "7", method: .orchestrationSubscribeThread, payload: ["threadId": "a"])
        let encoded = try JSONEncoder().encode(frame)
        XCTAssertEqual(try T3RPCFrame.frames(encoded), [frame]); XCTAssertEqual(frame.headers, [])
        let data = Data(#"[{"_tag":"Chunk","requestId":"7","values":[{"kind":"synchronized"}]},{"_tag":"Exit","requestId":9,"exit":{"_tag":"Success","value":42}},{"_tag":"Pong"}]"#.utf8)
        let frames = try T3RPCFrame.frames(data)
        XCTAssertEqual(frames.map(\.requestId), ["7", "9", nil]); XCTAssertEqual(frames[0].values?.first?["kind"], "synchronized")
        XCTAssertEqual(frames[1].exit?.value, .integer(42)); XCTAssertEqual(frames[2]._tag, .Pong)
        for kind in [T3RPCFrame.Kind.Ack, .Interrupt, .Ping, .Eof] {
            let f = T3RPCFrame(kind, requestId: kind == .Interrupt || kind == .Ack ? "7" : nil)
            XCTAssertEqual(try T3RPCFrame.frames(JSONEncoder().encode(f)), [f])
        }
        XCTAssertThrowsError(try T3RPCFrame.frames(Data(#"{"_tag":"Exit","requestId":{}}"#.utf8)))
    }
    func testMethodCapabilitiesAndClaimRoutes() {
        for m in T3Method.allCases {
            XCTAssertTrue(m.permitted(actions: true, terminal: true))
            XCTAssertEqual(m.permitted(actions: false, terminal: true), m.permitted(actions: false, terminal: false))
        }
        XCTAssertTrue(T3Method.orchestrationSubscribeThread.permitted(actions: false, terminal: false))
        XCTAssertFalse(T3Method.attachmentsCreateUploadUrl.permitted(actions: false, terminal: false))
        XCTAssertTrue(T3Method.orchestrationDispatchCommand.permitted(actions: true, terminal: false))
        XCTAssertFalse(T3Method.terminalOpen.permitted(actions: true, terminal: false))
        XCTAssertEqual(T3Method(rawValue: "projects.readFile"), .projectsReadFile)
        XCTAssertTrue(T3Method.projectsReadFile.permitted(actions: false, terminal: false))
        for method in [T3Method.threadHandoffOptions, .peerLinksThreadHistoryPage] {
            XCTAssertTrue(method.permitted(actions: false, terminal: false))
        }
        for method in [T3Method.threadHandoffStart, .threadHandoffCancel, .threadHandoffAdopt] {
            XCTAssertFalse(method.permitted(actions: false, terminal: true))
            XCTAssertTrue(method.permitted(actions: true, terminal: false))
        }
        XCTAssertNil(T3Method(rawValue: "server.updateSettings"))
        XCTAssertNil(T3Method(rawValue: "secrets.answerRequest"))
        XCTAssertEqual(Wire.handoffRoute("/env/thread-a", environment: "env"), "/env/thread-a")
        for path in ["//host.invalid/path", "/elsewhere/thread-a", "/env/%2Fsecret", "/relay-inbox/x/y", "/env/a?x"] {
            XCTAssertNil(Wire.handoffRoute(path, environment: "env"))
        }
    }
    func testProbeRankingAndConfirmedLoss() throws {
        let local = Probe(endpoint: try T3MobileCore.Endpoint("localhost"), latencyMs: 50, upstreamOk: true)
        let cloud = Probe(endpoint: try T3MobileCore.Endpoint("cloud.invalid"), latencyMs: 1, upstreamOk: true)
        let down = Probe(endpoint: local.endpoint, latencyMs: 0, upstreamOk: false)
        XCTAssertEqual(Probe.preferred([down, cloud, local])?.endpoint, local.endpoint)
        var policy = FailoverPolicy()
        func round(_ lost: Bool, _ now: Double) -> Bool {
            policy.shouldSwitch(autoFailoverEnabled: true, current: nil, peer: cloud, sameFamily: true, confirmedLoss: lost, now: now)
        }
        XCTAssertFalse(round(true, 1)); XCTAssertFalse(round(false, 2)); XCTAssertFalse(round(true, 3)); XCTAssertTrue(round(true, 4))
        policy.switched(at: 4); XCTAssertFalse(round(true, 5)); XCTAssertFalse(round(true, 6)); XCTAssertTrue(round(true, 34))
    }
    private func fixture(_ role: HostRole, _ peer: HostRole, independent: Bool = false, id: String? = nil) throws -> (PairedHost, SyncResponse) {
        let pin = Fingerprint.encode(Data(repeating: 9, count: 32)), token = String(repeating: "x", count: 43)
        let host: T3Value = ["id": .string(id ?? role.rawValue), "role": .string(role.rawValue), "name": .string(role.rawValue)]
        if independent {
            let sync: T3Value = ["host": host, "actions": .bool(true), "terminal": .bool(false), "ok": .bool(true), "upstreamOk": .bool(true), "environmentId": .string(id ?? role.rawValue), "serverTimeMs": .integer(0)]
            let node = PairedHost(host: try host.decode(HostIdentity.self), hosts: [(id ?? role.rawValue) + ".invalid"], fingerprint: pin, deviceId: UUID().uuidString, token: token, family: nil)
            return (node, try sync.decode(SyncResponse.self))
        }
        let route: T3Value = ["familyId": "family", "role": .string(role.rawValue), "peer": ["id": .string(peer.rawValue), "role": .string(peer.rawValue), "name": "Peer", "displayName": "Peer", "hosts": [.string(peer.rawValue + ".invalid")], "fingerprint": .string(pin)]]
        let relay: T3Value = ["enabled": .bool(true), "role": .string(role.rawValue), "peerRole": .string(peer.rawValue), "leaseState": "idle", "syncedWorkspaces": [], "conflicts": .integer(0)]
        let sync: T3Value = ["host": host, "family": route, "actions": .bool(true), "terminal": .bool(false), "ok": .bool(true), "upstreamOk": .bool(true), "environmentId": "env", "serverTimeMs": .integer(0), "relay": relay]
        let node = PairedHost(host: try host.decode(HostIdentity.self), hosts: [role.rawValue + ".invalid"], fingerprint: pin, deviceId: "device", token: token, family: try route.decode(FamilyRoute.self))
        return (node, try sync.decode(SyncResponse.self))
    }

    @MainActor func testIndependentManualSwitchOpensEachHostsOwnWorkspace() async throws {
        let domain = "T3DomainTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain)); defer { defaults.removePersistentDomain(forName: domain) }
        let (desk, localSync) = try fixture(.local, .cloud, independent: true)
        let (cloud, cloudSync) = try fixture(.cloud, .local, independent: true)
        let local = try T3MobileCore.Endpoint(desk.hosts[0]), remote = try T3MobileCore.Endpoint(cloud.hosts[0])
        let store = T3DomainStore(defaults: defaults, loadPairs: { [desk, cloud] }, loadGrants: { [:] },
            bridgeCoordinator: try bridge([(desk, localSync), (cloud, cloudSync)]), measure: { node in
            T3Health(probe: Probe(endpoint: node == desk ? local : remote, latencyMs: 5, upstreamOk: true), sync: node == desk ? localSync : cloudSync, lost: false)
        })
        store.automatic = false
        store.selection = "desk-thread"
        XCTAssertEqual(store.manualStandby?.host.id, cloud.host.id)
        let fleet = UnifiedFleetStore(defaults: defaults), adapter = T3FleetAdapter(store: store)
        fleet.replaceNodes(store.fleetNodes)
        let cloudNode = try XCTUnwrap(store.fleetNodes.first { $0.role == .cloud })
        await fleet.select(cloudNode, using: adapter)
        XCTAssertEqual(store.activeHostID, cloud.host.id); XCTAssertEqual(store.anchorID, cloud.host.id)
        XCTAssertNil(store.selection)
        store.selection = "cloud-thread"
        let report = await fleet.switchAll(to: .desktop, adapters: [adapter])
        XCTAssertEqual(report.results[.t3code], .switched)
        XCTAssertEqual(store.activeHostID, desk.host.id); XCTAssertNil(store.selection)
        XCTAssertEqual(defaults.string(forKey: "t3.selected"), desk.host.id)
    }

    @MainActor func testIndependentCloudRequiresDistinctLossRoundsAndHonorsCooldown() async throws {
        actor ProbeState {
            var missing: HostRole? = .local
            func offline(_ role: HostRole?) { missing = role }
        }
        let state = ProbeState(), domain = "T3DomainTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain)); defer { defaults.removePersistentDomain(forName: domain) }
        let (desk, localSync) = try fixture(.local, .cloud, independent: true)
        let (other, otherSync) = try fixture(.local, .cloud, independent: true, id: "backup")
        let (cloud, cloudSync) = try fixture(.cloud, .local, independent: true)
        let endpoint = try T3MobileCore.Endpoint(cloud.hosts[0])
        let store = T3DomainStore(defaults: defaults, loadPairs: { [desk, other, cloud] }, loadGrants: { [:] },
            bridgeCoordinator: try bridge([(cloud, cloudSync)]), measure: { node in
            let missing = await state.missing
            if node != other && missing == node.host.role { return T3Health(probe: nil, sync: nil, lost: true) }
            return T3Health(probe: Probe(endpoint: endpoint, latencyMs: 5, upstreamOk: true), sync: node == desk ? localSync : node == cloud ? cloudSync : otherSync, lost: false)
        })
        @MainActor func round() async -> FleetNode? {
            for node in store.nodes { _ = await store.refresh(node, force: true) }
            return store.automaticTarget()
        }
        store.selection = "local-thread"
        store.automatic = false
        let disabled = await round(); XCTAssertNil(disabled)
        store.automatic = true
        let first = await round(); XCTAssertNil(first); XCTAssertNil(store.automaticTarget())
        await state.offline(nil)
        let recovered = await round(); XCTAssertNil(recovered)
        await state.offline(.local)
        let once = await round(); XCTAssertNil(once)
        let twice = await round(); XCTAssertEqual(twice?.id, T3DomainStore.fleetID(cloud.host.id))
        let activated = await store.activate(cloud, automatic: true)
        XCTAssertTrue(activated); XCTAssertEqual(store.activeHostID, cloud.host.id); XCTAssertNil(store.selection)
        await state.offline(.cloud)
        let next = await round(), repeatLoss = await round()
        XCTAssertNil(next); XCTAssertNil(repeatLoss); XCTAssertEqual(store.activeHostID, cloud.host.id)
    }

    @MainActor func testColdPreviewSurvivesOnlyConfirmedLossWithoutNativeAuthority() async throws {
        let (desk, _) = try fixture(.local, .cloud, independent: true)
        for lost in [false, true] {
            let domain = "T3DomainTests." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: domain)); defer { defaults.removePersistentDomain(forName: domain) }
            let identity = desk.host.id + "|" + desk.fingerprint + "|" + desk.deviceId
            let key = "t3.rnPreview." + Fingerprint.digest(Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
            defaults.set(Data(#"{"version":1,"hostId":"local","environmentId":"local","hostLabel":"Fixture","httpBaseUrl":"https://local.invalid/","wsUrl":"wss://local.invalid/ws","permissions":{"readOnly":false,"actions":true,"terminal":false}}"#.utf8), forKey: key)
            let coordinator = MagpieOmniBridgeCoordinator(credentials: { _ in throw MagpieBridgeError.unavailable })
            let store = T3DomainStore(defaults: defaults, loadPairs: { [desk] }, loadGrants: { [:] }, bridgeCoordinator: coordinator, measure: { _ in
                T3Health(probe: nil, sync: nil, lost: lost)
            })
            XCTAssertNotNil(store.rnInitialProps)
            let observer = Task { await store.observeReactNative() }
            for _ in 0..<100 where store.problem == nil { try await Task.sleep(for: .milliseconds(10)) }
            observer.cancel(); await observer.value
            XCTAssertNotNil(store.problem); XCTAssertFalse(store.ready); XCTAssertNil(coordinator.getHostState())
            XCTAssertEqual(store.directOnly, lost); XCTAssertEqual(store.rnInitialProps != nil, lost)
            if lost { XCTAssertEqual(store.rnInitialProps?.permissions, .init(readOnly: true, actions: false, terminal: false)) }
        }
    }

    @MainActor func testRelayUsesMatchingCheckpointAndNeverFallsBackAfterInvalidClaim() async throws {
        actor Relay: T3HandoffTransport {
            var calls: [String] = []
            let path: String
            init(_ path: String) { self.path = path }
            func checkpoint(_ node: PairedHost, _ value: HandoffRequest) async throws { calls.append(value.handoffId) }
            func handoff(_ node: PairedHost, _ value: HandoffRequest) async throws -> String { calls.append(value.handoffId); return path }
            func claimedRoute(_ node: PairedHost, _ value: HandoffRequest) async throws -> String { calls.append(value.handoffId); return path }
            nonisolated func close() {}
        }
        let (desk, localSync) = try fixture(.local, .cloud), (cloud, cloudSync) = try fixture(.cloud, .local)
        let local = try T3MobileCore.Endpoint(desk.hosts[0]), remote = try T3MobileCore.Endpoint(cloud.hosts[0])
        for valid in [false, true] {
            let domain = "T3DomainTests." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: domain)); defer { defaults.removePersistentDomain(forName: domain) }
            let relay = Relay(valid ? "/env/continued" : "/foreign/continued")
            let coordinator = try bridge([(desk, localSync), (cloud, cloudSync)])
            let store = T3DomainStore(defaults: defaults, loadPairs: { [desk, cloud] }, loadGrants: { [:] }, bridgeCoordinator: coordinator, handoffTransport: { _, _ in relay }, measure: { node in
                T3Health(probe: Probe(endpoint: node == desk ? local : remote, latencyMs: 5, upstreamOk: true), sync: node == desk ? localSync : cloudSync, lost: false)
            })
            _ = await store.refresh(desk); store.selection = "original"
            await store.reconcileReactNative()
            let initial = try XCTUnwrap(store.rnInitialProps)
            try coordinator.notifyFirstPaint(.init(hostId: initial.hostId, generation: initial.generation))
            await store.armCheckpoint()
            let switched = await store.activate(cloud, automatic: false)
            let calls = await relay.calls
            XCTAssertEqual(calls.count, 3); XCTAssertEqual(Set(calls).count, 1)
            XCTAssertEqual(switched, valid); XCTAssertEqual(store.anchorID, desk.host.id)
            XCTAssertEqual(store.activeHostID, valid ? cloud.host.id : desk.host.id)
            XCTAssertEqual(store.selection, valid ? "continued" : "original")
            await coordinator.deactivate()
        }
    }

    @MainActor func testManualStandbySkipsCheckpointAfterLossAndReportsUnavailableTarget() async throws {
        actor Relay: T3HandoffTransport {
            var calls: [String] = []
            func checkpoint(_ node: PairedHost, _ value: HandoffRequest) async throws { calls.append("checkpoint") }
            func handoff(_ node: PairedHost, _ value: HandoffRequest) async throws -> String { calls.append("handoff"); throw PairError.invalid }
            func claimedRoute(_ node: PairedHost, _ value: HandoffRequest) async throws -> String { calls.append("claim"); throw PairError.invalid }
            nonisolated func close() {}
        }
        actor Availability {
            var online: HostRole? = .local
            func set(_ role: HostRole?) { online = role }
        }
        let relay = Relay(), availability = Availability()
        let (desk, localSync) = try fixture(.local, .cloud), (cloud, cloudSync) = try fixture(.cloud, .local)
        let local = try T3MobileCore.Endpoint(desk.hosts[0]), remote = try T3MobileCore.Endpoint(cloud.hosts[0])
        let domain = "T3ManualStandbyTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain)); defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(true, forKey: "omni.relayDefaults.migrated.v1")
        defaults.set(true, forKey: "t3.automatic")
        let coordinator = try bridge([(desk, localSync), (cloud, cloudSync)])
        let store = T3DomainStore(defaults: defaults, loadPairs: { [desk, cloud] }, loadGrants: { [:] },
            bridgeCoordinator: coordinator, handoffTransport: { _, _ in relay }, measure: { node in
                guard await availability.online == node.host.role else { return T3Health.failure(URLError(.timedOut)) }
                return T3Health(probe: Probe(endpoint: node == desk ? local : remote, latencyMs: 5, upstreamOk: true),
                    sync: node == desk ? localSync : cloudSync, lost: false)
            })
        XCTAssertFalse(store.automatic)
        _ = await store.refresh(desk)
        await store.reconcileReactNative()
        let previous = try XCTUnwrap(store.rnInitialProps)
        try coordinator.notifyFirstPaint(.init(hostId: previous.hostId, generation: previous.generation))
        store.selection = "original"
        await store.armCheckpoint()
        await availability.set(nil)
        _ = await store.refresh(desk, force: true)
        XCTAssertEqual(store.sample?.lost, true)
        let failed = await store.activate(cloud, automatic: false)
        XCTAssertFalse(failed); XCTAssertNotNil(store.problem); XCTAssertFalse(store.switching)
        XCTAssertEqual(store.rnInitialProps, previous); XCTAssertTrue(store.painted)
        await availability.set(.cloud)
        _ = await store.refresh(cloud, force: true)
        for _ in 0..<2 {
            _ = await store.refresh(desk, force: true)
            await store.recoverUnavailableHost()
            XCTAssertEqual(store.activeHostID, desk.host.id)
            XCTAssertEqual(store.manualStandby, cloud)
            XCTAssertNil(store.automaticTarget())
        }
        let switched = await store.activate(cloud, automatic: false)
        let calls = await relay.calls
        XCTAssertTrue(switched); XCTAssertEqual(calls, ["checkpoint"])
        XCTAssertEqual(store.activeHostID, cloud.host.id); XCTAssertNil(store.selection)
        XCTAssertTrue(store.ready); XCTAssertNil(store.problem); XCTAssertFalse(store.switching)
        XCTAssertEqual(coordinator.getHostState()?.hostId, cloud.host.id)
        XCTAssertEqual(store.rnInitialProps, coordinator.getHostState())
        await coordinator.deactivate()
    }

    @MainActor func testUnifiedFleetOnlyFollowsVerifiedReadyPeerAfterTwoRounds() async throws {
        let domain = "T3DomainTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain)); defer { defaults.removePersistentDomain(forName: domain) }
        let (desk, _) = try fixture(.local, .cloud), (cloud, sync) = try fixture(.cloud, .local)
        let endpoint = try T3MobileCore.Endpoint(cloud.hosts[0])
        let store = T3DomainStore(defaults: defaults, loadPairs: { [desk] }, loadGrants: { [desk.host.id: cloud] },
            bridgeCoordinator: try bridge([(cloud, sync)]), measure: { node in
            node.host.role == .local ? T3Health(probe: nil, sync: nil, lost: true) : T3Health(probe: Probe(endpoint: endpoint, latencyMs: 5, upstreamOk: true), sync: sync, lost: false)
        })
        store.automatic = true
        let fleet = UnifiedFleetStore(defaults: defaults), adapter = T3FleetAdapter(store: store, automatic: true)
        fleet.replaceNodes(store.fleetNodes); await fleet.refresh(using: adapter)
        XCTAssertNil(store.automaticTarget()); await fleet.refresh(using: adapter)
        let destination = try XCTUnwrap(store.automaticTarget()); XCTAssertEqual(destination.role, .cloud)
        await fleet.select(destination, using: adapter, manual: false)
        XCTAssertEqual(fleet.state, .active(destination.id)); XCTAssertEqual(store.activeID, destination.id); XCTAssertNil(store.selection)
    }
}
