import Foundation
import Observation
import DSHCore

enum ClientError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

@Observable @MainActor final class DSHDomainStore {
    enum History { case idle, loading, failed(String) }
    private(set) var devices: [PairedDesktop]
    private(set) var familyOwners: [String: String]
    private(set) var desktop: PairedDesktop?
    private(set) var endpoint: DSHCore.Endpoint?
    private(set) var isOnline = false
    private(set) var canWrite = false
    private(set) var canUseTerminal = false
    private(set) var listLoaded = false
    private(set) var directory = SessionDirectory()
    private(set) var transcript = Transcript()
    private(set) var hasSnapshot = false
    private(set) var history = History.idle
    var selection: String? { didSet { if selection != oldValue { followSelection() } } }
    var collapsedWorkspaces: Set<String> = []
    var drafts: [String: String] = [:]
    var displayMode: DisplayMode { didSet { defaults.set(displayMode.rawValue, forKey: "dsh.displayMode") } }
    var followError: String?
    var problem: String?
    var storageError: String?
    var notice: String?
    var showPairing = false
    var incomingLink: String?
    var automatic: Bool { didSet { defaults.set(automatic, forKey: "dsh.automatic") } }
    let taskPush = TaskPushSettings()
    let defaults: UserDefaults
    private(set) var link: LinkSession?
    private var clientID = ""
    private var resumeBaseline: Transcript?
    private var following: String?
    private var streams: [String: AsyncThrowingStream<JSON, Error>.Continuation] = [:]
    let preview = OmniSnapshotPreview()
    private var refreshID = UUID()
    var switching = false
    var otherDesktops: [PairedDesktop] { devices.filter { $0.id != desktop?.id } }
    var unreachable: Bool { !isOnline && notice != nil && !listLoaded }
    let renderedHistory = DSHRenderedHistory()
    var turns: [Turn] { renderedHistory.turns }
    private func rebuildTurns() { renderedHistory.rebuild(transcript) }

    convenience init(defaults: UserDefaults = .standard) {
        let owners = SecureStore.read("families").flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        self.init(defaults: defaults, devices: SecureStore.desktops(), familyOwners: owners)
    }

    init(defaults: UserDefaults, devices: [PairedDesktop], familyOwners: [String: String]) {
        RelayDefaults.migrate(in: defaults)
        self.defaults = defaults
        displayMode = defaults.string(forKey: "dsh.displayMode").flatMap(DisplayMode.init(rawValue:)) ?? .standard
        automatic = (defaults.object(forKey: "dsh.automatic") as? Bool) ?? true
        self.devices = devices
        self.familyOwners = familyOwners
    }

    func resume() {
        guard link == nil, let d = devices.first(where: { $0.id == defaults.string(forKey: "dsh.selected") }) ?? devices.first else { return }
        connect(d, session: nil)
    }
    func presentPairing(_ link: String? = nil) { incomingLink = link; showPairing = true }
    func pair(link raw: String) async throws {
        let offer = try PairingOffer(link: raw)
        let transport = PinnedTransport(fingerprint: offer.fingerprint)
        defer { transport.invalidate() }
        let d = try await PairingFlow.pair(offer: offer, transport: transport)
        try save(d)
        connect(d, session: nil)
        incomingLink = nil
    }
    private func save(_ d: PairedDesktop) throws {
        var list = devices.filter { $0.id != d.id }; list.append(d)
        try SecureStore.saveDesktops(list); devices = list
    }
    func removeCurrent() -> Bool {
        guard !switching, let id = desktop?.id else { return false }
        let removed = Set([id] + familyOwners.filter { $0.value == id }.map(\.key))
        let list = devices.filter { !removed.contains($0.id) }
        let owners = familyOwners.filter { !removed.contains($0.key) && !removed.contains($0.value) }
        do {
            try SecureStore.write("families", try JSONEncoder().encode(owners)); familyOwners = owners
            try SecureStore.saveDesktops(list); devices = list
            for node in removed { preview.purge("dsh:" + node) }
            link?.stop(); link = nil; desktop = nil; selection = nil
            directory = .init(); transcript = .init(); renderedHistory.reset(); drafts = [:]; taskPush.bind(nil, nil); resume()
            return true
        } catch { storageError = error.localizedDescription; return false }
    }
    func use(_ d: PairedDesktop) { Task { _ = await activate(d, automatic: false) } }
    func retryNow() { link?.retryNow() }

