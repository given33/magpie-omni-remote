import Foundation
import Observation

@Observable
@MainActor
final class SettingsViewModel {
    private(set) weak var sourceClient: MagpieAPIClient?
    var settings: SettingsDTO?
    var updateStatus: UpdateStatusDTO?
    var isLoading = false
    var isSaving = false
    var isCheckingUpdate = false
    var isRestarting = false
    var actionNotice: String?
    var errorMessage: String?

    private func applySettingsResponse(_ data: Data) throws {
        let decoded = try JSONDecoder().decode(SettingsDTO.self, from: data)
        self.settings = decoded
    }

    func load(client: MagpieAPIClient) async {
        guard !isSaving else { return }
        await reload(client: client)
    }

    private func reload(client: MagpieAPIClient) async {
        guard !isLoading else { return }
        if sourceClient !== client {
            settings = nil
            updateStatus = nil
            sourceClient = client
        }
        isLoading = true
        errorMessage = nil
        do {
            let data = try await client.sendData(.get("/api/settings"))
            try Task.checkCancellation()
            try applySettingsResponse(data)
        } catch {
            if Task.isCancelled {
                isLoading = false
                return
            }
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
        await loadUpdate(client: client, fresh: false)
    }

    func loadUpdate(client: MagpieAPIClient, fresh: Bool) async {
        do {
            let query = fresh ? [URLQueryItem(name: "fresh", value: "1")] : []
            self.updateStatus = try await client.send(
                .get("/api/update", query: query),
                as: UpdateStatusDTO.self
            )
        } catch {
            // 更新状态读取失败不阻断设置页
        }
    }

    func checkUpdate(client: MagpieAPIClient) async {
        isCheckingUpdate = true
        errorMessage = nil
        defer { isCheckingUpdate = false }
        do {
            self.updateStatus = try await client.send(
                .post("/api/update/check"),
                as: UpdateStatusDTO.self,
                timeout: 30
            )
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func installUpdate(client: MagpieAPIClient, when: String = "") async {
        isCheckingUpdate = true
        errorMessage = nil
        actionNotice = nil
        defer { isCheckingUpdate = false }
        do {
            struct Body: Encodable { let when: String }
            let data = try await client.sendData(
                try Endpoint.post("/api/update/install", body: Body(when: when)),
                timeout: 60
            )
            if data.isEmpty {
                // state == "ready" 时服务端立即重启安装并返回 HTTP 204 No Content
                actionNotice = String(localized: "服务端正在重启并应用更新，请稍候重新连接。")
            } else {
                self.updateStatus = try JSONDecoder().decode(UpdateStatusDTO.self, from: data)
                actionNotice = String(localized: "已请求服务端下载/安装更新")
            }
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func restartServer(client: MagpieAPIClient) async -> Bool {
        isRestarting = true
        errorMessage = nil
        defer { isRestarting = false }
        do {
            struct Body: Encodable { let view: String }
            _ = try await client.sendData(
                try Endpoint.post("/api/restart", body: Body(view: "")),
                timeout: 15
            )
            actionNotice = String(localized: "已发送重启指令，请稍候重新连接。")
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// Codex 提示词建议模型（`POST /api/settings/codex-suggestions`）。
    func setCodexSuggestions(client: MagpieAPIClient, model: String) async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let Model: String }
            let data = try await client.sendData(
                try Endpoint.post("/api/settings/codex-suggestions", body: Body(Model: model))
            )
            try applySettingsResponse(data)
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 网关暴露裸模型 ID（`POST /api/settings/bare-ids`）。
    func setBareModelIDs(client: MagpieAPIClient, on: Bool, only: Bool) async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable {
                let On: Bool
                let Only: Bool
            }
            let data = try await client.sendData(
                try Endpoint.post("/api/settings/bare-ids", body: Body(On: on, Only: on ? only : false))
            )
            try applySettingsResponse(data)
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func setCodexResetDays(client: MagpieAPIClient, least: Int, most: Int) async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable {
                let Least: Int
                let Most: Int
            }
            let data = try await client.sendData(
                try Endpoint.post("/api/settings/codex-reset-days", body: Body(Least: least, Most: most))
            )
            try applySettingsResponse(data)
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func setCodexResetWait(client: MagpieAPIClient, hours: Int) async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let Hours: Int }
            let data = try await client.sendData(
                try Endpoint.post("/api/settings/codex-reset-wait", body: Body(Hours: hours))
            )
            try applySettingsResponse(data)
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func setAgentCompactPct(client: MagpieAPIClient, agent: String, pct: Int) async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable {
                let Agent: String
                let Pct: Int
            }
            let data = try await client.sendData(
                try Endpoint.post("/api/settings/agent-compact-pct", body: Body(Agent: agent, Pct: pct))
            )
            try applySettingsResponse(data)
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 保存告警推送通道（Telegram / Discord / Pushover / 钉钉 / Server酱）；`nil` 保持原值，`""` 清空。
    func saveAlertChannels(
        client: MagpieAPIClient,
        telegramToken: String?,
        telegramChat: String?,
        telegramAPI: String? = nil,
        discordWebhook: String?,
        pushoverToken: String? = nil,
        pushoverUser: String? = nil,
        dingtalkWebhook: String? = nil,
        dingtalkSecret: String? = nil,
        serverChanKey: String? = nil
    ) async -> Bool {
        var payload: [String: String] = [:]
        if let telegramToken { payload["telegramToken"] = telegramToken }
        if let telegramChat { payload["telegramChat"] = telegramChat }
        if let telegramAPI { payload["telegramAPI"] = telegramAPI }
        if let discordWebhook { payload["discordWebhook"] = discordWebhook }
        if let pushoverToken { payload["pushoverToken"] = pushoverToken }
        if let pushoverUser { payload["pushoverUser"] = pushoverUser }
        if let dingtalkWebhook { payload["dingtalkWebhook"] = dingtalkWebhook }
        if let dingtalkSecret { payload["dingtalkSecret"] = dingtalkSecret }
        if let serverChanKey { payload["serverChanKey"] = serverChanKey }
        guard let bodyData = try? JSONSerialization.data(withJSONObject: payload) else {
            errorMessage = String(localized: "请求数据无效")
            return false
        }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let data = try await client.sendData(
                Endpoint(path: "/api/settings/alert-channels", method: .post, body: bodyData)
            )
            try applySettingsResponse(data)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func testAlertChannel(client: MagpieAPIClient, to: String) async -> Bool {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let to: String }
            _ = try await client.sendData(
                try Endpoint.post("/api/alert-channels/test", body: Body(to: to)),
                timeout: 30
            )
            actionNotice = String(localized: "测试消息已发送到 \(to)")
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    // MARK: - 命名代理（HTTP / SOCKS5 / SSH）

    func saveProxy(
        client: MagpieAPIClient,
        id: String,
        name: String,
        url: String,
        user: String,
        pass: String?,
        key: String?,
        trustNewKey: Bool
    ) async -> Bool {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable {
                let id: String
                let name: String
                let url: String
                let user: String
                let pass: String?
                let key: String?
                let trustNewKey: Bool
            }
            let data = try await client.sendData(
                try Endpoint.post(
                    "/api/proxies/save",
                    body: Body(id: id, name: name, url: url, user: user, pass: pass, key: key, trustNewKey: trustNewKey)
                ),
                timeout: 45
            )
            try applySettingsResponse(data)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func deleteProxy(client: MagpieAPIClient, id: String) async -> Bool {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let id: String }
            let data = try await client.sendData(
                try Endpoint.post("/api/proxies/delete", body: Body(id: id))
            )
            try applySettingsResponse(data)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func testProxy(
        client: MagpieAPIClient,
        id: String,
        url: String = "",
        user: String = "",
        pass: String? = nil,
        key: String? = nil,
        trustNewKey: Bool = false
    ) async -> ProxyTestResultDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable {
                let id: String
                let url: String
                let user: String
                let pass: String?
                let key: String?
                let trustNewKey: Bool
            }
            return try await client.send(
                .post(
                    "/api/proxies/test",
                    body: Body(id: id, url: url, user: user, pass: pass, key: key, trustNewKey: trustNewKey)
                ),
                as: ProxyTestResultDTO.self,
                timeout: 45
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// Claude Code 的提示词缓存时长（knob：cache_ttl / subagent_cache_ttl）。
    func setClaudeCache(client: MagpieAPIClient, knob: String, value: String) async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable {
                let Knob: String
                let Value: String
            }
            let data = try await client.sendData(
                try Endpoint.post("/api/settings/claude-cache", body: Body(Knob: knob, Value: value))
            )
            try applySettingsResponse(data)
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// WebDAV 同步（官方 `/api/davsync`）：配置、立即同步、关闭、恢复。
    func davsync(client: MagpieAPIClient, action: String, body: [String: Any] = [:]) async -> JSONValue? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else {
            errorMessage = String(localized: "请求数据无效")
            return nil
        }
        do {
            let resData = try await client.sendData(
                Endpoint(path: "/api/davsync/\(action)", method: .post, body: data),
                timeout: 180
            )
            return try? JSONDecoder().decode(JSONValue.self, from: resData)
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 官方 Settings 的「导出备份」：写到 magpie 所在机器的 Downloads。
    func exportBackup(
        client: MagpieAPIClient,
        passphrase: String,
        includeKeys: Bool,
        includeSignIns: Bool,
        includeUsage: Bool = true
    ) async -> BackupExportResultDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable {
                let Pass: String
                let Keys: Bool
                let SignIns: Bool
                let Usage: Bool
            }
            return try await client.send(
                .post(
                    "/api/backup/export",
                    body: Body(Pass: passphrase, Keys: includeKeys, SignIns: includeSignIns, Usage: includeUsage)
                ),
                as: BackupExportResultDTO.self,
                timeout: 180
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 全局关闭所有 Agent 遥测（`POST /api/settings/agent-telemetry`）。
    func setAgentTelemetryOff(client: MagpieAPIClient, off: Bool) async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let off: Bool }
            let data = try await client.sendData(
                try Endpoint.post("/api/settings/agent-telemetry", body: Body(off: off))
            )
            try applySettingsResponse(data)
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func update<V: Encodable & Sendable>(client: MagpieAPIClient, key: String, value: V) async {
        guard !isSaving, !isLoading else {
            errorMessage = String(localized: "其他设置仍在处理中，请稍后重试。")
            return
        }
        isSaving = true
        errorMessage = nil
        actionNotice = nil
        defer { isSaving = false }
        do {
            let patched = try await client.patchSettings(key: key, value: value)
            self.settings = patched.settings
            if let value = value as? Bool, let actual = patched.settings.boolValue(for: key), value != actual {
                errorMessage = String(localized: "服务器没有应用该开关。请检查权限和服务器版本后重试。")
            } else if let value = value as? Int, let actual = patched.settings.intValue(for: key), value != actual {
                errorMessage = String(localized: "服务器返回的值与所选值不同，请检查可用范围。")
            } else if let value = value as? String {
                let actual: String? = switch key {
                case "name": patched.settings.name ?? ""
                case "claudeAttribution": patched.settings.claudeAttributionRaw ?? "on"
                case "timeZone": patched.settings.timeZone ?? ""
                default: patched.settings.value(for: key)
                }
                let systemDefault = (key == "theme" || key == "lang") && value == "system" && actual == ""
                if let actual, actual != value, !systemDefault {
                    errorMessage = String(localized: "服务器返回的值与所选值不同，请检查服务器设置后重试。")
                }
            }
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - 配置修复 / 备份导入 / 安全证书 / 隐私模型 / 远程节点 / 公告与许可

    func repairConfig(client: MagpieAPIClient) async -> Bool {
        isSaving = true
        errorMessage = nil
        actionNotice = nil
        defer { isSaving = false }
        do {
            let data = try await client.sendData(Endpoint.post("/api/config/repair"), timeout: 60)
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               obj["canceled"] as? Bool == true {
                actionNotice = String(localized: "已在服务端取消权限修复。")
                return false
            }
            actionNotice = String(localized: "配置目录权限已修复。")
            await reload(client: client)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func importBackup(
        client: MagpieAPIClient,
        base64Data: String,
        passphrase: String,
        agents: Bool,
        library: Bool,
        skills: Bool,
        mcp: Bool,
        memory: Bool,
        usage: Bool,
        signIns: Bool,
        agentFiles: Bool
    ) async -> Bool {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable {
                let Data: String
                let Pass: String
                let Agents: Bool
                let Library: Bool
                let Skills: Bool
                let MCP: Bool
                let Memory: Bool
                let Usage: Bool
                let SignIns: Bool
                let AgentFiles: Bool
            }
            let body = Body(
                Data: base64Data,
                Pass: passphrase,
                Agents: agents,
                Library: library,
                Skills: skills,
                MCP: mcp,
                Memory: memory,
                Usage: usage,
                SignIns: signIns,
                AgentFiles: agentFiles
            )
            _ = try await client.sendData(try Endpoint.post("/api/backup/import", body: body), timeout: 120)
            await reload(client: client)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    private func readSetting<Value: Decodable & Sendable>(_ endpoint: Endpoint, client: MagpieAPIClient) async -> Value? {
        do { return try await client.send(endpoint, as: Value.self) }
        catch {
            if !Task.isCancelled { errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription }
            return nil
        }
    }

    func loadHTTPS(client: MagpieAPIClient) async -> HTTPSStateDTO? {
        await readSetting(.get("/api/settings/https"), client: client)
    }

    func setHTTPS(client: MagpieAPIClient, on: Bool) async -> HTTPSStateDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let On: Bool }
            let res = try await client.send(
                try Endpoint.post("/api/settings/https", body: Body(On: on)),
                as: HTTPSStateDTO.self
            )
            MagpieHaptics.success()
            return res
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func setMTLS(client: MagpieAPIClient, on: Bool) async -> Bool {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let On: Bool }
            let data = try await client.sendData(try Endpoint.post("/api/settings/mtls", body: Body(On: on)))
            try applySettingsResponse(data)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func issueMTLS(client: MagpieAPIClient, name: String) async -> String? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let Name: String }
            let data = try await client.sendData(try Endpoint.post("/api/settings/mtls/issue", body: Body(Name: name)))
            try applySettingsResponse(data)
            MagpieHaptics.success()
            return settings?.mtlsSaved ?? "~/Downloads"
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func revokeMTLS(client: MagpieAPIClient, serial: String) async -> Bool {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let Serial: String }
            let data = try await client.sendData(try Endpoint.post("/api/settings/mtls/revoke", body: Body(Serial: serial)))
            try applySettingsResponse(data)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func loadPasskeys(client: MagpieAPIClient) async -> PasskeysResponseDTO? {
        await readSetting(.get("/api/passkeys"), client: client)
    }

    func removePasskey(client: MagpieAPIClient, id: String) async -> PasskeysResponseDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let id: String }
            let res = try await client.send(
                try Endpoint.post("/api/passkeys/remove", body: Body(id: id)),
                as: PasskeysResponseDTO.self
            )
            MagpieHaptics.success()
            return res
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func loadPrivacyModel(client: MagpieAPIClient) async -> PrivacyModelStateDTO? {
        await readSetting(.get("/api/privacy-model"), client: client)
    }

    func postPrivacyModel(
        client: MagpieAPIClient,
        action: String,
        model: String = "",
        score: Double = 0,
        device: String = ""
    ) async -> PrivacyModelStateDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable {
                let `do`: String
                let model: String
                let score: Double
                let device: String
            }
            let res = try await client.send(
                try Endpoint.post("/api/privacy-model", body: Body(do: action, model: model, score: score, device: device)),
                as: PrivacyModelStateDTO.self,
                timeout: 60
            )
            MagpieHaptics.light()
            return res
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func loadRemoteConfig(client: MagpieAPIClient) async -> RemoteServerConfigDTO? {
        await readSetting(.get("/api/remote"), client: client)
    }

    func saveRemoteConfig(client: MagpieAPIClient, url: String, key: String) async -> RemoteServerConfigDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Body: Encodable { let url: String; let key: String }
            let res = try await client.send(
                try Endpoint.post("/api/remote", body: Body(url: url, key: key)),
                as: RemoteServerConfigDTO.self
            )
            MagpieHaptics.success()
            return res
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func forgetRemoteConfig(client: MagpieAPIClient) async -> RemoteServerConfigDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let res = try await client.send(Endpoint.post("/api/remote/forget"), as: RemoteServerConfigDTO.self)
            MagpieHaptics.success()
            return res
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func loadServerWhatsNew(client: MagpieAPIClient) async -> ServerWhatsNewDTO? {
        try? await client.send(
            .get("/api/whatsnew", query: [URLQueryItem(name: "all", value: "1")]),
            as: ServerWhatsNewDTO.self
        )
    }

    func markWhatsNewSeen(client: MagpieAPIClient) async {
        _ = try? await client.sendData(Endpoint.post("/api/whatsnew/seen"))
    }

    func loadNotices(client: MagpieAPIClient) async -> String? {
        let res = try? await client.send(.get("/api/notices"), as: NoticesResponseDTO.self)
        return res?.text
    }

    // MARK: - 上游同步新增 Settings 专用端点（命名/节省/搜索/签到/Bark/访问控制/自动备份/多后端云同步）

    func postSettingsEndpoint<Body: Encodable>(client: MagpieAPIClient, path: String, body: Body) async -> Bool {
        guard !isSaving else {
            errorMessage = String(localized: "请等待上一次保存完成后重试。")
            return false
        }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let data = try await client.sendData(try Endpoint.post(path, body: body), timeout: 30)
            try applySettingsResponse(data)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func setPlainNames(client: MagpieAPIClient, mode: String) async -> Bool {
        struct Body: Encodable { let On: Bool; let Mode: String }
        return await postSettingsEndpoint(
            client: client,
            path: "/api/settings/plain-names",
            body: Body(On: mode == "on", Mode: mode)
        )
    }

    func setSavings(client: MagpieAPIClient, on: Bool) async -> Bool {
        struct Body: Encodable { let on: Bool }
        return await postSettingsEndpoint(client: client, path: "/api/settings/savings", body: Body(on: on))
    }

    func setFullContext(client: MagpieAPIClient, on: Bool) async -> Bool {
        struct Body: Encodable { let On: Bool }
        return await postSettingsEndpoint(client: client, path: "/api/settings/full-context", body: Body(On: on))
    }

    func setContextCap(client: MagpieAPIClient, cap: Int) async -> Bool {
        struct Body: Encodable { let Cap: Int }
        return await postSettingsEndpoint(client: client, path: "/api/settings/context-cap", body: Body(Cap: cap))
    }

    func setContextCapAll(client: MagpieAPIClient, all: Bool) async -> Bool {
        struct Body: Encodable { let All: Bool }
        return await postSettingsEndpoint(client: client, path: "/api/settings/context-cap-mode", body: Body(All: all))
    }

    func setSearchAll(client: MagpieAPIClient, on: Bool) async -> Bool {
        struct Body: Encodable { let On: Bool }
        return await postSettingsEndpoint(client: client, path: "/api/settings/search-all", body: Body(On: on))
    }

    func setSearchCount(client: MagpieAPIClient, count: Int) async -> Bool {
        struct Body: Encodable { let Count: Int }
        return await postSettingsEndpoint(client: client, path: "/api/settings/search-count", body: Body(Count: count))
    }

    func setPageReader(client: MagpieAPIClient, reader: String) async -> Bool {
        struct Body: Encodable { let Reader: String }
        return await postSettingsEndpoint(client: client, path: "/api/settings/page-reader", body: Body(Reader: reader))
    }

    func setBark(client: MagpieAPIClient, server: String?, key: String?, daily: String?) async -> Bool {
        var payload: [String: String] = ["zone": TimeZone.current.identifier]
        if let server { payload["server"] = server }
        if let key { payload["key"] = key }
        if let daily { payload["daily"] = daily }
        guard let bodyData = try? JSONSerialization.data(withJSONObject: payload) else { return false }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let data = try await client.sendData(Endpoint(path: "/api/settings/bark", method: .post, body: bodyData))
            try applySettingsResponse(data)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func testBark(client: MagpieAPIClient) async -> Bool {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            _ = try await client.sendData(Endpoint.post("/api/bark/test"), timeout: 25)
            actionNotice = String(localized: "Bark 测试推送已发送")
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func setJoinPassword(client: MagpieAPIClient, password: String) async -> Bool {
        struct Body: Encodable { let password: String }
        return await postSettingsEndpoint(client: client, path: "/api/settings/join", body: Body(password: password))
    }

    func setAllowIPs(client: MagpieAPIClient, ips: [String]) async -> Bool {
        struct Body: Encodable { let IPs: [String] }
        return await postSettingsEndpoint(client: client, path: "/api/settings/allowips", body: Body(IPs: ips))
    }

    func setCORS(client: MagpieAPIClient, origins: [String]) async -> Bool {
        struct Body: Encodable { let Origins: [String] }
        return await postSettingsEndpoint(client: client, path: "/api/settings/cors", body: Body(Origins: origins))
    }

    func setGitHubToken(client: MagpieAPIClient, token: String) async -> Bool {
        struct Body: Encodable { let token: String }
        return await postSettingsEndpoint(client: client, path: "/api/settings/github-token", body: Body(token: token))
    }

    func setUpdateMirror(client: MagpieAPIClient, mirror: String) async -> Bool {
        struct Body: Encodable { let mirror: String }
        return await postSettingsEndpoint(client: client, path: "/api/settings/update-mirror", body: Body(mirror: mirror))
    }

    func syncAllAgents(client: MagpieAPIClient) async -> Bool {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            _ = try await client.sendData(Endpoint.post("/api/sync"), timeout: 60)
            actionNotice = String(localized: "已触发全量配置同步")
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func setCheckinToggle(client: MagpieAPIClient, vendor: String, on: Bool) async -> Bool {
        struct Body: Encodable { let On: Bool }
        return await postSettingsEndpoint(client: client, path: "/api/settings/\(vendor)-checkin", body: Body(On: on))
    }

    func setRelayCheckin(client: MagpieAPIClient, provider: String, on: Bool) async -> Bool {
        struct Body: Encodable { let Provider: String; let On: Bool }
        return await postSettingsEndpoint(client: client, path: "/api/settings/relay-checkin", body: Body(Provider: provider, On: on))
    }

    func setPluginCheckin(client: MagpieAPIClient, provider: String, on: Bool) async -> Bool {
        struct Body: Encodable { let Provider: String; let On: Bool }
        return await postSettingsEndpoint(client: client, path: "/api/settings/plugin-checkin", body: Body(Provider: provider, On: on))
    }

    func setCheckinAccount(client: MagpieAPIClient, key: String, on: Bool) async -> Bool {
        struct Body: Encodable { let Key: String; let On: Bool }
        return await postSettingsEndpoint(client: client, path: "/api/settings/checkin-account", body: Body(Key: key, On: on))
    }

    func setCheckinAt(client: MagpieAPIClient, by: String, at: String) async -> Bool {
        struct Body: Encodable { let By: String; let At: String; let Zone: String }
        return await postSettingsEndpoint(
            client: client,
            path: "/api/settings/checkin-at",
            body: Body(By: by, At: at, Zone: TimeZone.current.identifier)
        )
    }

    func triggerCheckinAccount(client: MagpieAPIClient, by: String, key: String) async -> CheckinResultItemDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        struct Body: Encodable { let By: String; let Key: String }
        do {
            let res: CheckinResultItemDTO = try await client.send(
                .post("/api/usage/checkin-account", body: Body(By: by, Key: key)),
                as: CheckinResultItemDTO.self,
                timeout: 60
            )
            MagpieHaptics.success()
            return res
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func warmNow(client: MagpieAPIClient, agent: String) async -> Bool {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        struct Body: Encodable { let Agent: String }
        do {
            _ = try await client.sendData(try Endpoint.post("/api/warm-now", body: Body(Agent: agent)), timeout: 60)
            actionNotice = String(localized: "已触发 \(agent) 立即预热")
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func setCodexServiceTier(client: MagpieAPIClient, tier: String) async -> Bool {
        struct Body: Encodable { let Tier: String }
        return await postSettingsEndpoint(client: client, path: "/api/settings/codex-service-tier", body: Body(Tier: tier))
    }

    func setCodexAsyncCompact(client: MagpieAPIClient, on: Bool, percent: Int? = nil) async -> Bool {
        struct Body: Encodable { let On: Bool; let Percent: Int? }
        return await postSettingsEndpoint(
            client: client,
            path: "/api/settings/codex-async-compact",
            body: Body(On: on, Percent: percent)
        )
    }

    func setDesktopIsolatedClaude(client: MagpieAPIClient, on: Bool) async -> Bool {
        struct Body: Encodable { let On: Bool }
        return await postSettingsEndpoint(client: client, path: "/api/settings/desktop-isolated-claude", body: Body(On: on))
    }

    func setDesktopLongest(client: MagpieAPIClient, on: Bool) async -> Bool {
        struct Body: Encodable { let On: Bool }
        return await postSettingsEndpoint(client: client, path: "/api/settings/desktop-longest", body: Body(On: on))
    }

    func trustHTTPS(client: MagpieAPIClient, on: Bool) async -> HTTPSStateDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        struct Body: Encodable { let On: Bool }
        do {
            return try await client.send(.post("/api/settings/https/trust", body: Body(On: on)), as: HTTPSStateDTO.self, timeout: 30)
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func exportHTTPSCA(client: MagpieAPIClient) async -> HTTPSStateDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            return try await client.send(Endpoint.post("/api/settings/https/ca"), as: HTTPSStateDTO.self)
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    // MARK: - 自动备份（GET/POST /api/autobackup）

    func loadAutoBackup(client: MagpieAPIClient) async -> AutoBackupViewDTO? {
        await readSetting(.get("/api/autobackup"), client: client)
    }

    func postAutoBackup(client: MagpieAPIClient, action: String, body: [String: Any] = [:]) async -> AutoBackupViewDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        do {
            let resData = try await client.sendData(
                Endpoint(path: "/api/autobackup/\(action)", method: .post, body: data),
                timeout: 120
            )
            if action == "restore",
               let obj = try? JSONSerialization.jsonObject(with: resData) as? [String: Any],
               let viewObj = obj["view"],
               let viewData = try? JSONSerialization.data(withJSONObject: viewObj) {
                MagpieHaptics.success()
                return try JSONDecoder().decode(AutoBackupViewDTO.self, from: viewData)
            }
            let view = try JSONDecoder().decode(AutoBackupViewDTO.self, from: resData)
            MagpieHaptics.success()
            return view
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    // MARK: - 多后端云端同步（WebDAV / S3 / Git / Azure Blob：GET/POST /api/davsync）

    func loadDavSyncStatus(client: MagpieAPIClient) async -> DavSyncStatusDTO? {
        await readSetting(.get("/api/davsync"), client: client)
    }

    func previewDavSync(client: MagpieAPIClient, form: [String: Any]? = nil) async -> DavSyncPlanDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        let payload: [String: Any] = form.map { ["form": $0] } ?? [:]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        do {
            return try await client.send(
                Endpoint(path: "/api/davsync/preview", method: .post, body: data),
                as: DavSyncPlanDTO.self,
                timeout: 90
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func postDavSync(client: MagpieAPIClient, action: String, body: [String: Any] = [:]) async -> DavSyncStatusDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        do {
            let res: DavSyncStatusDTO = try await client.send(
                Endpoint(path: "/api/davsync/\(action)", method: .post, body: data),
                as: DavSyncStatusDTO.self,
                timeout: 180
            )
            MagpieHaptics.success()
            return res
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func fetchDavSyncSetupText(client: MagpieAPIClient) async -> String? {
        struct Res: Decodable { let text: String? }
        let res: Res? = await readSetting(.post("/api/davsync/setup-text"), client: client)
        return res?.text
    }
}

/// 类型擦除的 Encodable 辅助结构
struct AnyEncodable: Encodable, Sendable {
    private let _encode: @Sendable (Encoder) throws -> Void

    init<T: Encodable & Sendable>(_ wrapped: T) {
        _encode = { encoder in
            try wrapped.encode(to: encoder)
        }
    }

    func encode(to encoder: Encoder) throws {
        try _encode(encoder)
    }
}
