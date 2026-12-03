import Foundation

/// magpie `settings.Settings` 的核心与扩展模型：1:1 对齐官方设置项。
/// 具备高度健壮的容错解码设计，对任意未知或类型变动字段平滑兜底，杜绝解析崩溃。
struct SettingsDTO: Codable, Sendable, Hashable {
    // 通用外观与偏好
    var name: String?
    var nameEnv: String?
    var theme: String?
    var lang: String?
    var currency: String?
    var tray: String?
    var sessionTerminal: String?
    var updateEvery: Int?
    var updateChannel: String?
    var textSize: Int?
    var dayStart: Int?
    var quotaLeft: Bool?
    var chineseUnits: Bool?
    var contrast: String?
    var inUncached: Bool?
    var timeZone: String?

    // 网络与共享
    var lan: Bool?
    var lanKeyId: String?
    var gatewayConversations: Bool?
    var proxyNow: String?
    var proxySource: String?
    var proxies: [SavedProxyDTO]?

    // 隐私与脱敏
    var redact: Bool?
    var redactPersonal: Bool?
    var redactModel: Bool?
    var redactShape: Bool?
    var redactModelName: String?
    var redactModelDir: String?
    var redactWordsAnyCase: Bool?
    var hideRequestText: Bool?
    var maskingPrint: String?
    var maskingSet: JSONValue?
    var agentTelemetryOff: Bool?

    // 专属优化与状态
    var claudeCacheEnabled: Bool?
    var claudeCacheKnobs: [ClaudeCacheKnobDTO]?
    var claudeAttributionOff: Bool?
    var claudeAttributionRaw: String?
    var claudeNoExtraUsage: Bool?
    var claudeRegionHold: Bool?
    var claudeWaysOut: [String]?
    var visionAutoModel: String?
    var imageResolution: String?
    var bareModelIDs: Bool?
    var bareModelIDsOnly: Bool?
    var codexSuggestions: String?
    var codexResetDaysLeast: Int?
    var codexResetDaysMost: Int?
    var codexResetWait: Int?
    var agentCompactPcts: [String: Int]?
    var picksJoin: [String]?
    var modelUpstreams: [String: String]?
    var routerAllTools: Bool?
    var routerNoCode: Bool?
    var requestArchiveMB: Int?
    var trayAnthropicMark: Bool?
    var version: String?
    var gateway: String?
    var dir: String?

    // 推送告警通道（密钥不回传，仅回传已设置标志）
    var barkKeySet: Bool?
    var barkServer: String?
    var barkDaily: String?
    var telegramChat: String?
    var telegramSet: Bool?
    var telegramAPI: String?
    var discordSet: Bool?
    var pushoverSet: Bool?

    // 官方设置页其余可确认的开关与状态
    var awake: Bool?
    var fullContext: Bool?
    var codexAgentsV1: Bool?
    var trayUsageEvery: Int?
    var quotaReads: String?
    var plainNames: Bool?
    var gpuRendering: Bool?
    var inContainer: Bool?

    // 列表排序与折叠偏好（由 `/api/agents/arrange` 与 `/api/usage/arrange` 维护）
    var agentOrder: [String]?
    var agentsHidden: [String]?
    var agentsShown: [String]?
    var usageOrder: [String]?

    // 可观测性（OTLP 导出，官方 otel 插件）
    var otel: OtelSettingsDTO?
    /// `/api/settings` 附带的美元→人民币汇率快照。
    var fx: FXDTO?
    /// 全局禁用模型列表（id 或 glob，`POST /api/settings/disabled-models`）。
    var disabledModels: [String]?
    /// 网关运行模式（`"on"` / `"off"` / `""` 自动，`POST /api/settings/gateway-mode`）。
    var gatewayMode: String?
    /// 请求归档开关（云端 S3 或本地磁盘）。
    var requestArchive: Bool?
    var requestArchiveLocal: Bool?
    /// mTLS 客户端证书双向认证状态及已签发证书列表。
    var mtls: Bool?
    var mtlsCerts: [MTLSCertDTO]?
    var mtlsError: String?
    var mtlsSaved: String?
    /// 网络共享接入密码是否已设置（`POST /api/settings/join`）。
    var joinOn: Bool?
    /// 配置目录被权限阻塞的路径（`POST /api/config/repair`）。
    var configBlocked: String?
    /// 公开访问地址（`MAGPIE_PUBLIC_URL`）。
    var publicURL: String?
    var onNetwork: Bool?

