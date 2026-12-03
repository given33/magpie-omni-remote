import Foundation
import Observation

enum LoopConnectionState: Equatable {
    case idle, loading, online, retrying, unauthorized
    var label: String {
        switch self {
        case .idle: "未连接"
        case .loading: "连接中"
        case .online: "在线"
        case .retrying: "重连中"
        case .unauthorized: "鉴权失败"
        }
    }
}

@MainActor
protocol LoopCredentials {
    func read(_ id: UUID) -> String?
    func save(_ token: String, for id: UUID) -> Bool
    func delete(_ id: UUID)
}
struct LoopDeviceCredentials: LoopCredentials {
    var prefix = "loop."
    func read(_ id: UUID) -> String? { KeychainStore.read(for: prefix + id.uuidString) }
    func save(_ token: String, for id: UUID) -> Bool { KeychainStore.save(token, for: prefix + id.uuidString) }
    func delete(_ id: UUID) { KeychainStore.delete(for: prefix + id.uuidString) }
}

@Observable @MainActor
final class LoopStore {
    static let shared = LoopStore()
    private static let nodesKey = "magpie.loop.nodes.v2"
    private static let selectionKey = "magpie.loop.selection.v2"
    private let defaults: UserDefaults
    private let credentials: any LoopCredentials
    private let writeCredentials: any LoopCredentials
    private let api: any LoopAPI
    private(set) var endpoints: [LoopEndpointConfig] = []
    private(set) var selected: LoopNodeRole
    private(set) var snapshot: LoopSnapshotDTO?
    private(set) var state: LoopConnectionState = .idle
    private(set) var latencyMs: Int?
    private(set) var message: String?
    private(set) var deploymentTrail: [LoopDeployment] = []
    let preview = OmniSnapshotPreview()
    private var liveNode: UUID?
    private var damagedMetadata = false
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var observers: Set<UUID> = []

    init(defaults: UserDefaults = .standard, credentials: any LoopCredentials = LoopDeviceCredentials(), writeCredentials: any LoopCredentials = LoopDeviceCredentials(prefix: "loop.write."), api: any LoopAPI = LoopAPIClient()) {
        self.defaults = defaults
        self.credentials = credentials
        self.writeCredentials = writeCredentials
        self.api = api
        selected = defaults.string(forKey: Self.selectionKey).flatMap(LoopNodeRole.init(rawValue:)) ?? .primary
        if let data = defaults.data(forKey: Self.nodesKey) {
            do {
                let saved = try JSONDecoder().decode([LoopEndpointConfig].self, from: data)
                guard Set(saved.map(\.role)).count == saved.count, Set(saved.map(\.id)).count == saved.count else { throw LoopAPIError.storage }
                for node in saved { _ = try LoopAPIClient.validate(node.url.absoluteString) }
                endpoints = saved
            } catch {
                damagedMetadata = true
                message = "节点配置无法读取，已保留原始配置。"
            }
        }
    }

    var active: LoopEndpointConfig? { endpoints.first { $0.role == selected } }
    var online: Bool { state == .online }
    var statusText: String {
        guard active != nil else { return "未配置" }
        if online, let latencyMs { return "在线 · \(latencyMs) ms" }
        return state.label
    }

    struct UpstreamSummary: Identifiable {
        let id: String
        let memory: LoopMemory?
        let pending: Int
    }
    var upstreamSummary: [UpstreamSummary] {
        let counts = (snapshot?.prs.values.compactMap { $0.isPending ? $0.project : nil } ?? []).reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        return LoopSnapshotDTO.projects.map { UpstreamSummary(id: $0, memory: snapshot?.upstreams[$0], pending: counts[$0] ?? 0) }
    }
    var routeSummary: [(tier: LoopTier, route: LoopRoute)] {
        LoopTier.allCases.compactMap { tier in snapshot?.routing[tier.rawValue].map { (tier, $0) } }
    }
    func ipaCountdown(at now: Date) -> String {
        guard let iso = snapshot?.nextIpaAt, let next = LoopClock.date(iso) else { return "待同步" }
        guard next > now else { return "已到计划时间" }
        let minutes = Int(ceil(next.timeIntervalSince(now) / 60))
        return "\(minutes / 1440)天 \(minutes % 1440 / 60)时 \(minutes % 60)分"
    }

