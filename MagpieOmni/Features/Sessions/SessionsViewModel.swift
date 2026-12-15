import Foundation
import Observation

@Observable
@MainActor
final class SessionsViewModel {
    var sessions: [SessionDTO] = []
    var stats: SessionsStatsResponseDTO?
    var saidHits: [SessionSaidHitDTO] = []
    var saidIndexed: Int?
    var saidTotal: Int?
    var saidCut = false
    var isSearchingSaid = false
    var isLoadingMoreTranscript = false
    var isLoading = false
    var errorMessage: String?

    func load(client: MagpieAPIClient) async {
        isLoading = true
        errorMessage = nil
        do {
            let res = try await client.send(.get("/api/sessions"), as: SessionsResponseDTO.self)
            self.sessions = res.sessions
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
        Task { await loadStats(client: client, days: 30) }
    }

    /// 获取近 N 天会话统计概览（`GET /api/sessions/stats`）。
    func loadStats(client: MagpieAPIClient, days: Int = 30) async {
        if let res = try? await client.send(
            .get("/api/sessions/stats", query: [URLQueryItem(name: "days", value: "\(days)")]),
            as: SessionsStatsResponseDTO.self,
            timeout: 30
        ) {
            self.stats = res
        }
    }

    /// 跨全部 Agent 的对话全文检索（upstream `GET /api/sessions/said`）。
    func searchSaid(client: MagpieAPIClient, query: String, agent: String = "", limit: Int = 50) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            saidHits = []
            saidIndexed = nil
            saidTotal = nil
            saidCut = false
            isSearchingSaid = false
            return
        }
        isSearchingSaid = true
        defer { isSearchingSaid = false }
        var items = [
            URLQueryItem(name: "q", value: trimmed),
            URLQueryItem(name: "limit", value: "\(limit)")
        ]
        if !agent.isEmpty {
            items.append(URLQueryItem(name: "agent", value: agent))
        }
        do {
            let res: SessionSaidResponseDTO = try await client.send(
                .get("/api/sessions/said", query: items),
                as: SessionSaidResponseDTO.self,
                timeout: 30
            )
            saidHits = res.hits
            saidIndexed = res.indexed
            saidTotal = res.total
            saidCut = res.cut == true
        } catch {
            // 全文检索失败不影响本地标题筛选
        }
    }

    /// 拉取指定会话的完整对话流与工具调用明细
    func fetchTranscript(client: MagpieAPIClient, agent: String, id: String, after: Int = 0) async -> TranscriptDTO? {
        do {
            var query = [
                URLQueryItem(name: "agent", value: agent),
                URLQueryItem(name: "id", value: id)
            ]
            if after > 0 {
                query.append(URLQueryItem(name: "after", value: "\(after)"))
            }
            return try await client.send(.get("/api/sessions/transcript", query: query), as: TranscriptDTO.self)
        } catch {
            return nil
        }
    }

    /// 分页加载被截断会话的后续对话片段（`after=`）。
    func loadMoreTranscript(client: MagpieAPIClient, session: SessionDTO, current: TranscriptDTO) async -> TranscriptDTO? {
        guard !isLoadingMoreTranscript else { return nil }
        isLoadingMoreTranscript = true
        defer { isLoadingMoreTranscript = false }
        let nextOffset = (current.from ?? 0) + current.parts.count
        guard let more = await fetchTranscript(client: client, agent: session.agent, id: session.id, after: nextOffset) else {
            return nil
        }
        var merged = current
        merged.parts.append(contentsOf: more.parts)
        merged.cut = more.cut
        if let turns = more.turns { merged.turns = turns }
        if let captured = more.captured { merged.captured = captured }
        return merged
    }

    /// 官方「导出到服务器 Downloads」：`POST /api/sessions/export`。
    func exportMarkdown(client: MagpieAPIClient, agent: String, id: String, onlySaid: Bool = false) async -> String? {
        do {
            var query = [
                URLQueryItem(name: "agent", value: agent),
                URLQueryItem(name: "id", value: id)
            ]
            if onlySaid {
                query.append(URLQueryItem(name: "only", value: "said"))
            }
            let res: SessionExportResultDTO = try await client.send(
                Endpoint(path: "/api/sessions/export", method: .post, query: query),
                as: SessionExportResultDTO.self
            )
            return res.path
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 官方 Carry：把会话转换为另一个 Agent 的会话。
    func carry(client: MagpieAPIClient, agent: String, id: String, to: String) async -> SessionCarryResultDTO? {
        do {
            struct Body: Encodable {
                let Agent: String
                let ID: String
                let To: String
                let Open: Bool
            }
            return try await client.send(
                .post(
                    "/api/sessions/carry",
                    body: Body(Agent: agent, ID: id, To: to, Open: false)
                ),
                as: SessionCarryResultDTO.self
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 官方会话的 Markdown 导出（`/api/sessions/markdown`）。
    func fetchMarkdown(client: MagpieAPIClient, agent: String, id: String, onlySaid: Bool = false) async -> String? {
        do {
            var query = [
                URLQueryItem(name: "agent", value: agent),
                URLQueryItem(name: "id", value: id)
            ]
            if onlySaid {
                query.append(URLQueryItem(name: "only", value: "said"))
            }
            let data = try await client.sendData(.get("/api/sessions/markdown", query: query))
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    /// 读取上下文请求条目的完整纯文本（`GET /api/context/text`）。
    func fetchContextText(client: MagpieAPIClient, id: String) async -> String? {
        do {
            let data = try await client.sendData(
                .get("/api/context/text", query: [URLQueryItem(name: "id", value: id)])
            )
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
