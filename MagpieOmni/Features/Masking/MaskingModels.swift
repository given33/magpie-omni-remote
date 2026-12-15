import Foundation
import Observation
import SwiftUI

// MARK: - 脱敏概览

/// `GET /api/masking/summary?days=`（upstream `maskrec.Summary`）。
struct MaskingSummaryDTO: Codable, Sendable {
    var days: [MaskingDayDTO] = []
    var requests: Int = 0
    var n: Int = 0
    var distinct: Int = 0
    var warned: Int?
    var blocked: Int?
    var putBack: Int?
    var notPutBack: Int?
    var hours: [Int] = []
    var kinds: [MaskingCountDTO] = []
    var by: [String: Int]?
    var agents: [MaskingCountDTO] = []
    var providers: [MaskingCountDTO] = []
    var values: [MaskingSeenDTO] = []
    var checked: [MaskingCheckedDTO] = []
    var since: String?

    enum CodingKeys: String, CodingKey {
        case days, requests, n, distinct, warned, blocked, putBack, notPutBack
        case hours, kinds, by, agents, providers, values, checked, since
    }

    init(
        days: [MaskingDayDTO] = [],
        requests: Int = 0,
        n: Int = 0,
        distinct: Int = 0,
        warned: Int? = nil,
        blocked: Int? = nil,
        putBack: Int? = nil,
        notPutBack: Int? = nil,
        hours: [Int] = [],
        kinds: [MaskingCountDTO] = [],
        by: [String: Int]? = nil,
        agents: [MaskingCountDTO] = [],
        providers: [MaskingCountDTO] = [],
        values: [MaskingSeenDTO] = [],
        checked: [MaskingCheckedDTO] = [],
        since: String? = nil
    ) {
        self.days = days
        self.requests = requests
        self.n = n
        self.distinct = distinct
        self.warned = warned
        self.blocked = blocked
        self.putBack = putBack
        self.notPutBack = notPutBack
        self.hours = hours
        self.kinds = kinds
        self.by = by
        self.agents = agents
        self.providers = providers
        self.values = values
        self.checked = checked
        self.since = since
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.days = (try? c.decode([MaskingDayDTO].self, forKey: .days)) ?? []
        self.requests = (try? c.decode(Int.self, forKey: .requests)) ?? 0
        self.n = (try? c.decode(Int.self, forKey: .n)) ?? 0
        self.distinct = (try? c.decode(Int.self, forKey: .distinct)) ?? 0
        self.warned = try? c.decodeIfPresent(Int.self, forKey: .warned)
        self.blocked = try? c.decodeIfPresent(Int.self, forKey: .blocked)
        self.putBack = try? c.decodeIfPresent(Int.self, forKey: .putBack)
        self.notPutBack = try? c.decodeIfPresent(Int.self, forKey: .notPutBack)
        self.hours = (try? c.decode([Int].self, forKey: .hours)) ?? []
        self.kinds = (try? c.decode([MaskingCountDTO].self, forKey: .kinds)) ?? []
        self.by = try? c.decodeIfPresent([String: Int].self, forKey: .by)
        self.agents = (try? c.decode([MaskingCountDTO].self, forKey: .agents)) ?? []
        self.providers = (try? c.decode([MaskingCountDTO].self, forKey: .providers)) ?? []
        self.values = (try? c.decode([MaskingSeenDTO].self, forKey: .values)) ?? []
        self.checked = (try? c.decode([MaskingCheckedDTO].self, forKey: .checked)) ?? []
        self.since = try? c.decodeIfPresent(String.self, forKey: .since)
    }
}

/// 每个 Agent 被脱敏器审查过的轮次统计（`maskrec.Looked`）。
struct MaskingCheckedDTO: Codable, Sendable, Identifiable, Hashable {
    var name: String
    var looked: Int
    var masked: Int
    var whole: Int?
    var rules: Int?

    var id: String { name }

    enum CodingKeys: String, CodingKey { case name, looked, masked, whole, rules }

    init(name: String, looked: Int, masked: Int, whole: Int? = nil, rules: Int? = nil) {
        self.name = name
        self.looked = looked
        self.masked = masked
        self.whole = whole
        self.rules = rules
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.looked = (try? c.decode(Int.self, forKey: .looked)) ?? 0
        self.masked = (try? c.decode(Int.self, forKey: .masked)) ?? 0
        self.whole = try? c.decodeIfPresent(Int.self, forKey: .whole)
        self.rules = try? c.decodeIfPresent(Int.self, forKey: .rules)
    }
}

