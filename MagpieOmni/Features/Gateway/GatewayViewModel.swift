import Foundation
import Observation

/// `POST /api/caller-keys/limit-key` 的 `limit` 对象。
/// 只带用户可设置的字段；`since` 由服务端维护。
struct GatewayLimitPayload: Encodable, Sendable {
    var period: String
    var days: Int?
    var hours: Int?
    var account: String?
    var accountWindow: String?
    var tokens: Int64?
    var cost: Double?
    var cacheReads: Bool?
    var models: [String]?
}

/// `POST /api/gateway/take-over` 与 `POST /api/gateway/restart` 响应体（`gatewayFixJSON`）。
struct GatewayFixDTO: Codable, Sendable, Hashable {
    var ok: Bool
    var reason: String?
    var pid: Int?
    var path: String?
    var port: String?
    var version: String?
    var error: String?
    var name: String?
    var tailscale: Bool?
    var alt: String?

    var summaryMessage: String {
        if ok {
            return String(localized: "网关操作已完成并正在提供服务。")
        }
        switch reason ?? "" {
        case "not-magpie":
            return String(localized: "端口 \(port ?? "") 被其他程序占用（PID \(pid ?? 0)）。")
        case "container":
            return String(localized: "端口由容器或虚拟机中的 magpie 占用，请在对应容器环境中停止。")
        case "unseen":
            return String(localized: "端口由其他用户或管理员进程监听，无法直接结束。")
        case "denied":
            return String(localized: "无权限结束正在运行的 magpie（PID \(pid ?? 0)）。")
        case "stuck":
            return String(localized: "旧 magpie 进程未能退出，请手动结束。")
        case "respawned":
            return String(localized: "检测到系统守护服务立即重启了旧 magpie。")
        case "taken":
            let holder = name ?? path ?? String(localized: "其他程序")
            return String(localized: "端口 \(port ?? "") 已被 \(holder) 占用。")
        case "reserved":
            return String(localized: "端口 \(port ?? "") 被系统保留（Hyper-V / WSL / Docker）。")
        case "other":
            return String(localized: "另一版本 magpie (\(version ?? "")) 正在占用网关端口，请使用「接管端口」。")
        default:
            return error ?? String(localized: "网关重启或接管失败。")
        }
    }
}

@Observable
@MainActor
final class GatewayViewModel {
    var keys: [GatewayKeyDTO] = []
    var gateway: GatewayStateDTO?
    var models: [GatewayModelDTO] = []
    var accounts: [GatewayModelDTO] = []
    var accountWindows: [GatewayAccountWindowDTO] = []
    var accountGroups: [GatewayAccountGroupDTO] = []
    var mcpServers: [GatewayMCPServerDTO] = []
    var agentsOff = AgentsOffDTO()
    var callDetail: GatewayCallDetailDTO?
    var gatewayFixNotice: String?
    var gatewayMode: String = ""
    var isLoading = false
    var isOperating = false
    var isUpdatingAgentsOff = false
    var errorMessage: String?