    func connect(_ d: PairedDesktop, session: String?) {
        link?.stop(); link = nil
        let sameFamily = desktop.map { owner($0) == owner(d) } ?? false
        if !sameFamily { drafts = [:]; collapsedWorkspaces = [] }
        selection = nil; endpoint = nil; notice = nil; problem = nil
        listLoaded = false; directory = .init(); hasSnapshot = false; transcript = .init(); renderedHistory.reset()
        preview.bind("dsh:" + d.id)
        desktop = d; defaults.set(d.id, forKey: "dsh.selected"); selection = session
        let next = LinkSession(desktop: d); link = next
        taskPush.bind(d, next.transport)
        next.onOpen = { [weak self, weak next] in
            guard let self, let next, self.link === next, let ep = next.endpoint else { return }
            self.endpoint = ep
            do {
                try await next.open("events", endpoint: "$events")
                try await next.open("control", endpoint: "session/control")
                try await next.open("workspaces", endpoint: "workspace/follow")
            } catch { next.restart(); return }
            self.taskPush.connected(ep)
            Task { await self.updateMetadata(d, link: next, at: ep) }
        }
        next.onFrames = { [weak self, weak next] frames in
            guard let self, let next, self.link === next else { return }
            var changed = false, rebuild = false
            for frame in frames {
                if frame.streamID == self.following {
                    changed = true
                    if case .item(let value) = frame.kind {
                        let type = value["type"].string
                        if type == "snapshot" || (type == "event" && value["event"]["seq"].int <= (self.transcript.events.last?.id ?? -1)) {
                            rebuild = true
                        }
                    }
                }
                self.receive(frame, on: next)
            }
            if rebuild { self.rebuildTurns() }
            else if changed { self.renderedHistory.apply(self.transcript) }
        }
        next.onClose = { [weak self, weak next] in
            guard let self, let next, self.link === next else { return }
            if next.phase == .unpaired {
                self.preview.purge("dsh:" + d.id)
                self.resumeBaseline = nil; self.transcript = .init(); self.renderedHistory.reset()
                self.directory = .init(); self.listLoaded = false
            }
            self.isOnline = false; self.canWrite = false; self.canUseTerminal = false; self.hasSnapshot = false
            self.endpoint = nil; self.clientID = ""; self.following = nil; self.directory.clearPending()
            self.notice = next.lastError ?? "连接已断开，正在重连。"
            for stream in self.streams.values { stream.finish(throwing: LinkError.unreachable) }
            self.streams.removeAll()
        }
        next.onDesktopUpdate = { [weak self] updated in
            do { try self?.save(updated) } catch { self?.storageError = error.localizedDescription }
        }
        next.start()
    }
    private func updateMetadata(_ d: PairedDesktop, link source: LinkSession, at ep: DSHCore.Endpoint) async {
        let client = LinkClient(transport: source.transport, base: ep.baseURL, token: d.token)
        do {
            let sync = try await client.sync()
            guard link === source, endpoint == ep else { return }
            if isOnline { canWrite = sync.actions ?? source.canWrite; canUseTerminal = sync.terminal ?? source.canUseTerminal }
            guard familyOwners[d.id] == nil, let cloud = try await client.familyCloud(for: d.id), link === source else { return }
            guard !devices.contains(where: { $0.id == cloud.id && (familyOwners[cloud.id] != d.id || $0.fingerprint != cloud.fingerprint) }) else { throw LinkError.wrongDesktop }
            let owners = familyOwners.merging([cloud.id: d.id]) { _, new in new }
            try SecureStore.write("families", try JSONEncoder().encode(owners)); familyOwners = owners; try save(cloud)
        } catch { if link === source { problem = error.localizedDescription } }
    }
    func owner(_ device: PairedDesktop) -> String { familyOwners[device.id] ?? device.id }