    init(
        theme: String? = nil,
        lang: String? = nil,
        currency: String? = nil,
        tray: String? = nil,
        sessionTerminal: String? = nil,
        updateEvery: Int? = nil,
        textSize: Int? = nil,
        lan: Bool? = nil,
        lanKeyId: String? = nil,
        gatewayConversations: Bool? = nil,
        redact: Bool? = nil,
        redactPersonal: Bool? = nil,
        redactModel: Bool? = nil,
        claudeCacheEnabled: Bool? = nil,
        claudeAttributionOff: Bool? = nil,
        visionAutoModel: String? = nil,
        version: String? = nil,
        gateway: String? = nil,
        dir: String? = nil
    ) {
        self.theme = theme
        self.lang = lang
        self.currency = currency
        self.tray = tray
        self.sessionTerminal = sessionTerminal
        self.updateEvery = updateEvery
        self.textSize = textSize
        self.dayStart = nil
        self.quotaLeft = nil
        self.chineseUnits = nil
        self.lan = lan
        self.lanKeyId = lanKeyId
        self.gatewayConversations = gatewayConversations
        self.redact = redact
        self.redactPersonal = redactPersonal
        self.redactModel = redactModel
        self.redactShape = nil
        self.redactModelName = nil
        self.claudeCacheEnabled = claudeCacheEnabled
        self.claudeAttributionOff = claudeAttributionOff
        self.claudeAttributionRaw = nil
        self.visionAutoModel = visionAutoModel
        self.version = version
        self.gateway = gateway
        self.dir = dir
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.name = try? container.decodeIfPresent(String.self, forKey: .name)
        self.nameEnv = try? container.decodeIfPresent(String.self, forKey: .nameEnv)
        self.theme = try? container.decodeIfPresent(String.self, forKey: .theme)
        self.lang = try? container.decodeIfPresent(String.self, forKey: .lang)
        self.currency = try? container.decodeIfPresent(String.self, forKey: .currency)
        self.sessionTerminal = try? container.decodeIfPresent(String.self, forKey: .sessionTerminal)
        self.updateChannel = try? container.decodeIfPresent(String.self, forKey: .updateChannel)
        self.lan = try? container.decodeIfPresent(Bool.self, forKey: .lan)
        self.lanKeyId = try? container.decodeIfPresent(String.self, forKey: .lanKeyId)
        self.gatewayConversations = try? container.decodeIfPresent(Bool.self, forKey: .gatewayConversations)
        self.proxyNow = try? container.decodeIfPresent(String.self, forKey: .proxyNow)
        self.proxySource = try? container.decodeIfPresent(String.self, forKey: .proxySource)
        self.proxies = try? container.decodeIfPresent([SavedProxyDTO].self, forKey: .proxies)
        self.redact = try? container.decodeIfPresent(Bool.self, forKey: .redact)
        self.redactPersonal = try? container.decodeIfPresent(Bool.self, forKey: .redactPersonal)
        self.redactModel = try? container.decodeIfPresent(Bool.self, forKey: .redactModel)
        self.redactShape = try? container.decodeIfPresent(Bool.self, forKey: .redactShape)
        self.redactModelName = try? container.decodeIfPresent(String.self, forKey: .redactModelName)
        self.redactModelDir = try? container.decodeIfPresent(String.self, forKey: .redactModelDir)
        self.redactWordsAnyCase = try? container.decodeIfPresent(Bool.self, forKey: .redactWordsAnyCase)
        self.claudeNoExtraUsage = try? container.decodeIfPresent(Bool.self, forKey: .claudeNoExtraUsage)
        self.claudeRegionHold = try? container.decodeIfPresent(Bool.self, forKey: .claudeRegionHold)
        self.imageResolution = try? container.decodeIfPresent(String.self, forKey: .imageResolution)
        self.bareModelIDs = try? container.decodeIfPresent(Bool.self, forKey: .bareModelIDs)
        self.bareModelIDsOnly = try? container.decodeIfPresent(Bool.self, forKey: .bareModelIDsOnly)
        self.codexSuggestions = try? container.decodeIfPresent(String.self, forKey: .codexSuggestions)
        self.routerAllTools = try? container.decodeIfPresent(Bool.self, forKey: .routerAllTools)
        self.routerNoCode = try? container.decodeIfPresent(Bool.self, forKey: .routerNoCode)
        self.requestArchiveMB = try? container.decodeIfPresent(Int.self, forKey: .requestArchiveMB)
        self.trayAnthropicMark = try? container.decodeIfPresent(Bool.self, forKey: .trayAnthropicMark)
        self.version = try? container.decodeIfPresent(String.self, forKey: .version)
        self.gateway = try? container.decodeIfPresent(String.self, forKey: .gateway)
        self.dir = try? container.decodeIfPresent(String.self, forKey: .dir)
        self.textSize = try? container.decodeIfPresent(Int.self, forKey: .textSize)
        self.dayStart = try? container.decodeIfPresent(Int.self, forKey: .dayStart)
        self.quotaLeft = try? container.decodeIfPresent(Bool.self, forKey: .quotaLeft)
        self.chineseUnits = try? container.decodeIfPresent(Bool.self, forKey: .chineseUnits)
        self.contrast = try? container.decodeIfPresent(String.self, forKey: .contrast)
        self.inUncached = try? container.decodeIfPresent(Bool.self, forKey: .inUncached)
        self.timeZone = try? container.decodeIfPresent(String.self, forKey: .timeZone)
        self.hideRequestText = try? container.decodeIfPresent(Bool.self, forKey: .hideRequestText)
        self.agentTelemetryOff = try? container.decodeIfPresent(Bool.self, forKey: .agentTelemetryOff)
        self.claudeWaysOut = try? container.decodeIfPresent([String].self, forKey: .claudeWaysOut)
        self.codexResetDaysLeast = try? container.decodeIfPresent(Int.self, forKey: .codexResetDaysLeast)
        self.codexResetDaysMost = try? container.decodeIfPresent(Int.self, forKey: .codexResetDaysMost)
        self.codexResetWait = try? container.decodeIfPresent(Int.self, forKey: .codexResetWait)
        self.agentCompactPcts = try? container.decodeIfPresent([String: Int].self, forKey: .agentCompactPcts)
        self.picksJoin = try? container.decodeIfPresent([String].self, forKey: .picksJoin)
        self.modelUpstreams = try? container.decodeIfPresent([String: String].self, forKey: .modelUpstreams)
        self.maskingPrint = try? container.decodeIfPresent(String.self, forKey: .maskingPrint)
        self.maskingSet = try? container.decodeIfPresent(JSONValue.self, forKey: .maskingSet)
        self.barkKeySet = try? container.decodeIfPresent(Bool.self, forKey: .barkKeySet)
        self.barkServer = try? container.decodeIfPresent(String.self, forKey: .barkServer)
        self.barkDaily = try? container.decodeIfPresent(String.self, forKey: .barkDaily)
        self.telegramChat = try? container.decodeIfPresent(String.self, forKey: .telegramChat)
        self.telegramSet = try? container.decodeIfPresent(Bool.self, forKey: .telegramSet)
        self.telegramAPI = try? container.decodeIfPresent(String.self, forKey: .telegramAPI)
        self.discordSet = try? container.decodeIfPresent(Bool.self, forKey: .discordSet)
        self.pushoverSet = try? container.decodeIfPresent(Bool.self, forKey: .pushoverSet)
        self.gpuRendering = try? container.decodeIfPresent(Bool.self, forKey: .gpuRendering)
        self.inContainer = try? container.decodeIfPresent(Bool.self, forKey: .inContainer)

        // tray: 支持 String 或 Bool
        if let str = try? container.decodeIfPresent(String.self, forKey: .tray) {
            self.tray = str
        } else if let b = try? container.decodeIfPresent(Bool.self, forKey: .tray) {
            self.tray = b ? "true" : "false"
        }

        // updateEvery: 支持 Int 或 String
        if let i = try? container.decodeIfPresent(Int.self, forKey: .updateEvery) {
            self.updateEvery = i
        } else if let str = try? container.decodeIfPresent(String.self, forKey: .updateEvery), let i = Int(str) {
            self.updateEvery = i
        }

        // claudeCache: 在服务端可能是 list，也可能是 bool
        if let b = try? container.decodeIfPresent(Bool.self, forKey: .claudeCacheEnabled) {
            self.claudeCacheEnabled = b
        } else if let knobs = try? container.decodeIfPresent([ClaudeCacheKnobDTO].self, forKey: .claudeCacheEnabled) {
            self.claudeCacheKnobs = knobs
            self.claudeCacheEnabled = !knobs.isEmpty
        }

        // claudeAttribution: 在服务端可能是 "off" 或 bool
        self.claudeAttributionRaw = try? container.decodeIfPresent(String.self, forKey: .claudeAttributionOff)
        if let str = try? container.decodeIfPresent(String.self, forKey: .claudeAttributionOff) {
            self.claudeAttributionOff = (str != "off")
        } else if let b = try? container.decodeIfPresent(Bool.self, forKey: .claudeAttributionOff) {
            self.claudeAttributionOff = b
        }

        // visionAuto: 服务端为模型字符串 (如 "codex/gpt-6-luna")
        self.visionAutoModel = try? container.decodeIfPresent(String.self, forKey: .visionAutoModel)

        self.awake = try? container.decodeIfPresent(Bool.self, forKey: .awake)
        self.fullContext = try? container.decodeIfPresent(Bool.self, forKey: .fullContext)
        self.codexAgentsV1 = try? container.decodeIfPresent(Bool.self, forKey: .codexAgentsV1)
        self.trayUsageEvery = try? container.decodeIfPresent(Int.self, forKey: .trayUsageEvery)
        self.quotaReads = try? container.decodeIfPresent(String.self, forKey: .quotaReads)
        self.plainNames = try? container.decodeIfPresent(Bool.self, forKey: .plainNames)
        self.agentOrder = try? container.decodeIfPresent([String].self, forKey: .agentOrder)
        self.agentsHidden = try? container.decodeIfPresent([String].self, forKey: .agentsHidden)
        self.agentsShown = try? container.decodeIfPresent([String].self, forKey: .agentsShown)
        self.usageOrder = try? container.decodeIfPresent([String].self, forKey: .usageOrder)
        self.otel = try? container.decodeIfPresent(OtelSettingsDTO.self, forKey: .otel)
        self.fx = try? container.decodeIfPresent(FXDTO.self, forKey: .fx)
        self.disabledModels = try? container.decodeIfPresent([String].self, forKey: .disabledModels)
        self.gatewayMode = try? container.decodeIfPresent(String.self, forKey: .gatewayMode)
        self.requestArchive = try? container.decodeIfPresent(Bool.self, forKey: .requestArchive)
        self.requestArchiveLocal = try? container.decodeIfPresent(Bool.self, forKey: .requestArchiveLocal)
        self.mtls = try? container.decodeIfPresent(Bool.self, forKey: .mtls)
        self.mtlsCerts = try? container.decodeIfPresent([MTLSCertDTO].self, forKey: .mtlsCerts)
        self.mtlsError = try? container.decodeIfPresent(String.self, forKey: .mtlsError)
        self.mtlsSaved = try? container.decodeIfPresent(String.self, forKey: .mtlsSaved)
        self.joinOn = try? container.decodeIfPresent(Bool.self, forKey: .joinOn)
        self.configBlocked = try? container.decodeIfPresent(String.self, forKey: .configBlocked)
        self.publicURL = try? container.decodeIfPresent(String.self, forKey: .publicURL)
        self.onNetwork = try? container.decodeIfPresent(Bool.self, forKey: .onNetwork)
    }

