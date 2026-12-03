import Foundation

/// `GET /api/agent-models/{agentID}`：某个 Agent 的模型可见性列表。
struct AgentModelsResponseDTO: Codable, Sendable {
    var models: [AgentModelDTO]
    var ordered: [String]
    /// upstream `ordered` 为 `Bool`，表示用户是否自定义过排序；同时兼容旧数组格式。
    var isOrdered: Bool
    var only: Bool
    var ownHidden: Bool
    /// 当 `only == true` 时，是否自动加入提供商新勾选的模型。
    var joins: Bool
    /// 因只在路由组中服务而被排除出直连列表的提供商。
    var left: [AgentLeftOutProviderDTO]
    var own: [String]

    enum CodingKeys: String, CodingKey {
        case models, ordered, only, ownHidden, joins, left, own
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.models = (try? c.decode([AgentModelDTO].self, forKey: .models)) ?? []
        if let arr = try? c.decode([String].self, forKey: .ordered) {
            self.ordered = arr
            self.isOrdered = !arr.isEmpty
        } else {
            self.ordered = []
            self.isOrdered = (try? c.decode(Bool.self, forKey: .ordered)) ?? false
        }
        self.only = (try? c.decode(Bool.self, forKey: .only)) ?? false
        self.ownHidden = (try? c.decode(Bool.self, forKey: .ownHidden)) ?? false
        self.joins = (try? c.decode(Bool.self, forKey: .joins)) ?? false
        self.left = (try? c.decode([AgentLeftOutProviderDTO].self, forKey: .left)) ?? []
        self.own = (try? c.decode([String].self, forKey: .own)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(models, forKey: .models)
        if !ordered.isEmpty {
            try c.encode(ordered, forKey: .ordered)
        } else {
            try c.encode(isOrdered, forKey: .ordered)
        }
        try c.encode(only, forKey: .only)
        try c.encode(ownHidden, forKey: .ownHidden)
        try c.encode(joins, forKey: .joins)
        try c.encode(left, forKey: .left)
        try c.encode(own, forKey: .own)
    }
}

struct AgentLeftOutProviderDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var icon: String?
    var models: [String]
    var unlisted: Bool?
    var by: [String]?
    var via: [String]

    enum CodingKeys: String, CodingKey {
        case id, name, icon, models, unlisted, by, via
    }

    init(
        id: String,
        name: String,
        icon: String? = nil,
        models: [String] = [],
        unlisted: Bool? = nil,
        by: [String]? = nil,
        via: [String] = []
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.models = models
        self.unlisted = unlisted
        self.by = by
        self.via = via
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(String.self, forKey: .id)) ?? ""
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.icon = try? c.decodeIfPresent(String.self, forKey: .icon)
        self.models = (try? c.decode([String].self, forKey: .models)) ?? []
        self.unlisted = try? c.decodeIfPresent(Bool.self, forKey: .unlisted)
        self.by = try? c.decodeIfPresent([String].self, forKey: .by)
        self.via = (try? c.decode([String].self, forKey: .via)) ?? []
    }
}

struct AgentModelDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String?
    var group: String?
    var icon: String?
    var icons: [String]?
    var logo: String?
    /// 模型所属制作商标识（用于按厂商分组）。
    var maker: String?
    var context: Int?
    /// 发布日期 (`YYYY-MM-DD`)，未排序时按最新优先展示。
    var released: String?
    var hidden: Bool?
    var inUse: Bool?
    var own: Bool?
    /// upstream `kept` 为 Bool，同时兼容旧 `[String]` 格式。
    var isKept: Bool?
    var kept: [String]?
    /// 在 Gateway 页面被全局关闭的模型，不能在单个 Agent 上重新启用。
    var off: Bool?

    var displayName: String {
        guard let name, !name.isEmpty, name != id else { return id }
        return name
    }

    var isHidden: Bool { hidden ?? false }
    var isOff: Bool { off ?? false }

    /// 所属分组（官方按 Provider 分组）。
    var groupName: String {
        guard let group, !group.isEmpty else { return String(localized: "其他") }
        return group
    }

    var makerGroupName: String {
        guard let maker, !maker.isEmpty else { return groupName }
        return maker
    }

    enum CodingKeys: String, CodingKey {
        case id, name, group, icon, icons, logo, maker, context, released
        case hidden, inUse, own, kept, off
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(String.self, forKey: .id)) ?? ""
        self.name = try? c.decodeIfPresent(String.self, forKey: .name)
        self.group = try? c.decodeIfPresent(String.self, forKey: .group)
        self.icon = try? c.decodeIfPresent(String.self, forKey: .icon)
        self.icons = try? c.decodeIfPresent([String].self, forKey: .icons)
        self.logo = try? c.decodeIfPresent(String.self, forKey: .logo)
        self.maker = try? c.decodeIfPresent(String.self, forKey: .maker)
        self.context = try? c.decodeIfPresent(Int.self, forKey: .context)
        self.released = try? c.decodeIfPresent(String.self, forKey: .released)
        self.hidden = try? c.decodeIfPresent(Bool.self, forKey: .hidden)
        self.inUse = try? c.decodeIfPresent(Bool.self, forKey: .inUse)
        self.own = try? c.decodeIfPresent(Bool.self, forKey: .own)
        if let b = try? c.decodeIfPresent(Bool.self, forKey: .kept) {
            self.isKept = b
            self.kept = nil
        } else {
            self.kept = try? c.decodeIfPresent([String].self, forKey: .kept)
            self.isKept = self.kept.map { !$0.isEmpty }
        }
        self.off = try? c.decodeIfPresent(Bool.self, forKey: .off)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(group, forKey: .group)
        try c.encodeIfPresent(icon, forKey: .icon)
        try c.encodeIfPresent(icons, forKey: .icons)
        try c.encodeIfPresent(logo, forKey: .logo)
        try c.encodeIfPresent(maker, forKey: .maker)
        try c.encodeIfPresent(context, forKey: .context)
        try c.encodeIfPresent(released, forKey: .released)
        try c.encodeIfPresent(hidden, forKey: .hidden)
        try c.encodeIfPresent(inUse, forKey: .inUse)
        try c.encodeIfPresent(own, forKey: .own)
        if let kept {
            try c.encode(kept, forKey: .kept)
        } else {
            try c.encodeIfPresent(isKept, forKey: .kept)
        }
        try c.encodeIfPresent(off, forKey: .off)
    }
}
