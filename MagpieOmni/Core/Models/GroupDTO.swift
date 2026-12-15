import Foundation

/// 路由组分类器上次失败记录（`classifierFailedJSON`）。
struct GroupClassifierFailedDTO: Codable, Sendable, Hashable {
    var error: String
    var at: String?
}

/// 路由组分类器近 7 天等待耗时统计（`gateway.Deciding`）。
struct GroupDecidingDTO: Codable, Sendable, Hashable {
    var turns: Int
    var median: Int64
    var p95: Int64
}

/// 路由组成员近 7 天被用户纠正次数统计（`gateway.Corrected`）。
struct GroupCorrectedDTO: Codable, Sendable, Hashable, Identifiable {
    var member: String
    var turns: Int
    var corrected: Int

    var id: String { member }
}

/// `GET /api/groups/savings` 每个路由组近 7 天节省金额。
struct GroupSavingDTO: Codable, Sendable, Hashable {
    var cost: Double
    var alone: Double
    var member: String
    var calls: Int
    var unpriced: Int?

    var saved: Double { max(0, alone - cost) }
}

/// 路由组定义（provider.Group 的 JSON 映射，含官方的会员信息）。
struct GroupDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var ref: String
    var name: String
    var note: String?
    var members: [String]?
    var former: [String]?
    var match: [String]?
    var matched: [String]?
    var placed: [String]?
    var routing: String?
    var affinity: String?
    var classifier: String?
    var classifierMore: [String]?
    var intentSure: Double?
    var classifyPrompt: String?
    var classifyImage: Bool?
    var effort: String?
    var template: String?
    var rules: JSONValue?
    var pick: String?
    var review: String?
    var unlists: Bool?
    var sink: Bool?
    var noSink: Bool?
    var firstToken: Int?
    var patience: Int?
    var off: [String]?
    var disabled: Bool?
    var keys: [String]?
    var accounts: [String]?
    var compact: Int?
    var levels: [String]?
    var fast: [String]?
    var ultra: [String]?
    var weights: [String: Int]?
    var effortMaps: [String: [String: String]]?
    var family: String?
    var redact: String?
    var seen: [String]?
    var auto: Bool?
    var hidden: Bool?
    var ready: Bool?
    var holds: [String]?
    var offers: [String]?
    var shared: [String]?
    var picked: String?
    var decides: Bool?
    var memberInfo: [GroupMemberDTO]?
    var patterns: [JSONValue]?
    var routedAt: String?
    var context: Int?
    var classifierFailed: GroupClassifierFailedDTO?
    var deciding: GroupDecidingDTO?
    var corrections: [GroupCorrectedDTO]?

    enum CodingKeys: String, CodingKey {
        case id, ref, name, note, members, former, match, matched, placed
        case routing, affinity, classifier, classifierMore, intentSure, classifyPrompt, classifyImage
        case effort, template, rules, pick, review, unlists, sink, noSink, firstToken, patience
        case off, disabled, keys, accounts, compact, levels, fast, ultra, weights, effortMaps
        case family, redact, seen, auto, hidden, ready, holds, offers, shared, picked, decides
        case memberInfo, patterns, routedAt, context, classifierFailed, deciding, corrections
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedID = (try? c.decode(String.self, forKey: .id)) ?? ""
        self.id = decodedID
        self.ref = (try? c.decodeIfPresent(String.self, forKey: .ref)) ?? (decodedID.isEmpty ? "" : "group/\(decodedID)")
        self.name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? decodedID
        self.note = try? c.decodeIfPresent(String.self, forKey: .note)
        self.members = try? c.decodeIfPresent([String].self, forKey: .members)
        self.former = try? c.decodeIfPresent([String].self, forKey: .former)
        self.match = try? c.decodeIfPresent([String].self, forKey: .match)
        self.matched = try? c.decodeIfPresent([String].self, forKey: .matched)
        self.placed = try? c.decodeIfPresent([String].self, forKey: .placed)
        self.routing = try? c.decodeIfPresent(String.self, forKey: .routing)
        self.affinity = try? c.decodeIfPresent(String.self, forKey: .affinity)
        self.classifier = try? c.decodeIfPresent(String.self, forKey: .classifier)
        self.classifierMore = try? c.decodeIfPresent([String].self, forKey: .classifierMore)
        self.intentSure = try? c.decodeIfPresent(Double.self, forKey: .intentSure)
        self.classifyPrompt = try? c.decodeIfPresent(String.self, forKey: .classifyPrompt)
        self.classifyImage = try? c.decodeIfPresent(Bool.self, forKey: .classifyImage)
        self.effort = try? c.decodeIfPresent(String.self, forKey: .effort)
        self.template = try? c.decodeIfPresent(String.self, forKey: .template)
        self.rules = try? c.decodeIfPresent(JSONValue.self, forKey: .rules)
        self.pick = try? c.decodeIfPresent(String.self, forKey: .pick)
        self.review = try? c.decodeIfPresent(String.self, forKey: .review)
        self.unlists = try? c.decodeIfPresent(Bool.self, forKey: .unlists)
        self.sink = try? c.decodeIfPresent(Bool.self, forKey: .sink)
        self.noSink = try? c.decodeIfPresent(Bool.self, forKey: .noSink)
        self.firstToken = try? c.decodeIfPresent(Int.self, forKey: .firstToken)
        self.patience = try? c.decodeIfPresent(Int.self, forKey: .patience)
        self.off = try? c.decodeIfPresent([String].self, forKey: .off)
        self.disabled = try? c.decodeIfPresent(Bool.self, forKey: .disabled)
        self.keys = try? c.decodeIfPresent([String].self, forKey: .keys)
        self.accounts = try? c.decodeIfPresent([String].self, forKey: .accounts)
        self.compact = try? c.decodeIfPresent(Int.self, forKey: .compact)
        self.levels = try? c.decodeIfPresent([String].self, forKey: .levels)
        self.fast = try? c.decodeIfPresent([String].self, forKey: .fast)
        self.ultra = try? c.decodeIfPresent([String].self, forKey: .ultra)
        self.weights = try? c.decodeIfPresent([String: Int].self, forKey: .weights)
        self.effortMaps = try? c.decodeIfPresent([String: [String: String]].self, forKey: .effortMaps)
        self.family = try? c.decodeIfPresent(String.self, forKey: .family)
        self.redact = try? c.decodeIfPresent(String.self, forKey: .redact)
        self.seen = try? c.decodeIfPresent([String].self, forKey: .seen)
        self.auto = try? c.decodeIfPresent(Bool.self, forKey: .auto)
        self.hidden = try? c.decodeIfPresent(Bool.self, forKey: .hidden)
        self.ready = try? c.decodeIfPresent(Bool.self, forKey: .ready)
        self.holds = try? c.decodeIfPresent([String].self, forKey: .holds)
        self.offers = try? c.decodeIfPresent([String].self, forKey: .offers)
        self.shared = try? c.decodeIfPresent([String].self, forKey: .shared)
        self.picked = try? c.decodeIfPresent(String.self, forKey: .picked)
        self.decides = try? c.decodeIfPresent(Bool.self, forKey: .decides)
        self.memberInfo = try? c.decodeIfPresent([GroupMemberDTO].self, forKey: .memberInfo)
        self.patterns = try? c.decodeIfPresent([JSONValue].self, forKey: .patterns)
        self.routedAt = try? c.decodeIfPresent(String.self, forKey: .routedAt)
        self.context = try? c.decodeIfPresent(Int.self, forKey: .context)
        self.classifierFailed = try? c.decodeIfPresent(GroupClassifierFailedDTO.self, forKey: .classifierFailed)
        self.deciding = try? c.decodeIfPresent(GroupDecidingDTO.self, forKey: .deciding)
        self.corrections = try? c.decodeIfPresent([GroupCorrectedDTO].self, forKey: .corrections)
    }

    var isAuto: Bool {
        auto == true || ref.hasPrefix("auto/")
    }

    /// 按当前展示顺序返回所有成员 ID（优先 `members`，缺省时回退 `memberInfo`）。
    var orderedMembers: [String] {
        if let members, !members.isEmpty {
            return members
        }
        return memberInfo?.map(\.id) ?? members ?? []
    }

    var memberCount: Int {
        orderedMembers.count
    }

    var routingDisplayName: String {
        GroupRouting.displayName(routing)
    }

    /// 供编辑页回填：官方的可编辑字段。
    var draft: GroupDraft {
        GroupDraft(
            id: id,
            name: name,
            members: orderedMembers,
            routing: (routing?.isEmpty == false) ? routing! : "smart",
            affinity: affinity ?? "",
            unlists: unlists ?? false,
            sink: sink ?? false,
            keys: keys,
            accounts: accounts,
            classifier: classifier,
            classifierMore: classifierMore,
            classifyPrompt: classifyPrompt,
            rules: rules
        )
    }
}