    enum CodingKeys: String, CodingKey {
        case name, nameEnv, theme, lang, currency, tray, sessionTerminal, updateEvery, updateChannel, textSize
        case dayStart, quotaLeft, chineseUnits, contrast, inUncached, timeZone
        case lan, lanKeyId, gatewayConversations, proxyNow, proxySource, proxies
        case redact, redactPersonal, redactModel
        case redactShape, redactModelName, redactModelDir, redactWordsAnyCase, hideRequestText, maskingPrint, maskingSet, agentTelemetryOff
        case claudeCacheEnabled = "claudeCache"
        case claudeAttributionOff = "claudeAttribution"
        case claudeAttributionRaw
        case claudeNoExtraUsage, claudeRegionHold, claudeWaysOut
        case visionAutoModel = "visionAuto"
        case imageResolution, bareModelIDs, bareModelIDsOnly, codexSuggestions
        case codexResetDaysLeast, codexResetDaysMost, codexResetWait, agentCompactPcts, picksJoin, modelUpstreams
        case routerAllTools, routerNoCode, requestArchiveMB, trayAnthropicMark
        case version, gateway, dir
        case barkKeySet, barkServer, barkDaily, telegramChat, telegramSet, telegramAPI, discordSet, pushoverSet
        case awake = "keepAwake"
        case fullContext, codexAgentsV1, trayUsageEvery, quotaReads, plainNames, gpuRendering, inContainer
        case agentOrder, agentsHidden, agentsShown, usageOrder
        case otel, fx
        case disabledModels, gatewayMode, requestArchive, requestArchiveLocal
        case mtls, mtlsCerts, mtlsError, mtlsSaved, joinOn, configBlocked, publicURL, onNetwork
    }
}

