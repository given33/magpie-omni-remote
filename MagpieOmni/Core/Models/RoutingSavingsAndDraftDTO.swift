import Foundation

// MARK: - 路由组节省汇总与明细分账（GET /api/groups/saved & /api/groups/saved/proof）

struct RoutingSavedDTO: Codable, Sendable, Hashable {
    var period: String
    var cost: Double
    var alone: Double
    var calls: Int
    var unpriced: Int?
    var groups: [GroupSavedItemDTO]
    var days: [DaySavedDTO]

    var saved: Double { max(0, alone - cost) }

    var savingsRatio: Double {
        guard alone > 0 else { return 0 }
        return max(0, min(1, saved / alone))
    }

    init(
        period: String = "30d",
        cost: Double = 0,
        alone: Double = 0,
        calls: Int = 0,
        unpriced: Int? = nil,
        groups: [GroupSavedItemDTO] = [],
        days: [DaySavedDTO] = []
    ) {
        self.period = period
        self.cost = cost
        self.alone = alone
        self.calls = calls
        self.unpriced = unpriced
        self.groups = groups
        self.days = days
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.period = (try? c.decode(String.self, forKey: .period)) ?? "30d"
        self.cost = (try? c.decode(Double.self, forKey: .cost)) ?? 0
        self.alone = (try? c.decode(Double.self, forKey: .alone)) ?? 0
        self.calls = (try? c.decode(Int.self, forKey: .calls)) ?? 0
        self.unpriced = try? c.decodeIfPresent(Int.self, forKey: .unpriced)
        self.groups = (try? c.decode([GroupSavedItemDTO].self, forKey: .groups)) ?? []
        self.days = (try? c.decode([DaySavedDTO].self, forKey: .days)) ?? []
    }
}

struct GroupSavedItemDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var cost: Double
    var alone: Double
    var member: String
    var calls: Int
    var unpriced: Int?
    /// 对应 `days` 顺序，每日 `[cost, alone]`。
    var daily: [[Double]]?

    var saved: Double { max(0, alone - cost) }
    var displayName: String { name.isEmpty ? id : name }
}

struct DaySavedDTO: Codable, Sendable, Identifiable, Hashable {
    var day: String
    var cost: Double
    var alone: Double

    var id: String { day }
    var saved: Double { max(0, alone - cost) }
}

struct SavedProofDTO: Codable, Sendable, Hashable {
    var id: String
    var name: String
    var period: String
    var cost: Double
    var alone: Double
    var member: String
    var calls: Int
    var unpriced: Int?
    var memberName: String?
    var memberProvider: String?
    var price: ProofPriceDTO?
    var members: [ProofMemberDTO]
    var recent: [ProofCallDTO]

    var saved: Double { max(0, alone - cost) }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(String.self, forKey: .id)) ?? ""
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.period = (try? c.decode(String.self, forKey: .period)) ?? "30d"
        self.cost = (try? c.decode(Double.self, forKey: .cost)) ?? 0
        self.alone = (try? c.decode(Double.self, forKey: .alone)) ?? 0
        self.member = (try? c.decode(String.self, forKey: .member)) ?? ""
        self.calls = (try? c.decode(Int.self, forKey: .calls)) ?? 0
        self.unpriced = try? c.decodeIfPresent(Int.self, forKey: .unpriced)
        self.memberName = try? c.decodeIfPresent(String.self, forKey: .memberName)
        self.memberProvider = try? c.decodeIfPresent(String.self, forKey: .memberProvider)
        self.price = try? c.decodeIfPresent(ProofPriceDTO.self, forKey: .price)
        self.members = (try? c.decode([ProofMemberDTO].self, forKey: .members)) ?? []
        self.recent = (try? c.decode([ProofCallDTO].self, forKey: .recent)) ?? []
    }
}

struct ProofPriceDTO: Codable, Sendable, Hashable {
    var input: Double
    var output: Double
    var cacheRead: Double
    var cacheWrite: Double

    enum CodingKeys: String, CodingKey {
        case input, output
        case cacheRead = "cache_read"
        case cacheWrite = "cache_write"
    }
}

struct ProofMemberDTO: Codable, Sendable, Identifiable, Hashable {
    var member: String
    var name: String?
    var provider: String?
    var calls: Int
    var unpriced: Int?
    var inputTokens: Int
    var outputTokens: Int
    var cacheRead: Int
    var cacheWrite: Int
    var cost: Double
    var alone: Double
    var price: ProofPriceDTO?

    var id: String { member }
    var saved: Double { max(0, alone - cost) }
    var displayName: String { (name?.isEmpty == false ? name! : member) }

    enum CodingKeys: String, CodingKey {
        case member, name, provider, calls, unpriced
        case inputTokens = "in"
        case outputTokens = "out"
        case cacheRead = "cache_read"
        case cacheWrite = "cache_write"
        case cost, alone, price
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.member = (try? c.decode(String.self, forKey: .member)) ?? ""
        self.name = try? c.decodeIfPresent(String.self, forKey: .name)
        self.provider = try? c.decodeIfPresent(String.self, forKey: .provider)
        self.calls = (try? c.decode(Int.self, forKey: .calls)) ?? 0
        self.unpriced = try? c.decodeIfPresent(Int.self, forKey: .unpriced)
        self.inputTokens = (try? c.decode(Int.self, forKey: .inputTokens)) ?? 0
        self.outputTokens = (try? c.decode(Int.self, forKey: .outputTokens)) ?? 0
        self.cacheRead = (try? c.decode(Int.self, forKey: .cacheRead)) ?? 0
        self.cacheWrite = (try? c.decode(Int.self, forKey: .cacheWrite)) ?? 0
        self.cost = (try? c.decode(Double.self, forKey: .cost)) ?? 0
        self.alone = (try? c.decode(Double.self, forKey: .alone)) ?? 0
        self.price = try? c.decodeIfPresent(ProofPriceDTO.self, forKey: .price)
    }
}

