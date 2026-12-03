import Foundation

/// magpie 历史会话记录
struct SessionDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var agent: String
    var name: String? = nil
    var icon: String? = nil
    var title: String? = nil
    var cwd: String? = nil
    var resume: String? = nil
    var cost: Double? = nil
    var input: Int? = nil
    var output: Int? = nil
    var cacheRead: Int? = nil
    var cacheWrite: Int? = nil
    var last: String? = nil
    /// 官方 Carry：这段会话可以转换成的其他 Agent 会话。
    var carry: [SessionCarryDTO]? = nil
    /// 子代理列表及包含全部子代理在内的完整用量汇总（`whole`）。
    var subagents: [SessionSubagentItemDTO]? = nil
    var whole: SessionWholeDTO? = nil

    enum CodingKeys: String, CodingKey {
        case id, agent, name, icon, title, cwd, resume, cost, input, output
        case cacheRead = "cache_read"
        case cacheWrite = "cache_write"
        case last, carry, subagents, whole
    }

    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        return id
    }

    var displayAgent: String {
        name ?? agent
    }

    var effectiveCost: Double {
        whole?.cost ?? cost ?? 0
    }

    var totalTokens: Int {
        if let whole {
            return (whole.input ?? 0)
                + (whole.output ?? 0)
                + (whole.cacheRead ?? 0)
                + (whole.cacheWrite ?? 0)
        }
        return (input ?? 0) + (output ?? 0) + (cacheRead ?? 0) + (cacheWrite ?? 0)
    }

    var subagentCount: Int {
        whole?.subagents ?? subagents?.count ?? 0
    }

    func formattedCost(in currency: MagpieCurrency) -> String {
        let c = effectiveCost
        guard c > 0 else { return "\(currency.symbol)0.00" }
        return currency.formatDetail(c, zeroDecimals: 2, subUnitDecimals: 4)
    }

    var formattedCost: String {
        formattedCost(in: .usd)
    }

    var formattedTokens: String {
        UsageDTO.formatTokens(totalTokens)
    }
}

struct SessionSubagentItemDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var title: String?
    var kind: String?
}

struct SessionWholeDTO: Codable, Sendable, Hashable {
    var input: Int?
    var output: Int?
    var cacheRead: Int?
    var cacheWrite: Int?
    var cost: Double?
    var subagents: Int?
    var models: [SessionModelUsageDTO]?

    enum CodingKeys: String, CodingKey {
        case input, output
        case cacheRead = "cache_read"
        case cacheWrite = "cache_write"
        case cost, subagents, models
    }
}

struct SessionModelUsageDTO: Codable, Sendable, Hashable {
    var model: String
    var input: Int?
    var output: Int?
    var cost: Double?
    var priced: Bool?
}

/// 会话可以转成的其他 Agent（sessions.Session.Carry）。
struct SessionCarryDTO: Codable, Sendable, Hashable, Identifiable {
    var agent: String
    var command: String?
    /// 是否支持转换（Convert）；缺省按支持处理。
    var convert: Bool?

    var id: String { agent }
}

/// `POST /api/sessions/carry` 的返回。
struct SessionCarryResultDTO: Codable, Sendable {
    var agent: String?
    var id: String?
    var command: String?
}

/// `POST /api/sessions/export` 的返回（服务器 Downloads 里的路径）。
struct SessionExportResultDTO: Codable, Sendable {
    var path: String?
}

/// `GET /api/sessions` 响应体
struct SessionsResponseDTO: Codable, Sendable {
    var sessions: [SessionDTO]
}

/// 会话详细多轮对话记录 (Transcript)
struct TranscriptDTO: Codable, Sendable {
    var parts: [TranscriptPartDTO]
    var cut: Bool?
    var from: Int?
    var captured: Int?
    var turns: Int?
    var turnsBefore: Int?
    var source: String?
}

/// 会话对话中的一个消息片段
struct TranscriptPartDTO: Codable, Sendable, Identifiable {
    var id: UUID = UUID()
    var role: String
    var kind: String
    var name: String?
    var text: String
    var cut: Int?

    enum CodingKeys: String, CodingKey {
        case role, kind, name, text, cut
    }
}

/// `GET /api/sessions/said`：跨全部 Agent 的对话全文检索结果。
struct SessionSaidResponseDTO: Codable, Sendable {
    var hits: [SessionSaidHitDTO]
    var indexed: Int?
    var total: Int?
    var cut: Bool?
    var listing: Bool?

    enum CodingKeys: String, CodingKey { case hits, indexed, total, cut, listing }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.hits = (try? c.decode([SessionSaidHitDTO].self, forKey: .hits)) ?? []
        self.indexed = try? c.decodeIfPresent(Int.self, forKey: .indexed)
        self.total = try? c.decodeIfPresent(Int.self, forKey: .total)
        self.cut = try? c.decodeIfPresent(Bool.self, forKey: .cut)
        self.listing = try? c.decodeIfPresent(Bool.self, forKey: .listing)
    }
}

struct SessionSaidHitDTO: Codable, Sendable, Identifiable, Hashable {
    var agent: String
    var sessionID: String
    var title: String?
    var cwd: String?
    var last: String?
    var wsl: String?
    var transcript: Bool?
    var hit: SessionHitDTO

    var id: String { "\(agent):\(sessionID)" }
    var displayTitle: String { (title?.isEmpty == false) ? title! : sessionID }

    enum CodingKeys: String, CodingKey {
        case agent
        case sessionID = "id"
        case title, cwd, last, wsl, transcript, hit
    }

    func asSessionDTO() -> SessionDTO {
        SessionDTO(id: sessionID, agent: agent, name: nil, title: title, cost: nil, input: nil, output: nil, last: last, carry: nil)
    }
}

struct SessionHitDTO: Codable, Sendable, Hashable {
    var role: String?
    var kind: String?
    var before: String?
    var match: String?
    var after: String?
}
