import CryptoKit
import Foundation
import Observation
import T3MobileCore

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

        func prioritized(_ addresses: [String], for id: String) -> [String] {
            let saved = defaults.string(forKey: "t3.fastRoute." + digest(id))
            let previous = last[id].flatMap { addresses.contains($0) ? $0 : nil }
                ?? addresses.first(where: { digest($0) == saved })
            return addresses.filter { $0 == previous } + addresses.filter { $0 != previous }
        }
        func record(_ address: String, for id: String) {
            if last.count >= 64, last[id] == nil { last.removeAll(keepingCapacity: true) }
            last[id] = address
            defaults.set(digest(address), forKey: "t3.fastRoute." + digest(id))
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
                    } catch T3LinkError.status(401) { return Self(probe: nil, sync: nil, lost: false, revoked: true) }
                    catch let error as URLError {
                        let loss: Set<URLError.Code> = [.timedOut, .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .dnsLookupFailed]
                        return Self(probe: nil, sync: nil, lost: loss.contains(error.code))
                    } catch { return .unknown }
                }
            }
            var samples: [Self] = []
            for await sample in group {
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
    private(set) var session: BrowserSession?
    private(set) var ready = false
    private(set) var painted = false
    private(set) var browserIdentity = UUID()
    private(set) var themeBackground: String?
    @ObservationIgnored var webContainer: OfficialWebView.Container?
    private(set) var drawerOpen = false
    @ObservationIgnored weak var browser: OfficialWebView.Coordinator?
    @ObservationIgnored private var browserRetryAt: TimeInterval = 0
    @ObservationIgnored private var routeTitle = ""
    private(set) var pairs: [PairedHost] = []
    private(set) var anchorID: String?
    private(set) var activeHostID: String?
    private(set) var health: [String: T3Health] = [:]
    private(set) var connected: T3RPCClient?
    private(set) var generation = UUID()
    private(set) var projects: [T3Project] = []
    private(set) var threads: [T3ThreadSummary] = []
    private(set) var projection: T3ThreadProjection?
    private(set) var children: [NativeChildWork] = []
    private(set) var loadingOlder = false
    private(set) var olderBefore: T3Value?
    private(set) var config: T3ServerConfig?
    private(set) var switching = false
    @ObservationIgnored private var resumeKey: String?
    @ObservationIgnored private var shellCursor = T3SubscriptionCursor()
    @ObservationIgnored private var threadCursor = T3SubscriptionCursor()
    var selection: String? { didSet { if oldValue != selection { threadCursor = .init(); projection = nil; children = []; checkpoint = nil } } }
    var problem: String?
    var pairing = false
    var pairText = ""
    var automatic: Bool { didSet { defaults.set(automatic, forKey: "t3.automatic") } }
    private let defaults: UserDefaults
    let preview = OmniSnapshotPreview()
    private var policy = FailoverPolicy()
    private var checkpoint: HandoffRequest?
    private var grants: [String: PairedHost] = [:]
    private let measure: @Sendable (PairedHost) async -> T3Health
    init(defaults: UserDefaults = .standard, loadPairs: () throws -> [PairedHost] = T3SecretStore.load,
         loadGrants: () throws -> [String: PairedHost] = T3SecretStore.familyGrants,
         measure: @escaping @Sendable (PairedHost) async -> T3Health = T3Health.measure) {
        self.measure = measure
        RelayDefaults.migrate(in: defaults)
        themeBackground = defaults.string(forKey: "t3.theme.bgBase")
        self.defaults = defaults; automatic = (defaults.object(forKey: "t3.automatic") as? Bool) ?? true
        do { pairs = try loadPairs(); grants = try loadGrants() }
        catch { problem = error.localizedDescription }
        anchorID = pairs.first { $0.host.id == defaults.string(forKey: "t3.anchor") }?.host.id ?? pairs.first?.host.id
        activeHostID = nodes.first { $0.host.id == defaults.string(forKey: "t3.selected") }?.host.id ?? anchorID
        preview.bind(activeHostID.map { "t3:" + $0 })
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
    var sample: T3Health? { activeHostID.flatMap { health[$0] } }
    var writable: Bool { connected != nil && sample?.probe?.upstreamOk == true && sample?.sync?.actions == true && !switching }
    var terminalAllowed: Bool { writable && sample?.sync?.terminal == true }
    var bindingKey: String {
        guard let a = active, let h = sample, h.probe?.upstreamOk == true, let ep = h.probe?.endpoint, let s = h.sync else { return "" }
        return [a.host.id, a.fingerprint, a.deviceId, ep.authority, s.environmentId, String(s.actions), String(s.terminal)].joined(separator: "|")
    }
    func presentPairing(_ text: String = "") { pairText = text; pairing = true }
    func pair(_ link: PairLink) async throws {
        guard !switching else { throw T3LinkError.response }; switching = true; defer { switching = false }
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

    func refresh(_ node: PairedHost, force: Bool = false) async -> ProbeResult {
        let id = node.host.id
        guard nodes.contains(node) else { return .init(health: .degraded) }
        if let flight = probes[id], flight.node == node { return await flight.task.value }
        if !force, let success = successes[id], success.node == node, success.time.duration(to: .now) < .seconds(3),
           let cached = health[id], cached.probe?.upstreamOk == true { return cached.result }
        probes[id]?.task.cancel()
        let revision = UUID()
        let task = Task {
            let result = await measureAndApply(node)
            if probes[id]?.revision == revision { probes[id] = nil }
            return result
        }
        probes[id] = (node, revision, task)
        return await task.value
    }

    private func measureAndApply(_ node: PairedHost) async -> ProbeResult {
        var result = await measure(node)
        guard !Task.isCancelled, nodes.contains(node) else { return .init(health: .degraded) }
        if result.revoked {
            preview.purge("t3:" + node.host.id)
            if activeHostID == node.host.id { invalidate() }
        }
        if let s = result.sync {
            if !pairs.contains(where: { $0.host.id == node.host.id }), !reciprocal(node, s) { result = .unknown }
            else if let i = pairs.firstIndex(where: { $0.host.id == node.host.id }), pairs[i].family != s.family {
                var next = pairs; next[i].family = s.family
                do { try persistFamily(next[i]); try T3SecretStore.save(next); pairs = next }
                catch { problem = error.localizedDescription; result = .unknown }
            }
        }
        successes[node.host.id] = result.probe?.upstreamOk == true ? (node, .now) : nil
        health[node.host.id] = result
        return result.result
    }
    /// Re-probe the active node: a new `bindingKey` restarts the shell subscription, so an offline
    /// page can offer a retry without duplicating the connection loop.
    func retryConnection() async {
        guard let node = active else { return }
        resetBrowser()
        _ = await refresh(node, force: true)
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
        let req = HandoffRequest(id: UUID().uuidString, thread: id, title: routeTitle.isEmpty ? id : routeTitle, to: peer)
        let t = T3PinnedTransport(ep, pin: node.fingerprint); defer { t.close() }
        do { try await t.checkpoint(node, req); if active == node && selection == id { checkpoint = req } }
        catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
    func automaticTarget() -> FleetNode? {
        guard !switching, let current = active, let a = anchor, let f = a.family,
              let peer = nodes.first(where: { $0.host.id == (current.host.id == a.host.id ? f.peer.id : a.host.id) }),
              let dest = health[peer.host.id], let sync = dest.sync else {
            _ = policy.shouldSwitch(autoFailoverEnabled: false, current: nil, peer: nil, sameFamily: false,
                                    confirmedLoss: false, now: ProcessInfo.processInfo.systemUptime)
            return nil
        }
        let ready = reciprocal(peer, sync) && sync.relay?.enabled == true && sync.relay?.conflicts == 0 &&
            sync.relay?.role == peer.host.role && sync.relay?.peerRole == current.host.role && sync.relay?.leaseState != "fenced" &&
            (selection == nil || checkpoint?.targetRole == peer.host.role)
        guard policy.shouldSwitch(autoFailoverEnabled: automatic, current: sample?.probe, peer: dest.probe,
                                  sameFamily: ready, confirmedLoss: sample?.lost == true, now: ProcessInfo.processInfo.systemUptime) else { return nil }
        return fleetNodes.first { $0.id == Self.fleetID(peer.host.id) }
    }
    func activate(_ target: PairedHost, automatic auto: Bool) async -> Bool {
        if active == target { return true }
        guard !switching else { return false }; switching = true; defer { switching = false }
        do {
            guard await refresh(target, force: true).health == .online, let dest = health[target.host.id], let sync = dest.sync,
                  let ep = dest.probe?.endpoint else { throw T3LinkError.noEndpoint }
            let related = reciprocal(target, sync), source = active, original = selection
            var thread: String?
            var targetRoute: String?
            if let source, let original {
                guard related, sync.relay?.enabled == true, sync.relay?.conflicts == 0 else { throw PairError.identity }
                if !auto { await armCheckpoint() }
                guard let req = checkpoint, req.threadId == original, req.targetRole == target.host.role else { throw T3LinkError.checkpoint }
                if !auto, let from = sample?.probe?.endpoint, sample?.sync?.actions == true {
                    let channel = T3PinnedTransport(from, pin: source.fingerprint); defer { channel.close() }
                    do { _ = try await channel.handoff(source, req) }
                    catch let error as URLError where [.timedOut, .networkConnectionLost].contains(error.code) {
                        // The offer may already have committed. Read the peer's receipt for this ID.
                    }
                }
                let channel = T3PinnedTransport(ep, pin: target.fingerprint); defer { channel.close() }
                for attempt in 0..<30 {
                    try Task.checkCancellation()
                    guard active == source, selection == original, !auto || automatic else { throw CancellationError() }
                    do {
                        let path = try await channel.claimedRoute(target, req)
                        guard let safe = Wire.handoffRoute(path, environment: sync.environmentId) else { throw PairError.identity }
                        if safe != "/relay-inbox/" + req.handoffId {
                            thread = Wire.threadID(safe, environment: sync.environmentId); targetRoute = safe; break
                        }
                    } catch T3LinkError.status(404) { /* Destination has not claimed this checkpoint yet. */ }
                    if attempt < 29 { try await Task.sleep(for: .seconds(2)) }
                }
                guard thread != nil, active == source, selection == original else { throw T3LinkError.checkpoint }
            } else if auto && !related { throw PairError.identity }
            setActive(target, anchor: related ? anchorID : target.host.id); selection = thread
            if let targetRoute { saveRoute(targetRoute, for: target) }
            policy.switched(at: ProcessInfo.processInfo.systemUptime); return true
        } catch { if !Task.isCancelled { problem = error.localizedDescription }; return false }
    }
    private func setActive(_ node: PairedHost, anchor: String?) {
        preview.bind("t3:" + node.host.id)
        invalidate(); selection = nil; activeHostID = node.host.id; anchorID = anchor
        defaults.set(anchor, forKey: "t3.anchor"); defaults.set(node.host.id, forKey: "t3.selected")
    }
    func unpair() async throws {
        guard !switching, let node = anchor, let ep = health[node.host.id]?.probe?.endpoint else { throw T3LinkError.noEndpoint }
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
        invalidate(); health = [:]; selection = nil; activeHostID = next.first?.host.id; anchorID = activeHostID
        preview.bind(activeHostID.map { "t3:" + $0 })
        for removed in affected {
            probes.removeValue(forKey: removed.host.id)?.task.cancel()
            successes[removed.host.id] = nil
            defaults.removeObject(forKey: routeKey(removed))
            await BrowserSession.clear(removed)
        }
    }
    private func resetBrowser() {
        browser?.cancelVoice()
        if let container = webContainer { container.coordinator.detach(container.view) }
        webContainer = nil; browser = nil
        session = nil; ready = false; painted = false; drawerOpen = false
        browserIdentity = UUID()
    }
    private func invalidate(preservingProjection: Bool = false, preservingBrowser: Bool = false) {
        if !preservingBrowser { resetBrowser() }
        browserRetryAt = 0
        if let connected { Task { await connected.close() } }; connected = nil; generation = UUID()
        guard !preservingProjection else { return }
        resumeKey = nil; shellCursor = .init(); threadCursor = .init(); checkpoint = nil
        projects = []; threads = []; projection = nil; children = []; config = nil; olderBefore = nil
    }
    /// App-scoped observation prewarms the cookie before the sessions tab is first opened.
    /// Foreground observation can stop without discarding the retained browser or its page.
    func observeBrowser() async {
        while !Task.isCancelled {
            guard let node = active, let endpoint = sample?.probe?.endpoint,
                  sample?.probe?.upstreamOk == true else { return }
            if let old = session, old.hostID != node.host.id || old.endpoint != endpoint ||
                old.fingerprint != node.fingerprint || old.expiresAt <= Date() {
                resetBrowser()
            }
            let uptime = ProcessInfo.processInfo.systemUptime
            if session == nil || session!.expiresAt.timeIntervalSinceNow < 60 ||
               session!.actions != sample?.sync?.actions || session!.terminal != sample?.sync?.terminal {
                if uptime >= browserRetryAt {
                    let transport = T3PinnedTransport(endpoint, pin: node.fingerprint)
                    defer { transport.close() }
                    do {
                        let next = try await transport.webSession(node)
                        guard !Task.isCancelled, active == node, sample?.probe?.endpoint == endpoint else { return }
                        await next.installCookie()
                        guard !Task.isCancelled, active == node, sample?.probe?.endpoint == endpoint else { return }
                        installBrowserSession(next)
                    } catch {
                        guard !Task.isCancelled, active == node else { return }
                        if case T3LinkError.status(401) = error { resetBrowser() }
                        else if session?.expiresAt ?? .distantPast <= Date() { resetBrowser() }
                        browserRetryAt = uptime + 5; problem = error.localizedDescription
                    }
                }
            }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }
    func installBrowserSession(_ next: BrowserSession) {
        guard let node = active, node.host.id == next.hostID, node.fingerprint == next.fingerprint else { return }
        if let old = session, old.binding != next.binding { resetBrowser() }
        browser?.cancelVoice()
        session = next; problem = nil; browserRetryAt = 0
        browser?.update(next)
    }
    func browserNavigating() { ready = false; painted = false; drawerOpen = false }
    private func routeKey(_ node: PairedHost) -> String {
        "t3.route." + BrowserSession.storeID(node.host.id, node.fingerprint).uuidString
    }
    private func saveRoute(_ path: String, for node: PairedHost) {
        guard let safe = Wire.route(path) else { return }
        defaults.set(safe, forKey: routeKey(node))
    }
    func route(_ session: BrowserSession) -> String {
        guard let node = active, node.host.id == session.hostID, node.fingerprint == session.fingerprint else { return "/" }
        return Wire.route(defaults.string(forKey: routeKey(node)) ?? "/") ?? "/"
    }
    func webFailed(_ id: UUID) {
        guard session?.id == id else { return }
        resetBrowser()
        browserRetryAt = ProcessInfo.processInfo.systemUptime + 2
        problem = "T3 Code 网页连接已中断，正在重新连接。"
    }
    func bridge(_ event: BridgeEvent, in id: UUID) {
        guard let session, session.id == id, let node = active, node.host.id == session.hostID else { return }
        switch event {
        case .ready: ready = true; problem = nil
        case let .route(path, title):
            guard let safe = Wire.route(path) else { return }
            saveRoute(safe, for: node)
            routeTitle = String(title.prefix(96))
            selection = sample?.sync.flatMap { Wire.threadID(safe, environment: $0.environmentId) }
            Task { await armCheckpoint() }
        case let .theme(_, bg):
            guard bg.range(of: #"\A#[0-9a-fA-F]{6}\z"#, options: .regularExpression) != nil else { return }
            themeBackground = bg
            defaults.set(bg, forKey: "t3.theme.bgBase")
        case .painted: painted = true
        case .voiceStart, .voiceStop, .voiceCancel: break // Coordinator owns touch-gated dictation.
        case let .ui(open): drawerOpen = open
        case let .ws(state):
            if state == .disconnected { browser?.reconnect() }
        case .authExpired: webFailed(id)
        }
    }
    func observeShell() async {
        let key = bindingKey
        guard !key.isEmpty, let node = active, let sync = sample?.sync, let ep = sample?.probe?.endpoint else { invalidate(preservingProjection: active != nil && sample?.revoked != true, preservingBrowser: active != nil && sample?.revoked != true); return }
        if resumeKey != key { invalidate(preservingBrowser: true); resumeKey = key }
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
            if let client { await client.close(); if connected === client { invalidate(preservingProjection: true, preservingBrowser: true) } }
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
