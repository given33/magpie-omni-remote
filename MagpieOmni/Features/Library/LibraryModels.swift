import Foundation
import Observation

// MARK: - Library 数据
/// `GET /api/library`（library.View 的核心与 0.1.5079+ 扩展字段）。
struct LibraryDTO: Codable, Sendable {
    var agents: [LibraryAgentDTO]?
    var servers: [LibraryServerDTO]?
    var foundServers: [LibraryFoundServerDTO]?
    var skills: [LibrarySkillDTO]?
    var foundSkills: [LibraryFoundSkillDTO]?
    var newFoundSkills: [String]?
    var env: [LibraryEnvVarDTO]?
    var envAgents: [LibraryEnvAgentDTO]?
    var rules: [LibraryRuleDTO]?
    var ruleAgents: [LibraryRuleAgentDTO]?
    var commands: [LibraryCommandDTO]?
    var commandAgents: [LibraryCommandAgentDTO]?
    var subagents: [LibrarySubagentDTO]?
    var subagentAgents: [LibrarySubagentAgentDTO]?
    var subagentModels: [LibrarySubagentModelDTO]?
    var hooks: [LibraryHookDTO]?
    var hookAgents: [LibraryHookAgentDTO]?
    var foundHooks: [LibraryFoundHookDTO]?
    var instructions: LibraryInstructionsDTO?
    var dir: String?
    var backups: String?
    var home: String?
    var problems: [LibraryProblemDTO]?
    var copySkills: Bool?
    var sharedSkills: Bool?
    var sharedDir: String?
    var mcpHub: Bool?
    var hubAllTools: Bool?
    var hubCode: Bool?
    var hubNote: String?
    var skillRouter: Bool?
    var autoUpdateSkills: Bool?
    var partial: Bool?

    enum CodingKeys: String, CodingKey {
        case agents, servers, foundServers, skills, foundSkills, newFoundSkills
        case env, envAgents, rules, ruleAgents, commands, commandAgents
        case subagents, subagentAgents, subagentModels, hooks, hookAgents, foundHooks
        case instructions, dir, backups, home, problems
        case copySkills, sharedSkills, sharedDir
        case mcpHub, hubAllTools, hubCode, hubNote, skillRouter, autoUpdateSkills, partial
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.agents = try? c.decodeIfPresent([LibraryAgentDTO].self, forKey: .agents)
        self.servers = try? c.decodeIfPresent([LibraryServerDTO].self, forKey: .servers)
        self.foundServers = try? c.decodeIfPresent([LibraryFoundServerDTO].self, forKey: .foundServers)
        self.skills = try? c.decodeIfPresent([LibrarySkillDTO].self, forKey: .skills)
        self.foundSkills = try? c.decodeIfPresent([LibraryFoundSkillDTO].self, forKey: .foundSkills)
        self.newFoundSkills = try? c.decodeIfPresent([String].self, forKey: .newFoundSkills)
        self.env = try? c.decodeIfPresent([LibraryEnvVarDTO].self, forKey: .env)
        self.envAgents = try? c.decodeIfPresent([LibraryEnvAgentDTO].self, forKey: .envAgents)
        self.rules = try? c.decodeIfPresent([LibraryRuleDTO].self, forKey: .rules)
        self.ruleAgents = try? c.decodeIfPresent([LibraryRuleAgentDTO].self, forKey: .ruleAgents)
        self.commands = try? c.decodeIfPresent([LibraryCommandDTO].self, forKey: .commands)
        self.commandAgents = try? c.decodeIfPresent([LibraryCommandAgentDTO].self, forKey: .commandAgents)
        self.subagents = try? c.decodeIfPresent([LibrarySubagentDTO].self, forKey: .subagents)
        self.subagentAgents = try? c.decodeIfPresent([LibrarySubagentAgentDTO].self, forKey: .subagentAgents)
        self.subagentModels = try? c.decodeIfPresent([LibrarySubagentModelDTO].self, forKey: .subagentModels)
        self.hooks = try? c.decodeIfPresent([LibraryHookDTO].self, forKey: .hooks)
        self.hookAgents = try? c.decodeIfPresent([LibraryHookAgentDTO].self, forKey: .hookAgents)
        self.foundHooks = try? c.decodeIfPresent([LibraryFoundHookDTO].self, forKey: .foundHooks)
        self.instructions = try? c.decodeIfPresent(LibraryInstructionsDTO.self, forKey: .instructions)
        self.dir = try? c.decodeIfPresent(String.self, forKey: .dir)
        self.backups = try? c.decodeIfPresent(String.self, forKey: .backups)
        self.home = try? c.decodeIfPresent(String.self, forKey: .home)
        self.problems = try? c.decodeIfPresent([LibraryProblemDTO].self, forKey: .problems)
        self.copySkills = try? c.decodeIfPresent(Bool.self, forKey: .copySkills)
        self.sharedSkills = try? c.decodeIfPresent(Bool.self, forKey: .sharedSkills)
        self.sharedDir = try? c.decodeIfPresent(String.self, forKey: .sharedDir)
        self.mcpHub = try? c.decodeIfPresent(Bool.self, forKey: .mcpHub)
        self.hubAllTools = try? c.decodeIfPresent(Bool.self, forKey: .hubAllTools)
        self.hubCode = try? c.decodeIfPresent(Bool.self, forKey: .hubCode)
        self.hubNote = try? c.decodeIfPresent(String.self, forKey: .hubNote)
        self.skillRouter = try? c.decodeIfPresent(Bool.self, forKey: .skillRouter)
        self.autoUpdateSkills = try? c.decodeIfPresent(Bool.self, forKey: .autoUpdateSkills)
        self.partial = try? c.decodeIfPresent(Bool.self, forKey: .partial)
    }
}

