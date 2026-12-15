import Foundation

// MARK: - 通用模型引用（Settings › Vision / STT / TTS / Translate / GroupDraft 等）

struct ModelRefOptionDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String?
    var provider: String?
    var providerName: String?
    var icon: String?
    var sub: Bool?
    var free: Bool?

    var displayName: String {
        if let name, !name.isEmpty { return name }
        return id
    }
}

// MARK: - 隐私模型运行设备（GPU / CPU）

struct PrivacyDeviceDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String?
    var desc: String?
    var memory: Int64?

    var displayName: String {
        if let name, !name.isEmpty { return name }
        if let desc, !desc.isEmpty { return desc }
        return id
    }
}

// MARK: - 自动备份（GET /api/autobackup & POST /api/autobackup/{action}）

struct AutoBackupViewDTO: Codable, Sendable, Hashable {
    var on: Bool
    var hours: Int
    var keep: Int
    var dir: String
    var custom: Bool?
    var inside: Bool?
    var error: String?
    var backups: [AutoBackupFileDTO]
    var unread: Int?
    var icloud: Bool?
    var icloudPath: String?
    var signIns: Bool?
    var passphraseSet: Bool?
    var skills: Bool?
    var mcp: Bool?

    enum CodingKeys: String, CodingKey {
        case on, hours, keep, dir, custom, inside, error, backups, unread
        case icloud, icloudPath, signIns, passphraseSet, skills, mcp
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.on = (try? c.decode(Bool.self, forKey: .on)) ?? false
        self.hours = (try? c.decode(Int.self, forKey: .hours)) ?? 24
        self.keep = (try? c.decode(Int.self, forKey: .keep)) ?? 7
        self.dir = (try? c.decode(String.self, forKey: .dir)) ?? ""
        self.custom = try? c.decodeIfPresent(Bool.self, forKey: .custom)
        self.inside = try? c.decodeIfPresent(Bool.self, forKey: .inside)
        self.error = try? c.decodeIfPresent(String.self, forKey: .error)
        self.backups = (try? c.decode([AutoBackupFileDTO].self, forKey: .backups)) ?? []
        self.unread = try? c.decodeIfPresent(Int.self, forKey: .unread)
        self.icloud = try? c.decodeIfPresent(Bool.self, forKey: .icloud)
        self.icloudPath = try? c.decodeIfPresent(String.self, forKey: .icloudPath)
        self.signIns = try? c.decodeIfPresent(Bool.self, forKey: .signIns)
        self.passphraseSet = try? c.decodeIfPresent(Bool.self, forKey: .passphraseSet)
        self.skills = try? c.decodeIfPresent(Bool.self, forKey: .skills)
        self.mcp = try? c.decodeIfPresent(Bool.self, forKey: .mcp)
    }
}

struct AutoBackupFileDTO: Codable, Sendable, Identifiable, Hashable {
    var name: String
    var at: String?
    var size: Int64?
    var reason: String?
    var providers: Int?
    var signIns: Int?

    var id: String { name }
}

// MARK: - 云端同步（WebDAV / S3 / Git / Azure Blob：GET /api/davsync）

struct DavSyncStatusDTO: Codable, Sendable, Hashable {
    var on: Bool
    var kind: String?
    var url: String?
    var user: String?
    var passwordSet: Bool?
    var passphraseSet: Bool?
    var endpoint: String?
    var region: String?
    var pathStyle: Bool?
    var branch: String?
    var container: String?
    var accountKey: Bool?
    var keys: Bool?
    var agents: Bool?
    var library: Bool?
    var skills: Bool?
    var mcp: Bool?
    var memory: Bool?
    var providers: Bool?
    var settings: Bool?
    var profiles: Bool?
    var usage: Bool?
    var signIns: Bool?
    var agentFiles: Bool?
    var auto: Int?
    var followServer: Bool?
    var last: String?
    var error: String?
    var notice: String?
    var undo: Bool?
    var applied: DavSyncAppliedDTO?

