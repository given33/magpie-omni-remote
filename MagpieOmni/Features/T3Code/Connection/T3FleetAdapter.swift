import CryptoKit
import Foundation
import T3MobileCore

extension T3DomainStore {
    static func fleetID(_ identifier: String) -> UUID {
        let b = Array(SHA256.hash(data: Data(("t3:" + identifier).utf8)))
        return UUID(uuid: (b[0],b[1],b[2],b[3],b[4],b[5],b[6],b[7],b[8],b[9],b[10],b[11],b[12],b[13],b[14],b[15]))
    }
    var activeID: UUID? { activeHostID.map(Self.fleetID) }
    var fleetNodes: [FleetNode] {
        nodes.map { node in
            let family = node.family?.familyId ?? (anchor?.family?.peer.id == node.host.id ? anchor?.family?.familyId : nil)
            return FleetNode(id: Self.fleetID(node.host.id), name: node.host.name, role: node.host.role == .local ? .desktop : .cloud,
                             service: .t3code, endpoints: node.hosts.compactMap { try? T3MobileCore.Endpoint($0).origin },
                             familyID: family.map(Self.fleetID), pinnedFingerprint: node.fingerprint)
        }
    }
}
struct T3FleetAdapter: OmniServiceAdapter {
    let domain = OmniDomain.t3code
    let store: T3DomainStore
    var automatic = false
    @MainActor func probe(_ node: FleetNode) async -> ProbeResult {
        guard node.service == domain, let target = store.nodes.first(where: { T3DomainStore.fleetID($0.host.id) == node.id }) else { return .init(health: .degraded) }
        return await store.refresh(target)
    }
    @MainActor func activate(_ node: FleetNode) async -> Bool {
        guard node.service == domain, let target = store.nodes.first(where: { T3DomainStore.fleetID($0.host.id) == node.id }) else { return false }
        return await store.activate(target, automatic: automatic)
    }
}