    private func receive(_ frame: MuxFrame, on source: LinkSession) {
        if let stream = streams[frame.streamID] {
            switch frame.kind {
            case .item(let value): stream.yield(value)
            case .end: streams.removeValue(forKey: frame.streamID); stream.finish()
            case .error(_, let message): streams.removeValue(forKey: frame.streamID); stream.finish(throwing: ClientError.message(message))
            }; return
        }
        guard case .item(let value) = frame.kind else {
            if frame.streamID == following { followError = "会话流已结束，请重新同步。"; hasSnapshot = false }
            else if ["events", "control", "workspaces"].contains(frame.streamID) { source.restart() }; return
        }
        switch frame.streamID {
        case "events":
            if value["type"].string == "ready" {
                clientID = value["clientId"].string; source.markOnline(); isOnline = true
                canWrite = source.canWrite; canUseTerminal = source.canUseTerminal; notice = nil; followSelection(resuming: true)
            }
            if directory.receiveEvent(value) { Task { do { try await refreshList() } catch { if link === source { notice = error.localizedDescription } } } }
        case "control": directory.receiveControl(value)
        case "workspaces": directory.receiveWorkspace(value)
        default:
            guard frame.streamID == following else { return }
            transcript.receive(value)
            if value["type"].string == "snapshot" {
                hasSnapshot = true; followError = nil
                if let baseline = resumeBaseline, let session = selection {
                    resumeBaseline = nil
                    let stream = frame.streamID
                    Task { await restorePrefix(baseline, session: session, stream: stream) }
                }
            }
            if let fault = transcript.fault { followError = fault; hasSnapshot = false }
        }
    }

    // The host exposes a bounded follow tail and cursor-addressed history pages. Prove
    // overlap at a stable event before joining histories (a host can rewind its journal).
    private func restorePrefix(_ baseline: Transcript, session: String, stream: String) async {
        guard following == stream, let anchor = baseline.events.last else { return }
        let through = transcript.cursor
        guard through >= anchor.id else { followSelection(); return }
        history = .loading
        var page = transcript.events, missing: [TimelineEvent] = []
        do {
            while page.first.map({ $0.id > anchor.id }) == true {
                guard let before = page.first?.id else { break }
                let result = try await read("session/page", args: ActionPayload.request([
                    "address": address(session), "throughSeq": .number(Double(through)),
                    "beforeSeq": .number(Double(before)), "maxMessages": .number(40)]))
                guard following == stream else { return }
                page = result["records"].array.filter { $0["type"].string == "event" }.map { TimelineEvent($0["event"]) }
                guard page.allSatisfy({ $0.id < before }) else { followSelection(); return }
                missing += page
            }
            guard page.contains(anchor), following == stream else { if following == stream { followSelection() }; return }
            let records = (baseline.events + missing.filter { $0.id > anchor.id }).map { JSON.object(["type": .string("event"), "event": $0.raw]) }
            transcript.merge(records); transcript.hasMore = baseline.hasMore; rebuildTurns(); history = .idle
        } catch { if following == stream { history = .failed(error.localizedDescription) } }
    }