/// 编辑草稿。
struct GroupDraft: Sendable, Equatable {
    var id: String
    var name: String
    var members: [String]
    var routing: String
    var affinity: String
    var unlists: Bool
    var sink: Bool
    var keys: [String]? = nil
    var accounts: [String]? = nil
    var classifier: String? = nil
    var classifierMore: [String]? = nil
    var classifyPrompt: String? = nil
    var rules: JSONValue? = nil
}

/// 组成员（memberInfo）。
struct GroupMemberDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var ready: Bool?
    var provider: String?
    var name: String?
    var icon: String?
    var model: String?
    var on: Int?
    var group: Bool?
    var providerOff: Bool?
    var of: String?
    var effort: String?
    var account: String?
    var billing: String?
    var fast: Bool?
    var canFast: Bool?
    var ultra: Bool?
    var ultraOK: Bool?
    var ownFast: Bool?
    var efforts: [String]?
    var context: Int?
    var images: Bool?
    var free: Bool?
    /// 为空字符串或 nil 时支持单模型测试；`"decide"` / `"own-api"` 等不可单独测试。
    var modelTest: String?
    var released: String?
    var offWhy: String?
    var keptTo: String?
    var makes: String?
    var cards: String?

    var isReady: Bool { ready ?? false }

    var canTestIndividually: Bool {
        group != true && (modelTest ?? "").isEmpty && !(provider ?? "").isEmpty
    }

    var displayName: String {
        if group == true { return name ?? id }
        return model ?? of ?? id
    }
}

