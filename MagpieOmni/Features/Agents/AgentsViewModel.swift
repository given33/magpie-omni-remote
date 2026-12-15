import Foundation
import Observation

/// Agents 页 ViewModel：选模型、页面面板与行操作。
@Observable
@MainActor
final class AgentsViewModel {
    var isSaving = false
    var saveError: String?

    var quotas: [QuotaItemDTO] = []
    var groups: [GroupDTO] = []
    var usageAgents: [UsageGroupDTO] = []
    var modelSpeeds: [String: ModelSpeedDTO] = [:]
    var modelLoads = ModelLoadsSnapshot()
    var isLoadingPanels = false
    var clis: [String: AgentCLIDTO] = [:]
    var clisPending = false
    var isLoadingCLIs = false
    var installs: [AgentInstallDTO] = []
    var drifts: [String: AgentDriftDetailDTO] = [:]

    /// 为某 Agent 的某字段选值（核心「选模型」动作），成功后应用返回的最新 state。
    func pick(
        client: MagpieAPIClient,
        app: AppModel,
        agentID: String,
        fieldKey: String,
        value: String
    ) async -> Bool {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            let body = SetRequest(agent: agentID, field: fieldKey, value: value)
            let newState = try await client.send(.post("/api/set", body: body), as: StateDTO.self)
            app.apply(newState, from: client)
            return true
        } catch {
            saveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 将被隐藏/未选入列表的路由组重新放回该 Agent 的模型列表（`POST /api/agent-models/{id}`），再设为当前值。
    func showAndPick(
        client: MagpieAPIClient,
        app: AppModel,
        agentID: String,
        fieldKey: String,
        ref: String,
        value: String
    ) async -> Bool {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            if !ref.isEmpty {
                struct ShowBody: Encodable { let Show: String }
                _ = try await client.sendData(
                    try Endpoint.post("/api/agent-models/\(agentID)", body: ShowBody(Show: ref))
                )
            }
            let body = SetRequest(agent: agentID, field: fieldKey, value: value)
            let newState = try await client.send(.post("/api/set", body: body), as: StateDTO.self)
            app.apply(newState, from: client)
            return true
        } catch {
            saveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    // MARK: - 面板
    func loadPanels(client: MagpieAPIClient, app: AppModel? = nil, force: Bool = false) async {
        let token = app?.activationToken ?? UUID()
        guard app == nil || app?.acceptsPrefetch(from: client, token: token) == true else { return }
        func fillFromCache() {
            if let cached = app?.prefetchedUsage30d { usageAgents = cached.agents ?? [] }
            if let cached = app?.prefetchedQuotas { quotas = cached }
            if let cached = app?.prefetchedGroups { groups = cached.groups }
        }
        fillFromCache()
        if !force, let app, app.prefetchedUsage30d != nil, app.prefetchedQuotas != nil, app.prefetchedGroups != nil { return }
        isLoadingPanels = true
        defer { isLoadingPanels = false }
        if let app {
            await app.awaitPrefetchIfNeeded(client: client, token: token)
            guard !Task.isCancelled, app.acceptsPrefetch(from: client, token: token) else { return }
            fillFromCache()
        }
        let needsUsage = force || app?.prefetchedUsage30d == nil
        let needsQuotas = force || app?.prefetchedQuotas == nil
        let needsGroups = force || app?.prefetchedGroups == nil
        async let usageTask: UsageDTO? = needsUsage ? (try? client.send(
            .get("/api/usage", query: [URLQueryItem(name: "period", value: "30d")]),
            as: UsageDTO.self, timeout: 60
        )) : nil
        async let quotasTask: [QuotaItemDTO]? = needsQuotas ? (try? client.send(.get("/api/usage/quotas"), as: [QuotaItemDTO].self, timeout: 60)) : nil
        async let groupsTask: GroupsResponseDTO? = needsGroups ? (try? client.send(.get("/api/groups"), as: GroupsResponseDTO.self)) : nil

        if let usage = await usageTask, !Task.isCancelled,
           app == nil || app?.acceptsPrefetch(from: client, token: token) == true {
            usageAgents = usage.agents ?? []
            app?.prefetchedUsage30d = usage
        }
        if let result = await quotasTask, !Task.isCancelled,
           app == nil || app?.acceptsPrefetch(from: client, token: token) == true {
            quotas = result
            app?.prefetchedQuotas = result
        }
        if let response = await groupsTask, !Task.isCancelled,
           app == nil || app?.acceptsPrefetch(from: client, token: token) == true {
            groups = response.groups
            app?.prefetchedGroups = response
        }
    }

    // MARK: - 行操作
    func openAgent(client: MagpieAPIClient, id: String) async -> Bool {
        do {
            struct Body: Encodable { var agent: String }
            _ = try await client.sendData(try Endpoint.post("/api/agents/open", body: Body(agent: id)))
            return true
        } catch {
            saveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func restartAgent(client: MagpieAPIClient, id: String) async -> Bool {
        await stateAction(client: client, path: "/api/agents/restart/\(id)")
    }

    func disconnectOffline(client: MagpieAPIClient, id: String) async -> Bool {
        await stateAction(client: client, path: "/api/agents/disconnect-offline/\(id)")
    }

    /// 切换单个 Agent 的遥测开关（`POST /api/agents/telemetry/{id}`）。
    func setTelemetry(
        client: MagpieAPIClient,
        app: AppModel,
        agentID: String,
        off: Bool
    ) async -> Bool {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let off: Bool }
            let newState: StateDTO = try await client.send(
                .post("/api/agents/telemetry/\(agentID)", body: Body(off: off)),
                as: StateDTO.self
            )
            app.apply(newState, from: client)
            return true
        } catch {
            saveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 切换 Claude Desktop 独立应用隔离模式（`POST /api/settings/desktop-isolated`）。
    func setDesktopIsolated(
        client: MagpieAPIClient,
        app: AppModel,
        on: Bool
    ) async -> Bool {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let on: Bool }
            let newState: StateDTO = try await client.send(
                .post("/api/settings/desktop-isolated", body: Body(on: on)),
                as: StateDTO.self
            )
            app.apply(newState, from: client)
            return true
        } catch {
            saveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 加载模型近 7 日实测速度（`/api/model-speeds`）与插件实时负载（`/api/model-loads`）。
    func loadSpeedsAndLoads(client: MagpieAPIClient) async {
        async let speedsTask: [String: ModelSpeedDTO]? = try? client.send(
            .get("/api/model-speeds"),
            as: [String: ModelSpeedDTO].self,
            timeout: 15
        )
        async let loadsTask: [String: JSONValue]? = try? client.send(
            .get("/api/model-loads"),
            as: [String: JSONValue].self,
            timeout: 15
        )
        if let speeds = await speedsTask {
            self.modelSpeeds = speeds
        }
        if let rawLoads = await loadsTask {
            self.modelLoads = ModelLoadsSnapshot.parse(from: rawLoads)
        }
    }

    /// 切换某个 Agent 模型的 Fast / UltraFast 优先级档位（`POST /api/agent-fast`）。
    func setAgentFast(
        client: MagpieAPIClient,
        app: AppModel,
        forAgent: String,
        ref: String,
        fast: Bool,
        ultra: Bool
    ) async -> Bool {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            struct FastBody: Encodable {
                let For: String
                let Ref: String
                let Fast: Bool
                let Ultra: Bool
            }
            _ = try await client.sendData(
                try Endpoint.post("/api/agent-fast", body: FastBody(For: forAgent, Ref: ref, Fast: fast, Ultra: ultra))
            )
            await app.refresh()
            MagpieHaptics.light()
            return true
        } catch {
            saveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    // MARK: - 上游 Agent CLI / 安装 / 漂移 / 预览 / 仅本机

    func loadCLIs(client: MagpieAPIClient) async {
        isLoadingCLIs = true
        defer { isLoadingCLIs = false }
        do {
            let res: AgentCLIsResponseDTO = try await client.send(
                .get("/api/agents/cli"),
                as: AgentCLIsResponseDTO.self,
                timeout: 20
            )
            clis = res.agents
            clisPending = res.pending
        } catch {
            saveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func updateCLI(client: MagpieAPIClient, id: String) async -> AgentCLIDTO? {
        saveError = nil
        do {
            let updated: AgentCLIDTO = try await client.send(
                .post("/api/agents/cli/\(id)"),
                as: AgentCLIDTO.self,
                timeout: 180
            )
            clis[id] = updated
            return updated
        } catch {
            saveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func loadInstalls(client: MagpieAPIClient) async {
        if let list = try? await client.send(.get("/api/agents/install"), as: [AgentInstallDTO].self, timeout: 15) {
            installs = list
        }
    }

    func loadDrifts(client: MagpieAPIClient, app: AppModel) async {
        let token = app.activationToken
        if let map = try? await client.send(.get("/api/drift"), as: [String: AgentDriftDetailDTO].self, timeout: 15),
           !Task.isCancelled, app.acceptsPrefetch(from: client, token: token) {
            drifts = map
        }
    }

    func fetchDisconnectPreview(client: MagpieAPIClient, id: String) async -> AgentDisconnectPreviewDTO {
        do {
            return try await client.send(
                .get("/api/agents/preview/\(id)"),
                as: AgentDisconnectPreviewDTO.self,
                timeout: 30
            )
        } catch {
            return AgentDisconnectPreviewDTO(
                changes: [],
                error: (error as? APIError)?.errorDescription ?? error.localizedDescription
            )
        }
    }

    /// 将指定 Agent 的选型锁定在本机，不参与云同步（`POST /api/agents/here`）。
    func setAgentHere(client: MagpieAPIClient, app: AppModel, agentID: String, on: Bool) async -> Bool {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable {
                let Agent: String
                let On: Bool
            }
            let updated: SettingsDTO = try await client.send(
                .post("/api/agents/here", body: Body(Agent: agentID, On: on)),
                as: SettingsDTO.self
            )
            app.syncSettings(updated)
            MagpieHaptics.light()
            return true
        } catch {
            saveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 显式离线写入原生 Agent 的待生效模型设置（`POST /api/agents/stage/{id}`）。
    func stageModel(
        client: MagpieAPIClient,
        app: AppModel,
        agentID: String,
        field: String,
        value: String
    ) async -> Bool {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable {
                let Field: String
                let Value: String
            }
            let newState: StateDTO = try await client.send(
                .post("/api/agents/stage/\(agentID)", body: Body(Field: field, Value: value)),
                as: StateDTO.self
            )
            app.apply(newState)
            return true
        } catch {
            saveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 切换或遗忘 Agent 桌面端自带登录账号（`POST /api/agents/signin/{id}`）。
    func appSignIn(
        client: MagpieAPIClient,
        app: AppModel,
        agentID: String,
        action: String,
        uid: String
    ) async -> Bool {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable {
                let Action: String
                let UID: String
            }
            let newState: StateDTO = try await client.send(
                .post("/api/agents/signin/\(agentID)", body: Body(Action: action, UID: uid)),
                as: StateDTO.self
            )
            app.apply(newState)
            return true
        } catch {
            saveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    private func stateAction(client: MagpieAPIClient, path: String) async -> Bool {
        do {
            _ = try await client.sendData(Endpoint.post(path))
            return true
        } catch {
            saveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }
}