struct LibraryProblemDTO: Codable, Sendable, Identifiable, Hashable {
    var what: String?
    var agent: String?
    var error: String?

    var id: String { "\(what ?? "")-\(agent ?? "")-\(error ?? "")" }
}

struct LibraryAgentDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var icon: String?
    var instructions: String?
    var mcp: String?
    var skills: String?
    var mcpVia: String?
    var how: String?
    var gone: Bool?
    var asleep: String?
    var unseen: Bool?
    var noEnvRefs: Bool?
    var noSSE: Bool?
    var note: String?

    var displayName: String { name.isEmpty ? id : name }
}

struct LibraryServerDTO: Codable, Sendable, Identifiable, Hashable {
    var name: String
    var transport: String
    var command: String?
    var args: [String]?
    var env: [String: String]?
    var url: String?
    var headers: [String: String]?
    var agents: [String]?
    var disabledTools: [String]?
    var hidden: Bool?
    var off: Bool?
    var local: Bool?
    var startupTimeout: Int?
    var callTimeout: Int?
    var note: String?
    var plugin: String?
    var icon: String?
    var problems: [String: String]?
    var bundle: String?
    /// `""` = 走 MCP Router；`"direct"` = 各 Agent 直连条目。
    var hub: String?

    var id: String { name }

    var isDirect: Bool { hub == "direct" }
    var isPaused: Bool { off == true }
    var isRemote: Bool { transport == "http" || transport == "sse" }
    var envCount: Int { env?.count ?? 0 }
    var headerCount: Int { headers?.count ?? 0 }

    /// 提取 `env` 或 `headers` 中引用的 `${VAR}` 环境变量名。
    var referencedEnvNames: [String] {
        let pool = Array((env ?? [:]).values) + Array((headers ?? [:]).values)
        var found: Set<String> = []
        let pattern = /\$\{([A-Za-z_][A-Za-z0-9_]*)\}/
        for text in pool {
            for match in text.matches(of: pattern) {
                found.insert(String(match.1))
            }
        }
        return found.sorted()
    }

    var commandLine: String {
        if isRemote { return url ?? "" }
        return ([command ?? ""] + (args ?? [])).filter { !$0.isEmpty }.joined(separator: " ")
    }

    var transportName: String {
        switch transport {
        case "stdio": return "STDIO"
        case "http": return "HTTP"
        case "sse": return "SSE"
        default: return transport.uppercased()
        }
    }
}

struct LibrarySkillDTO: Codable, Sendable, Identifiable, Hashable {
    var name: String
    var description: String
    var source: String?
    var kind: String?
    var origin: String?
    var router: String?
    var agents: [String]?
    var offHere: Bool?
    var note: String?
    var repo: String?
    var bundle: String?
    var missing: Bool?
    var edited: Bool?
    var gone: String?
    var always: [String]?
    var shared: String?
    var behind: [String]?

    var id: String { name }

    var isOff: Bool { offHere ?? false }
    var isDirectRouter: Bool { router == "direct" }

    enum CodingKeys: String, CodingKey {
        case name, description, source, kind, origin, router, agents, offHere, note
        case repo, bundle, missing, edited, gone, always, shared, behind
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.description = (try? c.decode(String.self, forKey: .description)) ?? ""
        self.source = try? c.decodeIfPresent(String.self, forKey: .source)
        self.kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        self.origin = try? c.decodeIfPresent(String.self, forKey: .origin)
        self.router = try? c.decodeIfPresent(String.self, forKey: .router)
        self.agents = try? c.decodeIfPresent([String].self, forKey: .agents)
        self.offHere = try? c.decodeIfPresent(Bool.self, forKey: .offHere)
        self.note = try? c.decodeIfPresent(String.self, forKey: .note)
        self.repo = try? c.decodeIfPresent(String.self, forKey: .repo)
        self.bundle = try? c.decodeIfPresent(String.self, forKey: .bundle)
        self.missing = try? c.decodeIfPresent(Bool.self, forKey: .missing)
        self.edited = try? c.decodeIfPresent(Bool.self, forKey: .edited)
        self.gone = try? c.decodeIfPresent(String.self, forKey: .gone)
        self.always = try? c.decodeIfPresent([String].self, forKey: .always)
        self.shared = try? c.decodeIfPresent(String.self, forKey: .shared)
        self.behind = try? c.decodeIfPresent([String].self, forKey: .behind)
    }
}

struct LibraryInstructionsDTO: Codable, Sendable, Hashable {
    var shared: String?
    var sets: [LibrarySetDTO]?
    var agents: [LibraryInstructionsAgentDTO]?

    enum CodingKeys: String, CodingKey { case shared, sets, agents }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.shared = try? c.decodeIfPresent(String.self, forKey: .shared)
        self.sets = try? c.decodeIfPresent([LibrarySetDTO].self, forKey: .sets)
        self.agents = try? c.decodeIfPresent([LibraryInstructionsAgentDTO].self, forKey: .agents)
    }
}

struct LibrarySetDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var active: Bool?
}

struct LibraryInstructionsAgentDTO: Codable, Sendable, Identifiable, Hashable {
    var agent: String
    var name: String?
    var icon: String?
    var path: String?
    var on: Bool?
    var extra: String?
    var edited: Bool?
    var own: Int?

    var id: String { agent }

    var displayName: String { name?.isEmpty == false ? name! : agent }
}