    enum CodingKeys: String, CodingKey {
        case on, kind, url, user, passwordSet, passphraseSet, endpoint, region, pathStyle, branch
        case container, accountKey, keys, agents, library, skills, mcp, memory, providers, settings
        case profiles, usage, signIns, agentFiles, auto, followServer, last, error, notice, undo, applied
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.on = (try? c.decode(Bool.self, forKey: .on)) ?? false
        self.kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        self.url = try? c.decodeIfPresent(String.self, forKey: .url)
        self.user = try? c.decodeIfPresent(String.self, forKey: .user)
        self.passwordSet = try? c.decodeIfPresent(Bool.self, forKey: .passwordSet)
        self.passphraseSet = try? c.decodeIfPresent(Bool.self, forKey: .passphraseSet)
        self.endpoint = try? c.decodeIfPresent(String.self, forKey: .endpoint)
        self.region = try? c.decodeIfPresent(String.self, forKey: .region)
        self.pathStyle = try? c.decodeIfPresent(Bool.self, forKey: .pathStyle)
        self.branch = try? c.decodeIfPresent(String.self, forKey: .branch)
        self.container = try? c.decodeIfPresent(String.self, forKey: .container)
        self.accountKey = try? c.decodeIfPresent(Bool.self, forKey: .accountKey)
        self.keys = try? c.decodeIfPresent(Bool.self, forKey: .keys)
        self.agents = try? c.decodeIfPresent(Bool.self, forKey: .agents)
        self.library = try? c.decodeIfPresent(Bool.self, forKey: .library)
        self.skills = try? c.decodeIfPresent(Bool.self, forKey: .skills)
        self.mcp = try? c.decodeIfPresent(Bool.self, forKey: .mcp)
        self.memory = try? c.decodeIfPresent(Bool.self, forKey: .memory)
        self.providers = try? c.decodeIfPresent(Bool.self, forKey: .providers)
        self.settings = try? c.decodeIfPresent(Bool.self, forKey: .settings)
        self.profiles = try? c.decodeIfPresent(Bool.self, forKey: .profiles)
        self.usage = try? c.decodeIfPresent(Bool.self, forKey: .usage)
        self.signIns = try? c.decodeIfPresent(Bool.self, forKey: .signIns)
        self.agentFiles = try? c.decodeIfPresent(Bool.self, forKey: .agentFiles)
        self.auto = try? c.decodeIfPresent(Int.self, forKey: .auto)
        self.followServer = try? c.decodeIfPresent(Bool.self, forKey: .followServer)
        self.last = try? c.decodeIfPresent(String.self, forKey: .last)
        self.error = try? c.decodeIfPresent(String.self, forKey: .error)
        self.notice = try? c.decodeIfPresent(String.self, forKey: .notice)
        self.undo = try? c.decodeIfPresent(Bool.self, forKey: .undo)
        self.applied = try? c.decodeIfPresent(DavSyncAppliedDTO.self, forKey: .applied)
    }
}

struct DavSyncAppliedDTO: Codable, Sendable, Hashable {
    var at: String?
    var parts: [String]?
}

struct DavSyncPlanDTO: Codable, Sendable, Hashable {
    var token: String?
    var upload: [String]?
    var download: [String]?
    var nothing: Bool?
    var summary: String?
    var raw: JSONValue?

    enum CodingKeys: String, CodingKey {
        case token, upload, download, nothing, summary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.token = try? c.decodeIfPresent(String.self, forKey: .token)
        self.upload = try? c.decodeIfPresent([String].self, forKey: .upload)
        self.download = try? c.decodeIfPresent([String].self, forKey: .download)
        self.nothing = try? c.decodeIfPresent(Bool.self, forKey: .nothing)
        self.summary = try? c.decodeIfPresent(String.self, forKey: .summary)
        self.raw = try? JSONValue(from: decoder)
    }
}

// MARK: - 从其他应用导入供应商（GET /api/importapps）