/// 可加入组的模型条目。
struct GroupModelRefDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String?
    var provider: String?
    var providerName: String?
    var icon: String?
    var icons: [String]?
    var released: String?
    var context: Int?
    var efforts: [String]?
    var canFast: Bool?
    var ultraOK: Bool?
    var ownFast: Bool?
    var images: Bool?
    var imagesUnknown: Bool?
    var sub: Bool?
    var free: Bool?
    var zero: Bool?

    var displayName: String { name ?? id }
}

/// 多 Key / 多账号池。
struct GroupPoolDTO: Codable, Sendable, Identifiable, Hashable {
    var provider: String
    var name: String
    var icon: String?
    var kind: String?
    var who: [String]?
    var routing: String?
    var affinity: String?
    var sink: Bool?
    var `protocol`: String?

    var id: String { "\(provider)-\(`protocol` ?? kind ?? "")" }
}

/// 自动发现组可跳过的 Provider。
struct GroupSkippableDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var icon: String?
}

/// 组可绑定的账号 / Key。
struct GroupAccountDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var provider: String
    var providerName: String?
    var account: Bool?
    var key: Bool?
    var plan: String?
}

/// 组的网关 Key 绑定项。
struct GroupGatewayKeyDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var masked: String?
    var off: Bool?
}

/// 官方模板（Add a template）。
struct GroupTemplateDTO: Codable, Sendable, Identifiable, Hashable {
    var kind: String
    var need: String?
    var group: GroupTemplateBodyDTO

    var id: String { kind }
}

struct GroupTemplateBodyDTO: Codable, Sendable, Hashable {
    var id: String
    var name: String
    var members: [String]?
    var routing: String?
    var affinity: String?
    var classifier: String?
    var rules: JSONValue?
    var unlists: Bool?
}

/// 每个组的共同默认值。
struct GroupDefaultsDTO: Codable, Sendable, Hashable {
    var sink: Bool? = nil
    var firstToken: Int? = nil
    var patience: Int? = nil
}

struct GroupClockDTO: Codable, Sendable, Hashable {
    var zone: String?
    var offset: Int?
}

/// `GET /api/groups` 响应体。
struct GroupsResponseDTO: Codable, Sendable {
    var groups: [GroupDTO]
    var models: [GroupModelRefDTO]?
    var pools: [GroupPoolDTO]?
    var deciders: [GroupModelRefDTO]?
    var drawers: [GroupModelRefDTO]?
    var found: Bool?
    var ofOne: Bool?
    var skip: [String]?
    var skippable: [GroupSkippableDTO]?
    var templates: [GroupTemplateDTO]?
    var clock: GroupClockDTO?
    var defaults: GroupDefaultsDTO?
    var accounts: [String: [GroupAccountDTO]]?
    var gatewayKeys: [GroupGatewayKeyDTO]?
    var jsRoutings: [JSRoutingDTO]?
    var published: GroupShareMineDTO?
    var links: [String: GroupShareMineDTO]?
    var from: [String: GroupShareFromDTO]?
    var shared: String?
    var imported: GroupImportedDTO?
}

