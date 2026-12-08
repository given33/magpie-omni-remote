import Foundation
import Observation

@Observable
@MainActor
final class ProvidersViewModel {
    var providers: [ProviderDTO] = []
    var presets: [PresetDTO] = []
    /// 插件提供的订阅（Add 面板的 plugin subs）。
    var plugins: [PluginSubDTO] = []
    /// 已下架但仍在启用的旧插件迁移提示。
    var withdrawn: [WithdrawnPluginDTO] = []
    /// 不再向新用户提供添加的内置插件预设 ID。
    var noNew: [String] = []
    /// 可一键迁移到 agy-cli 的旧 Antigravity 账号列表。
    var agyMove: [String] = []
    var agyMoveBusy = false
    var agyMoveError: String?
    var agyMoveNotice: String?
    /// 最近一次切号返回的 agy 切换/等待状态（`provider.AgyPick`）。
    var agyPickNotice: ProviderDTO.AgyPickDTO?
    /// 用户自定义 Provider 分组（#7230）。
    var providerGroups: [ProviderGroupDTO] = []
    var codexDaemon: String?
    var codexApp: String?
    var codexProjects = false
    var isLoading = false
    var errorMessage: String?
    var testResult: String?
    var isOperating = false

    func load(client: MagpieAPIClient, app: AppModel? = nil) async {
        let token = app?.activationToken ?? UUID()
        guard app == nil || app?.acceptsPrefetch(from: client, token: token) == true else { return }
        let cached = app?.prefetchedProviders
        if let cached { apply(cached) }
        isLoading = cached == nil && providers.isEmpty
        errorMessage = nil
        do {
            let res = try await client.send(.get("/api/providers"), as: ProvidersResponseDTO.self)
            guard !Task.isCancelled,
                  app == nil || app?.acceptsPrefetch(from: client, token: token) == true else {
                isLoading = false
                return
            }
            apply(res)
            app?.prefetchedProviders = res
        } catch {
            if !Task.isCancelled, cached == nil, providers.isEmpty,
               app == nil || app?.acceptsPrefetch(from: client, token: token) == true {
                errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
        isLoading = false
    }

    private func apply(_ res: ProvidersResponseDTO) {
        self.providers = res.providers
        self.presets = res.presets ?? []
        self.plugins = res.plugins ?? []
        self.withdrawn = res.withdrawn ?? []
        self.noNew = res.noNew ?? []
        self.agyMove = res.agyMove ?? []
        if let gs = res.providerGroups {
            self.providerGroups = gs
        }
        self.codexDaemon = res.codexDaemon
        self.codexApp = res.codexApp
        self.codexProjects = res.codexProjects == true
    }

    func toggle(client: MagpieAPIClient, id: String, turnOn: Bool) async {
        isOperating = true
        defer { isOperating = false }
        let action = turnOn ? "on" : "off"
        do {
            struct ActionBody: Encodable {
                let id: String
            }
            _ = try await client.sendData(try .post("/api/provider/\(action)", body: ActionBody(id: id)))
            if let idx = providers.firstIndex(where: { $0.id == id }) {
                providers[idx].off = !turnOn
            }
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func delete(client: MagpieAPIClient, id: String) async -> Bool {
        isOperating = true
        defer { isOperating = false }
        do {
            struct DeleteBody: Encodable {
                let id: String
            }
            _ = try await client.sendData(try .post("/api/provider/delete", body: DeleteBody(id: id)))
            providers.removeAll { $0.id == id }
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func testResults(
        client: MagpieAPIClient,
        id: String,
        account: String? = nil,
        models: [String]? = nil,
        run: String? = nil
    ) async -> ProviderTestResponseDTO? {
        isOperating = true
        defer { isOperating = false }
        do {
            let response: ProviderTestResponseDTO = try await client.send(
                .post(
                    "/api/provider/test",
                    body: ProviderTestRequest(id: id, account: account, test: models, run: run)
                ),
                as: ProviderTestResponseDTO.self,
                timeout: 300
            )
            testResult = nil
            return response
        } catch {
            testResult = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 停止一次进行中的测试（官方 `/api/provider/teststop`）。
    func stopTest(client: MagpieAPIClient, run: String) async {
        guard !run.isEmpty else { return }
        do {
            struct Body: Encodable { let run: String }
            _ = try await client.sendData(
                try Endpoint.post("/api/provider/teststop", body: Body(run: run))
            )
        } catch {
            // 停止失败不覆盖测试结果
        }
    }

    /// 中转站质量实测（官方 `POST /api/relay-check`）：验证准确性、工具调用与输出速度。
    func checkRelay(client: MagpieAPIClient, provider: String, model: String) async -> RelayCheckResultDTO? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { let provider: String; let model: String }
            let result: RelayCheckResultDTO = try await client.send(
                .post("/api/relay-check", body: Body(provider: provider, model: model)),
                as: RelayCheckResultDTO.self,
                timeout: 180
            )
            return result
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 重新检测 Claude 订阅账号的出口地区（官方 `POST /api/egress/check`）。
    func checkEgress(client: MagpieAPIClient) async -> EgressResultDTO? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            let result: EgressResultDTO = try await client.send(
                .post("/api/egress/check"),
                as: EgressResultDTO.self,
                timeout: 30
            )
            await load(client: client)
            return result
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 从厂商重新拉取模型列表（可带编辑中的草稿端点与 Key）。
    func refreshModels(
        client: MagpieAPIClient,
        id: String,
        key: String,
        chat: String,
        responses: String,
        anthropic: String,
        gemini: String,
        proxy: String
    ) async -> ProviderRefreshModelsResponseDTO? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            let request = ProviderRefreshModelsRequest(
                id: id,
                typed: true,
                key: key.isEmpty ? nil : key,
                chat: chat.isEmpty ? nil : chat,
                responses: responses.isEmpty ? nil : responses,
                anthropic: anthropic.isEmpty ? nil : anthropic,
                gemini: gemini.isEmpty ? nil : gemini,
                proxy: proxy.isEmpty ? nil : proxy
            )
            let response: ProviderRefreshModelsResponseDTO = try await client.send(
                .post("/api/provider/models", body: request),
                as: ProviderRefreshModelsResponseDTO.self,
                timeout: 180
            )
            await load(client: client)
            return response
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func checkBalance(client: MagpieAPIClient, id: String) async -> ProviderBalanceResponseDTO? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            return try await client.send(
                .post("/api/provider/balance", body: ProviderBalanceRequest(id: id)),
                as: ProviderBalanceResponseDTO.self,
                timeout: 30
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func detect(client: MagpieAPIClient, request: ProviderDetectRequest) async -> ProviderDetectResponseDTO? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            return try await client.send(
                .post("/api/provider/detect", body: request),
                as: ProviderDetectResponseDTO.self
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func save(client: MagpieAPIClient, request: ProviderSaveRequest) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            _ = try await client.sendData(try Endpoint.post("/api/provider/save", body: request))
            await load(client: client)
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    // MARK: - 插件订阅登录
    /// 插件登录的一步（官方 `/api/plugin-signin/prompt`）。
    func pluginPrompt(
        client: MagpieAPIClient,
        provider: String,
        method: Int,
        inputs: [String: String],
        key: String? = nil,
        value: String? = nil
    ) async -> PluginPromptResponseDTO? {
        var body: [String: Any] = [
            "provider": provider,
            "method": method,
            "inputs": inputs
        ]
        if let key { body["key"] = key }
        if let value { body["value"] = value }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else {
            errorMessage = String(localized: "请求数据无效")
            return nil
        }
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            let resData = try await client.sendData(
                Endpoint(path: "/api/plugin-signin/prompt", method: .post, body: data),
                timeout: 60
            )
            return try? JSONDecoder().decode(PluginPromptResponseDTO.self, from: resData)
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 发起插件登录（官方 `/api/plugin-signin`）。
    func pluginSignIn(
        client: MagpieAPIClient,
        provider: String,
        method: Int,
        inputs: [String: String],
        key: String? = nil,
        proxy: String? = nil,
        user: String? = nil
    ) async -> PluginSignInStateDTO? {
        var body: [String: Any] = [
            "provider": provider,
            "method": method,
            "inputs": inputs
        ]
        if let key { body["key"] = key }
        if let proxy { body["proxy"] = proxy }
        if let user { body["user"] = user }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else {
            errorMessage = String(localized: "请求数据无效")
            return nil
        }
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            let resData = try await client.sendData(
                Endpoint(path: "/api/plugin-signin", method: .post, body: data),
                timeout: 120
            )
            return try? JSONDecoder().decode(PluginSignInStateDTO.self, from: resData)
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    // MARK: - 多密钥
    func addKey(
        client: MagpieAPIClient,
        id: String,
        name: String,
        key: String,
        protocolName: String? = nil,
        weight: Int? = nil,
        plan: String? = nil
    ) async -> Bool {
        var body: [String: Any] = ["Name": name, "Key": key]
        if let protocolName, !protocolName.isEmpty { body["Protocol"] = protocolName }
        if let weight, weight > 0 { body["Weight"] = weight }
        if let plan, !plan.isEmpty { body["Plan"] = plan }
        return await keyAction(client: client, path: "/api/keys/add", id: id, body: body)
    }

    func importKeys(client: MagpieAPIClient, id: String, keys: String) async -> Bool {
        await keyAction(client: client, path: "/api/keys/import", id: id, body: ["Key": keys])
    }

    /// 保存 Provider 的展示/路由顺序（官方 `/api/providers/arrange`）。
    func arrange(client: MagpieAPIClient, order: [String]) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { let order: [String] }
            _ = try await client.sendData(try Endpoint.post("/api/providers/arrange", body: Body(order: order)))
            await load(client: client)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 保存单个 Provider 内部多密钥或多订阅账号的故障转移顺序（官方 `POST /api/provider/arrange`）。
    func arrangeAccounts(client: MagpieAPIClient, id: String, accountOrder: [String]) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable {
                let id: String
                let accountOrder: [String]
            }
            let data = try await client.sendData(
                try Endpoint.post("/api/provider/arrange", body: Body(id: id, accountOrder: accountOrder)),
                timeout: 30
            )
            if let res = try? JSONDecoder().decode(ProvidersResponseDTO.self, from: data) {
                apply(res)
            } else {
                await load(client: client)
            }
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 保存前向厂商拉取模型列表（官方 Add 表单的 Fetch models），不写入任何配置。
    func previewModels(client: MagpieAPIClient, request: ProviderSaveRequest) async -> ProviderListResponseDTO? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            return try await client.send(
                .post("/api/provider/list", body: request),
                as: ProviderListResponseDTO.self,
                timeout: 60
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 读取已保存的主 Key（官方编辑器的 Show）。
    func revealKey(client: MagpieAPIClient, id: String) async -> String? {
        isOperating = true
        defer { isOperating = false }
        do {
            let response: ProviderKeyResponseDTO = try await client.send(
                .post("/api/provider/key", body: ProviderKeyRequest(id: id)),
                as: ProviderKeyResponseDTO.self
            )
            return response.key
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    private struct ProviderKeyRequest: Encodable {
        let id: String
    }

    /// 忘记厂商模型列表（官方 editor 的 Forget list），下次刷新重新拉取。
    func forgetModelList(client: MagpieAPIClient, id: String) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            _ = try await client.sendData(
                try Endpoint.post("/api/provider/unfetch", body: ProviderKeyRequest(id: id))
            )
            await load(client: client)
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 重命名模型（官方编辑器的模型改名动作）。
    func renameModel(client: MagpieAPIClient, providerID: String, model: String, name: String) async -> Bool {
        isOperating = true
        defer { isOperating = false }
        do {
            _ = try await client.sendData(
                try Endpoint.post(
                    "/api/provider/name",
                    body: RenameModelBody(id: providerID, model: model, modelName: name)
                )
            )
            await load(client: client)
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    private struct RenameModelBody: Encodable {
        let id: String
        let model: String
        let modelName: String
    }

    func setUseFirst(client: MagpieAPIClient, id: String, on: Bool) async {
        await simpleAction(client: client, path: "/api/provider/usefirst", body: ["id": id, "useFirst": on])
    }

    func setStandIn(client: MagpieAPIClient, id: String, noStandIn: Bool) async {
        await simpleAction(client: client, path: "/api/provider/standin", body: ["id": id, "noStandIn": noStandIn])
    }

    /// 订阅账号：保持登录在固定账号 / 只切换登录 / 自动重启 Codex App。
    func setKeepLogin(client: MagpieAPIClient, id: String, on: Bool, keepAs: String?) async {
        var body: [String: Any] = ["id": id, "keepLogin": on]
        if let keepAs, !keepAs.isEmpty { body["keepLoginAs"] = keepAs }
        await simpleAction(client: client, path: "/api/provider/keeplogin", body: body)
    }

    func setSwitchOnly(client: MagpieAPIClient, id: String, on: Bool) async {
        await simpleAction(client: client, path: "/api/provider/switchonly", body: ["id": id, "switchOnly": on])
    }

    func setRestartApp(client: MagpieAPIClient, id: String, on: Bool) async {
        await simpleAction(client: client, path: "/api/provider/restartapp", body: ["id": id, "restartApp": on])
    }

    func setAutoSwitch(client: MagpieAPIClient, id: String, autoSwitch: Bool) async {
        await simpleAction(client: client, path: "/api/provider/autoswitch", body: ["id": id, "autoSwitch": autoSwitch])
    }

    func setAgentAccount(client: MagpieAPIClient, id: String, agent: String, account: String) async {
        await simpleAction(
            client: client,
            path: "/api/provider/agentaccount",
            body: ["id": id, "agent": agent, "account": account]
        )
    }

    func setKeyBalanceAuth(
        client: MagpieAPIClient,
        id: String,
        ref: String,
        token: String,
        user: String,
        clear: Bool
    ) async -> Bool {
        await keyAction(
            client: client,
            path: "/api/keys/balance",
            id: id,
            body: ["Ref": ref, "Token": token, "User": user, "Clear": clear]
        )
    }

    func loadProviderGatewayKeys(client: MagpieAPIClient, providerID: String) async -> [ProviderGatewayKeyDTO]? {
        do {
            let res: ProviderGatewayKeysResponseDTO = try await client.send(
                .get("/api/provider-keys", query: [URLQueryItem(name: "provider", value: providerID)]),
                as: ProviderGatewayKeysResponseDTO.self
            )
            return res.keys
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func updateProviderGatewayKeys(
        client: MagpieAPIClient,
        providerID: String,
        add: [String],
        remove: [String]
    ) async -> Bool {
        struct Body: Encodable {
            let provider: String
            let add: [String]
            let remove: [String]
        }
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            _ = try await client.sendData(
                try Endpoint.post("/api/provider-keys", body: Body(provider: providerID, add: add, remove: remove))
            )
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func loadClaudeScreens(client: MagpieAPIClient) async -> ClaudeRunsDTO? {
        do {
            return try await client.send(.get("/api/claude/screens"), as: ClaudeRunsDTO.self, timeout: 15)
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 账号级设置：用量上限（百分比）、权重与并发上限。
    func setAccountCap(client: MagpieAPIClient, id: String, account: String, cap: Int) async {
        await simpleAction(
            client: client,
            path: "/api/provider/accountcap",
            body: ["id": id, "account": account, "cap": cap]
        )
    }

    func setAccountWeight(client: MagpieAPIClient, id: String, account: String, weight: Int) async {
        await simpleAction(
            client: client,
            path: "/api/provider/accountweight",
            body: ["id": id, "account": account, "weight": weight]
        )
    }

    func setAccountConcurrency(client: MagpieAPIClient, id: String, account: String, limit: Int) async {
        await simpleAction(
            client: client,
            path: "/api/provider/accountconcurrency",
            body: ["id": id, "account": account, "limit": limit]
        )
    }

    /// 在订阅记住的多个登录之间切换（官方 `/api/login/switch`）。
    func switchLogin(client: MagpieAPIClient, agent: String, user: String) async {
        isOperating = true
        errorMessage = nil
        agyPickNotice = nil
        defer { isOperating = false }
        do {
            let res = try await client.send(
                try Endpoint.post("/api/login/switch", body: LoginBody(Agent: agent, User: user)),
                as: ProvidersResponseDTO.self
            )
            apply(res)
            agyPickNotice = res.agyPick
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    private struct LoginBody: Encodable {
        let Agent: String
        let User: String
    }

    /// 将已下架 Antigravity 插件的账号一键迁移到本地 `agy-cli`（官方 `/api/provider/toagy`）。
    func moveToAgy(client: MagpieAPIClient) async {
        agyMoveBusy = true
        agyMoveError = nil
        agyMoveNotice = nil
        defer { agyMoveBusy = false }
        do {
            struct EmptyBody: Encodable {}
            let res = try await client.send(
                try Endpoint.post("/api/provider/toagy", body: EmptyBody()),
                as: ProvidersResponseDTO.self
            )
            apply(res)
            let moved = res.agyMoved ?? []
            let failed = moved.filter { $0.status == "failed" }
            let okCount = moved.count - failed.count
            if !failed.isEmpty {
                agyMoveError = failed
                    .map { item in
                        let err = item.error ?? String(localized: "迁移失败")
                        return "\(item.user): \(err)"
                    }
                    .joined(separator: " · ")
            }
            if okCount > 0 {
                agyMoveNotice = String(localized: "已迁移 \(okCount) 个账号到 Antigravity (local agy CLI)")
                MagpieHaptics.success()
            }
        } catch {
            agyMoveError = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 停用已下架的旧插件（当 `withdrawn.beside == true` 时在 Providers 页直接停用）。
    func disableWithdrawnPlugin(client: MagpieAPIClient, spec: String) async {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct OffBody: Encodable {
                let Spec: String
                let Off: Bool
            }
            _ = try await client.sendData(try .post("/api/plugins/off", body: OffBody(Spec: spec, Off: true)))
            await load(client: client)
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 单个模型的推理档（官方 `efforts`）。
    func setModelEfforts(client: MagpieAPIClient, id: String, model: String, efforts: [String]) async -> Bool {
        await simpleActionResult(
            client: client,
            path: "/api/provider/efforts",
            body: ["id": id, "model": model, "efforts": efforts]
        )
    }

    /// 单个模型的图片能力（官方 `images`）。
    func setModelImages(client: MagpieAPIClient, id: String, model: String, images: Bool) async -> Bool {
        await simpleActionResult(
            client: client,
            path: "/api/provider/images",
            body: ["id": id, "model": model, "images": images]
        )
    }

    private func simpleActionResult(client: MagpieAPIClient, path: String, body: [String: Any]) async -> Bool {
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body) else {
            errorMessage = String(localized: "请求数据无效")
            return false
        }
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            _ = try await client.sendData(Endpoint(path: path, method: .post, body: data))
            await load(client: client)
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    private func simpleAction(client: MagpieAPIClient, path: String, body: [String: Any]) async {
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body) else {
            return
        }
        isOperating = true
        defer { isOperating = false }
        do {
            _ = try await client.sendData(Endpoint(path: path, method: .post, body: data))
            await load(client: client)
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func removeKey(client: MagpieAPIClient, id: String, ref: String) async -> Bool {
        await keyAction(client: client, path: "/api/keys/remove", id: id, body: ["Ref": ref])
    }

    func toggleKey(client: MagpieAPIClient, id: String, ref: String, on: Bool) async -> Bool {
        await keyAction(
            client: client,
            path: on ? "/api/keys/on" : "/api/keys/off",
            id: id,
            body: ["Ref": ref]
        )
    }

    func useKey(client: MagpieAPIClient, id: String, ref: String) async -> Bool {
        await keyAction(client: client, path: "/api/keys/use", id: id, body: ["Ref": ref])
    }

    private func keyAction(client: MagpieAPIClient, path: String, id: String, body: [String: Any]) async -> Bool {
        var payload = body
        payload["ID"] = id
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload) else {
            errorMessage = String(localized: "请求数据无效")
            return false
        }
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            _ = try await client.sendData(Endpoint(path: path, method: .post, body: data))
            await load(client: client)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func addFromPreset(client: MagpieAPIClient, preset: PresetDTO, apiKey: String) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct SaveBody: Encodable {
                let id: String
                let preset: String
                let key: String
                let name: String
            }
            let body = SaveBody(id: preset.id, preset: preset.id, key: apiKey, name: preset.name)
            _ = try await client.sendData(try .post("/api/provider/save", body: body))
            await load(client: client)
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    // MARK: - 模型自定义单价 / OpenRouter 上游 / 本机主机检测 / 全局禁用模型

    func fetchModelPrice(client: MagpieAPIClient, model: String) async -> ModelPriceResponseDTO? {
        do {
            return try await client.send(
                .get("/api/model-price", query: [URLQueryItem(name: "model", value: model)]),
                as: ModelPriceResponseDTO.self
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func saveModelPrice(client: MagpieAPIClient, model: String, price: ModelPriceSpecDTO?) async -> ModelPriceResponseDTO? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable {
                let model: String
                let price: ModelPriceSpecDTO?
                func encode(to encoder: Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(model, forKey: .model)
                    if let price {
                        try c.encode(price, forKey: .price)
                    } else {
                        try c.encodeNil(forKey: .price)
                    }
                }
                enum CodingKeys: String, CodingKey { case model, price }
            }
            let res = try await client.send(
                try Endpoint.post("/api/model-price", body: Body(model: model, price: price)),
                as: ModelPriceResponseDTO.self
            )
            MagpieHaptics.success()
            return res
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func fetchOpenRouterEndpoints(client: MagpieAPIClient, providerID: String, model: String) async -> [OpenRouterEndpointDTO] {
        do {
            return try await client.send(
                .get("/api/openrouter/endpoints", query: [
                    URLQueryItem(name: "provider", value: providerID),
                    URLQueryItem(name: "model", value: model)
                ]),
                as: [OpenRouterEndpointDTO].self,
                timeout: 20
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return []
        }
    }

    func setModelUpstream(client: MagpieAPIClient, providerID: String, model: String, upstreamSlug: String) async -> Bool {
        await simpleActionResult(
            client: client,
            path: "/api/provider/save",
            body: [
                "id": providerID,
                "modelPrefs": [model: ["upstream": upstreamSlug]]
            ]
        )
    }

    func checkLocalHosts(client: MagpieAPIClient, hosts: [String]) async -> [String: Bool] {
        guard !hosts.isEmpty else { return [:] }
        do {
            struct Body: Encodable { let hosts: [String] }
            let res = try await client.send(
                try Endpoint.post("/api/local-hosts", body: Body(hosts: hosts)),
                as: LocalHostsResponseDTO.self
            )
            return res.local
        } catch {
            return [:]
        }
    }

    func setDisabledModels(client: MagpieAPIClient, models: [String]) async -> SettingsDTO? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { let Models: [String] }
            let res = try await client.send(
                try Endpoint.post("/api/settings/disabled-models", body: Body(Models: models)),
                as: SettingsDTO.self
            )
            MagpieHaptics.success()
            return res
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    // MARK: - 自定义分组 / 预算 / 模型媒体与高级覆盖 / 专项登录 / 账号导入导出 / 应用导入

    func saveProviderGroups(client: MagpieAPIClient, groups: [ProviderGroupDTO]) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        struct Body: Encodable { let groups: [ProviderGroupDTO] }
        struct Res: Decodable { let providerGroups: [ProviderGroupDTO]? }
        do {
            let res: Res = try await client.send(
                .post("/api/providers/groups", body: Body(groups: groups)),
                as: Res.self
            )
            self.providerGroups = res.providerGroups ?? groups
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func foldProviderGroup(client: MagpieAPIClient, id: String, folded: Bool) async {
        struct Body: Encodable { let id: String; let folded: Bool }
        struct Res: Decodable { let providerGroups: [ProviderGroupDTO]? }
        if let idx = providerGroups.firstIndex(where: { $0.id == id }) {
            providerGroups[idx].folded = folded
        }
        if let res: Res = try? await client.send(
            .post("/api/providers/groups/fold", body: Body(id: id, folded: folded)),
            as: Res.self
        ), let updated = res.providerGroups {
            self.providerGroups = updated
        }
    }

    func deleteProviders(client: MagpieAPIClient, ids: [String]) async -> Bool {
        guard !ids.isEmpty else { return false }
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        struct Body: Encodable { let ids: [String] }
        do {
            let res: ProvidersResponseDTO = try await client.send(
                .post("/api/providers/delete", body: Body(ids: ids)),
                as: ProvidersResponseDTO.self
            )
            apply(res)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 设置或清除 API Key Provider 的日/周/月预算（`POST /api/provider/budget`）。
    func setBudget(
        client: MagpieAPIClient,
        providerID: String,
        period: String,
        usd: Double?,
        cny: Double? = nil
    ) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        struct SpendPayload: Encodable {
            let usd: Double
            let cny: Double?
        }
        struct Body: Encodable {
            let id: String
            let period: String
            let spend: SpendPayload?
        }
        let spend: SpendPayload?
        if let cny, cny > 0 {
            spend = SpendPayload(usd: usd ?? 0, cny: cny)
        } else if let usd, usd > 0 {
            spend = SpendPayload(usd: usd, cny: nil)
        } else {
            spend = nil
        }
        do {
            let res: ProvidersResponseDTO = try await client.send(
                .post("/api/provider/budget", body: Body(id: providerID, period: period, spend: spend)),
                as: ProvidersResponseDTO.self
            )
            apply(res)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// 写入单个模型的覆盖偏好（媒体角色 `speech`/`transcription`/`image`/`video`、推理决策模型 `effortBy`、速度档 `tier` 等）。
    func saveModelPref(
        client: MagpieAPIClient,
        providerID: String,
        modelID: String,
        pref: ProviderModelPrefDTO
    ) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        struct Body: Encodable {
            let id: String
            let modelPrefs: [String: ProviderModelPrefDTO]
        }
        do {
            let res: ProvidersResponseDTO = try await client.send(
                .post("/api/provider/save", body: Body(id: providerID, modelPrefs: [modelID: pref])),
                as: ProvidersResponseDTO.self
            )
            apply(res)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func setProviderToggleAction(client: MagpieAPIClient, providerID: String, action: String, field: String, value: Bool) async -> Bool {
        await simpleActionResult(client: client, path: "/api/provider/\(action)", body: ["id": providerID, field: value])
    }

    func setAccountAlias(client: MagpieAPIClient, providerID: String, account: String, alias: String) async -> Bool {
        await simpleActionResult(client: client, path: "/api/provider/accountname", body: ["id": providerID, "account": account, "alias": alias])
    }

    func unrest(client: MagpieAPIClient, key: String) async -> Bool {
        struct Body: Encodable { let key: String }
        do {
            _ = try await client.sendData(try Endpoint.post("/api/gateway/unrest", body: Body(key: key)))
            await load(client: client)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func runCodexDaemonAction(client: MagpieAPIClient, action: String) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            let res: ProvidersResponseDTO = try await client.send(
                .post("/api/codex/daemon/\(action)"),
                as: ProvidersResponseDTO.self,
                timeout: 120
            )
            apply(res)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    // MARK: - OpenCode / Mistral / Qianwen / StepFun / Qianfan 专项登录与账号导入导出

    func startOpenCodeSignIn(client: MagpieAPIClient) async -> (url: String, code: String)? {
        struct Res: Decodable { let url: String; let code: String }
        do {
            let r: Res = try await client.send(.post("/api/opencode/signin"), as: Res.self, timeout: 25)
            return (r.url, r.code)
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func pollOpenCodeSignIn(client: MagpieAPIClient) async -> (state: String, error: String?)? {
        struct Res: Decodable { let state: String; let error: String? }
        guard let r: Res = try? await client.send(.get("/api/opencode/signin"), as: Res.self) else { return nil }
        return (r.state, r.error)
    }

    func signOutOpenCode(client: MagpieAPIClient) async -> Bool {
        isOperating = true
        defer { isOperating = false }
        do {
            let res: ProvidersResponseDTO = try await client.send(.post("/api/opencode/signout"), as: ProvidersResponseDTO.self)
            apply(res)
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func saveVendorSession(client: MagpieAPIClient, vendor: String, providerID: String, text: String) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        struct Body: Encodable { let Text: String }
        do {
            let res: ProvidersResponseDTO = try await client.send(
                .post("/api/\(vendor)/\(providerID)/session", body: Body(Text: text)),
                as: ProvidersResponseDTO.self,
                timeout: 25
            )
            apply(res)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func signOutVendorSession(client: MagpieAPIClient, vendor: String, providerID: String) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            let res: ProvidersResponseDTO = try await client.send(
                .post("/api/\(vendor)/\(providerID)/signout"),
                as: ProvidersResponseDTO.self
            )
            apply(res)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func exportSignIns(client: MagpieAPIClient, agent: String, format: String, users: [String] = []) async -> String? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        struct Body: Encodable { let Agent: String; let Format: String; let Users: [String] }
        struct Res: Decodable { let path: String?; let count: Int? }
        do {
            let r: Res = try await client.send(
                .post("/api/signin/export", body: Body(Agent: agent, Format: format, Users: users)),
                as: Res.self,
                timeout: 45
            )
            MagpieHaptics.success()
            return r.path ?? String(localized: "已导出 \(r.count ?? 0) 个账号到服务器 Downloads")
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func importSignIns(client: MagpieAPIClient, agent: String, files: [String], accessOnly: Bool = false) async -> [ImportedAccountDTO]? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        struct Body: Encodable { let Agent: String; let Files: [String]; let AccessOnly: Bool }
        struct Res: Decodable { let imported: [ImportedAccountDTO]? }
        do {
            let r: Res = try await client.send(
                .post("/api/signin/import", body: Body(Agent: agent, Files: files, AccessOnly: accessOnly)),
                as: Res.self,
                timeout: 180
            )
            await load(client: client)
            MagpieHaptics.success()
            return r.imported ?? []
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    // MARK: - 从其他应用导入（GET/POST /api/importapps）

    func loadImportApps(client: MagpieAPIClient) async -> [ImportAppSourceDTO] {
        do {
            return try await client.send(.get("/api/importapps"), as: [ImportAppSourceDTO].self, timeout: 30)
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return []
        }
    }

    func importFromApps(client: MagpieAPIClient, picks: [(source: String, ref: String)]) async -> [String]? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        struct Pick: Encodable { let source: String; let ref: String }
        struct Body: Encodable { let Picks: [Pick] }
        struct Res: Decodable { let added: [String]?; let state: ProvidersResponseDTO? }
        do {
            let r: Res = try await client.send(
                .post("/api/importapps", body: Body(Picks: picks.map { Pick(source: $0.source, ref: $0.ref) })),
                as: Res.self,
                timeout: 60
            )
            if let st = r.state { apply(st) } else { await load(client: client) }
            MagpieHaptics.success()
            return r.added ?? []
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }
}

/// 将上游 `AgyPick` / `AgyWait` 状态转换为用户可读提示（对应 `switchticks.js`）。
enum AgySwitchMessage {
    static func describe(pick: ProviderDTO.AgyPickDTO) -> String {
        if pick.restarted == true {
            if pick.reopened == true {
                return String(localized: "agy 已切换至 \(pick.to)。Antigravity 应用当时处于空闲状态，magpie 已重启该应用。")
            }
            return String(localized: "agy 已切换至 \(pick.to)。magpie 已退出空闲的 Antigravity 应用，但未能自动重新打开，请手动打开。")
        }

        let waitText: String
        if pick.stillOpen == true {
            waitText = String(localized: "Antigravity 应用仍处于打开状态（可能正在窗口中询问操作），退出后将自动切换 agy 至 \(pick.to)。")
        } else if pick.turn == true {
            waitText = String(localized: "agy 或 Antigravity 应用正在进行一轮对话，完成后将自动切换至 \(pick.to)。")
        } else if let pids = pick.pids, !pids.isEmpty {
            let pidList = pids.map(String.init).joined(separator: ", ")
            waitText = String(localized: "agy (PID \(pidList)) 正在该账号上运行，退出后将自动切换至 \(pick.to)。")
        } else if let pluginPids = pick.plugin, !pluginPids.isEmpty {
            let pidList = pluginPids.map(String.init).joined(separator: ", ")
            waitText = String(localized: "Antigravity CLI 插件的 agy (PID \(pidList)) 仍占用当前账号，预计 10 分钟内结束后自动切换至 \(pick.to)。")
        } else {
            waitText = String(localized: "Antigravity 应用正在使用当前账号，退出后将自动切换 agy 至 \(pick.to)。")
        }

        if pick.app == true, pick.quits == true, pick.stillOpen != true {
            return String(localized: "\(waitText) 空闲后会自动重启 Antigravity 应用。")
        }
        return waitText
    }

    static func describe(wait: ProviderDTO.AgyWaitDTO) -> String {
        let to = wait.to ?? "—"
        if wait.picked == true {
            let asPick = ProviderDTO.AgyPickDTO(
                to: to,
                app: wait.app,
                pids: wait.pids,
                plugin: wait.plugin,
                turn: wait.turn,
                quits: wait.quits
            )
            return describe(pick: asPick)
        }
        let from = wait.from ?? "—"
        if wait.app == true || !(wait.pids ?? []).isEmpty {
            return String(localized: "\(from) 额度已用尽，等待 agy 与 Antigravity 应用退出后自动切到 \(to)。")
        }
        return String(localized: "\(from) 额度已用尽，等待 Antigravity CLI 插件的 agy 在 10 分钟内结束后自动切到 \(to)。")
    }
}