// MARK: - 市场
/// `GET /api/library/market/{skills|servers}` 的返回。
struct LibraryMarketResponseDTO: Codable, Sendable {
    var items: [LibraryMarketItemDTO]
    var error: String?
    var failed: String?
    var cause: String?
    var custom: LibraryMarketCustomDTO?

    enum CodingKeys: String, CodingKey { case items, error, failed, cause, custom }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.items = (try? c.decode([LibraryMarketItemDTO].self, forKey: .items)) ?? []
        self.error = try? c.decodeIfPresent(String.self, forKey: .error)
        self.failed = try? c.decodeIfPresent(String.self, forKey: .failed)
        self.cause = try? c.decodeIfPresent(String.self, forKey: .cause)
        self.custom = try? c.decodeIfPresent(LibraryMarketCustomDTO.self, forKey: .custom)
    }
}

/// 市场条目：技能与 MCP 服务器共用一个宽松结构。
struct LibraryMarketItemDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String?
    var name: String?
    var title: String?
    var publisher: String?
    var icon: String?
    var description: String?
    // 技能
    var source: String?
    var skillId: String?
    var installs: Int?
    var official: Bool?
    // 服务器
    var transport: String?
    var signIn: Bool?
    var runs: String?
    var featured: Bool?
    var unready: String?
    var optIn: Bool?
    var homepage: String?
    var inputs: [LibraryMarketInputDTO]?
    // Claude 插件市场
    var author: String?
    var category: String?
    var marketplace: String?
    var version: String?
    // 已安装时它在库中的名字
    var have: String?

    var displayName: String { title ?? name ?? id ?? source ?? "—" }

    var isAdded: Bool { have?.isEmpty == false }

    var needsInputs: Bool { (inputs ?? []).contains { $0.required == true } }

    var inputSummary: String? {
        let required = (inputs ?? []).filter { $0.required == true }.map(\.displayLabel)
        return required.isEmpty ? nil : required.joined(separator: "、")
    }

    enum CodingKeys: String, CodingKey {
        case id, name, title, publisher, icon, description
        case source, skillId, installs, official
        case transport, signIn, runs, featured, unready, optIn, homepage, inputs
        case author, category, marketplace, version, have
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try? c.decodeIfPresent(String.self, forKey: .id)
        self.name = try? c.decodeIfPresent(String.self, forKey: .name)
        self.title = try? c.decodeIfPresent(String.self, forKey: .title)
        self.publisher = try? c.decodeIfPresent(String.self, forKey: .publisher)
        self.icon = try? c.decodeIfPresent(String.self, forKey: .icon)
        self.description = try? c.decodeIfPresent(String.self, forKey: .description)
        self.source = try? c.decodeIfPresent(String.self, forKey: .source)
        self.skillId = try? c.decodeIfPresent(String.self, forKey: .skillId)
        self.installs = try? c.decodeIfPresent(Int.self, forKey: .installs)
        self.official = try? c.decodeIfPresent(Bool.self, forKey: .official)
        self.transport = try? c.decodeIfPresent(String.self, forKey: .transport)
        self.signIn = try? c.decodeIfPresent(Bool.self, forKey: .signIn)
        self.runs = try? c.decodeIfPresent(String.self, forKey: .runs)
        self.featured = try? c.decodeIfPresent(Bool.self, forKey: .featured)
        self.unready = try? c.decodeIfPresent(String.self, forKey: .unready)
        self.optIn = try? c.decodeIfPresent(Bool.self, forKey: .optIn)
        self.homepage = try? c.decodeIfPresent(String.self, forKey: .homepage)
        self.inputs = try? c.decodeIfPresent([LibraryMarketInputDTO].self, forKey: .inputs)
        self.author = try? c.decodeIfPresent(String.self, forKey: .author)
        self.category = try? c.decodeIfPresent(String.self, forKey: .category)
        self.marketplace = try? c.decodeIfPresent(String.self, forKey: .marketplace)
        self.version = try? c.decodeIfPresent(String.self, forKey: .version)
        self.have = try? c.decodeIfPresent(String.self, forKey: .have)
    }
}

struct LibraryMarketInputDTO: Codable, Sendable, Hashable, Identifiable {
    var key: String
    var label: String?
    var placeholder: String?
    var description: String?
    var whereField: String?
    var secret: Bool?
    var required: Bool?

    var id: String { key }
    var displayLabel: String { label ?? key }

    enum CodingKeys: String, CodingKey {
        case key, label, placeholder, description
        case whereField = "where"
        case secret, required
    }
}

/// 搜索地址时给出的「手动添加」建议。
struct LibraryMarketCustomDTO: Codable, Sendable, Hashable {
    var name: String?
    var transport: String?
    var command: String?
    var args: [String]?
    var url: String?
}

// MARK: - ViewModel
@Observable
@MainActor
final class LibraryViewModel {
    var library: LibraryDTO?
    var isLoading = false
    var isWorking = false
    var errorMessage: String?
    var lastAction: String?
    /// 每次读取成功后自增，供界面同步编辑草稿。
    var revision = 0

    // MARK: - 共享指令草稿（跨分区切换保留未保存内容）
    var instructionsDraft = ""
    var instructionAgentsDraft: Set<String> = []
    var instructionsPrimedRevision = -1
    private var instructionsBaseShared = ""

    func primeInstructionsIfNeeded() {
        guard instructionsPrimedRevision != revision,
              let instructions = library?.instructions else { return }
        let serverShared = instructions.shared ?? ""
        let hasUnsavedLocalEdit = instructionsPrimedRevision >= 0
            && instructionsDraft != instructionsBaseShared
            && serverShared == instructionsBaseShared
        instructionsPrimedRevision = revision
        instructionsBaseShared = serverShared
        if !hasUnsavedLocalEdit {
            instructionsDraft = serverShared
        }
        instructionAgentsDraft = Set((instructions.agents ?? []).filter { $0.on == true }.map(\.agent))
    }