struct MaskingDayDTO: Codable, Sendable, Identifiable, Hashable {
    var day: String
    var requests: Int
    var n: Int
    var distinct: Int

    var id: String { day }
}

struct MaskingCountDTO: Codable, Sendable, Identifiable, Hashable {
    var name: String
    var n: Int
    var distinct: Int?

    var id: String { name }
}

struct MaskingSeenDTO: Codable, Sendable, Identifiable, Hashable {
    var p: String
    var kind: String
    var by: String
    var head: String?
    var len: Int
    var n: Int
    var requests: Int
    var last: String?

    var id: String { p }

    var lastDate: Date? {
        guard let last else { return nil }
        return MagpieDateFormat.parseISO8601(last)
    }
}

// MARK: - 脱敏记录

/// `GET /api/masking/records`。
struct MaskingRecordsResponseDTO: Codable, Sendable {
    var records: [MaskingRecordDTO] = []
    var more: Bool = false
    var unknown: Bool?

    enum CodingKeys: String, CodingKey { case records, more, unknown }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.records = (try? c.decode([MaskingRecordDTO].self, forKey: .records)) ?? []
        self.more = (try? c.decode(Bool.self, forKey: .more)) ?? false
        self.unknown = try? c.decodeIfPresent(Bool.self, forKey: .unknown)
    }
}

struct MaskingRecordDTO: Codable, Sendable, Identifiable, Hashable {
    var key: String
    var t: String?
    var route: Int64?
    var what: String?
    var agent: String?
    var session: String?
    var provider: String?
    var model: String?
    var n: Int
    var values: [MaskingValueDTO]?
    var hits: [String]?
    var blocked: Bool?
    var took: Int64?
    var snips: [String: String]?
    var back: [String: Int]?

    var id: String { key }
    var isBlocked: Bool { blocked ?? false }

    var totalRestored: Int {
        (back ?? [:]).values.reduce(0, +)
    }

    var date: Date? {
        guard let t else { return nil }
        return MagpieDateFormat.parseISO8601(t)
    }

    /// 按类型汇总本条请求脱敏次数，搜索命中的类型排在最前。
    var rankedKindCounts: [(kind: String, count: Int, isHit: Bool)] {
        var counts: [String: Int] = [:]
        var hitKinds: Set<String> = []
        let hitSet = Set(hits ?? [])
        for v in values ?? [] {
            counts[v.k, default: 0] += max(1, v.n)
            if hitSet.contains(v.p) {
                hitKinds.insert(v.k)
            }
        }
        return counts
            .map { (kind: $0.key, count: $0.value, isHit: hitKinds.contains($0.key)) }
            .sorted { lhs, rhs in
                if lhs.isHit != rhs.isHit { return lhs.isHit }
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.kind < rhs.kind
            }
    }
}

struct MaskingValueDTO: Codable, Sendable, Identifiable, Hashable {
    var p: String
    var k: String
    var b: String
    var h: String?
    var l: Int
    var n: Int
    var a: String?
    var known: Bool?

    var id: String { p }
    /// masked（默认）/ warn（明文放行并记录）/ block（拦截请求）。
    var action: String { a ?? "" }
}

// MARK: - 脱敏预览

/// `POST /api/masking/preview`。
struct MaskingPreviewDTO: Codable, Sendable {
    var text: String
    var hits: [MaskingHitDTO] = []
    var off: Bool?

    enum CodingKeys: String, CodingKey { case text, hits, off }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.text = (try? c.decode(String.self, forKey: .text)) ?? ""
        self.hits = (try? c.decode([MaskingHitDTO].self, forKey: .hits)) ?? []
        self.off = try? c.decodeIfPresent(Bool.self, forKey: .off)
    }
}

struct MaskingHitDTO: Codable, Sendable, Identifiable, Hashable {
    var kind: String
    var by: String
    var action: String?
    var placeholder: String
    var head: String?
    var len: Int

    var id: String { placeholder + kind }
}

// MARK: - 筛选与视图模式

enum MaskingListMode: String, CaseIterable, Identifiable {
    case requests
    case values

    var id: String { rawValue }
}

