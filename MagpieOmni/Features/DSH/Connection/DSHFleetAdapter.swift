import CryptoKit
import Foundation
import DSHCore

extension DSHDomainStore {
    static func fleetID(_ identifier: String) -> UUID {
        let b = Array(SHA256.hash(data: Data(("dsh:" + identifier).utf8)))
        return UUID(uuid: (b[0],b[1],b[2],b[3],b[4],b[5],b[6],b[7],b[8],b[9],b[10],b[11],b[12],b[13],b[14],b[15]))
    }
    var activeID: UUID? { desktop.map { Self.fleetID($0.id) } }
    var fleetNodes: [FleetNode] {
        devices.map { device in
            FleetNode(id: Self.fleetID(device.id), name: device.name,
                      role: familyOwners[device.id] == nil ? .desktop : .cloud, service: .dsh,
                      endpoints: device.candidates.map(\.baseURL), familyID: Self.fleetID(owner(device)), pinnedFingerprint: nil)
        }
    }
    func device(_ id: UUID) -> PairedDesktop? { devices.first { Self.fleetID($0.id) == id } }

    func activate(_ target: PairedDesktop, automatic auto: Bool) async -> Bool {
        if target.id == desktop?.id { return true }
        guard !switching else { return false }
        let source = desktop, session = selection
        let running = session.map { directory.status(of: $0).isLive } ?? false
        if auto && (!automatic || isOnline || session == nil) { return false }
        if let source, session != nil, owner(source) != owner(target) {
            problem = "请先返回工作区列表，再切换到其他设备。"; return false
        }
        switching = true; defer { switching = false }
        let lease = PinnedTransport.lease(target)
        defer { withExtendedLifetime(lease) {} }
        let transport = lease.value
        do {
            guard let route = await EndpointRace.first(target.candidates, desktopID: target.id, transport: transport) else { throw LinkError.unreachable }
            let destination = LinkClient(transport: transport, base: route.baseURL, token: target.token)
            _ = try await destination.checkSession(expectedDesktopID: target.id)
            func stillCurrent() throws {
                try Task.checkCancellation()
                guard desktop?.id == source?.id, selection == session, !auto || (automatic && !isOnline) else { throw CancellationError() }
            }
            try stillCurrent()
            if let session, let source {
                let role = owner(target) == target.id ? "desktop" : "cloud"
                let args: [String: JSON] = ["sessionId": .string(session)]
                func status(_ fields: [String: JSON]) async throws -> RelayStatus {
                    var request = fields; request["metadata"] = .string("failover-v1")
                    let value = try await destination.rpc("mobileRelay/status", args: .object(request))
                    let status = try JSONDecoder().decode(RelayStatus.self, from: value.encoded())
                    guard status.role == role, status.protocol == 1 else { throw LinkError.badResponse }; return status
                }
                let capability = try await status([:]); try stillCurrent()
                let claimKey = "claim." + Self.fleetID([source.id,target.id,session].joined(separator: "/")).uuidString
                if auto || !isOnline {
                    guard capability.supportsFailover(to: role), try await status(args).canFollow(session, role: role, running: running) else {
                        throw ClientError.message("对端尚未确认接管此会话。")
                    }
                } else if let link {
                    var command: String
                    let old = SecureStore.read(claimKey).flatMap { String(data: $0, encoding: .utf8) }
                    if let old { command = old }
                    else {
                        command = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
                        try SecureStore.write(claimKey, Data(command.utf8))
                    }
                    var fields = args; fields["command"] = .string(command)
                    try stillCurrent()
                    // A lost response may already have transferred ownership. Query
                    // the durable command on both peers before repeating any request.
                    let receipt = old == nil ? nil : try await status(fields)
                    let reply: JSON
                    if receipt?.state == "accepted" {
                        reply = .object(["state": .string("accepted")])
                    } else {
                        var previous = JSON.null
                        if old != nil { previous = try await link.rpc("mobileRelay/status", args: .object(fields)) }
                        if previous["command"] == .string(command) { reply = previous }
                        else {
                            try stillCurrent()
                            let request = fields.merging(["target": .string(role), "expectedRunning": .bool(running)]) { a, _ in a }
                            reply = try await link.rpc("mobileRelay/request", args: .object(request))
                        }
                    }
                    let step = RelayClaimStep.afterRequest(reply["state"].string)
                    if step == .rejected { throw ClientError.message("原设备尚未同意交接。") }
                    if step == .awaitReceipt {
                        if !reply["command"].string.isEmpty {
                            command = reply["command"].string; fields["command"] = .string(command)
                            try SecureStore.write(claimKey, Data(command.utf8))
                        }
                        let deadline = ContinuousClock.now.advanced(by: .seconds(90))
                        while true {
                            try stillCurrent()
                            let result = try await status(fields)
                            if result.state == "accepted" { break }
                            if result.state == "ready" {
                                let sourceState = try await link.rpc("mobileRelay/status", args: .object(fields))
                                if sourceState["state"].string == "finished" { break }
                                if sourceState["state"].string == "failed" { throw ClientError.message("原设备报告交接失败。") }
                            }
                            if result.state == "failed" { throw ClientError.message("目标设备报告接管失败。") }
                            guard ContinuousClock.now < deadline else { throw ClientError.message("等待接管确认超时。可再次查询同一次交接。") }
                            try await Task.sleep(for: .milliseconds(500))
                        }
                    }
                } else { throw LinkError.unreachable }
                // An idle status alone also matches a nonexistent session on older hosts.
                let list = try await destination.rpc("session/list", args: ActionPayload.request([:]))
                guard list["items"].array.contains(where: { $0["sessionId"].string == session }) else { throw ClientError.message("对端还未同步此会话。") }
                try stillCurrent(); try SecureStore.write(claimKey, nil)
            }
            try stillCurrent(); var chosen = target; chosen.preferred = route
            connect(chosen, session: session); return true
        } catch { if !(error is CancellationError) { problem = error.localizedDescription }; return false }
    }
}

struct DSHFleetAdapter: OmniServiceAdapter {
    let domain = OmniDomain.dsh
    let store: DSHDomainStore
    var automatic = false
    func probe(_ node: FleetNode) async -> ProbeResult {
        guard node.service == .dsh, let device = await store.device(node.id) else { return .init(health: .degraded) }
        let lease = PinnedTransport.lease(device); defer { withExtendedLifetime(lease) {} }
        let channel = lease.value
        let start = ContinuousClock.now
        let candidates = device.candidates
        let result = await EndpointRace.probe(candidates, desktopID: device.id, transport: channel)
        guard let endpoint = result.endpoint else { return .init(health: result.requiresAttention ? .degraded : .offline) }
        do {
            _ = try await LinkClient(transport: channel, base: endpoint.baseURL, token: device.token).checkSession(expectedDesktopID: device.id)
            let elapsed = start.duration(to: .now).components
            return .init(health: .online, latencyMs: Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000))
        } catch { return .init(health: .degraded) }
    }
    @MainActor func activate(_ node: FleetNode) async -> Bool {
        guard node.service == .dsh, let target = store.device(node.id) else { return false }
        return await store.activate(target, automatic: automatic)
    }
}