struct GroupShareMetaDTO: Codable, Sendable, Hashable {
    var title: String
    var description: String?
    var author: String?
    var isPublic: Bool

    enum CodingKeys: String, CodingKey {
        case title, description, author
        case isPublic = "public"
    }
}

struct GroupShareMineDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var url: String
    var title: String?
    var description: String?
    var author: String?
    var isPublic: Bool?
    var version: Int?
    var at: String?

    enum CodingKeys: String, CodingKey {
        case id, url, title, description, author, version, at
        case isPublic = "public"
    }
}

struct GroupShareFromDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var version: Int
    var title: String?
    var at: String?
    var seen: Int?
}

struct GroupSharePreviewDTO: Codable, Sendable, Hashable {
    var text: String
    var source: GroupSharePageDTO?
    var plan: GroupImportPlanDTO
    var into: String?
}

struct GroupSharePageDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var url: String
    var title: String
    var description: String?
    var author: String?
    var isPublic: Bool?
    var version: Int
    var uses: Int?
    var likes: Int?

    enum CodingKeys: String, CodingKey {
        case id, url, title, description, author, version, uses, likes
        case isPublic = "public"
    }
}

struct GroupImportPlanDTO: Codable, Sendable, Hashable {
    var name: String
    var note: String?
    var routing: String?
    var match: [String]?
    var members: [GroupImportPlanMemberDTO]
    var rules: Int?
    var dropped: Int?
    var classifier: String?
    var classifierShared: String?
    var classifierPicked: Bool?
    var asks: Bool?
    var replaces: String?
    var empty: Bool?

    enum CodingKeys: String, CodingKey {
        case name, note, routing, match, members, rules, dropped, classifier
        case classifierShared, classifierPicked, asks, replaces, empty
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.note = try? c.decodeIfPresent(String.self, forKey: .note)
        self.routing = try? c.decodeIfPresent(String.self, forKey: .routing)
        self.match = try? c.decodeIfPresent([String].self, forKey: .match)
        self.members = (try? c.decode([GroupImportPlanMemberDTO].self, forKey: .members)) ?? []
        self.rules = try? c.decodeIfPresent(Int.self, forKey: .rules)
        self.dropped = try? c.decodeIfPresent(Int.self, forKey: .dropped)
        self.classifier = try? c.decodeIfPresent(String.self, forKey: .classifier)
        self.classifierShared = try? c.decodeIfPresent(String.self, forKey: .classifierShared)
        self.classifierPicked = try? c.decodeIfPresent(Bool.self, forKey: .classifierPicked)
        self.asks = try? c.decodeIfPresent(Bool.self, forKey: .asks)
        self.replaces = try? c.decodeIfPresent(String.self, forKey: .replaces)
        self.empty = try? c.decodeIfPresent(Bool.self, forKey: .empty)
    }
}

struct GroupImportPlanMemberDTO: Codable, Sendable, Identifiable, Hashable {
    var shared: String
    var here: String?
    var same: [String]?

    var id: String { shared }
}

struct GroupImportedDTO: Codable, Sendable, Hashable {
    var group: GroupImportedGroupDTO?
    var missing: [String]?
    var replaced: Bool?
}

/// 导入结果里的组摘要：字段全部宽松解码，避免未知结构导致整份响应失败。
struct GroupImportedGroupDTO: Codable, Sendable, Hashable {
    var id: String?
    var name: String?
    var members: [String]?
    var routing: String?
    var affinity: String?
    var unlists: Bool?
}