/// `POST /api/agents/arrange` 请求体：必须同时回传 `hidden` 与 `shown`，避免清空桌面端已折叠/隐藏的 Agent 设置。
struct AgentArrangeRequest: Encodable, Sendable, Equatable {
    var order: [String]
    var hidden: [String]
    var shown: [String]

    init(order: [String], preserving settings: SettingsDTO?) {
        self.order = order
        self.hidden = settings?.agentsHidden ?? []
        self.shown = settings?.agentsShown ?? []
    }
}

/// 命名代理（支持 HTTP / SOCKS5 / SSH，`savedProxyJSON`）。
struct SavedProxyDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var url: String
    var user: String?
    var hasPass: Bool?
    var hasKey: Bool?
    var hostKey: String?
    var uses: [ProxyUseDTO]?
    /// 服务端 `savedProxyJSON.check`（上次连通性检测结果）。
    var test: ProxyTestResultDTO?

    var isSSH: Bool {
        url.lowercased().hasPrefix("ssh://")
    }

    init(
        id: String,
        name: String,
        url: String,
        user: String? = nil,
        hasPass: Bool? = nil,
        hasKey: Bool? = nil,
        hostKey: String? = nil,
        uses: [ProxyUseDTO]? = nil,
        test: ProxyTestResultDTO? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.user = user
        self.hasPass = hasPass
        self.hasKey = hasKey
        self.hostKey = hostKey
        self.uses = uses
        self.test = test
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawURL = (try? container.decodeIfPresent(String.self, forKey: .url)) ?? ""
        let rawName = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        let rawID = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""

        self.url = rawURL
        self.name = rawName.isEmpty ? (rawID.isEmpty ? rawURL : rawID) : rawName
        self.id = rawID.isEmpty ? (self.name.isEmpty ? UUID().uuidString : self.name) : rawID
        self.user = try? container.decodeIfPresent(String.self, forKey: .user)
        self.hasPass = try? container.decodeIfPresent(Bool.self, forKey: .hasPass)
        self.hasKey = try? container.decodeIfPresent(Bool.self, forKey: .hasKey)
        self.hostKey = try? container.decodeIfPresent(String.self, forKey: .hostKey)
        self.uses = try? container.decodeIfPresent([ProxyUseDTO].self, forKey: .uses)
        self.test = try? container.decodeIfPresent(ProxyTestResultDTO.self, forKey: .test)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, url, user, hasPass, hasKey, hostKey, uses
        case test = "check"
    }
}