    func load(client: MagpieAPIClient) async {
        isLoading = true
        errorMessage = nil
        do {
            let res = try await client.send(.get("/api/caller-keys"), as: GatewayKeysResponseDTO.self)
            self.keys = res.keys
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    func loadGateway(client: MagpieAPIClient) async {
        do {
            let envelope: GatewayStateEnvelope = try await client.send(
                .get("/api/providers"),
                as: GatewayStateEnvelope.self,
                timeout: 60
            )
            gateway = envelope.gateway
        } catch {
            if gateway == nil {
                errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    /// 暂停或恢复本地网关（`POST /api/gateway/pause`）。
    func setGatewayPaused(client: MagpieAPIClient, paused: Bool) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { let on: Bool }
            _ = try await client.sendData(try Endpoint.post("/api/gateway/pause", body: Body(on: paused)))
            await loadGateway(client: client)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 独立重启网关服务（`POST /api/gateway/restart`）。
    func restartGateway(client: MagpieAPIClient) async -> GatewayFixDTO? {
        await runGatewayFix(client: client, path: "/api/gateway/restart")
    }

    /// 接管其他 magpie 实例占用的网关端口（`POST /api/gateway/take-over`）。
    func takeOverGateway(client: MagpieAPIClient) async -> GatewayFixDTO? {
        await runGatewayFix(client: client, path: "/api/gateway/take-over")
    }

    private func runGatewayFix(client: MagpieAPIClient, path: String) async -> GatewayFixDTO? {
        isOperating = true
        errorMessage = nil
        gatewayFixNotice = nil
        defer { isOperating = false }
        do {
            let res = try await client.send(Endpoint.post(path), as: GatewayFixDTO.self, timeout: 45)
            gatewayFixNotice = res.summaryMessage
            if res.ok {
                await loadGateway(client: client)
                MagpieHaptics.success()
            } else {
                errorMessage = res.summaryMessage
            }
            return res
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 设置网关运行模式（`POST /api/settings/gateway-mode`，`""` 自动 / `"on"` 仅网关 / `"off"` 完整）。
    func setGatewayMode(client: MagpieAPIClient, mode: String) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { let mode: String }
            let st = try await client.send(
                try Endpoint.post("/api/settings/gateway-mode", body: Body(mode: mode)),
                as: SettingsDTO.self
            )
            gatewayMode = st.gatewayMode ?? mode
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func loadModels(client: MagpieAPIClient) async {
        do {
            let res: GatewayModelsResponseDTO = try await client.send(
                .get("/api/caller-keys/models"),
                as: GatewayModelsResponseDTO.self
            )
            models = res.models ?? []
            accounts = res.accounts ?? []
        } catch {
            // 模型列表失败不阻断其他区域
        }
    }

    func loadAccountWindows(client: MagpieAPIClient) async {
        do {
            let res: GatewayAccountWindowsResponseDTO = try await client.send(
                .get("/api/caller-keys/account-windows"),
                as: GatewayAccountWindowsResponseDTO.self
            )
            accountWindows = res.windows
        } catch {
            // 账号窗口列表失败不阻断
        }
    }

    /// 读取 / 保存 / 删除账户组（官方 `GET/POST /api/account-groups`）。
    func loadAccountGroups(client: MagpieAPIClient) async {
        do {
            struct Response: Decodable { var groups: [GatewayAccountGroupDTO]? }
            let res: Response = try await client.send(
                .get("/api/account-groups"),
                as: Response.self
            )
            accountGroups = res.groups ?? []
        } catch {
            // 分组读取失败不阻断
        }
    }

    func saveAccountGroup(
        client: MagpieAPIClient,
        id: String?,
        name: String,
        accounts: [String]
    ) async -> Bool {
        await accountGroupAction(
            client: client,
            action: "save",
            body: AccountGroupBody(id: id, name: name, accounts: accounts)
        )
    }

    func removeAccountGroup(client: MagpieAPIClient, id: String) async -> Bool {
        await accountGroupAction(
            client: client,
            action: "remove",
            body: AccountGroupBody(id: id)
        )
    }

    private func accountGroupAction(
        client: MagpieAPIClient,
        action: String,
        body: AccountGroupBody
    ) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            let resData = try await client.sendData(
                try Endpoint.post("/api/account-groups/\(action)", body: body)
            )
            struct Response: Decodable { var groups: [GatewayAccountGroupDTO]? }
            if let res = try? JSONDecoder().decode(Response.self, from: resData) {
                accountGroups = res.groups ?? []
            }
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    private struct AccountGroupBody: Encodable {
        var id: String?
        var name: String?
        var accounts: [String]?

        init(id: String? = nil, name: String? = nil, accounts: [String]? = nil) {
            self.id = id
            self.name = name
            self.accounts = accounts
        }
    }

    func loadAll(client: MagpieAPIClient) async {
        await load(client: client)
        await loadGateway(client: client)
        await loadModels(client: client)
        await loadAccountWindows(client: client)
        await loadMCPServers(client: client)
        await loadAgentsOff(client: client)
    }

    /// 获取可按网关密钥授权的 MCP 服务与工具清单（`GET /api/caller-keys/mcp`）。
    func loadMCPServers(client: MagpieAPIClient) async {
        if let res = try? await client.send(.get("/api/caller-keys/mcp"), as: GatewayMCPServersResponseDTO.self) {
            mcpServers = res.servers
        }
    }

    /// 设置某个网关密钥的 MCP 服务/工具访问白名单（`POST /api/caller-keys/mcp-key`）。
    /// `mcp` 为空表示允许全部；`["-"]` 表示禁止所有 MCP；其他元素为 `"server"` 或 `"server/tool"`。
    func setMCP(client: MagpieAPIClient, keyID: String, mcp: [String]) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable {
                var key: String
                var mcp: [String]
            }
            let res: GatewayKeysResponseDTO = try await client.send(
                .post("/api/caller-keys/mcp-key", body: Body(key: keyID, mcp: mcp)),
                as: GatewayKeysResponseDTO.self
            )
            self.keys = res.keys
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func loadAgentsOff(client: MagpieAPIClient) async {
        if let res = try? await client.send(.get("/api/agents-off"), as: AgentsOffDTO.self) {
            agentsOff = res
        }
    }

    func setAgentsOff(client: MagpieAPIClient, ids: [String], off: Bool) async -> Bool {
        guard !ids.isEmpty else { return false }
        isUpdatingAgentsOff = true
        errorMessage = nil
        defer { isUpdatingAgentsOff = false }
        do {
            struct Body: Encodable {
                let IDs: [String]
                let Off: Bool
            }
            let updated: AgentsOffDTO = try await client.send(
                .post("/api/agents-off", body: Body(IDs: ids, Off: off)),
                as: AgentsOffDTO.self
            )
            agentsOff = updated
            MagpieHaptics.light()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func loadCall(client: MagpieAPIClient, id: Int64) async -> GatewayCallDetailDTO? {
        do {
            let detail: GatewayCallDetailDTO = try await client.send(
                .get("/api/gateway/call", query: [URLQueryItem(name: "id", value: "\(id)")]),
                as: GatewayCallDetailDTO.self
            )
            callDetail = detail
            return detail
        } catch {
            return nil
        }
    }

    /// 新建 Key。action 必须是 `add-key`；`admin` 为空、`local` 或 `any`。
    func create(
        client: MagpieAPIClient,
        name: String,
        admin: String,
        readOnly: Bool
    ) async -> String? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable {
                var name: String
                var admin: String
                var readOnly: Bool
            }
            let res: GatewayKeysResponseDTO = try await client.send(
                .post("/api/caller-keys/add-key", body: Body(name: name, admin: admin, readOnly: readOnly)),
                as: GatewayKeysResponseDTO.self
            )
            self.keys = res.keys
            MagpieHaptics.success()
            return res.secret
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 取回某个 Key 的明文（`copy-key`）。用于用户主动查看/复制。
    func revealSecret(client: MagpieAPIClient, id: String) async -> String? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { var key: String }
            let res: GatewayKeysResponseDTO = try await client.send(
                .post("/api/caller-keys/copy-key", body: Body(key: id)),
                as: GatewayKeysResponseDTO.self
            )
            self.keys = res.keys
            return res.secret
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 轮换 Key 的明文；返回新的明文。
    func rotate(client: MagpieAPIClient, id: String) async -> String? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { var key: String }
            let res: GatewayKeysResponseDTO = try await client.send(
                .post("/api/caller-keys/rotate-key", body: Body(key: id)),
                as: GatewayKeysResponseDTO.self
            )
            self.keys = res.keys
            MagpieHaptics.success()
            return res.secret
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func rename(client: MagpieAPIClient, id: String, name: String) async {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { var key: String; var name: String }
            let res: GatewayKeysResponseDTO = try await client.send(
                .post("/api/caller-keys/rename-key", body: Body(key: id, name: name)),
                as: GatewayKeysResponseDTO.self
            )
            self.keys = res.keys
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 设置、替换或移除一个限额。
    ///
    /// - `index == nil`：把 `limit` 作为该 Key 唯一的限额（`limit == nil` 即清除）。
    /// - `index` 为已有下标：替换该限额；`index == limits.count`：追加；
    ///   `limit == nil` 且下标有效：移除该限额。
    func setLimit(
        client: MagpieAPIClient,
        keyID: String,
        limit: GatewayLimitPayload?,
        index: Int?
    ) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable {
                var key: String
                var limit: GatewayLimitPayload?
                var index: Int?
            }
            let res: GatewayKeysResponseDTO = try await client.send(
                .post("/api/caller-keys/limit-key", body: Body(key: keyID, limit: limit, index: index)),
                as: GatewayKeysResponseDTO.self
            )
            self.keys = res.keys
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 把某个限额已用的 tokens 与成本清零（`reset-limit-key`）。
    /// `index == nil` 时重置该 Key 的所有限额。
    func resetLimit(client: MagpieAPIClient, keyID: String, index: Int?) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable {
                var key: String
                var index: Int?
            }
            let res: GatewayKeysResponseDTO = try await client.send(
                .post("/api/caller-keys/reset-limit-key", body: Body(key: keyID, index: index)),
                as: GatewayKeysResponseDTO.self
            )
            self.keys = res.keys
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func setRouting(client: MagpieAPIClient, keyID: String, routing: String) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { var key: String; var routing: String }
            let res: GatewayKeysResponseDTO = try await client.send(
                .post("/api/caller-keys/routing-key", body: Body(key: keyID, routing: routing)),
                as: GatewayKeysResponseDTO.self
            )
            self.keys = res.keys
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func setMemory(client: MagpieAPIClient, keyID: String, memory: Bool) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { var key: String; var memory: Bool }
            let res: GatewayKeysResponseDTO = try await client.send(
                .post("/api/caller-keys/memory-key", body: Body(key: keyID, memory: memory)),
                as: GatewayKeysResponseDTO.self
            )
            self.keys = res.keys
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func toggle(client: MagpieAPIClient, id: String, turnOn: Bool) async {
        let action = turnOn ? "on-key" : "off-key"
        do {
            struct KeyActionBody: Encodable { var key: String }
            let res: GatewayKeysResponseDTO = try await client.send(
                .post("/api/caller-keys/\(action)", body: KeyActionBody(key: id)),
                as: GatewayKeysResponseDTO.self
            )
            self.keys = res.keys
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func delete(client: MagpieAPIClient, id: String) async -> Bool {
        do {
            struct RemoveBody: Encodable { var key: String }
            let res: GatewayKeysResponseDTO = try await client.send(
                .post("/api/caller-keys/remove-key", body: RemoveBody(key: id)),
                as: GatewayKeysResponseDTO.self
            )
            self.keys = res.keys
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 按目标顺序通过官方 `POST /api/caller-keys/move-key` 持久化网关密钥列表排序。
    func reorderKeys(client: MagpieAPIClient, orderedIDs: [String]) async -> Bool {
        let plan = GatewayKeyOrderPlanner.moves(from: keys.map(\.id), to: orderedIDs)
        guard !plan.isEmpty else { return true }
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct MoveBody: Encodable {
                let key: String
                let index: Int
            }
            for step in plan {
                let res: GatewayKeysResponseDTO = try await client.send(
                    .post("/api/caller-keys/move-key", body: MoveBody(key: step.key, index: step.index)),
                    as: GatewayKeysResponseDTO.self
                )
                self.keys = res.keys
            }
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            await load(client: client)
            return false
        }
    }
}

/// 将目标顺序编译为最少步数的 `move-key` 操作序列（单条拖动仅 1 次请求）。
enum GatewayKeyOrderPlanner {
    struct Move: Equatable, Sendable {
        let key: String
        let index: Int
    }

    static func moves(from current: [String], to desired: [String]) -> [Move] {
        var working = current
        var plan: [Move] = []
        for (targetIndex, id) in desired.enumerated() {
            guard targetIndex < working.count else { break }
            if working[targetIndex] == id { continue }
            guard let currentIndex = working.firstIndex(of: id) else { continue }
            working.remove(at: currentIndex)
            working.insert(id, at: targetIndex)
            plan.append(Move(key: id, index: targetIndex))
        }
        return plan
    }
}