    func select(_ role: LoopNodeRole) {
        guard selected != role else { return }
        selected = role
        defaults.set(role.rawValue, forKey: Self.selectionKey)
        refresh()
    }

    // A saved credential can only be reused for the same endpoint. An edited origin needs explicit input.
    private func credential(for node: LoopEndpointConfig, input: String) throws -> String {
        _ = try LoopAPIClient.validate(node.url.absoluteString)
        if !input.isEmpty { return input }
        guard endpoints.contains(where: { $0.id == node.id && $0.url == node.url }),
              let stored = credentials.read(node.id) else { throw LoopAPIError.unauthorized }
        return stored
    }
    func test(_ node: LoopEndpointConfig, input: String) async throws -> Int {
        let token = try credential(for: node, input: input)
        let value = try await api.fetchSnapshot(endpoint: node, token: token)
        return value.eventId
    }
    var canSubmitWorkflow: Bool {
        guard let node = active, node.role == .primary else { return false }
        return writeCredentials.read(node.id) != nil
    }
    func submitWorkflow(title: String, goal: String, kind: LoopWorkflowKind) async throws {
        guard let node = active, node.role == .primary, let writer = writeCredentials.read(node.id) else { throw LoopAPIError.http(403) }
        _ = try await api.submitWorkflow(endpoint: node, token: writer, title: title, goal: goal, kind: kind)
    }
    func save(_ inputNode: LoopEndpointConfig, input: String, writer: String = "", removeWriter: Bool = false) throws {
        var node = inputNode
        if endpoints.contains(where: { $0.id == node.id && $0.url != node.url }) {
            node = LoopEndpointConfig(id: UUID(), name: node.name, role: node.role, url: node.url)
        }
        guard !damagedMetadata, !node.name.isEmpty else { throw LoopAPIError.storage }
        let token = try credential(for: node, input: input)
        _ = try LoopAPIClient.request(endpoint: node, token: token)
        let old = endpoints.first { $0.role == node.role }
        var updated = endpoints.filter { $0.role != node.role && $0.id != node.id }
        updated.append(node)
        let metadata = try JSONEncoder().encode(updated)
        let useWriter = node.role == .primary && !removeWriter ? writer : ""
        if !useWriter.isEmpty {
            guard useWriter != token else { throw LoopAPIError.http(403) }
            _ = try LoopAPIClient.request(endpoint: node, token: useWriter)
        } else if !removeWriter, writeCredentials.read(node.id) == token { throw LoopAPIError.http(403) }
        guard credentials.save(token, for: node.id) else { throw LoopAPIError.storage }
        if !useWriter.isEmpty {
            guard writeCredentials.save(useWriter, for: node.id) else { throw LoopAPIError.storage }
        } else if removeWriter { writeCredentials.delete(node.id) }
        defaults.set(metadata, forKey: Self.nodesKey)
        endpoints = updated
        if let old { preview.purge("loop:" + old.id.uuidString) }
        if let old, old.id != node.id { credentials.delete(old.id); writeCredentials.delete(old.id) }
        if selected == node.role { refresh() } else { select(node.role) }
    }
    func delete(_ role: LoopNodeRole) throws {
        guard let node = endpoints.first(where: { $0.role == role }) else { return }
        let updated = endpoints.filter { $0.id != node.id }
        defaults.set(try JSONEncoder().encode(updated), forKey: Self.nodesKey)
        preview.purge("loop:" + node.id.uuidString)
        credentials.delete(node.id)
        writeCredentials.delete(node.id)
        endpoints = updated
        if selected == role { refresh() }
    }

