import CryptoKit
import Foundation
import Observation
import T3MobileCore

protocol T3HandoffTransport: Sendable {
    func checkpoint(_ node: PairedHost, _ value: HandoffRequest) async throws
    func handoff(_ node: PairedHost, _ value: HandoffRequest) async throws -> String
    func claimedRoute(_ node: PairedHost, _ value: HandoffRequest) async throws -> String
    func close()
}

extension T3PinnedTransport: T3HandoffTransport {}

struct T3Health: Sendable {
    let probe: Probe?, sync: SyncResponse?, lost: Bool
    var revoked = false
    static let unknown = Self(probe: nil, sync: nil, lost: false)
    var result: ProbeResult {
        .init(health: probe?.upstreamOk == true ? .online : lost ? .offline : .degraded, latencyMs: probe?.latencyMs)
    }
    actor Routes {
        static let shared = Routes()
        private var last: [String: String] = [:]
        private let defaults: UserDefaults

        init(suiteName: String? = nil) {
            defaults = suiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        }

        private func digest(_ value: String) -> String {
            SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
        }

        func prioritized(_ addresses: [String], for id: String, fallback: String? = nil) -> [String] {
            let saved = defaults.string(forKey: "t3.fastRoute." + digest(id))
            let previous = last[id].flatMap { addresses.contains($0) ? $0 : nil }
                ?? addresses.first(where: { digest($0) == saved }) ?? fallback
            return addresses.filter { $0 == previous } + addresses.filter { $0 != previous }
        }
        func record(_ address: String, for id: String) {
            if last.count >= 64, last[id] == nil { last.removeAll(keepingCapacity: true) }
            last[id] = address
            defaults.set(digest(address), forKey: "t3.fastRoute." + digest(id))
        }
    }
    static func failure(_ error: Error) -> Self {
        switch error {
        case T3LinkError.status(401): return Self(probe: nil, sync: nil, lost: false, revoked: true)
        case T3LinkError.status(500...599), T3LinkError.status(408): return Self(probe: nil, sync: nil, lost: true)
        case let failure as URLError:
            switch failure.code {
            case .timedOut, .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
                 .dnsLookupFailed, .internationalRoamingOff, .callIsActive, .dataNotAllowed, .cannotLoadFromNetwork,
                 .resourceUnavailable, .backgroundSessionWasDisconnected:
                return Self(probe: nil, sync: nil, lost: true)
            default: return .unknown
            }
        default: return .unknown
        }
    }
    static func measure(_ node: PairedHost) async -> Self {
        let addresses = await Routes.shared.prioritized(node.hosts, for: node.host.id)
        return await withTaskGroup(of: Self.self) { group in
            for (index, address) in addresses.enumerated() {
                group.addTask {
                    guard let endpoint = try? T3MobileCore.Endpoint(address) else { return .unknown }
                    if index > 0 { try? await Task.sleep(for: .milliseconds(60 * index)) }
                    guard !Task.isCancelled else { return .unknown }
                    let lease = T3PinnedTransport.lease(node, endpoint); defer { withExtendedLifetime(lease) {} }
                    let channel = lease.value
                    do {
                        let start = ProcessInfo.processInfo.systemUptime, s = try await channel.sync(node).value
                        let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                        return Self(probe: .init(endpoint: endpoint, latencyMs: ms, upstreamOk: s.upstreamOk), sync: s, lost: !s.upstreamOk)
                    } catch { return Self.failure(error) }
                }
            }
            var samples: [Self] = []
            for await sample in group {
                if sample.revoked { group.cancelAll(); return sample }
                if let probe = sample.probe, probe.upstreamOk {
                    group.cancelAll()
                    if let address = addresses.first(where: { (try? T3MobileCore.Endpoint($0)) == probe.endpoint }) {
                        await Routes.shared.record(address, for: node.host.id)
                    }
                    return sample
                }
                samples.append(sample)
            }
            let best = Probe.preferred(samples.compactMap(\.probe))
            return Self(probe: best, sync: best.flatMap { p in samples.first { $0.probe?.endpoint == p.endpoint }?.sync }, lost: !samples.isEmpty && samples.allSatisfy(\.lost), revoked: best == nil && samples.contains(where: \.revoked))
        }
    }
}