struct ProofCallDTO: Codable, Sendable, Identifiable, Hashable {
    var time: String?
    var agent: String?
    var member: String?
    var name: String?
    var inputTokens: Int?
    var outputTokens: Int?
    var cost: Double?
    var alone: Double?

    var id: String { "\(time ?? "")|\(member ?? "")|\(inputTokens ?? 0)|\(outputTokens ?? 0)" }
    var saved: Double { max(0, (alone ?? 0) - (cost ?? 0)) }

    enum CodingKeys: String, CodingKey {
        case time, agent, member, name
        case inputTokens = "in"
        case outputTokens = "out"
        case cost, alone
    }
}

// MARK: - 路由组 14 天 Token 用量图表（GET /api/usage/groups）

struct GroupTokensResponseDTO: Codable, Sendable, Hashable {
    var days: [String]
    var groups: [String: [Int64]]

    init(days: [String] = [], groups: [String: [Int64]] = [:]) {
        self.days = days
        self.groups = groups
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.days = (try? c.decode([String].self, forKey: .days)) ?? []
        self.groups = (try? c.decode([String: [Int64]].self, forKey: .groups)) ?? [:]
    }

    func last7DaysTotal(for groupID: String) -> Int64 {
        guard let series = groups[groupID], !series.isEmpty else { return 0 }
        return series.suffix(7).reduce(0, +)
    }
}

// MARK: - 智能创建 / 智能编辑路由组（POST/GET /api/groups/draft）

struct GroupDraftRequest: Encodable, Sendable {
    var prompt: String
    var lang: String?
    var current: GroupSaveRequest?
    var job: String?
}

struct GroupDraftReplyDTO: Decodable, Sendable {
    var group: GroupDTO?
    var note: String?
    var roles: [String: String]?
    var unmet: [String]?
    var model: String?
    var picked: String?
    var auto: String?
    var missing: Bool?
}

struct GroupDraftStepDTO: Decodable, Sendable {
    var model: String?
    var tryCount: Int?

    enum CodingKeys: String, CodingKey {
        case model
        case tryCount = "try"
    }
}

// MARK: - 路由组近 7 日历史请求回放（POST /api/groups/replay）

struct GroupReplayRequest: Encodable, Sendable {
    var group: GroupSaveRequest
    var of: String?
}

struct GroupReplayResultDTO: Codable, Sendable, Hashable {
    var requests: Int
    var scope: String?
    var members: [GroupReplayCountDTO]
    var fallback: Int?
    var fallbackTo: String?
    var routing: String?
    var unsure: Int?
    var paused: Int?
    var rows: [GroupReplayRowDTO]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.requests = (try? c.decode(Int.self, forKey: .requests)) ?? 0
        self.scope = try? c.decodeIfPresent(String.self, forKey: .scope)
        self.members = (try? c.decode([GroupReplayCountDTO].self, forKey: .members)) ?? []
        self.fallback = try? c.decodeIfPresent(Int.self, forKey: .fallback)
        self.fallbackTo = try? c.decodeIfPresent(String.self, forKey: .fallbackTo)
        self.routing = try? c.decodeIfPresent(String.self, forKey: .routing)
        self.unsure = try? c.decodeIfPresent(Int.self, forKey: .unsure)
        self.paused = try? c.decodeIfPresent(Int.self, forKey: .paused)
        self.rows = (try? c.decode([GroupReplayRowDTO].self, forKey: .rows)) ?? []
    }
}

struct GroupReplayCountDTO: Codable, Sendable, Identifiable, Hashable {
    var member: String
    var n: Int
    var id: String { member }
}

struct GroupReplayRowDTO: Codable, Sendable, Identifiable, Hashable {
    var time: String?
    var agent: String?
    var tokens: Int?
    var images: Bool?
    var effort: String?
    var compact: Bool?
    var sub: Bool?
    var rule: Int?
    var use: String?
    var named: String?
    var held: Bool?
    var grown: Bool?
    var small: [String]?
    var unsure: String?
    var intents: [String]?
    var by: String?
    var said: Bool?
    var paused: Bool?

    var id: String { "\(time ?? "")|\(agent ?? "")|\(tokens ?? 0)|\(use ?? "")|\(rule ?? 0)" }
}

// MARK: - 路由组版本历史与回滚（POST /api/groups/history & /api/groups/restore）

struct GroupHistoryResponseDTO: Codable, Sendable {
    var versions: [GroupVersionDTO]

    init(versions: [GroupVersionDTO] = []) {
        self.versions = versions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.versions = (try? c.decode([GroupVersionDTO].self, forKey: .versions)) ?? []
    }
}

struct GroupVersionDTO: Codable, Sendable, Identifiable, Hashable {
    var v: Int
    var at: String?
    var kind: String
    var from: Int?
    var group: GroupDTO

    var id: Int { v }

    var kindLabel: String {
        switch kind {
        case "created": return String(localized: "新建")
        case "changed": return String(localized: "修改")
        case "renamed": return String(localized: "重命名")
        case "restored": return from.map { String(localized: "回滚自 v\($0)") } ?? String(localized: "已回滚")
        case "before": return String(localized: "初始快照")
        case "removed": return String(localized: "已删除")
        default: return kind
        }
    }
}