    func load(client: MagpieAPIClient) async {
        isLoading = true
        errorMessage = nil
        do {
            library = try await client.send(.get("/api/library"), as: LibraryDTO.self)
            revision += 1
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    func refresh(client: MagpieAPIClient) async {
        do {
            library = try await client.send(.get("/api/library"), as: LibraryDTO.self)
            revision += 1
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 全量同步：把库内容写入所有 Agent。
    func sync(client: MagpieAPIClient) async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            library = try await client.send(
                .post("/api/library/all/sync"),
                as: LibraryDTO.self
            )
            revision += 1
            lastAction = String(localized: "已同步到全部 Agent")
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 检查技能的上游是否有更新（官方 `skills/check`）。
    func checkSkills(client: MagpieAPIClient) async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            library = try await client.send(
                .post("/api/library/skills/check"),
                as: LibraryDTO.self,
                timeout: 120
            )
            revision += 1
            lastAction = String(localized: "已检查技能更新")
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 更新全部有上游更新的技能（官方 `skills/update-all`）。
    func updateAllSkills(client: MagpieAPIClient) async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            library = try await client.send(
                .post("/api/library/skills/update-all"),
                as: LibraryDTO.self,
                timeout: 180
            )
            revision += 1
            lastAction = String(localized: "技能已全部更新")
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - 市场
    var marketItems: [LibraryMarketItemDTO] = []
    var marketLoading = false
    var marketError: String?

    func loadMarket(client: MagpieAPIClient, kind: String, query: String) async {
        marketLoading = true
        marketError = nil
        defer { marketLoading = false }
        var q: [URLQueryItem] = []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            q.append(URLQueryItem(name: "q", value: trimmed))
        }
        do {
            let res: LibraryMarketResponseDTO = try await client.send(
                .get("/api/library/market/\(kind)", query: q),
                as: LibraryMarketResponseDTO.self,
                timeout: 60
            )
            marketItems = res.items
            if let error = res.error, !error.isEmpty {
                marketError = error
            }
        } catch {
            marketItems = []
            marketError = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 从市场安装技能（`market/skill`，source + skillId）。
    func installMarketSkill(
        client: MagpieAPIClient,
        item: LibraryMarketItemDTO,
        agents: [String]
    ) async -> Bool {
        guard let source = item.source, let skillID = item.skillId else {
            marketError = String(localized: "这个技能缺少来源信息")
            return false
        }
        return await performMarket(
            client: client,
            path: "/api/library/market/skill",
            body: ["source": source, "id": skillID, "agents": agents],
            name: item.displayName
        )
    }

    /// 从市场安装 MCP 服务器（`market/server`，id + values）。
    func installMarketServer(
        client: MagpieAPIClient,
        item: LibraryMarketItemDTO,
        values: [String: String],
        agents: [String]
    ) async -> Bool {
        guard let id = item.id else {
            marketError = String(localized: "这个服务器缺少 id")
            return false
        }
        return await performMarket(
            client: client,
            path: "/api/library/market/server",
            body: ["id": id, "values": values, "agents": agents],
            name: item.displayName
        )
    }

    private func performMarket(
        client: MagpieAPIClient,
        path: String,
        body: [String: Any],
        name: String
    ) async -> Bool {
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body) else {
            marketError = String(localized: "请求数据无效")
            return false
        }
        isWorking = true
        marketError = nil
        defer { isWorking = false }
        do {
            let resData = try await client.sendData(
                Endpoint(path: path, method: .post, body: data),
                timeout: 180
            )
            if let updated = try? JSONDecoder().decode(LibraryDTO.self, from: resData) {
                library = updated
                revision += 1
            } else {
                await refresh(client: client)
            }
            if let index = marketItems.firstIndex(where: { $0.displayName == name }) {
                marketItems[index].have = name
            }
            lastAction = String(localized: "已添加 \(name)")
            MagpieHaptics.success()
            return true
        } catch {
            marketError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 从市场安装 Claude 插件（`plugins/install`，source + names + agents）。
    func installMarketClaudePlugin(
        client: MagpieAPIClient,
        item: LibraryMarketItemDTO,
        agents: [String]
    ) async -> Bool {
        guard let source = item.source, let name = item.name, !source.isEmpty, !name.isEmpty else {
            marketError = String(localized: "这个插件缺少来源信息")
            return false
        }
        return await performMarket(
            client: client,
            path: "/api/library/plugins/install",
            body: ["Source": source, "Names": [name], "Agents": agents],
            name: item.displayName
        )
    }

    /// 开启或关闭 Skill Router（`POST /api/library/skills/router`）。
    func setSkillRouter(client: MagpieAPIClient, on: Bool) async {
        _ = await perform(client: client, path: "/api/library/skills/router", body: ["on": on])
    }

    /// 自动更新技能（`POST /api/library/skills/auto-update`）。
    func setAutoUpdateSkills(client: MagpieAPIClient, on: Bool) async {
        _ = await perform(client: client, path: "/api/library/skills/auto-update", body: ["on": on])
    }

    /// 单个技能走直连或通过 Skill Router 暴露（`POST /api/library/skills/router-direct`）。
    func setSkillRouterDirect(client: MagpieAPIClient, name: String, direct: Bool) async {
        _ = await perform(client: client, path: "/api/library/skills/router-direct", body: ["name": name, "on": direct])
    }

    /// 新建本地技能（`POST /api/library/skills/create`）。
    func createSkill(
        client: MagpieAPIClient,
        name: String,
        description: String,
        agents: [String]
    ) async -> Bool {
        await perform(
            client: client,
            path: "/api/library/skills/create",
            body: ["name": name, "description": description, "agents": agents]
        )
    }

    /// 纳管外部发现的技能（`POST /api/library/skills/import-all`）。
    func importFoundSkills(client: MagpieAPIClient, names: [String]) async -> Bool {
        await perform(client: client, path: "/api/library/skills/import-all", body: ["names": names])
    }

    /// 开启或关闭 MCP Router（`POST /api/library/servers/hub`）。
    func setMCPHub(client: MagpieAPIClient, on: Bool) async {
        _ = await perform(client: client, path: "/api/library/servers/hub", body: ["on": on])
    }

    /// MCP Router 工具暴露方式（`POST /api/library/servers/hub-tools`：false = 按需加载，true = 全部暴露）。
    func setHubAllTools(client: MagpieAPIClient, allTools: Bool) async {
        _ = await perform(client: client, path: "/api/library/servers/hub-tools", body: ["on": allTools])
    }

    /// MCP Router 的 `run_code` 代码模式（`POST /api/library/servers/hub-code`）。
    func setHubCode(client: MagpieAPIClient, on: Bool) async {
        _ = await perform(client: client, path: "/api/library/servers/hub-code", body: ["on": on])
    }

    func setSkillAgents(client: MagpieAPIClient, name: String, agents: [String]) async {
        await perform(client: client, path: "/api/library/skills/agents", body: ["name": name, "agents": agents])
    }

    func setServerAgents(client: MagpieAPIClient, name: String, agents: [String]) async {
        await perform(client: client, path: "/api/library/servers/agents", body: ["name": name, "agents": agents])
    }

    /// 单条 MCP 服务器走 MCP Router 或保持 Agent 直连（`POST /api/library/servers/router`）。
    func setServerRouter(client: MagpieAPIClient, name: String, on: Bool) async {
        await perform(client: client, path: "/api/library/servers/router", body: ["name": name, "on": on])
    }

    /// 启停单条 MCP 服务器（`POST /api/library/servers/on`）。
    func setServerOn(client: MagpieAPIClient, name: String, on: Bool) async {
        await perform(client: client, path: "/api/library/servers/on", body: ["name": name, "on": on])
    }

    func importFoundServer(client: MagpieAPIClient, name: String) async -> Bool {
        await perform(client: client, path: "/api/library/servers/import", body: ["name": name])
    }

    func removeFoundServer(client: MagpieAPIClient, name: String) async -> Bool {
        await perform(client: client, path: "/api/library/servers/remove-found", body: ["name": name])
    }

    func checkMCPServers(
        client: MagpieAPIClient,
        names: [String],
        fresh: Bool = true
    ) async -> [String: LibraryMCPServerStatusDTO] {
        struct Body: Encodable {
            let names: [String]
            let fresh: Bool
        }
        do {
            let env: LibraryMCPCheckEnvelopeDTO = try await client.send(
                .post("/api/library/mcp/check", body: Body(names: names, fresh: fresh)),
                as: LibraryMCPCheckEnvelopeDTO.self,
                timeout: 45
            )
            return env.servers ?? [:]
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return [:]
        }
    }

    func setSkillHere(client: MagpieAPIClient, name: String, on: Bool) async {
        await perform(client: client, path: "/api/library/skills/here", body: ["name": name, "on": on])
    }

    func removeSkill(client: MagpieAPIClient, name: String) async {
        await perform(client: client, path: "/api/library/skills/remove", body: ["name": name])
    }

    func removeServer(client: MagpieAPIClient, name: String) async {
        await perform(client: client, path: "/api/library/servers/remove", body: ["name": name])
    }

    func saveServer(
        client: MagpieAPIClient,
        old: String,
        name: String,
        transport: String,
        command: String,
        args: [String],
        env: [String: String] = [:],
        url: String,
        headers: [String: String] = [:],
        note: String = "",
        agents: [String]
    ) async -> Bool {
        var server: [String: Any] = [
            "name": name,
            "transport": transport,
            "agents": agents
        ]
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNote.isEmpty {
            server["note"] = trimmedNote
        }
        if transport == "stdio" {
            server["command"] = command
            server["args"] = args
            server["env"] = env
        } else {
            server["url"] = url
            server["headers"] = headers
        }
        return await perform(
            client: client,
            path: "/api/library/servers/save",
            body: ["old": old, "server": server]
        )
    }

    // MARK: - 共享环境变量 (`env` / `envAgents`)

    /// 兼容旧版未返回 `envAgents` 时平滑回退到当前可用且未声明不支持的 Agent。
    var resolvedEnvAgents: [LibraryEnvAgentDTO] {
        if let list = library?.envAgents, !list.isEmpty {
            return list
        }
        return activeAgents
            .filter { $0.noEnvRefs != true }
            .map { LibraryEnvAgentDTO(id: $0.id, file: nil, no: nil, wsl: nil) }
    }

    func saveEnv(
        client: MagpieAPIClient,
        old: String,
        name: String,
        value: String,
        agents: [String]
    ) async -> Bool {
        let env: [String: Any] = [
            "name": name,
            "value": value,
            "agents": agents
        ]
        return await perform(
            client: client,
            path: "/api/library/env/save",
            body: ["old": old, "env": env]
        )
    }

    func setEnvAgents(client: MagpieAPIClient, name: String, agents: [String]) async -> Bool {
        await perform(
            client: client,
            path: "/api/library/env/agents",
            body: ["name": name, "agents": agents]
        )
    }

    func removeEnv(client: MagpieAPIClient, name: String) async -> Bool {
        await perform(
            client: client,
            path: "/api/library/env/remove",
            body: ["name": name]
        )
    }

    // MARK: - 共享规则 (`rules`)

    func saveRule(
        client: MagpieAPIClient,
        old: String,
        name: String,
        paths: [String],
        body: String,
        agents: [String]
    ) async -> Bool {
        let rule: [String: Any] = [
            "name": name,
            "paths": paths,
            "body": body,
            "agents": agents
        ]
        return await perform(
            client: client,
            path: "/api/library/rules/save",
            body: ["old": old, "rule": rule]
        )
    }

    func setRuleAgents(client: MagpieAPIClient, name: String, agents: [String]) async -> Bool {
        await perform(
            client: client,
            path: "/api/library/rules/agents",
            body: ["name": name, "agents": agents]
        )
    }

    func removeRule(client: MagpieAPIClient, name: String) async -> Bool {
        await perform(client: client, path: "/api/library/rules/remove", body: ["name": name])
    }

    // MARK: - 共享斜杠命令 (`commands`)

    func saveCommand(
        client: MagpieAPIClient,
        old: String,
        name: String,
        description: String,
        prompt: String,
        agents: [String]
    ) async -> Bool {
        var cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleanName.hasPrefix("/") { cleanName.removeFirst() }
        let command: [String: Any] = [
            "name": cleanName,
            "description": description.trimmingCharacters(in: .whitespacesAndNewlines),
            "prompt": prompt,
            "agents": agents
        ]
        return await perform(
            client: client,
            path: "/api/library/commands/save",
            body: ["old": old, "command": command]
        )
    }

    func setCommandAgents(client: MagpieAPIClient, name: String, agents: [String]) async -> Bool {
        await perform(
            client: client,
            path: "/api/library/commands/agents",
            body: ["name": name, "agents": agents]
        )
    }

    func removeCommand(client: MagpieAPIClient, name: String) async -> Bool {
        await perform(client: client, path: "/api/library/commands/remove", body: ["name": name])
    }

    func probeCommands(client: MagpieAPIClient) async -> [LibraryCommandCandidateDTO] {
        errorMessage = nil
        do {
            struct EmptyBody: Encodable {}
            let res: LibraryCommandProbeDTO = try await client.send(
                .post("/api/library/commands/probe", body: EmptyBody()),
                as: LibraryCommandProbeDTO.self
            )
            return res.candidates
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return []
        }
    }

    func importCommands(client: MagpieAPIClient, paths: [String]) async -> Bool {
        await perform(client: client, path: "/api/library/commands/import", body: ["paths": paths])
    }

    // MARK: - 自定义子代理 (`subagents`)

    func saveSubagent(
        client: MagpieAPIClient,
        old: String,
        name: String,
        description: String,
        prompt: String,
        model: String,
        effort: String,
        skills: [String],
        mcp: [String],
        agents: [String],
        shape: String,
        frontText: String?,
        file: String
    ) async -> Bool {
        var subagent: [String: Any] = [
            "name": name,
            "description": description.trimmingCharacters(in: .whitespacesAndNewlines),
            "prompt": prompt,
            "model": model,
            "effort": effort,
            "skills": skills,
            "mcp": mcp,
            "agents": agents
        ]
        if !shape.isEmpty { subagent["shape"] = shape }
        if !file.isEmpty { subagent["file"] = file }

        var req: [String: Any] = ["old": old, "subagent": subagent]
        if let frontText {
            req["frontText"] = frontText
        }
        return await perform(client: client, path: "/api/library/subagents/save", body: req)
    }

    func setSubagentAgents(client: MagpieAPIClient, name: String, agents: [String]) async -> Bool {
        await perform(
            client: client,
            path: "/api/library/subagents/agents",
            body: ["name": name, "agents": agents]
        )
    }

    func setAllSubagentsForAgent(client: MagpieAPIClient, agentID: String, on: Bool) async -> Bool {
        await perform(
            client: client,
            path: "/api/library/subagents/agents-all",
            body: ["agents": [agentID], "on": on]
        )
    }

    func removeSubagent(client: MagpieAPIClient, name: String) async -> Bool {
        await perform(client: client, path: "/api/library/subagents/remove", body: ["name": name])
    }

    func probeSubagents(client: MagpieAPIClient, source: String) async -> [LibrarySubagentCandidateDTO] {
        errorMessage = nil
        do {
            struct Body: Encodable { let source: String }
            let res: LibrarySubagentProbeDTO = try await client.send(
                .post("/api/library/subagents/probe", body: Body(source: source)),
                as: LibrarySubagentProbeDTO.self,
                timeout: 90
            )
            return res.candidates
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return []
        }
    }

    func importSubagents(
        client: MagpieAPIClient,
        source: String,
        paths: [String],
        agents: [String]
    ) async -> Bool {
        await perform(
            client: client,
            path: "/api/library/subagents/import",
            body: ["source": source, "paths": paths, "agents": agents]
        )
    }

    // MARK: - Hooks (`hooks` / `foundHooks`)

    func saveHook(
        client: MagpieAPIClient,
        old: String,
        name: String,
        description: String,
        event: String,
        matcher: String,
        command: String,
        timeout: Int,
        agents: [String]
    ) async -> Bool {
        let hook: [String: Any] = [
            "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
            "description": description.trimmingCharacters(in: .whitespacesAndNewlines),
            "event": event,
            "matcher": matcher,
            "command": command,
            "timeout": timeout,
            "agents": agents
        ]
        return await perform(
            client: client,
            path: "/api/library/hooks/save",
            body: ["old": old, "hook": hook]
        )
    }

    func setHookAgents(client: MagpieAPIClient, name: String, agents: [String]) async -> Bool {
        await perform(
            client: client,
            path: "/api/library/hooks/agents",
            body: ["name": name, "agents": agents]
        )
    }

    func removeHook(client: MagpieAPIClient, name: String) async -> Bool {
        await perform(client: client, path: "/api/library/hooks/remove", body: ["name": name])
    }

    func importFoundHooks(client: MagpieAPIClient, keys: [String]) async -> Bool {
        await perform(client: client, path: "/api/library/hooks/import", body: ["names": keys])
    }

    func removeFoundHooks(client: MagpieAPIClient, keys: [String]) async -> Bool {
        await perform(client: client, path: "/api/library/hooks/remove-found", body: ["names": keys])
    }

    /// 保存共享指令与每个 Agent 的启用状态。
    func saveInstructions(client: MagpieAPIClient, shared: String, agents: [String]) async -> Bool {
        await perform(
            client: client,
            path: "/api/library/instructions/save",
            body: ["Shared": shared, "Agents": agents]
        )
    }

    // MARK: - 上游扩展（安全扫描 / 技能源码 / 重分组 / Claude 插件检查 / MCP OAuth / Bili 设置 / 社区市场）

    func regroupSkills(client: MagpieAPIClient) async -> Bool {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let resData = try await client.sendData(Endpoint.post("/api/library/skills/regroup"), timeout: 120)
            if let updated = try? JSONDecoder().decode(LibraryDTO.self, from: resData),
               updated.skills != nil {
                library = updated
                revision += 1
            } else {
                await refresh(client: client)
            }
            lastAction = String(localized: "已重新按仓库归类技能")
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func checkClaudePlugins(client: MagpieAPIClient) async -> Bool {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            library = try await client.send(.post("/api/library/plugins/check"), as: LibraryDTO.self, timeout: 120)
            revision += 1
            lastAction = String(localized: "已检查 Claude 插件更新")
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func fetchSkillFile(client: MagpieAPIClient, name: String, file: String = "") async -> LibrarySkillFileDTO? {
        var q = [URLQueryItem(name: "name", value: name)]
        if !file.isEmpty { q.append(URLQueryItem(name: "file", value: file)) }
        return try? await client.send(.get("/api/library/skill", query: q), as: LibrarySkillFileDTO.self)
    }

    func scanSkillsSummary(client: MagpieAPIClient) async -> [String: SkillScanSummaryDTO] {
        (try? await client.send(.get("/api/library/check/skills"), as: [String: SkillScanSummaryDTO].self, timeout: 60)) ?? [:]
    }

    func scanSkill(client: MagpieAPIClient, name: String) async -> SkillScanReportDTO? {
        try? await client.send(
            .get("/api/library/check/skills", query: [URLQueryItem(name: "name", value: name)]),
            as: SkillScanReportDTO.self,
            timeout: 30
        )
    }

    func scanServersSummary(client: MagpieAPIClient) async -> [String: SkillScanSummaryDTO] {
        (try? await client.send(.get("/api/library/check/servers"), as: [String: SkillScanSummaryDTO].self, timeout: 60)) ?? [:]
    }

    func scanServer(client: MagpieAPIClient, name: String) async -> SkillScanReportDTO? {
        try? await client.send(
            .get("/api/library/check/servers", query: [URLQueryItem(name: "name", value: name)]),
            as: SkillScanReportDTO.self,
            timeout: 30
        )
    }

    func startMCPSignIn(client: MagpieAPIClient, name: String, add: Bool = false, label: String = "") async -> LibraryMCPSignInStateDTO? {
        errorMessage = nil
        do {
            struct Body: Encodable {
                let Name: String
                let Add: Bool
                let Label: String
            }
            return try await client.send(
                .post("/api/library/mcp-signin", body: Body(Name: name, Add: add, Label: label)),
                as: LibraryMCPSignInStateDTO.self,
                timeout: 30
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func pollMCPSignIn(client: MagpieAPIClient, id: String) async -> LibraryMCPSignInStateDTO? {
        try? await client.send(.get("/api/library/mcp-signin/\(id)"), as: LibraryMCPSignInStateDTO.self)
    }

    func cancelMCPSignIn(client: MagpieAPIClient, id: String) async {
        _ = try? await client.sendData(Endpoint.post("/api/library/mcp-signin/\(id)/cancel"))
    }

    func submitMCPSignInCallback(client: MagpieAPIClient, id: String, url: String) async -> Bool {
        errorMessage = nil
        do {
            struct Body: Encodable { let URL: String }
            _ = try await client.sendData(try Endpoint.post("/api/library/mcp-signin/\(id)/callback", body: Body(URL: url)))
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func signOutMCP(client: MagpieAPIClient, name: String) async -> Bool {
        await perform(client: client, path: "/api/library/mcp-signout", body: ["Name": name])
    }

    func loadBiliSettings(client: MagpieAPIClient) async -> BiliSettingsViewDTO? {
        do {
            return try await client.send(.get("/api/library/bili/settings"), as: BiliSettingsViewDTO.self)
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func saveBiliSettings(client: MagpieAPIClient, change: BiliSettingsChangeRequest) async -> BiliSettingsViewDTO? {
        errorMessage = nil
        do {
            return try await client.send(
                .post("/api/library/bili/settings", body: change),
                as: BiliSettingsViewDTO.self
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func loadShareState(client: MagpieAPIClient) async -> LibShareStateDTO? {
        try? await client.send(.get("/api/library/share/state"), as: LibShareStateDTO.self)
    }

    func listShareMarket(
        client: MagpieAPIClient,
        kind: String,
        sort: String,
        query: String,
        page: Int
    ) async -> LibShareMarketDTO? {
        errorMessage = nil
        do {
            struct Body: Encodable {
                let kind: String
                let sort: String
                let q: String
                let page: Int
            }
            return try await client.send(
                .post("/api/library/share/list", body: Body(kind: kind, sort: sort, q: query, page: page)),
                as: LibShareMarketDTO.self,
                timeout: 30
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func getSharePage(client: MagpieAPIClient, kind: String, id: String) async -> LibSharePageDTO? {
        errorMessage = nil
        do {
            struct Body: Encodable { let kind: String; let id: String }
            return try await client.send(
                .post("/api/library/share/get", body: Body(kind: kind, id: id)),
                as: LibSharePageDTO.self,
                timeout: 30
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func toggleShareLike(client: MagpieAPIClient, id: String, on: Bool) async -> Int? {
        do {
            struct Body: Encodable { let id: String; let on: Bool }
            struct Res: Decodable { let likes: Int? }
            let res: Res = try await client.send(
                .post("/api/library/share/like", body: Body(id: id, on: on)),
                as: Res.self
            )
            return res.likes
        } catch {
            return nil
        }
    }

    func importSharedInstructions(client: MagpieAPIClient, id: String) async -> Bool {
        await perform(client: client, path: "/api/library/instructions/from-market", body: ["ID": id])
    }

    func translateMarketAbouts(client: MagpieAPIClient, lang: String, items: [(name: String, text: String)]) async -> [String] {
        guard !items.isEmpty else { return [] }
        struct Item: Encodable { let name: String; let text: String }
        struct Body: Encodable { let Lang: String; let Items: [Item] }
        struct Res: Decodable { let texts: [String]? }
        let body = Body(Lang: lang, Items: items.map { Item(name: $0.name, text: $0.text) })
        let res = try? await client.send(.post("/api/library/market/translate", body: body), as: Res.self, timeout: 30)
        return res?.texts ?? []
    }

    @discardableResult
    private func perform(client: MagpieAPIClient, path: String, body: [String: Any]) async -> Bool {
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body) else {
            errorMessage = String(localized: "请求数据无效")
            return false
        }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let resData = try await client.sendData(
                Endpoint(path: path, method: .post, body: data),
                timeout: 90
            )
            if !resData.isEmpty,
               let updated = try? JSONDecoder().decode(LibraryDTO.self, from: resData),
               updated.agents != nil || updated.skills != nil || updated.servers != nil || updated.env != nil {
                library = updated
                revision += 1
            } else {
                await refresh(client: client)
            }
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    // MARK: - 便捷查询
    func agent(_ id: String) -> LibraryAgentDTO? {
        library?.agents?.first { $0.id == id }
    }

    func agentName(_ id: String) -> String {
        agent(id)?.displayName ?? id
    }

    func agentIcon(_ id: String) -> String? {
        agent(id)?.icon
    }

    /// 可以接收技能 / MCP 的 Agent（排除未安装或未就绪的）。
    var activeAgents: [LibraryAgentDTO] {
        (library?.agents ?? []).filter { $0.gone != true && $0.unseen != true }
    }
}

// MARK: - Magpie Artifacts（Work › Artifacts）
struct ArtifactsResponseDTO: Codable, Sendable {
    var artifacts: [ArtifactDTO]
    var agents: [String]?

    enum CodingKeys: String, CodingKey { case artifacts, agents }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.artifacts = (try? c.decode([ArtifactDTO].self, forKey: .artifacts)) ?? []
        self.agents = try? c.decodeIfPresent([String].self, forKey: .agents)
    }
}

struct ArtifactDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var title: String
    var description: String?
    var created: String?
    var updated: String?
    var url: String
    var versions: [ArtifactVersionDTO]
    var shared: String?
    var sharedVersion: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, description, created, updated, url, versions, shared, sharedVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(String.self, forKey: .id)) ?? ""
        self.title = (try? c.decode(String.self, forKey: .title)) ?? ""
        self.description = try? c.decodeIfPresent(String.self, forKey: .description)
        self.created = try? c.decodeIfPresent(String.self, forKey: .created)
        self.updated = try? c.decodeIfPresent(String.self, forKey: .updated)
        self.url = (try? c.decode(String.self, forKey: .url)) ?? ""
        self.versions = (try? c.decode([ArtifactVersionDTO].self, forKey: .versions)) ?? []
        self.shared = try? c.decodeIfPresent(String.self, forKey: .shared)
        self.sharedVersion = try? c.decodeIfPresent(Int.self, forKey: .sharedVersion)
    }

    /// 服务端返回的本地地址（例如 `http://127.0.0.1:PORT/a/<id>/`）需替换为当前连接的远端 Magpie 主机与端口。
    static func remoteURL(from rawURL: String, serverBaseURL: URL) -> URL? {
        guard var components = URLComponents(string: rawURL) else { return nil }
        components.scheme = serverBaseURL.scheme
        components.host = serverBaseURL.host
        components.port = serverBaseURL.port
        return components.url
    }
}

struct ArtifactVersionDTO: Codable, Sendable, Identifiable, Hashable {
    var n: Int
    var at: String?
    var label: String?
    var agent: String?
    var agentName: String?
    var files: Int?
    var size: Int64?
    var url: String

    var id: Int { n }

    var displayAgent: String? {
        if let agentName, !agentName.isEmpty { return agentName }
        if let agent, !agent.isEmpty { return agent }
        return nil
    }
}

struct ArtifactShareResultDTO: Codable, Sendable {
    var url: String
    var version: Int?
}