    func observe(_ id: UUID, visible: Bool) {
        if visible {
            observers.insert(id)
            if worker == nil && state == .idle { start(resuming: true) }
        } else {
            observers.remove(id)
            if observers.isEmpty { stop() }
        }
    }
    func stop() {
        generation = UUID()
        worker?.cancel()
        worker = nil
        state = .idle
    }
    func refresh() { start(resuming: false) }
    private func start(resuming: Bool) {
        stop()
        let reuse = resuming && liveNode == active?.id && snapshot != nil
        if !reuse { snapshot = nil; deploymentTrail = []; liveNode = nil }
        preview.bind(active.map { "loop:" + $0.id.uuidString })
        latencyMs = nil
        if !damagedMetadata { message = nil }
        guard let node = active else { return }
        guard let token = credentials.read(node.id) else {
            preview.purge("loop:" + node.id.uuidString); snapshot = nil; liveNode = nil
            state = .unauthorized
            message = LoopAPIError.unauthorized.localizedDescription
            return
        }
        state = .loading
        let run = generation
        worker = Task { await follow(node, token: token, run: run) }
    }

    private func updatePreview() {
        preview.update { [self] in
            guard let snapshot else { return [] }
            let workflows = (snapshot.workflows ?? [:]).values.sorted { $0.createdAt > $1.createdAt }
                .prefix(OmniSnapshotCache.rowLimit / 2).map { OmniPreviewRow(.workflow, id: $0.id, active: $0.status == "running") }
            return workflows + snapshot.prs.keys.sorted().prefix(OmniSnapshotCache.rowLimit - workflows.count).map {
                OmniPreviewRow(.pullRequest, id: $0, active: snapshot.prs[$0]?.isPending == true)
            }
        }
    }

    private func follow(_ node: LoopEndpointConfig, token: String, run: UUID) async {
        var needSnapshot = liveNode != node.id || snapshot == nil
        let retry = FastReconnectPolicy()
        var didResync = false
        while !Task.isCancelled && generation == run {
            do {
                if needSnapshot {
                    let start = ContinuousClock.now
                    let fresh = try await api.fetchSnapshot(endpoint: node, token: token)
                    guard generation == run, !Task.isCancelled else { return }
                    let duration = start.duration(to: .now).components
                    latencyMs = Int(duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000)
                    snapshot = fresh; liveNode = node.id; updatePreview()
                    await LoopLiveActivity.reconcile(fresh.workflows ?? [:], node: node.role)
                    needSnapshot = false
                }
                guard let cursor = snapshot?.eventId else { throw LoopAPIError.invalidState }
                let stream = try await api.streamEvents(endpoint: node, token: token, lastEventID: cursor)
                guard generation == run, !Task.isCancelled else { return }
                state = .online
                message = nil
                for try await batch in StreamBatchCoalescer.batches(stream, urgent: { ["deploy", "workflow", "pr"].contains($0.event) }) {
                    guard generation == run, !Task.isCancelled else { return }
                    var next = snapshot
                    var trail: [LoopDeployment] = []
                    for frame in batch { if let change = try next?.apply(frame) { trail.append(change) } }
                    snapshot = next; updatePreview()
                    if !trail.isEmpty { deploymentTrail = Array((deploymentTrail + trail).suffix(200)) }
                    if batch.contains(where: { ["workflow", "token_usage"].contains($0.event) }) {
                        await LoopLiveActivity.reconcile(next?.workflows ?? [:], node: node.role)
                    }
                    retry.reset()
                    didResync = false
                }
                throw LoopAPIError.disconnected
            } catch {
                guard generation == run, !Task.isCancelled else { return }
                if error as? LoopAPIError == .unauthorized {
                    preview.purge("loop:" + node.id.uuidString); snapshot = nil; liveNode = nil
                    state = .unauthorized
                    message = LoopAPIError.unauthorized.localizedDescription
                    return
                }
                let resync = error as? LoopAPIError == .cursorAhead || error as? LoopAPIError == .invalidState || error is DecodingError
                if resync { needSnapshot = true }
                state = .retrying
                message = (error as? LoopAPIError)?.localizedDescription ?? "无法读取节点，正在重连。"
                if resync && !didResync { didResync = true; continue }
                await retry.wait(retry.nextDelay())
            }
        }
    }
}