struct ImportAppSourceDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var icon: String?
    var path: String?
    var items: [ImportAppItemDTO]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        self.name = (try? c.decode(String.self, forKey: .name)) ?? id
        self.icon = try? c.decodeIfPresent(String.self, forKey: .icon)
        self.path = try? c.decodeIfPresent(String.self, forKey: .path)
        self.items = (try? c.decode([ImportAppItemDTO].self, forKey: .items)) ?? []
    }
}

struct ImportAppItemDTO: Codable, Sendable, Identifiable, Hashable {
    var ref: String
    var fingerprint: String?
    var status: String?
    var skip: String?
    var off: String?
    var keyOf: String?
    var reserved: Bool?
    var provider: ImportAppProviderSummaryDTO?

    var id: String { fingerprint ?? ref }

    var isSelectable: Bool {
        (skip ?? "").isEmpty && status != "same"
    }
}

struct ImportAppProviderSummaryDTO: Codable, Sendable, Hashable {
    var id: String?
    var name: String?
    var preset: String?
    var key: String?
    var chat: String?
    var anthropic: String?
    var responses: String?
    var gemini: String?

    var displayName: String {
        if let name, !name.isEmpty { return name }
        if let id, !id.isEmpty { return id }
        return preset ?? "Provider"
    }
}

// MARK: - 搜索 API、每日签到与自定义脱敏规则

struct SearchAPIItemDTO: Codable, Sendable, Identifiable, Hashable {
    var vendor: String
    var name: String
    var key: String?
    var url: String?
    var ready: Bool?
    var keys: Int?
    var pick: String?
    var quota: Bool?
    var off: Bool?
    var mix: Bool?
    var keyList: [SearchKeyItemDTO]?

    var id: String { vendor }
}

struct SearchKeyItemDTO: Codable, Sendable, Identifiable, Hashable {
    var ref: String
    var masked: String
    var off: Bool?
    var rest: String?
    var restUntil: String?

    var id: String { ref }
}

struct SearchVendorDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var url: String?
    var keysUrl: String?
    var needsURL: Bool?
    var noKey: Bool?
}

struct SearchChoiceDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var icon: String?
    var small: String?
    var smallName: String?
    var models: [ModelRefOptionDTO]?
    var service: Bool?
}

struct CheckinAccountDTO: Codable, Sendable, Identifiable, Hashable {
    var key: String
    var by: String
    var user: String
    var name: String?
    var on: Bool

    var id: String { "\(by)|\(key)" }
    var displayName: String { (name?.isEmpty == false ? name! : user) }
}

struct CheckinResultItemDTO: Codable, Sendable, Identifiable, Hashable {
    var account: String?
    var user: String?
    var name: String?
    var ok: Bool?
    var already: Bool?
    var pending: Bool?
    var message: String?
    var error: String?
    var at: String?

    var id: String { "\(account ?? user ?? "")|\(at ?? "")|\(message ?? "")" }
    var displayName: String { name ?? account ?? user ?? "" }
}

struct PluginCheckinDTO: Codable, Sendable, Identifiable, Hashable {
    var provider: String
    var name: String?
    var icon: String?
    var on: Bool?
    var results: [CheckinResultItemDTO]?

    var id: String { provider }
    var displayName: String { (name?.isEmpty == false ? name! : provider) }
}

struct RelayCheckinDTO: Codable, Sendable, Identifiable, Hashable {
    var provider: String
    var name: String?
    var icon: String?
    var on: Bool?
    var results: [CheckinResultItemDTO]?

    var id: String { provider }
    var displayName: String { (name?.isEmpty == false ? name! : provider) }
}

struct RedactRuleDTO: Codable, Sendable, Identifiable, Hashable {
    var ruleID: String?
    var name: String
    var pattern: String
    var kind: String?
    var action: String?
    var off: Bool?

    var id: String { ruleID ?? "\(name)|\(pattern)" }

    enum CodingKeys: String, CodingKey {
        case ruleID = "id"
        case name, pattern, kind, action, off
    }
}
