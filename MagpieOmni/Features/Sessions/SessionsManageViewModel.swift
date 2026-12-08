import Foundation
import Observation

/// Sessions › 管理：录制开关、读取来源、按 Agent 删除、回收站恢复。
@Observable
@MainActor
final class SessionsManageViewModel {
    var data: SessionsManageDTO?
    var selectedAgent: String?
    var relocationPreview: ClaudeRelocationResultDTO?
    var relocationCompleted: ClaudeRelocationResultDTO?
    var searchHits: [SessionManageSearchHitDTO] = []
    var searchUnread = false
    var isSearching = false
    var codexMigrateResult: CodexProviderMigrateResultDTO?
    var isLoading = false
    var isSaving = false
    var errorMessage: String?

    var agents: [SessionManageAgentDTO] { data?.agents ?? [] }
    var sessions: [SessionManageItemDTO] { data?.sessions ?? [] }
    var trash: [SessionTrashDTO] { data?.trash ?? [] }
    var recording: Bool { data?.recording ?? false }
    var reads: SessionReadsDTO? { data?.reads }

    func load(client: MagpieAPIClient, agent: String? = nil) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let target = agent ?? selectedAgent ?? agents.first?.agent
        selectedAgent = target
        var path = "/api/sessions/manage"
        if let target, let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "?agent=\(encoded)"
        }
        do {
            data = try await client.send(.get(path), as: SessionsManageDTO.self)
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func setRecording(client: MagpieAPIClient, on: Bool) async {
        await post(client, path: "/api/sessions/recording", body: ["on": on])
    }

    func clearRecording(client: MagpieAPIClient) async {
        await post(client, path: "/api/sessions/recording", body: ["clear": true])
    }

    func setReads(client: MagpieAPIClient, all: Bool, agents: [String]) async {
        await post(client, path: "/api/sessions/reads", body: ["all": all, "agents": agents])
    }

    func delete(client: MagpieAPIClient, agent: String, ids: [String]) async {
        guard !ids.isEmpty else { return }
        await post(client, path: "/api/sessions/delete", body: ["agent": agent, "ids": ids])
    }

    func purgeAll(client: MagpieAPIClient) async {
        await post(client, path: "/api/sessions/purge", body: ["all": true])
    }

    func purge(client: MagpieAPIClient, keys: [String]) async {
        guard !keys.isEmpty else { return }
        await post(client, path: "/api/sessions/purge", body: ["keys": keys])
    }

    func restore(client: MagpieAPIClient, key: String) async {
        await post(client, path: "/api/sessions/restore", body: ["key": key])
    }

    /// 预览或执行 Claude Code 项目会话路径迁移（`POST /api/sessions/relocate-claude`）。
    /// `token == nil` 时只做安全预览；传入预览返回的 `token` 则正式执行迁移并自动生成备份。
    func relocateClaude(
        client: MagpieAPIClient,
        from: String,
        to: String,
        wsl: String = "",
        token: String? = nil
    ) async -> ClaudeRelocationResultDTO? {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let req = ClaudeRelocationRequestDTO(
                from: from.trimmingCharacters(in: .whitespacesAndNewlines),
                to: to.trimmingCharacters(in: .whitespacesAndNewlines),
                wsl: wsl.isEmpty ? nil : wsl,
                token: token
            )
            let res = try await client.send(
                try Endpoint.post("/api/sessions/relocate-claude", body: req),
                as: ClaudeRelocationResultDTO.self,
                timeout: 60
            )
            if token == nil {
                relocationPreview = res
                relocationCompleted = nil
            } else {
                relocationCompleted = res
                relocationPreview = nil
                MagpieHaptics.success()
            }
            return res
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 按当前选中的 Agent 在服务端搜索会话内容（`GET /api/sessions/search`）。
    func searchSessions(client: MagpieAPIClient, agent: String, query: String) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !agent.isEmpty, q.count >= 2 else {
            searchHits = []
            searchUnread = false
            return
        }
        isSearching = true
        defer { isSearching = false }
        do {
            let res: SessionManageSearchResponseDTO = try await client.send(
                .get("/api/sessions/search", query: [
                    URLQueryItem(name: "agent", value: agent),
                    URLQueryItem(name: "q", value: q)
                ]),
                as: SessionManageSearchResponseDTO.self,
                timeout: 30
            )
            searchHits = res.hits
            searchUnread = res.unread == true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 迁移 Codex 会话记录的提供方归属（`POST /api/sessions/codex-provider`）。
    func migrateCodexProvider(client: MagpieAPIClient, ids: [String], to targetProvider: String) async -> CodexProviderMigrateResultDTO? {
        guard !ids.isEmpty else { return nil }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            struct Move: Encodable { let id: String; let to: String }
            struct Body: Encodable { let moves: [Move] }
            let moves = ids.map { Move(id: $0, to: targetProvider) }
            let res: CodexProviderMigrateResultDTO = try await client.send(
                .post("/api/sessions/codex-provider", body: Body(moves: moves)),
                as: CodexProviderMigrateResultDTO.self,
                timeout: 60
            )
            codexMigrateResult = res
            if !res.moved.isEmpty {
                MagpieHaptics.success()
            }
            return res
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    @discardableResult
    private func post(_ client: MagpieAPIClient, path: String, body: [String: Any]) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        do {
            let res = try await client.sendData(
                Endpoint(path: path, method: .post, body: try JSONSerialization.data(withJSONObject: body))
            )
            if let updated = try? JSONDecoder().decode(SessionsManageDTO.self, from: res),
               updated.agents != nil || updated.sessions != nil {
                data = updated
            }
            MagpieHaptics.light()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }
}