/// `POST /api/groups/save` 的请求体：官方 provider.Group 的扁平结构 + from。
struct GroupSaveRequest: Encodable, Sendable {
    var id: String
    var name: String
    var members: [String]
    var routing: String
    var affinity: String
    var unlists: Bool
    var sink: Bool
    var keys: [String]? = nil
    var accounts: [String]? = nil
    var classifier: String? = nil
    var classifierMore: [String]? = nil
    var classifyPrompt: String? = nil
    var rules: JSONValue? = nil
    var from: String? = nil
    var note: String? = nil
    var match: [String]? = nil
    var placed: [String]? = nil
    var noSink: Bool? = nil
    var firstToken: Int? = nil
    var patience: Int? = nil
    var off: [String]? = nil
    var pick: String? = nil
    var review: String? = nil
    var intentSure: Double? = nil
    var effort: String? = nil
    var context: Int? = nil
    var compact: Int? = nil
    var levels: [String]? = nil
    var fast: [String]? = nil
    var ultra: [String]? = nil
    var weights: [String: Int]? = nil
    var effortMaps: [String: [String: String]]? = nil
    var family: String? = nil
    var redact: String? = nil
    var former: [String]? = nil
    var template: String? = nil

    /// 仅调整路由组成员（模型来源）顺序，完整保留原路由组的全部上游配置。
    static func reordering(group: GroupDTO, members orderedMembers: [String]) -> GroupSaveRequest {
        let matchedSet = Set(group.matched ?? [])
        let namedMembers = orderedMembers.filter { !matchedSet.contains($0) }
        let memberSet = Set(orderedMembers)
        let keptFast = group.fast?.filter { memberSet.contains($0) }
        let fastSet = Set(keptFast ?? [])

        return GroupSaveRequest(
            id: group.id,
            name: group.name,
            members: namedMembers,
            routing: group.routing ?? "",
            affinity: group.affinity ?? "",
            unlists: group.unlists ?? false,
            sink: group.sink ?? false,
            keys: group.keys,
            accounts: group.accounts,
            classifier: group.classifier,
            classifierMore: group.classifierMore,
            classifyPrompt: group.classifyPrompt,
            rules: group.rules,
            from: group.id,
            note: group.note,
            match: group.match,
            placed: orderedMembers,
            noSink: (group.sink ?? false) ? nil : group.noSink,
            firstToken: group.firstToken,
            patience: group.patience,
            off: group.off?.filter { memberSet.contains($0) },
            pick: group.pick.flatMap { memberSet.contains($0) ? $0 : nil },
            review: group.review.flatMap { orderedMembers.count > 1 && memberSet.contains($0) ? $0 : nil },
            intentSure: group.intentSure,
            effort: group.effort,
            context: group.context,
            compact: group.compact,
            levels: group.levels,
            fast: keptFast,
            ultra: group.ultra?.filter { fastSet.contains($0) && memberSet.contains($0) },
            weights: group.weights?.filter { memberSet.contains($0.key) && $0.value > 1 },
            effortMaps: group.effortMaps?.filter { memberSet.contains($0.key) && !$0.value.isEmpty },
            family: group.family,
            redact: group.redact,
            former: group.former,
            template: group.template
        )
    }