    private func followSelection(resuming: Bool = false) {
        let old = following; following = nil
        resumeBaseline = resuming && !transcript.events.isEmpty ? transcript : nil
        if resumeBaseline == nil { transcript = .init(); renderedHistory.reset() }
        let tail = resumeBaseline == nil ? 100 : 1
        hasSnapshot = false; followError = nil; history = .idle
        directory.markViewed(selection)
        guard let link, isOnline else { return }
        let session = selection, id = UUID().uuidString
        if session != nil { following = id }
        Task {
            if let old { await link.cancel(old) }
            guard let session, self.link === link, following == id else { return }
            do { try await link.open(id, endpoint: "session/follow", args: ActionPayload.request(["address": address(session), "assistantStream": .bool(true), "maxMessages": .number(Double(tail))])) }
            catch { if following == id { followError = error.localizedDescription } }
        }
    }
    func retryConversation() { followSelection() }
    private func address(_ session: String) -> JSON { .object(["kind": .string("session"), "sessionId": .string(session)]) }
    func loadEarlier() async {
        guard let session = selection, let id = following, transcript.hasMore else { return }
        if case .loading = history { return }; history = .loading
        do {
            let page = try await read("session/page", args: ActionPayload.request(["address": address(session), "throughSeq": .number(Double(transcript.cursor)), "beforeSeq": .number(Double(transcript.events.first?.id ?? transcript.cursor)), "maxMessages": .number(100)]))
            guard following == id else { return }; transcript.merge(page["records"].array); transcript.hasMore = page["hasMore"].bool; rebuildTurns(); history = .idle
        } catch { if following == id { history = .failed(error.localizedDescription) } }
    }
    func read(_ method: String, args: JSON) async throws -> JSON {
        guard let link, isOnline else { throw LinkError.unreachable }
        let value = try await link.rpc(method, args: args)
        guard self.link === link, isOnline else { throw CancellationError() }; return value
    }
    func action(_ method: String, args: JSON) async throws -> JSON {
        guard canWrite, !switching else { throw LinkError.actionsDisabled }; return try await read(method, args: args)
    }
    @discardableResult func mutate(_ method: String, fields: [String: JSON]) async throws -> JSON { try await action(method, args: ActionPayload.request(fields)) }
    func uploadFile(_ url: URL, sessionID: String) async throws -> String {
        guard canWrite, !switching, let link else { throw LinkError.actionsDisabled }; return try await link.uploadFile(url, sessionID: sessionID)
    }
    func modelCatalog() async throws -> [DSHCore.ModelOption] { try await DSHCore.ModelOption.catalog(read("session/modelCatalog", args: .object([:]))) }
    func refreshList() async throws {
        let ticket = UUID(); refreshID = ticket
        let result = try await read("session/list", args: ActionPayload.request([:]))
        guard refreshID == ticket else { return }; directory.receiveList(result); listLoaded = true
        preview.update { [self] in
            directory.visible.prefix(OmniSnapshotCache.rowLimit).map { OmniPreviewRow(.session, id: $0.id, active: status(of: $0.id).isLive) }
        }
    }
    func createSession(in workspace: String?) async throws {
        let result = try await mutate("session/create", fields: workspace.map { ["workspaceId": .string($0)] } ?? [:])
        guard !result["sessionId"].string.isEmpty else { throw LinkError.badResponse }; selection = result["sessionId"].string; try await refreshList()
    }
    func filteredGroups(_ query: String) -> [WorkspaceGroup] {
        guard !query.isEmpty else { return directory.groups }
        return directory.groups.compactMap { group in var group = group; group.sessions = group.sessions.filter { $0.title.localizedStandardContains(query) }; return group.sessions.isEmpty ? nil : group }
    }
    func status(of id: String) -> SessionStatus { directory.status(of: id) }
    func pending(for id: String) -> [PendingInteraction] { directory.pending(for: id) }
    func resolve(_ item: PendingInteraction, with value: JSON) async throws {
        guard pending(for: item.sessionId).contains(item) else { throw LinkError.badResponse }
        if let call = item.continuedCallID {
            _ = try await mutate("userQuestions/answer", fields: ["sessionId": .string(item.sessionId), "callId": .string(call), "answers": value["answers"]])
        } else {
            _ = try await action("$events/result", args: ActionPayload.eventResult(clientID: clientID, eventID: item.id, value: value))
            directory.removePending(item.id)
        }
    }
    func tool(_ id: String) -> ToolRow? {
        for turn in turns { for case .group(let group) in turn.elements { for case .tool(let tool) in group.items where tool.id == id { return tool } } }; return nil
    }
    func observe(_ method: String, args: JSON, streamID id: String = UUID().uuidString) -> AsyncThrowingStream<JSON, Error> {
        let (stream, continuation) = AsyncThrowingStream<JSON, Error>.makeStream()
        guard let link, isOnline else { continuation.finish(throwing: LinkError.unreachable); return stream }
        streams[id] = continuation
        continuation.onTermination = { [weak self, weak link] _ in Task { @MainActor in
            self?.streams.removeValue(forKey: id); await link?.cancel(id)
        } }
        Task { do { try await link.open(id, endpoint: method, args: args) } catch { continuation.finish(throwing: error) } }; return stream
    }
    func sendTerminal(_ id: String, _ value: JSON) async throws {
        guard canUseTerminal, !switching, streams[id] != nil, let link else { throw LinkError.actionsDisabled }
        try await link.send(.object(["type": .string("item"), "streamId": .string(id), "value": value]))
    }
}

/// Only conversation readers observe frame-rate updates to the turn projection.
@Observable @MainActor final class DSHRenderedHistory {
    private(set) var turns: [Turn] = []
    @ObservationIgnored private var builder = ConversationProjection()
    func reset() { builder = ConversationProjection(); turns = [] }
    func rebuild(_ transcript: Transcript) { reset(); apply(transcript) }
    func apply(_ transcript: Transcript) { builder.update(transcript, output: &turns) }
}