enum MaskingFacet: String, CaseIterable, Identifiable {
    case all = ""
    case secret
    case rule = "rule"
    case model = "model"
    case blocked = "blocked"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return String(localized: "全部")
        case .secret: return String(localized: "机密")
        case .rule: return String(localized: "规则")
        case .model: return String(localized: "本地模型")
        case .blocked: return String(localized: "已拦截")
        }
    }

    var dotColor: Color {
        switch self {
        case .all: return MagpieTheme.accent
        case .secret: return MagpieTheme.accent
        case .rule: return MagpieTheme.textMuted
        case .model: return MagpieTheme.purple
        case .blocked: return MagpieTheme.red
        }
    }

    func count(in summary: MaskingSummaryDTO) -> Int {
        switch self {
        case .all:
            return summary.n
        case .secret:
            return summary.kinds
                .filter { MaskingFormat.secretKinds.contains($0.name.uppercased()) }
                .reduce(0) { $0 + $1.n }
        case .rule:
            return summary.by?["rule"] ?? 0
        case .model:
            return summary.by?["model"] ?? 0
        case .blocked:
            return summary.blocked ?? 0
        }
    }
}

// MARK: - 格式化与色彩辅助

enum MaskingFormat {
    static let secretKinds: [String] = ["API_KEY", "PRIVATE_KEY", "TOKEN", "PASSWORD", "SECRET"]

    static let palette: [Color] = [
        MagpieTheme.accent,
        MagpieTheme.cyan,
        MagpieTheme.green,
        MagpieTheme.purple,
        MagpieTheme.amber,
        Color(hex: "ec4899"),
        MagpieTheme.red
    ]

    static func kindColor(_ kind: String, in kinds: [MaskingCountDTO] = []) -> Color {
        if let idx = kinds.firstIndex(where: { $0.name.caseInsensitiveCompare(kind) == .orderedSame }) {
            return palette[idx % palette.count]
        }
        var hash: UInt64 = 0
        for scalar in kind.unicodeScalars {
            hash = (hash &* 31) &+ UInt64(scalar.value)
        }
        return palette[Int(hash % UInt64(palette.count))]
    }

    static func kindName(_ kind: String) -> String {
        switch kind.uppercased() {
        case "API_KEY": return String(localized: "API Key")
        case "PRIVATE_KEY": return String(localized: "私钥")
        case "PASSWORD": return String(localized: "密码")
        case "TOKEN": return String(localized: "Token")
        case "EMAIL": return String(localized: "邮箱")
        case "PHONE": return String(localized: "电话")
        case "SSN", "ID_CARD": return String(localized: "证件号")
        case "CARD", "BANK_CARD": return String(localized: "银行卡")
        case "IP": return String(localized: "IP 地址")
        case "HOME", "ADDRESS": return String(localized: "住址")
        case "PERSON": return String(localized: "姓名")
        case "SECRET": return String(localized: "机密")
        case "TERM": return String(localized: "敏感词")
        default:
            return kind
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
        }
    }

    static func byName(_ by: String) -> String {
        switch by {
        case "rule": return String(localized: "内置规则")
        case "yours": return String(localized: "自定义规则")
        case "word": return String(localized: "你的词表")
        case "model": return String(localized: "本地模型")
        case "known": return String(localized: "已知密钥")
        default: return by
        }
    }

    static func whatName(_ what: String) -> String {
        switch what.lowercased() {
        case "search": return String(localized: "联网搜索")
        case "image": return String(localized: "图片")
        case "video": return String(localized: "视频")
        case "decide": return "System One"
        case "embeddings": return "Embeddings"
        case "audio": return String(localized: "音频")
        default: return what
        }
    }

    /// 紧凑数值格式（与官方 `fmtN` 一致：`< 1000` 显示原数，`>= 1000` 显示 `1.9K` / `42.1K`）。
    static func compact(_ n: Int) -> String {
        let absN = abs(n)
        if absN >= 1_000_000 {
            let v = Double(n) / 1_000_000.0
            return String(format: absN >= 10_000_000 ? "%.0fM" : "%.1fM", v)
        }
        if absN >= 1_000 {
            let v = Double(n) / 1_000.0
            return String(format: absN >= 100_000 ? "%.0fK" : "%.1fK", v)
        }
        return "\(n)"
    }