extension SettingsDTO {
    func value(for key: String) -> String? {
        switch key {
        case "theme": return theme
        case "lang": return lang
        case "currency": return currency
        case "contrast": return contrast
        case "timeZone": return timeZone
        case "tray": return tray
        case "sessionTerminal": return sessionTerminal
        case "imageResolution": return imageResolution
        case "updateChannel": return updateChannel
        default: return nil
        }
    }

    func intValue(for key: String) -> Int? {
        switch key {
        case "textSize": return textSize
        case "dayStart": return dayStart
        case "updateEvery": return updateEvery
        default: return nil
        }
    }

    func boolValue(for key: String) -> Bool? {
        switch key {
        case "lan": return lan
        case "gatewayConversations": return gatewayConversations
        case "redact": return redact
        case "redactPersonal": return redactPersonal
        case "redactModel": return redactModel
        case "redactShape": return redactShape
        case "redactWordsAnyCase": return redactWordsAnyCase
        case "quotaLeft": return quotaLeft
        case "chineseUnits": return chineseUnits
        case "inUncached": return inUncached
        case "hideRequestText": return hideRequestText
        case "agentTelemetryOff": return agentTelemetryOff
        case "claudeCache": return claudeCacheEnabled
        case "claudeAttribution": return claudeAttributionOff.map { !$0 }
        case "claudeNoExtraUsage": return claudeNoExtraUsage
        case "claudeRegionHold": return claudeRegionHold
        case "fullContext": return fullContext
        case "codexAgentsV1": return codexAgentsV1
        case "bareModelIDs": return bareModelIDs
        case "keepAwake": return awake
        default: return nil
        }
    }
}

