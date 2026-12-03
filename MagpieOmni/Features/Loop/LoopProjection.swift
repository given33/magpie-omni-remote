import Foundation

extension LoopSnapshotDTO {
    /// Mirror store.py/apply. Publish the cursor only after a complete, contiguous event.
    @discardableResult
    mutating func apply(_ frame: LoopSSEEvent) throws -> LoopDeployment? {
        struct Header: Decodable { let id: Int; let at, type, key: String }
        let raw = Data(frame.data.utf8)
        let header = try JSONDecoder().decode(Header.self, from: raw)
        guard header.id == frame.id, header.type == frame.event else { throw LoopAPIError.invalidState }
        if frame.id <= eventId { return nil }
        guard frame.id - 1 == eventId, let time = LoopClock.date(header.at),
              let object = try JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let payload = object["data"] as? [String: Any] else { throw LoopAPIError.invalidState }
        func decode<T: Decodable>(_ object: [String: Any]) throws -> T {
            try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let key = header.key
        let stamped = payload.merging(["id": frame.id, "at": header.at]) { _, new in new }
        var publishedDeployment: LoopDeployment?
        switch frame.event {
        case "pr":
            var previous = prs[key] ?? LoopPR()
            let steps = previous.steps ?? [], decisions = previous.orchestrationSteps ?? []
            previous.steps = nil
            previous.orchestrationSteps = nil
            // Absent fields survive; a present JSON null clears stale evidence after a head change.
            let encoded = try JSONEncoder().encode(previous)
            guard let old = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { throw LoopAPIError.invalidState }
            var next: LoopPR = try decode(old.merging(payload) { _, patch in patch })
            next.steps = steps
            next.orchestrationSteps = decisions
            if payload["status"] != nil {
                let step: LoopStep = try decode(stamped)
                next.steps = Array((steps + [step]).suffix(100))
            }
            prs[key] = next
        case "token_usage":
            struct Charge: Decodable {
                let domain: String, tokenBudget: Int, tokenUsage: LoopTokenUsage
                let status, subTaskId: String?
                let subTaskUsage: LoopTokenUsage?
            }
            let charge: Charge = try decode(payload)
            if charge.domain == "prs" {
                var row = prs[key] ?? LoopPR()
                row.tokenUsage = charge.tokenUsage; row.tokenBudget = charge.tokenBudget
                if let status = charge.status { row.status = status }
                prs[key] = row
            } else if charge.domain == "workflows", var row = workflows?[key] {
                row.tokenUsage = charge.tokenUsage; row.tokenBudget = charge.tokenBudget
                if let status = charge.status { row.status = status }
                if let index = row.subTasks.firstIndex(where: { $0.id == charge.subTaskId }) {
                    row.subTasks[index].tokenUsage = charge.subTaskUsage
                    row.subTasks[index].tokenBudget = charge.tokenBudget
                }
                workflows?[key] = row
            } else { throw LoopAPIError.invalidState }
        case "workflow":
            let workflow: LoopWorkflow = try decode(payload)
            guard workflow.id == key else { throw LoopAPIError.invalidState }
            var rows = workflows ?? [:]
            rows[key] = workflow
            workflows = rows
        case "route_switch", "route_health":
            guard let object = payload["group"] as? [String: Any] else { throw LoopAPIError.invalidState }
            let group: LoopAutoGroup = try decode(object)
            var auto = magpieAutoRouting ?? LoopAutoRouting()
            if frame.event == "route_switch" {
                let change: LoopRouteSwitch = try decode(stamped.merging(["groupId": key]) { _, new in new })
                auto.switches = Array((auto.switches + [change]).suffix(100))
            }
            auto.groups[key] = group
            magpieAutoRouting = auto
        case "decision":
            let decision: LoopDecision = try decode(stamped)
            let tier = decision.tier.rawValue
            guard var stats = routing[tier] else { throw LoopAPIError.invalidState }
            if decision.status == "started" {
                guard stats.calls < Int.max else { throw LoopAPIError.invalidState }
                stats.calls += 1
                if decision.host == "magpie" { stats.lastRouteGroup = decision.magpieRouteGroup }
            } else {
                guard let ms = decision.durationMs, ms >= 0, stats.completed < Int.max, stats.totalMs <= Int.max - ms else { throw LoopAPIError.invalidState }
                stats.completed += 1
                stats.totalMs += ms
                stats.averageMs = (Double(stats.totalMs) * 100 / Double(stats.completed)).rounded(.toNearestOrEven) / 100
            }
            stats.status = decision.status
            routing[tier] = stats
            decisions = Array((decisions + [decision]).suffix(200))
            if decision.pr != nil {
                var pr = prs[key] ?? LoopPR()
                pr.orchestrationSteps = Array(((pr.orchestrationSteps ?? []) + [decision]).suffix(100))
                prs[key] = pr
            }
        case "review":
            let review = try JSONDecoder().decode(LoopReview.self, from: raw)
            reviews = Array((reviews + [review]).suffix(200))
        case "deploy":
            var deployment: LoopDeployment = try decode(payload)
            deployment.pr = key
            deployment.at = header.at
            deployments[deployment.node, default: [:]][deployment.service] = deployment
            publishedDeployment = deployment
        case "upstream": upstreams[key] = try decode(payload)
        case "lesson":
            var lesson: LoopLesson = try decode(payload)
            if lesson.promote {
                guard lesson.days.count >= 3 else { throw LoopAPIError.invalidState }
                let candidate = lesson.promotionCandidate ?? LoopPromotion(rootCause: key, firstQualifiedOn: lesson.days[2],
                    target: "docs/code-standards.md", rule: "Require a regression check for " + key + " before rollout.", dates: lesson.days)
                promotionCandidates[key] = candidate
                lesson.promotionCandidate = candidate
            }
            lessons[key] = lesson
        case "digest": digests[key] = try decode(payload)
        default: throw LoopAPIError.invalidState
        }
        eventId = frame.id
        updatedAt = header.at
        if let previous = LoopClock.date(nextIpaAt), time >= previous, let next = LoopClock.nextIPA(after: time) { nextIpaAt = next }
        return publishedDeployment
    }
}
