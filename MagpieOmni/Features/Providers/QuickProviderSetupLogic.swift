import Foundation

/// 快速接入的纯逻辑；从不使用服务器返回的错误文本作为用户提示。
enum QuickProviderSetupLogic {
    enum Failure: String, LocalizedError {
        case invalidURL = "请输入有效的 HTTP 或 HTTPS Base URL，不要包含账户、查询参数或片段。"
        case missingKey = "请输入 API Key。"
        case catalog = "无法读取现有提供方，请刷新后重试。"
        case detection = "未探测到可用协议，请检查地址和 API Key，或切换到手动配置。"
        case save = "保存未确认，请刷新提供方列表后检查，再决定是否重试。"
        var errorDescription: String? { rawValue }
    }

    static func normalizeBaseURL(_ input: String) throws -> String {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.contains("://") { value = "https://" + value }
        guard var parts = URLComponents(string: value),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              !value.contains(where: { $0.isWhitespace }), parts.url != nil else { throw Failure.invalidURL }
        parts.scheme = scheme
        parts.host = host.lowercased()
        while parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath.removeLast() }
        guard let result = parts.url?.absoluteString else { throw Failure.invalidURL }
        return result
    }

    static func uniqueID(base: String, existing: Set<String>) -> String {
        let host = URLComponents(string: base)?.host ?? "provider"
        let slug = host.lowercased().unicodeScalars.map {
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").contains($0) ? String($0) : "-"
        }.joined().split(separator: "-").joined(separator: "-")
        let stem = String((slug.isEmpty ? "provider" : slug).prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let occupied = Set(existing.map { $0.lowercased() })
        var result = stem
        var suffix = 2
        while occupied.contains(result) { result = "\(stem)-\(suffix)"; suffix += 1 }
        return result
    }

    static let protocols = ["chat", "responses", "anthropic", "gemini"]

    static func mergedRequest(base: String, key: String, name: String, existing: Set<String>, results: [ProviderDetectionDTO]) throws -> ProviderSaveRequest {
        let base = try normalizeBaseURL(base)
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw Failure.missingKey }
        var endpoints: [String: String] = [:]
        for result in results where result.succeeded {
            let proto = result.protocolName.lowercased()
            guard protocols.contains(proto), endpoints[proto] == nil else { continue }
            // A successful response without base uses the already validated input.
            let detectedBase = result.base.flatMap { $0.isEmpty ? nil : $0 } ?? base
            guard let endpoint = try? normalizeBaseURL(detectedBase),
                  !endpoint.contains(key), !endpoint.contains(key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key) else { continue }
            endpoints[proto] = endpoint
        }
        guard !endpoints.isEmpty else { throw Failure.detection }
        let customName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = customName.isEmpty ? (URLComponents(string: base)?.host ?? "Provider") : customName
        // Do not echo a pasted credential through a display name.
        guard !displayName.contains(key), !base.contains(key) else { throw Failure.invalidURL }
        return ProviderSaveRequest(id: uniqueID(base: base, existing: existing), name: displayName, preset: nil, key: key,
            chat: endpoints["chat"], responses: endpoints["responses"], anthropic: endpoints["anthropic"], gemini: endpoints["gemini"],
            baseAPI: nil, isNew: true, searches: nil, unredacted: nil)
    }

    static func detectedProtocols(_ request: ProviderSaveRequest) -> [String] {
        zip(protocols, [request.chat, request.responses, request.anthropic, request.gemini]).compactMap { $0.1 == nil ? nil : $0.0 }
    }
}

struct QuickProviderSetupResult: Sendable {
    let name: String
    let protocols: [String]
    let modelCount: Int
    let modelsConfigured: Bool
    let groupAdded: Bool
    let warning: String?
}

/// Requests use the configured Magpie client. The injectable transport keeps tests offline.
@MainActor
enum QuickProviderSetupService {
    typealias Send = @MainActor (Endpoint) async throws -> Data

