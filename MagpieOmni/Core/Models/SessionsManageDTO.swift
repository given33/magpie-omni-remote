import Foundation

/// 官方 Sessions › 管理（`/api/sessions/manage`）的模型。

struct SessionsManageDTO: Codable, Sendable {
    var agents: [SessionManageAgentDTO]?
    var agent: String?
    var sessions: [SessionManageItemDTO]?
    var trash: [SessionTrashDTO]?
    var trashDir: String?
    var home: String?
    var recording: Bool?
    var recorded: Bool?
    var reads: SessionReadsDTO?
    var terminal: Bool?
}

struct SessionManageAgentDTO: Codable, Sendable, Hashable, Identifiable {
    var agent: String?
    var count: Int?
    var deletable: Bool?
    var name: String?
    var icon: String?

    var id: String { agent ?? name ?? "agent" }
    var displayName: String { name ?? agent ?? "Agent" }
}

struct SessionManageItemDTO: Codable, Sendable, Hashable, Identifiable {
    var agent: String?
    var id: String
    var cwd: String?
    var title: String?
    var start: String?
    var last: String?
    var size: Int?
    var messages: Int?
    var files: Int?
    var deletable: Bool?
    var via: String?

    enum CodingKeys: String, CodingKey {
        case agent, id, cwd, title, start, last, size, messages, files, deletable, via
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let s = try? c.decodeIfPresent(String.self, forKey: .id) {
            self.id = s
        } else if let i = try? c.decodeIfPresent(Int.self, forKey: .id) {
            self.id = String(i)
        } else {
            throw DecodingError.keyNotFound(
                CodingKeys.id,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "session id")
            )
        }
        self.agent = try? c.decodeIfPresent(String.self, forKey: .agent)
        self.cwd = try? c.decodeIfPresent(String.self, forKey: .cwd)
        self.title = try? c.decodeIfPresent(String.self, forKey: .title)
        self.start = try? c.decodeIfPresent(String.self, forKey: .start)
        self.last = try? c.decodeIfPresent(String.self, forKey: .last)
        self.size = try? c.decodeIfPresent(Int.self, forKey: .size)
        self.messages = try? c.decodeIfPresent(Int.self, forKey: .messages)
        self.files = try? c.decodeIfPresent(Int.self, forKey: .files)
        self.deletable = try? c.decodeIfPresent(Bool.self, forKey: .deletable)
        self.via = try? c.decodeIfPresent(String.self, forKey: .via)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(agent, forKey: .agent)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(last, forKey: .last)
    }
}

/// 回收站里的一条会话：可恢复。
/// 注意 `id` 是会话 id，回收站的唯一键是 `key`（列表里用 `id: \.key`）。
struct SessionTrashDTO: Codable, Sendable, Hashable {
    var key: String
    var agent: String?
    var id: String?
    var title: String?
    var cwd: String?
    var last: String?

    enum CodingKeys: String, CodingKey {
        case key, agent, id, title, cwd, last
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let s = try? c.decodeIfPresent(String.self, forKey: .key) {
            self.key = s
        } else if let i = try? c.decodeIfPresent(Int.self, forKey: .key) {
            self.key = String(i)
        } else {
            throw DecodingError.keyNotFound(
                CodingKeys.key,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "trash key")
            )
        }
        self.agent = try? c.decodeIfPresent(String.self, forKey: .agent)
        self.id = try? c.decodeIfPresent(String.self, forKey: .id)
        self.title = try? c.decodeIfPresent(String.self, forKey: .title)
        self.cwd = try? c.decodeIfPresent(String.self, forKey: .cwd)
        self.last = try? c.decodeIfPresent(String.self, forKey: .last)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
    }
}

/// 会话读取来源：哪些 Agent 的会话会被读取。
struct SessionReadsDTO: Codable, Sendable, Hashable {
    var asked: Bool?
    var all: Bool?
    var found: [SessionReadSourceDTO]?
}

struct SessionReadSourceDTO: Codable, Sendable, Hashable, Identifiable {
    var agent: String?
    var name: String?
    var icon: String?
    var on: Bool?
    /// 新检测到且尚未单独关闭的 Agent（readAgentJSON.new）。
    var isNew: Bool?

    var id: String { agent ?? name ?? "source" }
    var displayName: String { name ?? agent ?? "Agent" }

    enum CodingKeys: String, CodingKey {
        case agent, name, icon, on
        case isNew = "new"
    }
}

/// `POST /api/sessions/relocate-claude` 请求体与结果（`sessions.ClaudeRelocation`）。
struct ClaudeRelocationRequestDTO: Encodable, Sendable {
    var from: String
    var to: String
    var wsl: String?
    var token: String?
}

struct ClaudeRelocationResultDTO: Codable, Sendable, Hashable {
    var from: String
    var to: String
    var wsl: String?
    var sessions: Int
    var files: Int
    var bytes: Int64
    var token: String
    var backup: String?
}

/// `GET /api/sessions/stats` 响应体（按天/Agent 统计概览）。
struct SessionsStatsResponseDTO: Codable, Sendable {
    var days: [SessionStatsDayDTO]?
    var agents: [String: String]?
}

struct SessionStatsDayDTO: Codable, Sendable, Hashable {
    var date: String?
    var sessions: Int?
    var cost: Double?
    var tokens: Int64?
}

/// `GET /api/sessions/search?agent=&q=` 按 Agent 检索会话全文结果。
struct SessionManageSearchResponseDTO: Codable, Sendable {
    var hits: [SessionManageSearchHitDTO]
    var unread: Bool?
    var partial: Bool?

    init(hits: [SessionManageSearchHitDTO] = [], unread: Bool? = nil, partial: Bool? = nil) {
        self.hits = hits
        self.unread = unread
        self.partial = partial
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.hits = (try? c.decode([SessionManageSearchHitDTO].self, forKey: .hits)) ?? []
        self.unread = try? c.decodeIfPresent(Bool.self, forKey: .unread)
        self.partial = try? c.decodeIfPresent(Bool.self, forKey: .partial)
    }

    enum CodingKeys: String, CodingKey { case hits, unread, partial }
}

struct SessionManageSearchHitDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var before: String?
    var match: String?
    var after: String?
    var role: String?
}

/// `POST /api/sessions/codex-provider` 迁移 Codex 会话归属提供方的结果。
struct CodexProviderMigrateResultDTO: Codable, Sendable, Hashable {
    var moved: [CodexProviderMoveDTO]
    var refused: [CodexProviderRefusedDTO]

    init(moved: [CodexProviderMoveDTO] = [], refused: [CodexProviderRefusedDTO] = []) {
        self.moved = moved
        self.refused = refused
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.moved = (try? c.decode([CodexProviderMoveDTO].self, forKey: .moved)) ?? []
        self.refused = (try? c.decode([CodexProviderRefusedDTO].self, forKey: .refused)) ?? []
    }

    enum CodingKeys: String, CodingKey { case moved, refused }
}

struct CodexProviderMoveDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var from: String?
    var to: String?
    var files: [String]?
    var backup: String?
    var db: [String]?
}

struct CodexProviderRefusedDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var error: String
    var active: Bool?
    var stuck: Bool?
    var from: String?
}
