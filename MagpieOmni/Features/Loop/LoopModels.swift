import Foundation

enum LoopNodeRole: String, CaseIterable, Codable, Sendable, Identifiable {
    case primary, mirror
    var id: Self { self }
    var node: String { self == .primary ? "aliyun-primary" : "hk-mirror" }
    var title: String { self == .primary ? "阿里云主控" : "HK 镜像" }
}

struct LoopEndpointConfig: Codable, Sendable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let role: LoopNodeRole
    let url: URL
}

enum LoopTier: String, CaseIterable, Codable, Sendable, Identifiable {
    case orchestration, hard, medium, fast
    var id: Self { self }
}

struct LoopRoute: Codable, Sendable {
    let provider, host, model, reasoningEffort, magpieRouteGroup, failoverGroup: String
    var calls, completed, totalMs: Int
    var averageMs: Double?
    var lastRouteGroup: String?
    var status: String
}

struct LoopDecision: Codable, Sendable, Identifiable {
    let id: Int
    let at, callId, role, taskType, host, executionHost: String
    let pr, project, head: String?
    let tier: LoopTier
    let provider, model, reasoningEffort, magpieRouteGroup, failoverGroup, status: String
    let durationMs: Int?
    let reason: String?
}

struct LoopMemory: Codable, Sendable {
    let project, repository, oldSha, newSha, conflictPreflight: String
    let trackingBranch, branch, label, titlePrefix, release: String?
    let commits, modules, services: [String]
    let requiresCloudDeploy: Bool
    let forkHealth: ForkHealth?

    struct ForkHealth: Codable, Sendable {
        let officialRelease, officialSha, forkVsRelease, candidateSha, candidateStatus: String?
        let pr: Int?
    }
}

struct LoopHarmCheck: Codable, Sendable {
    let status: String
    let reviewedHeadSha, reason: String?
    let findings: [Finding]?
    struct Finding: Codable, Sendable {
        let rule: String
        let path: String?
        let diffLine: Int?
    }
}

struct LoopEvidence: Codable, Sendable {
    let reviewedHeadSha, reviewedBaseSha, harmCheck: String
    let ran, counterexamples, notRun: [String]
    let commentId: Int
    let routes: [Verdict]
    let final: Verdict

    struct Verdict: Codable, Sendable {
        let provider, host, model, reasoningEffort, magpieRouteGroup, failoverGroup: String
        let tier: LoopTier
        let approved: Bool
        let role, summary: String?
        let summaries: [String]?
    }
}

struct LoopStep: Codable, Sendable, Identifiable {
    let id: Int
    let at, status: String
    let reason, diagnostic, head, replacement: String?
}

// A decision may introduce a PR before discovery supplies its metadata.
struct LoopTokenUsage: Codable, Sendable, Equatable {
    let inputTokens, outputTokens, totalTokens: Int
}

struct LoopPR: Codable, Sendable {
    var tokenUsage: LoopTokenUsage?
    var tokenBudget: Int?
    var key, project, repo, branch, head, base, status: String?
    var fork, repairScope: Bool?
    var number: Int?
    var memory: LoopMemory?
    var difficultyTier: LoopTier?
    var harmCheck: LoopHarmCheck? = .init(status: "unknown", reviewedHeadSha: nil, reason: nil, findings: nil)
    var evidenceSummary: LoopEvidence?
    var worktreeStatus: String? = "unknown"
    var conflictPreflight, ci, dispatched, reason, diagnostic: String?
    var repairs, errors, deployAttempts: Int?
    var retryAfter: Double?
    var undo: [[String]]?
    var parent, repairHead, mergeSha, replacement, mergedAt, deployedAt: String?
    var steps: [LoopStep]?
    var orchestrationSteps: [LoopDecision]? = []

    var isBlocked: Bool { status == "budget-paused" || status == "harm-blocked" || status == "circuit-open" }
    var isMerged: Bool { mergeSha != nil }
    var isReviewing: Bool {
        !isBlocked && !isMerged && status != "superseded" &&
        (status == "preflight" || status == "needs-orchestration" || status == "merging" || orchestrationSteps?.last?.status == "started")
    }
    var isPending: Bool { !isMerged && status != "superseded" && status != "complete" }
}

struct LoopReview: Codable, Sendable, Identifiable {
    let id: Int
    let at, type, key: String
    let data: Payload
    struct Payload: Codable, Sendable {
        let role, action, step: String
        let head, provider, host, model, reasoningEffort, reason, summary: String?
        let tier: LoopTier?
        let approved: Bool?
        let findings: [String: String]?
    }
}

struct LoopDeployment: Codable, Sendable {
    let node, service, revision, status: String
    var pr, at: String?
}
struct LoopLesson: Codable, Sendable {
    let days: [String]
    let detail: String
    let promote: Bool
    var promotionCandidate: LoopPromotion?
}
struct LoopPromotion: Codable, Sendable {
    let rootCause, firstQualifiedOn, target, rule: String
    let dates: [String]
}
struct LoopDigest: Codable, Sendable {
    let status, summary: String
    let retrospectiveDraft: String?
}

enum LoopWorkflowKind: String, Codable, CaseIterable, Sendable {
    case general_task, upstream_pr, incident_repair, scheduled_goal
    var title: String {
        switch self {
        case .general_task: "研发任务"
        case .upstream_pr: "上游 PR"
        case .incident_repair: "故障修复"
        case .scheduled_goal: "计划目标"
        }
    }
}