    /// 由编辑草稿与原始路由组组装保存请求：拆分显式成员与 `placed` 顺序，并无损保留未编辑的上游字段。
    static func saving(draft: GroupDraft, editing: GroupDTO?, from: String?) -> GroupSaveRequest {
        let matchedSet = Set(editing?.matched ?? [])
        let namedMembers = draft.members.filter { !matchedSet.contains($0) }
        let memberSet = Set(draft.members)
        let keptFast = editing?.fast?.filter { memberSet.contains($0) }
        let fastSet = Set(keptFast ?? [])
        let normalizedRouting = draft.routing == "smart" ? "" : draft.routing

        return GroupSaveRequest(
            id: draft.id,
            name: draft.name,
            members: namedMembers,
            routing: normalizedRouting,
            affinity: draft.affinity,
            unlists: draft.unlists,
            sink: draft.sink,
            keys: draft.keys,
            accounts: draft.accounts,
            classifier: draft.classifier,
            classifierMore: draft.classifierMore,
            classifyPrompt: draft.classifyPrompt,
            rules: draft.rules,
            from: from,
            note: editing?.note,
            match: editing?.match,
            placed: draft.members,
            noSink: draft.sink ? nil : editing?.noSink,
            firstToken: editing?.firstToken,
            patience: editing?.patience,
            off: editing?.off?.filter { memberSet.contains($0) },
            pick: editing?.pick.flatMap { memberSet.contains($0) ? $0 : nil },
            review: editing?.review.flatMap { draft.members.count > 1 && memberSet.contains($0) ? $0 : nil },
            intentSure: editing?.intentSure,
            effort: editing?.effort,
            context: editing?.context,
            compact: editing?.compact,
            levels: editing?.levels,
            fast: keptFast,
            ultra: editing?.ultra?.filter { fastSet.contains($0) && memberSet.contains($0) },
            weights: editing?.weights?.filter { memberSet.contains($0.key) && $0.value > 1 },
            effortMaps: editing?.effortMaps?.filter { memberSet.contains($0.key) && !$0.value.isEmpty },
            family: editing?.family,
            redact: editing?.redact,
            former: editing?.former,
            template: editing?.template
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(members, forKey: .members)
        try c.encode(routing, forKey: .routing)
        try c.encode(affinity, forKey: .affinity)
        try c.encode(unlists, forKey: .unlists)
        try c.encode(sink, forKey: .sink)
        try c.encodeIfPresent(keys, forKey: .keys)
        try c.encodeIfPresent(accounts, forKey: .accounts)
        try c.encodeIfPresent(classifier, forKey: .classifier)
        try c.encodeIfPresent(classifierMore, forKey: .classifierMore)
        try c.encodeIfPresent(classifyPrompt, forKey: .classifyPrompt)
        try c.encodeIfPresent(rules, forKey: .rules)
        try c.encodeIfPresent(from, forKey: .from)
        try c.encodeIfPresent(note, forKey: .note)
        try c.encodeIfPresent(match, forKey: .match)
        try c.encodeIfPresent(placed, forKey: .placed)
        try c.encodeIfPresent(noSink, forKey: .noSink)
        try c.encodeIfPresent(firstToken, forKey: .firstToken)
        try c.encodeIfPresent(patience, forKey: .patience)
        try c.encodeIfPresent(off, forKey: .off)
        try c.encodeIfPresent(pick, forKey: .pick)
        try c.encodeIfPresent(review, forKey: .review)
        try c.encodeIfPresent(intentSure, forKey: .intentSure)
        try c.encodeIfPresent(effort, forKey: .effort)
        try c.encodeIfPresent(context, forKey: .context)
        try c.encodeIfPresent(compact, forKey: .compact)
        try c.encodeIfPresent(levels, forKey: .levels)
        try c.encodeIfPresent(fast, forKey: .fast)
        try c.encodeIfPresent(ultra, forKey: .ultra)
        try c.encodeIfPresent(weights, forKey: .weights)
        try c.encodeIfPresent(effortMaps, forKey: .effortMaps)
        try c.encodeIfPresent(family, forKey: .family)
        try c.encodeIfPresent(redact, forKey: .redact)
        try c.encodeIfPresent(former, forKey: .former)
        try c.encodeIfPresent(template, forKey: .template)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, members, routing, affinity, unlists, sink, keys, accounts
        case classifier, classifierMore, classifyPrompt, rules, from
        case note, match, placed, noSink, firstToken, patience, off, pick, review
        case intentSure, effort, context, compact, levels, fast, ultra
        case weights, effortMaps, family, redact, former, template
    }
}

struct GroupRoutingOption: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
}

/// 官方策略名与说明（对齐 upstream internal/provider/routing.go 与 routing/client.js）。
enum GroupRouting {
    static let editable: [GroupRoutingOption] = [
        GroupRoutingOption(id: "smart", label: String(localized: "额度优先")),
        GroupRoutingOption(id: "order", label: String(localized: "顺序故障转移")),
        GroupRoutingOption(id: "drain", label: String(localized: "逐个用完")),
        GroupRoutingOption(id: "rotate", label: String(localized: "轮询")),
        GroupRoutingOption(id: "usage", label: String(localized: "用量最少")),
        GroupRoutingOption(id: "pace", label: String(localized: "到期前用完")),
        GroupRoutingOption(id: "weight", label: String(localized: "按权重")),
        GroupRoutingOption(id: "free", label: String(localized: "免费优先")),
        GroupRoutingOption(id: "fast", label: String(localized: "速度优先")),
        GroupRoutingOption(id: "cheap", label: String(localized: "最低价优先")),
        GroupRoutingOption(id: "expiring", label: String(localized: "免费额度先到期")),
        GroupRoutingOption(id: "free-cheap", label: String(localized: "先免费，再最便宜")),
        GroupRoutingOption(id: "fit", label: String(localized: "小上下文优先")),
        GroupRoutingOption(id: "manual", label: String(localized: "手动指定"))
    ]