struct ProxyUseDTO: Codable, Sendable, Hashable {
    var whereUsed: String?
    var provider: String?
    var account: String?

    var displayLabel: String? {
        if let whereUsed, !whereUsed.isEmpty {
            switch whereUsed {
            case "global": return String(localized: "全局代理")
            case "plugins": return String(localized: "插件下载")
            case "updates": return String(localized: "更新检查")
            default: return whereUsed
            }
        }
        if let provider, !provider.isEmpty {
            if let account, !account.isEmpty {
                return "\(provider) (\(account))"
            }
            return provider
        }
        return account?.isEmpty == false ? account : nil
    }

    enum CodingKeys: String, CodingKey {
        case whereUsed = "where"
        case provider, account
    }
}

struct ProxyTestResultDTO: Codable, Sendable, Hashable {
    var ok: Bool
    var ms: Int64?
    var ip: String?
    var loc: String?
    var error: String?
    var why: String?
    var addr: String?
    var was: String?
    var now: String?
    var at: Int64?
}

/// `GET /api/update`：服务器 magpie 的更新状态与频道信息（对齐 upstream `updateJSON`）。
struct UpdateStatusDTO: Codable, Sendable, Hashable {
    var state: String?
    var current: String?
    var latest: String?
    var channel: String?
    var newest: String?
    var ahead: Bool?
    var run: Int64?
    var stuck: String?
    var retry: Bool?
    var error: String?
    var notes: String?
    var url: String?
    var image: String?
    var done: Int64?
    var total: Int64?

    var hasUpdate: Bool {
        state == "available" || state == "found" || state == "ready" || state == "downloading"
    }
}

/// 官方 Settings › Observability（OTLP 导出）配置。
struct OtelSettingsDTO: Codable, Sendable, Hashable {
    var enabled: Bool?
    var endpoint: String?
    var headers: [String: String]?
    var metrics: Bool?
    var sessions: Bool?
    var bodies: Bool?
    var bodiesWhole: Bool?

    init(
        enabled: Bool? = nil,
        endpoint: String? = nil,
        headers: [String: String]? = nil,
        metrics: Bool? = nil,
        sessions: Bool? = nil,
        bodies: Bool? = nil,
        bodiesWhole: Bool? = nil
    ) {
        self.enabled = enabled
        self.endpoint = endpoint
        self.headers = headers
        self.metrics = metrics
        self.sessions = sessions
        self.bodies = bodies
        self.bodiesWhole = bodiesWhole
    }
}