struct LoopSubTask: Codable, Identifiable, Sendable {
    var tokenUsage: LoopTokenUsage?
    var tokenBudget: Int?
    var delegateEngine: String?
    let id, title, description, assignedHost, assignedModel, magpieRouteGroup, status: String
    let dependsOn, acceptanceCriteria, evidence: [String]
    let difficultyTier: LoopTier
    let attempts: Int
}

struct LoopWorkflow: Codable, Identifiable, Sendable {
    var tokenUsage: LoopTokenUsage?
    var tokenBudget: Int?
    let id, title, goal: String
    var status: String
    let targetRepo, createdAt: String
    let kind: LoopWorkflowKind
    var subTasks: [LoopSubTask]
    let summary: String?
    var layers: [[LoopSubTask]] {
        var remaining = subTasks, done = Set<String>(), layers: [[LoopSubTask]] = []
        while !remaining.isEmpty {
            let layer = remaining.filter { Set($0.dependsOn).isSubset(of: done) }
            guard !layer.isEmpty else { break }
            done.formUnion(layer.map(\.id))
            remaining.removeAll { done.contains($0.id) }
            layers.append(layer)
        }
        return layers
    }
}

struct LoopMemberHealth: Codable, Sendable {
    let status: String
    let cooldownUntil: Double
    let latencyMs: Int?
    let failures: Int
}
struct LoopAutoGroup: Codable, Sendable {
    let activeMember: String?
    let tier: LoopTier
    let status: String
    let members: [String: LoopMemberHealth]
}
struct LoopRouteSwitch: Codable, Identifiable, Sendable {
    var displayReason: String { reason == "proactive_quota_watermark" ? "主动配额水位切换" : reason }
    let id: Int
    let at, groupId, reason: String
    let oldMember, newMember: String?
}
struct LoopAutoRouting: Codable, Sendable {
    var groups: [String: LoopAutoGroup] = [:]
    var switches: [LoopRouteSwitch] = []
}

struct LoopSnapshotDTO: Codable, Sendable {
    let schemaVersion: Int
    var eventId: Int
    var updatedAt: String?
    var nextIpaAt: String
    var upstreams: [String: LoopMemory]
    var routing: [String: LoopRoute]
    var decisions: [LoopDecision]
    var prs: [String: LoopPR]
    var reviews: [LoopReview]
    var deployments: [String: [String: LoopDeployment]]
    var lessons: [String: LoopLesson]
    var promotionCandidates: [String: LoopPromotion]
    var digests: [String: LoopDigest]
    var workflows: [String: LoopWorkflow]?
    var magpieAutoRouting: LoopAutoRouting?

    static let projects = ["t3code", "magpie", "dsh", "magpie-remote"]

    static func decode(_ data: Data) throws -> Self {
        var value = try JSONDecoder().decode(Self.self, from: data)
        guard value.schemaVersion == 2, value.eventId >= 0,
              LoopTier.allCases.allSatisfy({ value.routing[$0.rawValue] != nil }),
              value.routing.values.allSatisfy({ $0.calls >= 0 && $0.completed >= 0 && $0.totalMs >= 0 }),
              LoopClock.date(value.nextIpaAt) != nil else { throw LoopAPIError.invalidState }
        value.decisions = Array(value.decisions.suffix(200))
        value.reviews = Array(value.reviews.suffix(200))
        return value
    }
}

enum LoopClock {
    static func date(_ value: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value)) ??
        (try? Date.ISO8601FormatStyle().parse(value))
    }

    static func nextIPA(after date: Date) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.nextDate(after: date, matching: DateComponents(hour: 2, minute: 15, second: 0, weekday: 1),
                                 matchingPolicy: .nextTime)?.ISO8601Format()
    }
}

struct LoopSSEEvent: Sendable, Equatable {
    let id: Int
    let event, data: String
}

// Parse bytes instead of AsyncBytes.lines: blank lines dispatch frames and CRLF is a single delimiter.
struct LoopSSEParser {
    private var line = Data()
    private var afterCR = false
    private var id: Int?
    private var name = ""
    private var payload: [String] = []
    private var size = 0

    mutating func consume(_ byte: UInt8) throws -> LoopSSEEvent? {
        if afterCR && byte == 10 { afterCR = false; return nil }
        afterCR = byte == 13
        if byte != 10 && byte != 13 {
            size += 1
            guard size <= 2 * 1024 * 1024 else { throw LoopAPIError.invalidState }
            line.append(byte)
            return nil
        }
        guard let text = String(data: line, encoding: .utf8) else { throw LoopAPIError.invalidState }
        line.removeAll(keepingCapacity: true)
        if text.isEmpty {
            defer { id = nil; name = ""; payload.removeAll(keepingCapacity: true); size = 0 }
            guard !payload.isEmpty else { return nil }
            guard let id, !name.isEmpty else { throw LoopAPIError.invalidState }
            return LoopSSEEvent(id: id, event: name, data: payload.joined(separator: "\n"))
        }
        guard !text.hasPrefix(":") else { return nil }
        let fields = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        var value = fields.count == 2 ? fields[1] : Substring()
        if value.first == " " { value = value.dropFirst() }
        switch fields[0] {
        case "id": id = Int(value)
        case "event": name = String(value)
        case "data": payload.append(String(value))
        default: break
        }
        return nil
    }
}