    // 默认只接入提供方并刷新模型，由 Magpie 自带的同模型智能路由调度。
    // 手动路由组仅在用户明确指定时追加，不是接入前置条件。
    static func run(base: String, key: String, name: String = "", groupID: String? = nil, send: Send) async throws -> QuickProviderSetupResult {
        let base = try QuickProviderSetupLogic.normalizeBaseURL(base)
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw QuickProviderSetupLogic.Failure.missingKey }
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let groupID = groupID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let decoder = JSONDecoder()
        let catalog: ProvidersResponseDTO
        do { catalog = try decoder.decode(ProvidersResponseDTO.self, from: await send(.get("/api/providers"))) }
        catch { throw QuickProviderSetupLogic.Failure.catalog }
        let existing = Set(catalog.providers.map(\.id))
        let id = QuickProviderSetupLogic.uniqueID(base: base, existing: existing)
        let detected: ProviderDetectResponseDTO
        do {
            // Official detect treats any nonempty id as an existing provider lookup, even for new=true.
            let request = ProviderDetectRequest(id: "", name: nil, preset: nil, key: key, base: base, isNew: true)
            detected = try decoder.decode(ProviderDetectResponseDTO.self, from: await send(.post("/api/provider/detect", body: request)))
        } catch { throw QuickProviderSetupLogic.Failure.detection }
        var request = try QuickProviderSetupLogic.mergedRequest(base: base, key: key, name: name,
            existing: existing, results: detected.results)
        do { _ = try await send(.post("/api/provider/save", body: request)) }
        catch { throw QuickProviderSetupLogic.Failure.save }
        // Never repeat creation after this point: subsequent failures are partial success.
        request.isNew = false
        var modelCount = 0
        var configured = false
        var groupAdded = false
        var warning: String?
        do {
            let list = try decoder.decode(ProviderListResponseDTO.self, from: await send(.post("/api/provider/list", body: request)))
            modelCount = Set((list.models ?? []).map(\.id)).count
            let refresh = ProviderRefreshModelsRequest(id: id, typed: false, key: nil,
                chat: nil, responses: nil, anthropic: nil, gemini: nil, proxy: nil)
            _ = try await send(.post("/api/provider/models", body: refresh))
            configured = true
            if modelCount == 0 { warning = "提供方已保存，未发现聊天模型；可在提供方详情中手动配置模型。" }
        } catch { warning = "提供方已保存，模型刷新失败；请在提供方详情中重新获取模型。" }
        if let groupID, !groupID.isEmpty, configured, modelCount > 0 {
            do {
                let groups = try decoder.decode(GroupsResponseDTO.self, from: await send(.get("/api/groups")))
                guard let group = groups.groups.first(where: { $0.id == groupID && !$0.isAuto && $0.hidden != true && $0.disabled != true }) else { throw QuickProviderSetupLogic.Failure.catalog }
                // Use canonical member references supplied by the official catalog, never synthesize IDs.
                let added = (groups.models ?? []).filter { $0.provider == id }.map(\.id)
                guard !added.isEmpty else { throw QuickProviderSetupLogic.Failure.catalog }
                var seen = Set<String>()
                let members = (group.orderedMembers + added).filter { seen.insert($0).inserted }
                let body = GroupSaveRequest.reordering(group: group, members: members)
                _ = try await send(.post("/api/groups/save", body: body))
                groupAdded = true
            } catch { warning = "提供方与模型已配置，但加入所选路由组失败；请在路由组中重试。" }
        } else if let groupID, !groupID.isEmpty, modelCount == 0 {
            warning = "提供方已保存，未发现聊天模型，尚未加入所选路由组。"
        }
        return QuickProviderSetupResult(name: request.name ?? id, protocols: QuickProviderSetupLogic.detectedProtocols(request),
            modelCount: modelCount, modelsConfigured: configured, groupAdded: groupAdded, warning: warning)
    }
}