@Observable @MainActor final class T3DomainStore {
    private(set) var rnInitialProps: MagpieHostInitialProps?
    private(set) var ready = false
    private(set) var directOnly = false
    private(set) var painted = false
    private(set) var paintTimedOut = false
    private(set) var retrying = false
    var recoveryDismissed = false
    var recoveryExpanded = false
    private(set) var hasPaintedSession = false
    @ObservationIgnored private var foreground = true
    @ObservationIgnored private var rnSignal: AsyncStream<Void>.Continuation?
    @ObservationIgnored private var observerID: UUID?
    @ObservationIgnored private var rnEvent = 0
    @ObservationIgnored private(set) var rnWaitID: UUID?
    @ObservationIgnored private var needsProbe = false
    @ObservationIgnored private var lastInterruption: ContinuousClock.Instant?
    @ObservationIgnored private let bridgeCoordinator: MagpieOmniBridgeCoordinator
    @ObservationIgnored private var bridgeDeactivation: Task<Void, Never>?
    @ObservationIgnored private var activatingRevision: Int?
    @ObservationIgnored private var rnRevision = 0
    @ObservationIgnored private var rnRetryAt: TimeInterval = 0
    private(set) var pairs: [PairedHost] = []
    private(set) var anchorID: String?
    private(set) var activeHostID: String?
    private(set) var health: [String: T3Health] = [:]
    private(set) var onlinePeers: Set<String> = []
    private(set) var connected: T3RPCClient?
    private(set) var generation = UUID()
    private(set) var projects: [T3Project] = []
    private(set) var threads: [T3ThreadSummary] = []
    private(set) var projection: T3ThreadProjection?
    private(set) var children: [NativeChildWork] = []
    private(set) var loadingOlder = false
    private(set) var olderBefore: T3Value?
    private(set) var config: T3ServerConfig?
    private(set) var switching = false {
        didSet { if !switching { wakeReactNative() } }
    }
    private(set) var switchingTarget: PairedHost?
    @ObservationIgnored private var resumeKey: String?
    @ObservationIgnored private var shellCursor = T3SubscriptionCursor()
    @ObservationIgnored private var threadCursor = T3SubscriptionCursor()
    var selection: String? { didSet { if oldValue != selection { threadCursor = .init(); projection = nil; children = []; checkpoint = nil } } }
    var problem: String?
    var pairing = false
    var hostSettings = false
    var pairText = ""
    var automatic = false {
        didSet { if !automatic { resetLossCount() } }
    }
    private let defaults: UserDefaults
    let preview = OmniSnapshotPreview()
    private var policy = FailoverPolicy()
    private var observationPending = false
    private var preferredCloudID: String?
    private var approvedTarget: PairedHost?
    private var checkpoint: HandoffRequest?
    private var grants: [String: PairedHost] = [:]
    private let handoffTransport: (T3MobileCore.Endpoint, String) -> any T3HandoffTransport
    private let measure: @Sendable (PairedHost) async -> T3Health
    private let routes: T3Health.Routes
    init(defaults: UserDefaults = .standard, loadPairs: () throws -> [PairedHost] = T3SecretStore.load,
         loadGrants: () throws -> [String: PairedHost] = T3SecretStore.familyGrants,
         bridgeCoordinator: MagpieOmniBridgeCoordinator = .shared,
         handoffTransport: @escaping (T3MobileCore.Endpoint, String) -> any T3HandoffTransport = { T3PinnedTransport($0, pin: $1) },
         routes: T3Health.Routes = .shared,
         measure: @escaping @Sendable (PairedHost) async -> T3Health = T3Health.measure) {
        self.measure = measure
        self.routes = routes
        self.handoffTransport = handoffTransport
        self.bridgeCoordinator = bridgeCoordinator
        self.defaults = defaults
        do { pairs = try loadPairs(); grants = try loadGrants() }
        catch { problem = error.localizedDescription }
        anchorID = pairs.first { $0.host.id == defaults.string(forKey: "t3.anchor") }?.host.id ?? pairs.first?.host.id
        activeHostID = nodes.first { $0.host.id == defaults.string(forKey: "t3.selected") }?.host.id ?? anchorID
        preview.bind(activeHostID.map { "t3:" + $0 })
        bridgeCoordinator.onRouteChanged = { [weak self] event in self?.routeChanged(event) }
        bridgeCoordinator.onFirstPaint = { [weak self] handle in self?.firstPaint(handle) }
        bridgeCoordinator.onHostAction = { [weak self] kind in self?.hostAction(kind) }
        bridgeCoordinator.onTransportInterrupted = { [weak self] in
            guard let self, self.foreground, self.ready, self.sample?.probe?.upstreamOk == true,
                  !self.switching, !self.retrying, !self.needsProbe,
                  self.lastInterruption.map({ $0.duration(to: .now) >= .seconds(15) }) ?? true else { return }
            self.lastInterruption = .now
            self.needsProbe = true
            self.wakeReactNative()
        }
        restoreReactNativePreview()
    }
    var anchor: PairedHost? { pairs.first { $0.host.id == anchorID } }
    var nodes: [PairedHost] {
        var all = pairs
        if let a = anchor, let f = a.family, let peer = grants[a.host.id],
           peer.host.id == f.peer.id, peer.host.role == f.peer.role, peer.fingerprint == f.peer.fingerprint,
           peer.hosts == f.peer.hosts, peer.deviceId == a.deviceId, peer.token == a.token,
           !all.contains(where: { $0.host.id == peer.host.id }) { all.append(peer) }
        return all
    }
    var active: PairedHost? { nodes.first { $0.host.id == activeHostID } }
    func displayName(_ node: PairedHost) -> String {
        let current = rnInitialProps.flatMap { $0.hostId == node.host.id ? $0 : nil }
        return MagpieNativeSessionAdapter.hostLabel(node.host.name, reported: current?.hostLabel ?? cachedPreview(node)?.hostLabel,
            fallback: health[node.host.id]?.sync?.environmentId ?? node.hosts.first ?? node.host.id)
    }
    var sample: T3Health? { activeHostID.flatMap { health[$0] } }
    var writable: Bool { connected != nil && sample?.probe?.upstreamOk == true && sample?.sync?.actions == true && !switching }
    var terminalAllowed: Bool { writable && sample?.sync?.terminal == true }
    var bindingKey: String {
        guard let a = active, let h = sample, h.probe?.upstreamOk == true, let ep = h.probe?.endpoint, let s = h.sync else { return "" }
        return [a.host.id, a.fingerprint, a.deviceId, ep.authority, s.environmentId, String(s.actions), String(s.terminal)].joined(separator: "|")
    }
    func presentPairing(_ text: String = "") { pairText = text; pairing = true }
    func pair(_ link: PairLink) async throws {
        guard !switching, !retrying else { throw T3LinkError.response }; switching = true; defer { switching = false }
        // Race only public hello calls. The pairing code is consumed once on the preferred endpoint.
        let best: Probe? = await withTaskGroup(of: Probe?.self) { group in
            for (index, endpoint) in link.endpoints.enumerated() { group.addTask {
                if index > 0 { try? await Task.sleep(for: .milliseconds(150 * index)) }
                guard !Task.isCancelled else { return nil }
                let t = T3PinnedTransport(endpoint, pin: link.pin); defer { t.close() }
                guard let h = try? await t.hello(link.host) else { return nil }
                return Probe(endpoint: endpoint, latencyMs: h.latencyMs, upstreamOk: true)
            } }
            for await candidate in group {
                if let candidate { group.cancelAll(); return candidate }
            }
            return nil
        }
        guard let best else { throw T3LinkError.noEndpoint }
        let channel = T3PinnedTransport(best.endpoint, pin: link.pin); defer { channel.close() }
        let node = try await channel.pair(link, name: "Magpie Omni")
        let next = pairs.filter { $0.host.id != node.host.id } + [node]
        try persistFamily(node); try T3SecretStore.save(next); pairs = next
        setActive(node, anchor: node.host.id); pairing = false; pairText = ""
        _ = await refresh(node, force: true)
    }
    private func persistFamily(_ root: PairedHost) throws {
        var next = grants
        if let f = try root.family?.validated(for: root.host) {
            // The host provisions the paired device hash out of band on its peer. A route grants no new authority.
            let p = f.peer
            next[root.host.id] = .init(host: .init(id: p.id, name: p.displayName, role: p.role), hosts: p.hosts,
                                      fingerprint: p.fingerprint, deviceId: root.deviceId, token: root.token, family: nil)
        } else { next.removeValue(forKey: root.host.id) }
        try T3SecretStore.saveFamily(next); grants = next
    }
    @ObservationIgnored private var probes: [String: (node: PairedHost, revision: UUID, task: Task<ProbeResult, Never>)] = [:]
    @ObservationIgnored private var successes: [String: (node: PairedHost, time: ContinuousClock.Instant)] = [:]

    func backgroundSessionDetails() {
        bridgeCoordinator.backgroundSessionDetails()
    }
    func setForeground(_ active: Bool) {
        foreground = active
        if active { reconcileFirstPaint() }
        if !active {
            observerID = nil
            rnSignal?.finish()
            needsProbe = false
            for flight in probes.values { flight.task.cancel() }
            probes.removeAll()
        }
    }

    func refresh(_ node: PairedHost, force: Bool = false, startingSession: Bool = false) async -> ProbeResult {
        let id = node.host.id
        guard foreground, !Task.isCancelled, nodes.contains(node) else { return .init(health: .degraded) }
        if let flight = probes[id], flight.node == node { return await flight.task.value }
        if !force, let cached = health[id], cached.revoked { return cached.result }
        if !force, let success = successes[id], success.node == node, success.time.duration(to: .now) < .seconds(3),
           let cached = health[id], cached.probe?.upstreamOk == true { return cached.result }
        probes[id]?.task.cancel()
        let revision = UUID()
        let task = Task(priority: startingSession ? .userInitiated : nil) { () -> ProbeResult in
            defer { if probes[id]?.revision == revision { probes[id] = nil } }
            if startingSession, !ready, active == node, sample == nil, pairs.contains(node),
               let result = await startReactNative(node) { return result }
            guard foreground, !Task.isCancelled, nodes.contains(node) else { return .init(health: .degraded) }
            let result = await measure(node)
            guard !Task.isCancelled, nodes.contains(node) else { return .init(health: .degraded) }
            return applyHealth(result, to: node)
        }
        probes[id] = (node, revision, task)
        return await task.value
    }