/// `POST /api/backup/export` 的返回：服务器 Downloads 里的备份文件。
struct BackupExportResultDTO: Codable, Sendable {
    var path: String?
    var providers: Int?
    var profiles: Int?
    var agents: Int?
    var library: Bool?
    var signIns: Int?
    var usage: Int?
}

/// Claude Code 提示词缓存的一个 knob（cache_ttl / subagent_cache_ttl）。
struct ClaudeCacheKnobDTO: Codable, Sendable, Hashable, Identifiable {
    var knob: String?
    var value: String?

    var id: String { knob ?? "knob" }
}

/// mTLS 客户端证书条目（`mtlsCert`）。
struct MTLSCertDTO: Codable, Sendable, Identifiable, Hashable {
    var name: String
    var serial: String
    var expires: String?

    var id: String { serial }
}

/// `GET/POST /api/settings/https` 响应体。
struct HTTPSStateDTO: Codable, Sendable, Hashable {
    var on: Bool
    var served: Bool
    var files: Bool?
    var mtls: Bool?
    var cert: HTTPSCertInfoDTO?
    var certError: String?
    var ca: String?
    var caURLs: [String]?
    var saved: String?
}

struct HTTPSCertInfoDTO: Codable, Sendable, Hashable {
    var from: String?
    var subject: String?
    var issuer: String?
    var dns: [String]?
    var ips: [String]?
    var expires: String?
    var fingerprint: String?
}

/// `GET/POST /api/privacy-model` 响应体。
struct PrivacyModelStateDTO: Codable, Sendable, Hashable {
    var on: Bool
    var chosen: Bool?
    var id: String?
    var name: String?
    var installed: Bool?
    var downloading: Bool?
    var progress: Double?
    var supported: Bool?
    var ready: Bool?
    var failed: String?
    var folder: String?
    var folderSet: Bool?
    var minScore: Double?
    var defaultScore: Double?
    var models: [PrivacyModelItemDTO]?
}

struct PrivacyModelItemDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String?
    var size: String?
    var installed: Bool?
    var downloading: Bool?
    var progress: Double?
    var supported: Bool?
    var ready: Bool?
    var failed: String?

    var displayName: String { (name?.isEmpty == false ? name! : id) }
}

/// `GET/POST /api/remote` 响应体。
struct RemoteServerConfigDTO: Codable, Sendable, Hashable {
    var url: String?
    var hasKey: Bool?
}

/// `GET /api/passkeys` 响应体。
struct PasskeysResponseDTO: Codable, Sendable, Hashable {
    var passkeys: [PasskeyItemDTO]?
    var supported: Bool?
    var error: String?
}

struct PasskeyItemDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var origin: String?
    var created: String?
    var used: String?
}

/// `POST /api/settings/archive` 响应体（`archiveJSON`）。
struct ArchiveStateDTO: Codable, Sendable, Hashable {
    var on: Bool
    var bucket: String?
    var folder: String?
    var cap: Int64?
    var error: String?
}

/// `GET /api/archive` 响应体（`archivePreview`）。
struct ArchivePreviewDTO: Codable, Sendable, Hashable {
    var id: String?
    var request: ArchivePartDTO?
    var response: ArchivePartDTO?
    var bytes: Int64?
    var large: Bool?
}

struct ArchivePartDTO: Codable, Sendable, Hashable {
    var method: String?
    var url: String?
    var status: Int?
    var headers: [String: String]?
    var body: String?
    var size: Int64?
    var truncated: Bool?
    var omitted: Bool?
}

/// `GET /api/notices` 响应体（第三方开源许可声明）。
struct NoticesResponseDTO: Codable, Sendable, Hashable {
    var text: String
}

/// 泛型宽容包装器，用于安全吞掉任意类型的未知数组元素
private struct AnyCodableWrapper: Codable, Sendable {
    init(from decoder: Decoder) throws {}
    func encode(to encoder: Encoder) throws {}
}