    /// 带千位分隔符的完整整数（如 `42,513`）。
    static func grouping(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    /// 脱敏外观预览（与官方 `maskShape` 一致：保留前缀，其余以 `•` 代替，最多 8 个点）。
    static func shape(head: String?, len: Int) -> String {
        let prefix = head ?? ""
        let rest = max(1, min(len - prefix.count, 8))
        return prefix + String(repeating: "•", count: rest)
    }

    /// 微秒耗时格式化（与官方 `maskTook` 一致）。
    static func took(_ microseconds: Int64) -> String {
        if microseconds >= 1_000_000 {
            return String(format: "%.1f s", Double(microseconds) / 1_000_000)
        }
        if microseconds >= 1_000 {
            let ms = Double(microseconds) / 1_000
            return String(format: ms >= 10 ? "%.0f ms" : "%.1f ms", ms)
        }
        return "\(max(1, microseconds)) µs"
    }

    static func relative(_ date: Date?) -> String {
        guard let date else { return "—" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: Date())
    }

    static func timeHM(_ date: Date?) -> String {
        guard let date else { return "--:--" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func dayLabel(isoDay: String, isLast: Bool) -> String {
        if isLast { return String(localized: "今天") }
        let inFmt = DateFormatter()
        inFmt.dateFormat = "yyyy-MM-dd"
        guard let date = inFmt.date(from: isoDay) else { return isoDay }
        let outFmt = DateFormatter()
        outFmt.setLocalizedDateFormatFromTemplate("MMMd")
        return outFmt.string(from: date)
    }

    static func recordDaySectionTitle(_ date: Date?) -> String {
        guard let date else { return String(localized: "较早") }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return String(localized: "今天") }
        if cal.isDateInYesterday(date) { return String(localized: "昨天") }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EMMMd")
        return f.string(from: date)
    }

    static func recordDayKey(_ date: Date?) -> String {
        guard let date else { return "unknown" }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}

// MARK: - ViewModel

@Observable
@MainActor
final class MaskingViewModel {
    var summary: MaskingSummaryDTO?
    var records: [MaskingRecordDTO] = []
    var providerDirectory: [String: (name: String, icon: String?)] = [:]
    var hasMore = false
    var isLoading = false
    var isLoadingMore = false
    var isClearing = false
    var isToggling = false
    var errorMessage: String?

    var preview: MaskingPreviewDTO?
    var isPreviewing = false
    var previewError: String?

    var days = 7
    var mode: MaskingListMode = .requests
    var facet: MaskingFacet = .all
    var kindFilter = ""
    var agentFilter = ""
    var providerFilter = ""
    var query = ""
    var hasUnknownSearchValues = false

    /// 记住关闭脱敏前的「个人信息 (PII)」开关状态，再次一键开启时按原样恢复。
    private var rememberedPersonal = false

    var blockedOnly: Bool {
        get { facet == .blocked }
        set { facet = newValue ? .blocked : .all }
    }

    var hasActiveNarrowing: Bool {
        facet != .all || !kindFilter.isEmpty || !agentFilter.isEmpty || !providerFilter.isEmpty || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func resolveAgent(_ id: String?, in app: AppModel) -> (name: String, icon: String?) {
        guard let id, !id.isEmpty else { return (String(localized: "未知"), nil) }
        if id == "other" { return (String(localized: "其他"), nil) }
        if let found = app.state?.agents.first(where: { $0.id == id }) {
            return (found.name, found.icon)
        }
        switch id.lowercased() {
        case "claude", "claudecode", "claude-code":
            return ("Claude Code", "claudecode-color")
        case "codex":
            return ("Codex", "codex-color")
        case "cursor":
            return ("Cursor", "cursor")
        case "opencode":
            return ("OpenCode", "opencode")
        case "gemini", "geminicli":
            return ("Gemini CLI", "geminicli-color")
        default:
            return (id, id)
        }
    }

    func resolveProvider(_ id: String?) -> (name: String, icon: String?) {
        guard let id, !id.isEmpty else { return (String(localized: "厂商"), nil) }
        if let found = providerDirectory[id] {
            return found
        }
        return (id, id)
    }

    func load(client: MagpieAPIClient) async {
        isLoading = true
        errorMessage = nil

        if providerDirectory.isEmpty {
            Task { await loadProviderDirectory(client: client) }
        }

        async let summaryTask: MaskingSummaryDTO = client.send(
            .get("/api/masking/summary", query: [URLQueryItem(name: "days", value: "\(days)")]),
            as: MaskingSummaryDTO.self
        )
        async let recordsTask: MaskingRecordsResponseDTO = client.send(
            .get("/api/masking/records", query: recordQuery(before: nil)),
            as: MaskingRecordsResponseDTO.self
        )

        do {
            let (s, r) = try await (summaryTask, recordsTask)
            summary = s
            records = r.records
            hasMore = r.more
            hasUnknownSearchValues = r.unknown == true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    /// 后台 15 秒静默轮询刷新（对应原版「● 实时」）。
    func pollSilently(client: MagpieAPIClient) async {
        guard !isLoading, !isLoadingMore, !isClearing else { return }
        if let s = try? await client.send(
            .get("/api/masking/summary", query: [URLQueryItem(name: "days", value: "\(days)")]),
            as: MaskingSummaryDTO.self
        ) {
            summary = s
        }
        if let r = try? await client.send(
            .get("/api/masking/records", query: recordQuery(before: nil)),
            as: MaskingRecordsResponseDTO.self
        ) {
            if records.isEmpty {
                records = r.records
                hasMore = r.more
            } else if let firstKey = Int64(records[0].key) {
                let newer = r.records.filter { (Int64($0.key) ?? 0) > firstKey }
                if !newer.isEmpty {
                    records = newer + records
                }
            }
        }
    }

    func loadProviderDirectory(client: MagpieAPIClient) async {
        if let resp = try? await client.send(.get("/api/providers"), as: ProvidersResponseDTO.self, timeout: 30) {
            var map: [String: (name: String, icon: String?)] = [:]
            for p in resp.providers {
                map[p.id] = (p.name.isEmpty ? p.id : p.name, p.icon ?? p.preset ?? p.id)
            }
            providerDirectory = map
        }
    }

    func reloadRecords(client: MagpieAPIClient) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let r: MaskingRecordsResponseDTO = try await client.send(
                .get("/api/masking/records", query: recordQuery(before: nil)),
                as: MaskingRecordsResponseDTO.self
            )
            records = r.records
            hasMore = r.more
            hasUnknownSearchValues = r.unknown == true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func loadMore(client: MagpieAPIClient) async {
        guard hasMore, !isLoadingMore, let last = records.last else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let r: MaskingRecordsResponseDTO = try await client.send(
                .get("/api/masking/records", query: recordQuery(before: last.key)),
                as: MaskingRecordsResponseDTO.self
            )
            records.append(contentsOf: r.records)
            hasMore = r.more
            if r.unknown == true { hasUnknownSearchValues = true }
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 头部一键开启或关闭脱敏（对齐原版 `maskTurnOn` / `maskOffButton`）。
    func setMaskingEnabled(client: MagpieAPIClient, app: AppModel, enable: Bool) async {
        isToggling = true
        defer { isToggling = false }
        if !enable {
            rememberedPersonal = app.state?.settings?.redactPersonal == true
            _ = try? await client.patchSettings(key: "redact", value: false)
            if rememberedPersonal {
                _ = try? await client.patchSettings(key: "redactPersonal", value: false)
            }
        } else {
            _ = try? await client.patchSettings(key: "redact", value: true)
            if rememberedPersonal {
                _ = try? await client.patchSettings(key: "redactPersonal", value: true)
                rememberedPersonal = false
            }
        }
        await app.refresh()
        MagpieHaptics.success()
    }

    /// 将被拦截的类型改为「脱敏发送」（`POST /api/settings/redact-actions`）。
    func switchKindsToMask(client: MagpieAPIClient, app: AppModel, kinds: [String]) async -> Bool {
        guard !kinds.isEmpty else { return false }
        var actions = app.state?.settings?.redactActions ?? [:]
        for k in kinds {
            actions[k] = "mask"
        }
        do {
            struct Body: Encodable { let actions: [String: String] }
            let updated: SettingsDTO = try await client.send(
                .post("/api/settings/redact-actions", body: Body(actions: actions)),
                as: SettingsDTO.self
            )
            app.syncSettings(updated)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func runPreview(client: MagpieAPIClient, text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            preview = nil
            return
        }
        isPreviewing = true
        previewError = nil
        defer { isPreviewing = false }
        do {
            struct Body: Encodable { var text: String }
            let result: MaskingPreviewDTO = try await client.send(
                .post("/api/masking/preview", body: Body(text: text)),
                as: MaskingPreviewDTO.self
            )
            preview = result
        } catch {
            previewError = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func clearRecords(client: MagpieAPIClient) async -> Bool {
        isClearing = true
        defer { isClearing = false }
        do {
            _ = try await client.sendData(Endpoint.post("/api/masking/clear"))
            records = []
            hasMore = false
            summary = try await client.send(
                .get("/api/masking/summary", query: [URLQueryItem(name: "days", value: "\(days)")]),
                as: MaskingSummaryDTO.self
            )
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func fetchSent(client: MagpieAPIClient, key: String) async -> String? {
        do {
            struct Response: Codable { var body: String? }
            let res: Response = try await client.send(
                .get("/api/masking/sent", query: [URLQueryItem(name: "key", value: key)]),
                as: Response.self
            )
            return res.body
        } catch {
            return nil
        }
    }

    func fetchRecord(client: MagpieAPIClient, key: String) async -> MaskingRecordDTO? {
        try? await client.send(
            .get("/api/masking/record", query: [URLQueryItem(name: "key", value: key)]),
            as: MaskingRecordDTO.self
        )
    }

    func revealValue(client: MagpieAPIClient, placeholder: String) async -> String? {
        struct Response: Decodable { var value: String? }
        let res = try? await client.send(
            .get("/api/masking/value", query: [URLQueryItem(name: "p", value: placeholder)]),
            as: Response.self
        )
        return res?.value
    }

    func revealValues(client: MagpieAPIClient, placeholders: [String]) async -> [String: String] {
        guard !placeholders.isEmpty else { return [:] }
        struct Body: Encodable { var ps: [String] }
        struct Response: Decodable { var values: [String: String]? }
        let res = try? await client.send(
            .post("/api/masking/values", body: Body(ps: placeholders)),
            as: Response.self
        )
        return res?.values ?? [:]
    }

    func allow(client: MagpieAPIClient, placeholder: String) async -> Bool {
        do {
            struct Body: Encodable { var p: String }
            _ = try await client.sendData(try Endpoint.post("/api/masking/allow", body: Body(p: placeholder)))
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func importMaskingSettings(client: MagpieAPIClient, text: String) async -> SettingsDTO? {
        do {
            struct Body: Encodable { var text: String }
            return try await client.send(
                try Endpoint.post("/api/masking/import", body: Body(text: text)),
                as: SettingsDTO.self
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 供「按值」模式按当前 Facet 与 kindFilter 过滤后的高频脱敏值排行。
    var filteredTopValues: [MaskingSeenDTO] {
        guard let values = summary?.values else { return [] }
        return values.filter { v in
            if !kindFilter.isEmpty && v.kind != kindFilter { return false }
            switch facet {
            case .all: return true
            case .secret: return MaskingFormat.secretKinds.contains(v.kind.uppercased())
            case .rule: return v.by == "rule"
            case .model: return v.by == "model"
            case .blocked: return false
            }
        }
    }

    /// 供「按请求」模式按天分组的记录数组（保持服务端倒序）。
    var groupedRecords: [(dayKey: String, title: String, items: [MaskingRecordDTO])] {
        var order: [String] = []
        var titles: [String: String] = [:]
        var buckets: [String: [MaskingRecordDTO]] = [:]
        for r in records {
            let dk = MaskingFormat.recordDayKey(r.date)
            if buckets[dk] == nil {
                order.append(dk)
                titles[dk] = MaskingFormat.recordDaySectionTitle(r.date)
            }
            buckets[dk, default: []].append(r)
        }
        return order.map { dk in
            (dayKey: dk, title: titles[dk] ?? dk, items: buckets[dk] ?? [])
        }
    }

    private func recordQuery(before: String?) -> [URLQueryItem] {
        var q = [URLQueryItem(name: "limit", value: "40")]
        if let before { q.append(URLQueryItem(name: "before", value: before)) }
        if !kindFilter.isEmpty {
            q.append(URLQueryItem(name: "kind", value: kindFilter))
        } else if facet == .secret {
            q.append(URLQueryItem(name: "kind", value: MaskingFormat.secretKinds.joined(separator: ",")))
        }
        if facet == .rule || facet == .model {
            q.append(URLQueryItem(name: "by", value: facet.rawValue))
        }
        if facet == .blocked {
            q.append(URLQueryItem(name: "blocked", value: "1"))
        }
        if !agentFilter.isEmpty { q.append(URLQueryItem(name: "agent", value: agentFilter)) }
        if !providerFilter.isEmpty { q.append(URLQueryItem(name: "provider", value: providerFilter)) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { q.append(URLQueryItem(name: "q", value: trimmed)) }
        return q
    }
}