    /// 供 Gateway Key 覆盖组路由时选择的策略（不含 manual）。
    static let keyOverrides: [GroupRoutingOption] = [
        GroupRoutingOption(id: "", label: String(localized: "跟随路由组默认"))
    ] + editable.filter { $0.id != "manual" }

    static func displayName(_ value: String?) -> String {
        switch value {
        case "", nil, "smart": return String(localized: "额度优先")
        case "order": return String(localized: "顺序故障转移")
        case "drain": return String(localized: "逐个用完")
        case "rotate": return String(localized: "轮询")
        case "usage": return String(localized: "用量最少")
        case "pace": return String(localized: "到期前用完")
        case "weight": return String(localized: "按权重")
        case "free": return String(localized: "免费优先")
        case "fast": return String(localized: "速度优先")
        case "cheap": return String(localized: "最低价优先")
        case "expiring": return String(localized: "免费额度先到期")
        case "free-cheap": return String(localized: "先免费，再最便宜")
        case "fit": return String(localized: "小上下文优先")
        case "manual": return String(localized: "手动指定")
        default: return value ?? String(localized: "额度优先")
        }
    }

    static func shortName(_ value: String?) -> String {
        switch value {
        case "", nil, "smart": return String(localized: "额度优先")
        case "order": return String(localized: "顺序")
        case "drain": return String(localized: "逐个用完")
        case "rotate": return String(localized: "轮询")
        case "usage": return String(localized: "用量最少")
        case "pace": return String(localized: "到期前用完")
        case "weight": return String(localized: "权重")
        case "free": return String(localized: "免费优先")
        case "fast": return String(localized: "速度优先")
        case "cheap": return String(localized: "最低价")
        case "expiring": return String(localized: "先用到期免费")
        case "free-cheap": return String(localized: "先免费再低价")
        case "fit": return String(localized: "小上下文优先")
        case "manual": return String(localized: "手动指定")
        default: return value ?? String(localized: "额度优先")
        }
    }

    static func icon(_ value: String?) -> String {
        switch value {
        case "", nil, "smart": return "gauge.with.dots.needle.67percent"
        case "order": return "list.number"
        case "drain": return "battery.25percent"
        case "rotate": return "arrow.triangle.2.circlepath"
        case "usage": return "chart.line.uptrend.xyaxis"
        case "pace": return "metronome"
        case "weight": return "scalemass.fill"
        case "free": return "gift.fill"
        case "fast": return "bolt.fill"
        case "cheap": return "dollarsign.circle.fill"
        case "expiring": return "hourglass"
        case "free-cheap": return "gift.circle.fill"
        case "fit": return "arrow.down.right.and.arrow.up.left"
        case "manual": return "hand.point.up.left.fill"
        default: return "arrow.triangle.branch"
        }
    }

    static func description(_ value: String?) -> String {
        switch value {
        case "", nil, "smart": return String(localized: "额度优先：有余量的账号中额度最先重置的排第一，避免到期前剩余额度作废。")
        case "order": return String(localized: "严格依照成员顺序依次调用，首选节点正常时独占流量，遇 429 或故障时自动故障转移到下一位。")
        case "drain": return String(localized: "先集中消耗同一个账号或 Key 的额度，用尽后再切到下一个。")
        case "rotate": return String(localized: "请求轮流平均分配到组内所有成员节点上，适用于多账号均匀消耗场景。")
        case "usage": return String(localized: "自动跟踪各提供方的累计调用量，优先分发给当前使用量最少的节点。")
        case "pace": return String(localized: "优先选择在重置或到期前每小时剩余额度最多的账号，减少额度闲置。")
        case "weight": return String(localized: "按账号或 Key 设置的权重比例分配请求流量。")
        case "free": return String(localized: "优先把请求发往免费的成员模型或免费额度，全部耗尽后再使用付费节点。")
        case "fast": return String(localized: "优先发给最近首字延迟与输出速度最快的成员。")
        case "cheap": return String(localized: "按当前生效价格选择单价最低的成员模型。")
        case "expiring": return String(localized: "优先消耗即将到期的免费或试用额度账号。")
        case "free-cheap": return String(localized: "先消耗即将到期的免费额度，用尽后再按单价从低到高使用付费成员。")
        case "fit": return String(localized: "小上下文优先：按本次请求体积选择能装下的最小上下文窗口成员，为长对话留出大窗口。")
        case "manual": return String(localized: "始终只走手动选定的那一个成员。")
        default: return String(localized: "默认路由与容灾备份。")
        }
    }
}