    private func applyHealth(_ measured: T3Health, to node: PairedHost) -> ProbeResult {
        var result = measured
        if result.revoked {
            defaults.removeObject(forKey: rnSnapshotKey(node))
            preview.purge("t3:" + node.host.id)
            if activeHostID == node.host.id { invalidate() }
            else {
                onlinePeers.remove(node.host.id)
                bridgeCoordinator.revokePeer(node.host.id)
            }
        }
        if let s = result.sync {
            if !pairs.contains(where: { $0.host.id == node.host.id }), !reciprocal(node, s) { result = .unknown }
            else if let i = pairs.firstIndex(where: { $0.host.id == node.host.id }), pairs[i].family != s.family {
                var next = pairs; next[i].family = s.family
                do { try persistFamily(next[i]); try T3SecretStore.save(next); pairs = next }
                catch { problem = error.localizedDescription; result = .unknown }
            }
        }
        let current = pairs.first { $0.host.id == node.host.id } ?? node
        successes[node.host.id] = result.probe?.upstreamOk == true ? (current, .now) : nil
        let previous = health[node.host.id]
        health[node.host.id] = result
        if node.host.id == activeHostID {
            if result.lost && !result.revoked && automatic { observationPending = true }
            else { resetLossCount() }
            if result.probe?.upstreamOk == true && !result.revoked {
                recoveryDismissed = false
                recoveryExpanded = false
                if !paintTimedOut, !switching { problem = nil }
                if ready, previous?.lost == true || previous?.probe?.upstreamOk != true {
                    bridgeCoordinator.wakeConnection()
                }
            } else if result.revoked {
                problem = T3LinkError.status(401).localizedDescription
            }
            wakeReactNative()
        }
        return result.result
    }
    func retryConnection() async {
        guard !retrying, !switching, let node = active else { return }
        retrying = true
        defer { retrying = false; wakeReactNative() }
        rnRetryAt = 0; paintTimedOut = false; problem = nil; recoveryDismissed = false
        _ = await refresh(node, force: true)
        guard !Task.isCancelled, activeHostID == node.host.id else { return }
        guard sample?.probe?.upstreamOk == true, sample?.sync != nil, sample?.lost != true, sample?.revoked != true else {
            problem = sample?.revoked == true ? T3LinkError.status(401).localizedDescription :
                String(localized: "仍无法连接到 \(displayName(node))，请检查网络和宿主服务后重试。")
            if !painted { paintTimedOut = true }
            return
        }
        reconcileFirstPaint()
        if ready && !painted { resetReactNative() }
        await reconcileReactNative()
        if !Task.isCancelled, activeHostID == node.host.id, ready, sample?.probe?.upstreamOk == true,
           sample?.revoked != true, sample?.lost != true {
            bridgeCoordinator.wakeConnection()
        }
    }
    func taskNotifications(operation: String? = nil, server: String = "", deviceKey: String = "") async throws -> T3NotificationStatus {
        guard !switching, let node = active else { throw T3LinkError.noEndpoint }
        if sample?.probe?.upstreamOk != true { _ = await refresh(node) }
        guard active == node, !switching, let endpoint = sample?.probe?.endpoint,
              sample?.sync?.actions == true, sample?.revoked != true else { throw T3LinkError.noEndpoint }
        let lease = T3PinnedTransport.lease(node, endpoint)
        defer { withExtendedLifetime(lease) {} }
        let status = try await lease.value.notifications(node, operation: operation, server: server, deviceKey: deviceKey)
        try Task.checkCancellation()
        guard active == node else { throw CancellationError() }
        return status
    }
    func reciprocal(_ peer: PairedHost, _ sync: SyncResponse) -> Bool {
        guard let a = anchor, let f = a.family, let back = sync.family else { return false }
        if peer.host.id == a.host.id { return f == back }
        return f.peer.id == peer.host.id && f.peer.fingerprint == peer.fingerprint && back.familyId == f.familyId &&
            back.peer.id == a.host.id && back.peer.fingerprint == a.fingerprint && back.peer.role == a.host.role && back.role == peer.host.role
    }
    func armCheckpoint() async {
        guard let node = active, let s = sample?.sync, s.actions, let relay = s.relay, relay.enabled,
              let peer = relay.peerRole, peer != node.host.role, let id = selection, let ep = sample?.probe?.endpoint,
              Wire.threadID("/" + s.environmentId + "/" + id, environment: s.environmentId) == id, checkpoint?.threadId != id else { return }
        let req = HandoffRequest(id: UUID().uuidString, thread: id, title: threads.first(where: { $0.id == id })?.title ?? id, to: peer)
        let t = handoffTransport(ep, node.fingerprint); defer { t.close() }
        do { try await t.checkpoint(node, req); if active == node && selection == id { checkpoint = req } }
        catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
    private func resetLossCount() {
        observationPending = false
        approvedTarget = nil
        _ = policy.shouldSwitch(autoFailoverEnabled: false, current: nil, peer: nil, sameFamily: false,
                                confirmedLoss: false, now: ProcessInfo.processInfo.systemUptime)
    }
    private func relayReady(_ peer: PairedHost, _ sync: SyncResponse) -> Bool {
        guard let current = active, let anchor, let family = anchor.family,
              (current.host.id == anchor.host.id && peer.host.id == family.peer.id) ||
              (current.host.id == family.peer.id && current.fingerprint == family.peer.fingerprint && peer.host.id == anchor.host.id),
              reciprocal(peer, sync), let relay = sync.relay else { return false }
        return relay.enabled && relay.conflicts == 0 && relay.role == peer.host.role &&
            relay.peerRole == current.host.role && relay.leaseState != "fenced"
    }
    private func readyForRelay(_ peer: PairedHost) -> Bool {
        guard let sync = health[peer.host.id]?.sync, relayReady(peer, sync) else { return false }
        return selection == nil || (checkpoint?.threadId == selection && checkpoint?.targetRole == peer.host.role)
    }
    private func standby(onlineOnly: Bool) -> PairedHost? {
        let choices = nodes.filter { node in
            guard node.host.id != activeHostID else { return false }
            let status = health[node.host.id]
            if onlineOnly && (status?.probe?.upstreamOk != true || status?.revoked == true || status?.lost == true) { return false }
            guard status?.revoked != true else { return false }
            return !onlineOnly || pairs.contains(node) || status?.sync.map { reciprocal(node, $0) } == true
        }
        func rank(_ node: PairedHost) -> Int {
            let online = health[node.host.id]?.probe?.upstreamOk == true
            if online && readyForRelay(node) { return 0 }
            return (online ? 0 : 3) + (node.host.id == preferredCloudID ? 1 : node.host.role == .cloud ? 2 : 3)
        }
        return choices.min { rank($0) < rank($1) }
    }
    var manualStandby: PairedHost? { standby(onlineOnly: false) }
    func automaticTarget(immediate: Bool = false) -> FleetNode? {
        guard !switching, !retrying, automatic, observationPending, active != nil else { return nil }
        observationPending = false
        approvedTarget = nil
        let candidate = standby(onlineOnly: true)
        guard policy.shouldSwitch(autoFailoverEnabled: automatic, current: sample?.probe,
                                  peer: candidate.flatMap { health[$0.host.id]?.probe },
                                  sameFamily: candidate.map { peer in health[peer.host.id]?.sync.map { reciprocal(peer, $0) } == true } ?? false,
                                  independentlyPaired: candidate.map { pairs.contains($0) } ?? false,
                                  confirmedLoss: sample?.lost == true && sample?.revoked != true, now: ProcessInfo.processInfo.systemUptime, immediate: immediate),
              let peer = candidate else { return nil }
        approvedTarget = peer
        return fleetNodes.first { $0.id == Self.fleetID(peer.host.id) }
    }
    func recoverUnavailableHost() async {
        guard let source = active, !switching, !retrying, automatic, observationPending, sample?.lost == true, sample?.revoked != true else { return }
        let alternatives = nodes.filter { $0.host.id != source.host.id }
        await withTaskGroup(of: Void.self) { group in
            for peer in alternatives { group.addTask { _ = await self.refresh(peer) } }
        }
        guard !Task.isCancelled, active == source, let next = automaticTarget(immediate: !painted),
              let peer = nodes.first(where: { Self.fleetID($0.host.id) == next.id }) else { return }
        _ = await activate(peer, automatic: true)
    }
    func activate(_ target: PairedHost, automatic auto: Bool) async -> Bool {
        if active == target { return true }
        guard !switching, !retrying, nodes.contains(target), !auto || approvedTarget == target else {
            if !auto { problem = String(localized: "切换条件已变化，请重新选择备机。") }
            return false
        }
        approvedTarget = nil
        let source = active, original = selection
        let skipHandoff = !auto && (sample?.lost == true || paintTimedOut || !painted)
        problem = nil
        switchingTarget = target
        switching = true; defer { switchingTarget = nil; switching = false }
        do {
            guard await refresh(target, force: true).health == .online, let dest = health[target.host.id], let sync = dest.sync,
                  sync.upstreamOk, !dest.revoked, !dest.lost, let ep = dest.probe?.endpoint else { throw T3LinkError.noEndpoint }
            guard foreground, active == source, skipHandoff || original == selection, !Task.isCancelled,
                  !auto || (automatic && sample?.lost == true) else { throw CancellationError() }
            let related = relayReady(target, sync)
            let paired = pairs.contains { $0.host == target.host && $0.fingerprint == target.fingerprint &&
                $0.deviceId == target.deviceId && $0.token == target.token && $0.hosts == target.hosts }
            guard paired || reciprocal(target, sync) else { throw PairError.identity }
            var thread: String?
            var targetRoute: String?
            if !skipHandoff, related, original != nil, !auto, sample?.lost != true { await armCheckpoint() }
            if !skipHandoff, related, let source, let original, let req = checkpoint, req.threadId == original, req.targetRole == target.host.role {
                guard active == source, selection == original, !Task.isCancelled else { throw CancellationError() }
                if !auto, sample?.lost != true, let from = sample?.probe?.endpoint, sample?.sync?.actions == true {
                    let channel = handoffTransport(from, source.fingerprint); defer { channel.close() }
                    do { _ = try await channel.handoff(source, req) }
                    catch let error as URLError where [.timedOut, .networkConnectionLost].contains(error.code) {
                        // The offer may already have committed. Read the peer's receipt for this ID.
                    }
                }
                let channel = handoffTransport(ep, target.fingerprint); defer { channel.close() }
                let attempts = sample?.lost == true ? 2 : 30
                for attempt in 0..<attempts {
                    try Task.checkCancellation()
                    guard foreground, active == source, selection == original, !auto || (automatic && sample?.lost == true) else { throw CancellationError() }
                    do {
                        let path = try await channel.claimedRoute(target, req)
                        guard let safe = Wire.handoffRoute(path, environment: sync.environmentId) else { throw PairError.identity }
                        if safe != "/relay-inbox/" + req.handoffId {
                            thread = Wire.threadID(safe, environment: sync.environmentId); targetRoute = safe; break
                        }
                    } catch T3LinkError.status(404) { /* Destination has not claimed this checkpoint yet. */ }
                    if attempt + 1 < attempts { try await Task.sleep(for: .seconds(2)) }
                }
                guard thread != nil || sample?.lost == true else { throw T3LinkError.checkpoint }
            }
            guard foreground, !Task.isCancelled, active == source, skipHandoff || selection == original,
                  !auto || (automatic && sample?.lost == true),
                  health[target.host.id]?.probe?.upstreamOk == true, health[target.host.id]?.sync?.environmentId == sync.environmentId,
                  let currentTarget = nodes.first(where: { $0.host.id == target.host.id }),
                  currentTarget.fingerprint == target.fingerprint, currentTarget.deviceId == target.deviceId,
                  currentTarget.token == target.token else { throw CancellationError() }
            if !auto && target.host.role == .cloud { preferredCloudID = target.host.id }
            setActive(currentTarget, anchor: (!paired || related) ? anchorID : target.host.id); selection = thread
            problem = nil
            saveRoute(targetRoute ?? "/", for: target)
            policy.switched(at: ProcessInfo.processInfo.systemUptime)
            await reconcileReactNative()
            guard ready, rnInitialProps?.hostId == currentTarget.host.id else {
                if problem == nil { problem = String(localized: "已选择备机，但会话尚未连接。请重试。") }
                return false
            }
            return true
        } catch {
            if !Task.isCancelled {
                switch error {
                case T3LinkError.noEndpoint:
                    problem = health[target.host.id]?.revoked == true ? T3LinkError.status(401).localizedDescription :
                        String(localized: "无法连接到备机 \(displayName(target))，请检查备机是否在线。")
                case is CancellationError: problem = String(localized: "会话状态已变化，请重新切换。")
                case is PairError: problem = String(localized: "备机身份验证失败，请检查配对信息。")
                default: problem = error.localizedDescription
                }
            }
            return false
        }
    }
    private func setActive(_ node: PairedHost, anchor: String?) {
        resetLossCount()
        preview.bind("t3:" + node.host.id)
        invalidate(); selection = nil; activeHostID = node.host.id; anchorID = anchor
        defaults.set(anchor, forKey: "t3.anchor"); defaults.set(node.host.id, forKey: "t3.selected")
    }
    func unpair() async throws {
        guard !switching, !retrying, let node = anchor, let ep = health[node.host.id]?.probe?.endpoint else { throw T3LinkError.noEndpoint }
        switching = true; defer { switching = false }
        let channel = T3PinnedTransport(ep, pin: node.fingerprint); defer { channel.close() }; try await channel.unpair(node)
        let affected = [node] + (grants[node.host.id].map { peer in
            pairs.contains(where: { $0.host.id == peer.host.id }) ? [] : [peer]
        } ?? [])
        preview.purge("t3:" + node.host.id)
        if let peer = grants[node.host.id] { preview.purge("t3:" + peer.host.id) }
        var nextGrants = grants; nextGrants.removeValue(forKey: node.host.id)
        try T3SecretStore.saveFamily(nextGrants); grants = nextGrants
        let next = pairs.filter { $0.host.id != node.host.id }; try T3SecretStore.save(next); pairs = next
        resetLossCount()
        invalidate(); health = [:]; selection = nil; activeHostID = next.first?.host.id; anchorID = activeHostID
        preview.bind(activeHostID.map { "t3:" + $0 })
        for removed in affected {
            probes.removeValue(forKey: removed.host.id)?.task.cancel()
            successes[removed.host.id] = nil
            defaults.removeObject(forKey: routeKey(removed))
            defaults.removeObject(forKey: rnSnapshotKey(removed))
        }
    }
    private func resetReactNative() {
        onlinePeers.removeAll()
        rnRevision += 1
        lastInterruption = nil
        rnRetryAt = 0
        rnInitialProps = nil; ready = false; directOnly = false; painted = false; paintTimedOut = false
        recoveryDismissed = false
        recoveryExpanded = false
        let previous = bridgeDeactivation
        let bridge = bridgeCoordinator
        // Serialize teardown before activation, including rapid host switches.
        bridgeDeactivation = Task {
            await previous?.value
            await bridge.deactivate()
        }
    }
    private func invalidate(preservingProjection: Bool = false, preservingReactNative: Bool = false) {
        if !preservingReactNative { resetReactNative() }
        rnRetryAt = 0
        if let connected { Task { await connected.close() } }; connected = nil; generation = UUID()
        guard !preservingProjection else { return }
        resumeKey = nil; shellCursor = .init(); threadCursor = .init(); checkpoint = nil
        projects = []; threads = []; projection = nil; children = []; config = nil; olderBefore = nil
    }
    private func wakeReactNative() {
        rnEvent &+= 1
        rnSignal?.yield(())
    }
    private func waitForReactNativeEvent(backoff: Double?, reconnect: FastReconnectPolicy) async {
        let (events, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        rnSignal?.finish()
        rnWaitID = id
        rnSignal = signal
        let timer = backoff.map { seconds in
            Task {
                await reconnect.wait(seconds)
                guard !Task.isCancelled, rnWaitID == id else { return }
                needsProbe = true
                signal.yield(())
            }
        }
        defer {
            timer?.cancel()
            signal.finish()
            if rnWaitID == id { rnSignal = nil; rnWaitID = nil }
        }
        for await _ in events { break }
    }
    static let rnBackoff: [Double] = [3, 6, 12, 25, 60]
    private func observePairedHosts(_ observation: UUID) async {
        while foreground && !Task.isCancelled && observerID == observation {
            if !switching, !retrying, let primary = active, rnInitialProps != nil {
                let revision = rnRevision
                let candidates = pairs.filter { $0.host.id != primary.host.id && health[$0.host.id]?.revoked != true }
                await withTaskGroup(of: Void.self) { group in
                    for node in candidates {
                        group.addTask { await self.refreshPeer(node, primary: primary, revision: revision) }
                    }
                }
            }
            do { try await Task.sleep(for: rnInitialProps == nil || switching ? .milliseconds(400) : .seconds(10)) }
            catch { return }
        }
    }
    private func refreshPeer(_ node: PairedHost, primary: PairedHost, revision: Int) async {
        let id = node.host.id
        let status = await refresh(node, force: true)
        guard foreground, !Task.isCancelled, active == primary, revision == rnRevision, pairs.contains(node), !switching else { return }
        guard status.health == .online, let measured = health[id], let endpoint = measured.probe?.endpoint,
              let sync = measured.sync, !measured.revoked, !measured.lost, sync.upstreamOk else {
            onlinePeers.remove(id)
            if health[id]?.revoked == true { await bridgeCoordinator.removePeer(id) }
            return
        }
        do {
            let verified = try await bridgeCoordinator.connectPeer(node, endpoint: endpoint, sync: sync)
            guard revision == rnRevision, !Task.isCancelled, foreground, active == primary else { return }
            if verified { onlinePeers.insert(id) } else { onlinePeers.remove(id) }
        } catch {
            guard revision == rnRevision, !Task.isCancelled else { return }
            onlinePeers.remove(id)
            await bridgeCoordinator.removePeer(id)
        }
    }
    func observeReactNative() async {
        let observation = UUID()
        observerID = observation
        let paired = Task { await observePairedHosts(observation) }
        defer { paired.cancel() }
        rnSignal?.finish()
        defer { if observerID == observation { observerID = nil } }
        let reconnect = FastReconnectPolicy()
        var attempt = 0
        while !Task.isCancelled && foreground && observerID == observation {
            if switching || retrying || active == nil || sample?.revoked == true {
                attempt = 0
                await waitForReactNativeEvent(backoff: nil, reconnect: reconnect)
                continue
            }
            if let node = active, sample == nil || needsProbe {
                needsProbe = false
                rnRetryAt = 0
                _ = await refresh(node, force: true, startingSession: sample == nil)
                guard !Task.isCancelled, foreground, observerID == observation else { return }
                if switching || retrying { continue }
            }
            let event = rnEvent
            await reconcileReactNative()
            guard !Task.isCancelled, foreground, observerID == observation else { return }
            if event != rnEvent { continue }
            let retry = active != nil && sample?.revoked != true && (!ready || sample?.lost == true || sample?.probe?.upstreamOk != true)
            let delay = retry ? Self.rnBackoff[attempt] : (pairs.count > 1 ? 20.0 : nil)
            attempt = retry ? min(attempt + 1, Self.rnBackoff.count - 1) : 0
            await waitForReactNativeEvent(backoff: delay, reconnect: reconnect)
        }
    }
    private func startReactNative(_ node: PairedHost) async -> ProbeResult? {
        let revision = rnRevision
        let preview = rnInitialProps
        let cachedAddress = node.hosts.first { address in
            guard let endpoint = try? T3MobileCore.Endpoint(address) else { return false }
            return endpoint.origin.absoluteString + "/" == preview?.httpBaseUrl
        }
        let addresses = await routes.prioritized(node.hosts, for: node.host.id, fallback: cachedAddress)
        guard let address = addresses.first, let endpoint = try? T3MobileCore.Endpoint(address) else { return nil }
        await bridgeDeactivation?.value
        guard foreground, !Task.isCancelled, active == node, rnRevision == revision,
              !switching, !ready, sample == nil, activatingRevision != revision else { return nil }
        activatingRevision = revision
        defer { if activatingRevision == revision { activatingRevision = nil } }
        do {
            let state = try await bridgeCoordinator.activateHost(hostId: node.host.id,
                httpBaseUrl: endpoint.origin.absoluteString, environmentId: preview?.environmentId,
                initialThreadId: preview?.initialThreadId, startupNode: node,
                savedRoute: launchRoute(node)) { activation in
                    guard self.foreground, self.active == node, self.rnRevision == revision,
                          self.sample == nil, !self.switching else { return false }
                    let verified = T3Health(probe: activation.probe, sync: activation.sync, lost: false)
                    return self.applyHealth(verified, to: node).health == .online
                }
            guard rnRevision == revision, activeHostID == node.host.id, let sample, !sample.revoked else {
                return .init(health: .degraded)
            }
            publishReactNative(state, node: node)
            await routes.record(address, for: node.host.id)
            return sample.result
        } catch {
            guard foreground, !Task.isCancelled, active == node, rnRevision == revision else { return .init(health: .degraded) }
            if error as? MagpieBridgeError == .permissionDenied {
                return applyHealth(.failure(T3LinkError.status(401)), to: node)
            }
            return nil
        }
    }
    private func publishReactNative(_ state: MagpieHostInitialProps, node: PairedHost) {
        rnInitialProps = state; ready = true; directOnly = false
        reconcileFirstPaint()
        paintTimedOut = false; problem = nil
        saveReactNativePreview(state, node: node)
        T3ReactNativeHost.shared.prewarm(initialProps: state)
    }
    func reconcileReactNative() async {
        guard foreground, !Task.isCancelled else { return }
        guard sample?.revoked != true else {
            if rnInitialProps != nil { resetReactNative() }
            return
        }
        guard let node = active, let endpoint = sample?.probe?.endpoint,
              sample?.lost != true, sample?.probe?.upstreamOk == true, let sync = sample?.sync else {
            if active == nil, rnInitialProps != nil { resetReactNative() }
            if let sample, !ready {
                directOnly = sample.lost && rnInitialProps != nil
                if problem == nil { problem = sample.lost ? T3LinkError.noEndpoint.localizedDescription : T3LinkError.response.localizedDescription }
                if !sample.lost && !painted && rnInitialProps != nil {
                    bridgeCoordinator.discardPreview()
                    rnInitialProps = nil
                }
            }
            return
        }
        let permissions = MagpieHostPermissions(readOnly: !sync.actions, actions: sync.actions,
                                               terminal: sync.actions && sync.terminal)
        if let old = rnInitialProps, old.hostId != node.host.id || old.environmentId != sync.environmentId ||
            (ready && old.permissions != permissions) {
            resetReactNative()
        }
        if ready, let current = rnInitialProps {
            guard current.httpBaseUrl != (try? MagpieNativeSessionAdapter.normalizedBase(endpoint.origin.absoluteString))?.absoluteString,
                  activatingRevision != rnRevision else { return }
            let revision = rnRevision
            activatingRevision = revision
            defer { if activatingRevision == revision { activatingRevision = nil } }
            do {
                let next = try await bridgeCoordinator.updateEndpoint(endpoint, sync: sync, current: current)
                guard rnRevision == revision, activeHostID == node.host.id else { return }
                rnInitialProps = next
                saveReactNativePreview(next, node: node)
            } catch {
                guard !Task.isCancelled, foreground, rnRevision == revision, sample?.probe?.endpoint == endpoint else { return }
                successes[node.host.id] = nil
                if T3Health.failure(error).revoked {
                    defaults.removeObject(forKey: rnSnapshotKey(node))
                    preview.purge("t3:" + node.host.id)
                    health[node.host.id] = T3Health.failure(error)
                    problem = T3LinkError.status(401).localizedDescription
                    invalidate()
                    return
                }
                problem = String(localized: "新地址验证失败，已保留当前会话。请检查宿主配置或重试。")
                health[node.host.id] = .unknown
            }
            return
        }
        if !ready, activatingRevision != rnRevision, ProcessInfo.processInfo.systemUptime >= rnRetryAt {
            let revision = rnRevision
            activatingRevision = revision
            defer { if activatingRevision == revision { activatingRevision = nil } }
            await bridgeDeactivation?.value
            guard foreground, !Task.isCancelled, active == node else { return }
            guard rnRevision == revision else { return }
            do {
                let saved = launchRoute(node) ?? "/"
                let state = try await bridgeCoordinator.activateHost(hostId: node.host.id,
                    httpBaseUrl: endpoint.origin.absoluteString, environmentId: sync.environmentId,
                    initialThreadId: Wire.threadID(saved, environment: sync.environmentId) ?? rnInitialProps?.initialThreadId)
                guard active == node, rnRevision == revision, sample?.revoked != true else { return }
                if let latest = sample?.sync, latest.environmentId != state.environmentId ||
                    latest.actions != state.permissions.actions || (latest.actions && latest.terminal) != state.permissions.terminal {
                    resetReactNative()
                    problem = String(localized: "宿主环境或权限已变化，正在重新验证。")
                    successes[node.host.id] = nil
                    health[node.host.id] = .unknown
                    return
                }
                publishReactNative(state, node: node)
            } catch {
                guard !Task.isCancelled, active == node else { return }
                guard rnRevision == revision else { return }
                rnRetryAt = ProcessInfo.processInfo.systemUptime + Self.rnBackoff[0]
                problem = String(localized: "无法建立安全会话，请检查宿主和配对信息。")
                switch error as? MagpieBridgeError {
                case .transportFailed, .unavailable:
                    problem = T3LinkError.noEndpoint.localizedDescription
                    successes[node.host.id] = nil
                    health[node.host.id] = T3Health(probe: nil, sync: nil, lost: true)
                    directOnly = rnInitialProps != nil
                    observationPending = automatic
                case .permissionDenied:
                    problem = T3LinkError.status(401).localizedDescription
                    defaults.removeObject(forKey: rnSnapshotKey(node))
                    preview.purge("t3:" + node.host.id)
                    health[node.host.id] = T3Health.failure(T3LinkError.status(401))
                    invalidate()
                default: break
                }
            }
        }
    }

    private struct RNPreview: Codable {
        let version: Int
        let hostId: String
        let environmentId: String
        let hostLabel: String
        let httpBaseUrl: String
        let wsUrl: String
        let permissions: MagpieHostPermissions
        let initialThreadId: String?
    }
    private func rnSnapshotKey(_ node: PairedHost) -> String {
        let identity = node.host.id + "|" + node.fingerprint + "|" + node.deviceId
        return "t3.rnPreview." + SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private func saveReactNativePreview(_ state: MagpieHostInitialProps, node: PairedHost) {
        let snapshot = RNPreview(version: 1, hostId: state.hostId, environmentId: state.environmentId,
            hostLabel: state.hostLabel, httpBaseUrl: state.httpBaseUrl, wsUrl: state.wsUrl,
            permissions: state.permissions, initialThreadId: state.initialThreadId)
        if let bytes = try? JSONEncoder().encode(snapshot) { defaults.set(bytes, forKey: rnSnapshotKey(node)) }
    }
    private func cachedPreview(_ node: PairedHost) -> RNPreview? {
        guard let bytes = defaults.data(forKey: rnSnapshotKey(node)), bytes.count <= 16 * 1024,
              let cached = try? JSONDecoder().decode(RNPreview.self, from: bytes), cached.version == 1,
              cached.hostId == node.host.id, !cached.environmentId.isEmpty else { return nil }
        return cached
    }
    private func restoreReactNativePreview() {
        guard let node = active, let cached = cachedPreview(node),
              let base = try? MagpieNativeSessionAdapter.normalizedBase(cached.httpBaseUrl),
              let endpoint = try? T3MobileCore.Endpoint(base.scheme! + "://" + base.host! + (base.port.map { ":" + String($0) } ?? "")),
              node.hosts.contains(where: { (try? T3MobileCore.Endpoint($0)) == endpoint }) else { return }
        var ws = URLComponents(url: base.appendingPathComponent("ws"), resolvingAgainstBaseURL: false)!
        ws.scheme = "wss"
        guard ws.url?.absoluteString == cached.wsUrl else { return }
        let saved = launchRoute(node)
        let cachedThread = nodes.count == 1 && saved == nil ? cached.initialThreadId.flatMap {
            Wire.threadID("/" + cached.environmentId + "/" + $0, environment: cached.environmentId)
        } : nil
        // The preview starts Hermes immediately; only the authenticated bridge can grant access.
        let previewProps = MagpieHostInitialProps(embeddedMode: "magpie-omni", hostId: cached.hostId,
            environmentId: cached.environmentId, hostLabel: MagpieNativeSessionAdapter.hostLabel(node.host.name, reported: cached.hostLabel, fallback: cached.environmentId), httpBaseUrl: base.absoluteString,
            wsUrl: cached.wsUrl, generation: 1, permissions: .init(readOnly: true, actions: false, terminal: false),
            initialThreadId: Wire.threadID(saved ?? "/", environment: cached.environmentId) ?? cachedThread,
            bottomTabInset: 0, colorScheme: nil)
        rnInitialProps = previewProps
        bridgeCoordinator.preparePreview(previewProps)
        T3ReactNativeHost.shared.prewarm(initialProps: previewProps)
    }
    // A route pinned to the transport cannot identify the last chat across paired hosts.
    // Keep single-host migration and a live, explicitly selected handoff route.
    private func launchRoute(_ node: PairedHost) -> String? {
        guard nodes.count == 1 || selection != nil else { return nil }
        return defaults.string(forKey: routeKey(node)).flatMap { Wire.route($0) }
    }
    private func routeKey(_ node: PairedHost) -> String {
        // Preserve the existing pin-scoped saved route when migrating the container.
        var bytes = Array(Fingerprint.digest(Data(("browser:" + node.host.id + ":" + node.fingerprint).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 15) | 0x80; bytes[8] = (bytes[8] & 63) | 0x80
        let id = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                             bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
        return "t3.route." + id.uuidString
    }
    private func saveRoute(_ path: String, for node: PairedHost) {
        guard let safe = Wire.route(path) else { return }
        defaults.set(safe, forKey: routeKey(node))
    }
    private func matches(_ handle: MagpieSessionHandle) -> Bool {
        rnInitialProps?.hostId == handle.hostId && rnInitialProps?.generation == handle.generation
    }
    private func routeChanged(_ event: MagpieRouteChange) {
        guard matches(.init(hostId: event.hostId, generation: event.generation)), let node = active,
              let state = rnInitialProps, Wire.route(event.route) == event.route,
              Wire.threadID(event.route, environment: state.environmentId) == event.threadId else { return }
        saveRoute(event.route, for: node)
        selection = event.threadId
        saveReactNativePreview(state, node: node)
        Task { await armCheckpoint() }
    }
    func waitForFirstPaint(_ handle: MagpieSessionHandle, timeout: Duration = .seconds(8)) async {
        reconcileFirstPaint()
        guard matches(handle), !painted else { return }
        do { try await Task.sleep(for: timeout) } catch { return }
        reconcileFirstPaint()
        guard !Task.isCancelled, matches(handle), !painted else { return }
        // A lost JS callback must never leave a live surface covered by an opaque mask.
        paintTimedOut = true
    }
    private func reconcileFirstPaint() {
        guard !painted, let handle = bridgeCoordinator.paintedSession else { return }
        firstPaint(handle)
    }
    private func firstPaint(_ handle: MagpieSessionHandle) {
        guard matches(handle) else { return }
        painted = true; hasPaintedSession = true; paintTimedOut = false
        if sample?.probe?.upstreamOk == true { recoveryDismissed = false }
    }
    private func hostAction(_ kind: MagpieHostAction.Kind) {
        switch kind {
        case .openPairing: presentPairing()
        case .openHostSettings: hostSettings = true
        case .retryConnection: Task { await retryConnection() }
        case .handoff: Task { await armCheckpoint() }
        }
    }
    func observeShell() async {
        let key = bindingKey
        guard !key.isEmpty, let node = active, let sync = sample?.sync, let ep = sample?.probe?.endpoint else { invalidate(preservingProjection: active != nil && sample?.revoked != true, preservingReactNative: active != nil && sample?.revoked != true); return }
        if resumeKey != key { invalidate(preservingReactNative: true); resumeKey = key }
        let retry = FastReconnectPolicy()
        while !Task.isCancelled && bindingKey == key {
            var client: T3RPCClient?
            do {
                let rpc = try T3RPCClient(node: node, endpoint: ep, sync: sync); client = rpc; await rpc.start()
                let configuration = try await rpc.call(.serverGetConfig).decode(T3ServerConfig.self)
                var fields: [String: T3Value] = configuration.shellOlderSettled == true ? ["omitOlderSettled": .bool(false)] : [:]
                let resuming = shellCursor.sequence != nil
                shellCursor.configure(&fields)
                let options = T3Value.object(fields)
                let events = try await rpc.stream(.orchestrationSubscribeShell, options)
                for try await batch in StreamBatchCoalescer.batches(events, urgent: { $0["kind"].text == "snapshot" }) {
                  for value in batch {
                    try Task.checkCancellation(); guard bindingKey == key else { throw CancellationError() }
                    let kind = value["kind"].text
                    if kind == "snapshot-required" { throw T3LinkError.response }
                    try await applyShell(value, key: key)
                    if kind == "snapshot" { shellCursor.install(value["snapshot"]["snapshotSequence"]) }
                    else if kind != "synchronized" { shellCursor.applied(value["sequence"]) }
                    if connected !== rpc, kind == "snapshot" || (resuming && kind == "synchronized") {
                        connected = rpc; generation = UUID(); retry.reset(); problem = nil
                        config = configuration
                        // Older hosts may still return a bounded snapshot. Never leave the first screen empty.
                        if threads.isEmpty, olderBefore != nil {
                            do { try await loadOlder() } catch { problem = error.localizedDescription }
                        }
                    }
                  }
                  preview.update { [self] in
                      let projects = self.projects.prefix(OmniSnapshotCache.rowLimit / 2).map { OmniPreviewRow(.project, id: $0.id) }
                      return projects + threads.prefix(OmniSnapshotCache.rowLimit - projects.count).map { OmniPreviewRow(.thread, id: $0.id, active: $0.badge == "running") }
                  }
                }
            } catch {
                if !Task.isCancelled && bindingKey == key {
                    if connected == nil { shellCursor = .init() } // A rejected resume retries with a fresh snapshot.
                    problem = error.localizedDescription
                }
            }
            if let client { await client.close(); if connected === client { invalidate(preservingProjection: true, preservingReactNative: true) } }
            await retry.wait(retry.nextDelay())
        }
    }
    private nonisolated static func decodeShell(_ s: T3Value) async throws -> ([T3Project], [T3ThreadSummary]) {
        try (s["projects"].decode([T3Project].self), (s["threads"].list + s["archivedThreads"].list).map { try $0.decode(T3ThreadSummary.self) })
    }
    private nonisolated static func decodeMessages(_ batch: [T3Value]) async throws -> [T3Message] {
        try batch.map { try $0["event"]["payload"].decode(T3Message.self) }
    }
    private nonisolated static func decodeProjection(_ v: T3Value) async throws -> T3ThreadProjection {
        try v.decode(T3ThreadProjection.self)
    }
    private func applyShell(_ v: T3Value, key: String) async throws {
        switch v["kind"].text {
        case "snapshot":
            let s = v["snapshot"]
            let parsed = try await Self.decodeShell(s)
            try Task.checkCancellation(); guard bindingKey == key else { throw CancellationError() }
            (projects, threads) = parsed
            olderBefore = s["olderSettled"]["before"].text.map { ["settledAt": .string($0)] }
        case "project.updated": let row = try v["project"].decode(T3Project.self); projects.removeAll { $0.id == row.id }; projects.append(row)
        case "project.removed": projects.removeAll { $0.id == v["projectId"].text }
        case "thread.updated": let row = try v["thread"].decode(T3ThreadSummary.self); threads.removeAll { $0.id == row.id }; threads.append(row)
        case "thread.removed": threads.removeAll { $0.id == v["threadId"].text }
        default: break
        }
    }
    func loadOlder() async throws {
        guard !loadingOlder, let before = olderBefore else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        let value = try await call(.orchestrationGetOlderSettledThreads, ["before": before, "limit": .integer(50)])
        let page = try value["threads"].decode([T3ThreadSummary].self)
        for row in page where !threads.contains(where: { $0.id == row.id }) { threads.append(row) }
        olderBefore = page.count == 50 ? page.last.flatMap { row in row.settledAt.map { ["settledAt": .string($0), "threadId": .string(row.id)] } } : nil
    }
    func observeThread(_ id: String) async {
        guard let rpc = connected else { return }
        let payload: T3Value = ["threadId": .string(id)]
        let retry = FastReconnectPolicy()
        while !Task.isCancelled && connected === rpc && selection == id {
          do {
            var fields: [String: T3Value] = ["threadId": .string(id)]
            if projection?.thread.id == id { threadCursor.configure(&fields) }
            let stream = try await rpc.stream(.orchestrationSubscribeThread, .object(fields))
            for try await batch in StreamBatchCoalescer.batches(stream, urgent: { $0["event"]["type"].text != "message.updated" || $0["event"]["payload"]["streaming"] != .bool(true) }) {
              if batch.allSatisfy({ $0["kind"].text == "event" && $0["event"]["type"].text == "message.updated" }), projection != nil {
                  let messages = try await Self.decodeMessages(batch)
                  try Task.checkCancellation(); guard selection == id && connected === rpc else { return }
                  projection?.apply(messages)
                  for item in batch { threadCursor.applied(item["sequence"]) }; continue
              }
              for item in batch {
                try Task.checkCancellation(); guard selection == id && connected === rpc else { return }
                let value: T3Value
                switch item["kind"].text {
                case "snapshot": value = item["projection"]
                case "event":
                    let event = item["event"]
                    if event["type"].text == "message.updated", projection != nil {
                        let message = try event["payload"].decode(T3Message.self)
                        projection?.apply([message]); threadCursor.applied(item["sequence"]); continue
                    }
                    value = try await rpc.call(.orchestrationGetThreadProjection, payload)
                default: continue
                }
                let next = try await Self.decodeProjection(value)
                guard selection == id && connected === rpc, next.thread.id == id else { return }
                try Task.checkCancellation()
                projection = next
                if item["kind"].text == "snapshot" { threadCursor.install(item["snapshotSequence"]) }
                else { threadCursor.applied(item["sequence"]) }
                retry.reset()
                if !next.subagents.isEmpty || !(next.thread.pendingBackgroundTasks ?? []).isEmpty {
                    let work = try await rpc.call(.orchestrationGetNativeChildWork, payload)
                    if selection == id && connected === rpc { children = try work["children"].decode([NativeChildWork].self) }
                } else { children = [] }
                await armCheckpoint()
              }
            }
          } catch {
            guard !Task.isCancelled, selection == id, connected === rpc else { return }
            if error is DecodingError || error is T3LinkError { threadCursor = .init() }
            problem = error.localizedDescription
          }
          await retry.wait(retry.nextDelay())
        }
    }
    @discardableResult func call(_ method: T3Method, _ payload: T3Value = [:]) async throws -> T3Value {
        guard !switching, let rpc = connected, sample?.probe?.upstreamOk == true else { throw T3LinkError.noEndpoint }
        guard method.permitted(actions: writable, terminal: terminalAllowed) else { throw T3LinkError.status(403) }
        let generation = self.generation, value = try await rpc.call(method, payload)
        try Task.checkCancellation(); guard self.generation == generation else { throw CancellationError() }; return value
    }
}


extension T3DomainStore {
    func dispatch(_ type: String, thread: String, fields: [String: T3Value] = [:]) async throws {
        let base: [String: T3Value] = ["type": .string(type), "threadId": .string(thread), "commandId": .string(UUID().uuidString)]
        try await call(.orchestrationDispatchCommand, .object(base.merging(fields) { _, value in value }))
    }
}


extension T3DomainStore {
    func workspaceFile(thread: String, path: String) async throws -> String {
        let stamp = generation
        let result = try await call(.assetsCreateUrl, ["resource": ["_tag": "workspace-file", "threadId": .string(thread), "path": .string(path)]])
        guard generation == stamp else { throw CancellationError() }
        guard let relative = result["relativeUrl"].text else { throw T3LinkError.response }
        let data = try await transferAsset(relative)
        guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else { throw T3LinkError.response }
        return text
    }
    func uploadAttachment(data: Data, name: String, mime: String, image: Bool) async throws -> T3Value {
        guard writable, !data.isEmpty, data.count <= (image ? 10 : 50) * 1024 * 1024 else { throw T3LinkError.response }
        let stamp = generation
        let type = image ? "image" : "file"
        let fields: [String: T3Value] = ["type": .string(type), "name": .string(name), "mimeType": .string(mime), "sizeBytes": .integer(Int64(data.count))]
        let result = try await call(.attachmentsCreateUploadUrl, .object(fields))
        guard let id = result["attachmentId"].text, let relative = result["relativeUrl"].text else { throw T3LinkError.response }
        guard generation == stamp else { throw CancellationError() }
        do { _ = try await transferAsset(relative, upload: data, mime: mime) }
        catch {
            // Only the id minted by this task can be removed on a failed upload.
            if generation == stamp { _ = try? await call(.attachmentsDelete, ["attachmentId": .string(id)]) }
            throw error
        }
        return .object(fields.merging(["id": .string(id)]) { _, new in new })
    }
    private func transferAsset(_ path: String, upload: Data? = nil, mime: String = "application/octet-stream") async throws -> Data {
        guard writable, let node = active, let endpoint = sample?.probe?.endpoint else { throw T3LinkError.noEndpoint }
        let stamp = generation
        let lease = T3PinnedTransport.lease(node, endpoint)
        defer { withExtendedLifetime(lease) {} }
        let bytes = try await lease.value.assetBytes(path, token: node.token, upload: upload, mimeType: mime)
        try Task.checkCancellation()
        guard generation == stamp, writable else { throw CancellationError() }
        return bytes
    }
}
