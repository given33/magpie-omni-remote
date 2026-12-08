import Foundation
import Observation

@Observable
@MainActor
final class GroupsViewModel {
    var groups: [GroupDTO] = []
    var models: [GroupModelRefDTO] = []
    var pools: [GroupPoolDTO] = []
    var deciders: [GroupModelRefDTO] = []
    var drawers: [GroupModelRefDTO] = []
    var skippable: [GroupSkippableDTO] = []
    var templates: [GroupTemplateDTO] = []
    var skip: [String] = []
    var accounts: [String: [GroupAccountDTO]] = [:]
    var gatewayKeys: [GroupGatewayKeyDTO] = []
    var defaults = GroupDefaultsDTO()
    var found = true
    var ofOne = false
    var jsRoutings: [JSRoutingDTO] = []
    var links: [String: GroupShareMineDTO] = [:]
    var fromLinks: [String: GroupShareFromDTO] = [:]
    var savingsByGroup: [String: GroupSavingDTO] = [:]
    var routingSaved: RoutingSavedDTO?
    var savingsPeriod: String = "30d"
    var groupTokens: GroupTokensResponseDTO?
    var isLoading = false
    var isOperating = false
    var errorMessage: String?
    var sharedText: String?
    var importedNote: String?

    func load(client: MagpieAPIClient, app: AppModel? = nil) async {
        let token = app?.activationToken ?? UUID()
        guard app == nil || app?.acceptsPrefetch(from: client, token: token) == true else { return }
        let requestedPeriod = savingsPeriod
        let cached = app?.prefetchedGroups
        if let cached { apply(cached) }
        isLoading = cached == nil && groups.isEmpty
        errorMessage = nil
        do {
            async let groupsTask = client.send(.get("/api/groups"), as: GroupsResponseDTO.self)
            async let savingsTask = try? client.send(.get("/api/groups/savings"), as: [String: GroupSavingDTO].self)
            async let savedTask = try? client.send(
                .get("/api/groups/saved", query: [URLQueryItem(name: "period", value: requestedPeriod)]),
                as: RoutingSavedDTO.self
            )
            async let tokensTask = try? client.send(.get("/api/usage/groups"), as: GroupTokensResponseDTO.self)
            let res = try await groupsTask
            guard !Task.isCancelled,
                  app == nil || app?.acceptsPrefetch(from: client, token: token) == true else {
                isLoading = false
                return
            }
            apply(res)
            app?.prefetchedGroups = res
            if let savings = await savingsTask, !Task.isCancelled,
               app == nil || app?.acceptsPrefetch(from: client, token: token) == true {
                savingsByGroup = savings
            }
            if let saved = await savedTask, requestedPeriod == savingsPeriod, !Task.isCancelled,
               app == nil || app?.acceptsPrefetch(from: client, token: token) == true {
                routingSaved = saved
            }
            if let tokens = await tokensTask, !Task.isCancelled,
               app == nil || app?.acceptsPrefetch(from: client, token: token) == true {
                groupTokens = tokens
            }
        } catch {
            if !Task.isCancelled, cached == nil, groups.isEmpty,
               app == nil || app?.acceptsPrefetch(from: client, token: token) == true {
                errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
        isLoading = false
    }

    func loadRoutingSaved(client: MagpieAPIClient, period: String) async {
        savingsPeriod = period
        if let saved = try? await client.send(
            .get("/api/groups/saved", query: [URLQueryItem(name: "period", value: period)]),
            as: RoutingSavedDTO.self
        ), !Task.isCancelled, savingsPeriod == period {
            routingSaved = saved
        }
    }

    func fetchSavedProof(client: MagpieAPIClient, groupID: String, period: String? = nil) async -> SavedProofDTO? {
        let p = period ?? savingsPeriod
        do {
            return try await client.send(
                .get("/api/groups/saved/proof", query: [
                    URLQueryItem(name: "period", value: p),
                    URLQueryItem(name: "group", value: groupID)
                ]),
                as: SavedProofDTO.self
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func draftGroup(
        client: MagpieAPIClient,
        prompt: String,
        editing: GroupDTO?,
        job: String? = nil
    ) async -> GroupDraftReplyDTO? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        let currentReq: GroupSaveRequest? = editing.map {
            GroupSaveRequest.saving(draft: $0.draft, editing: $0, from: $0.id)
        }
        let body = GroupDraftRequest(
            prompt: prompt,
            lang: Locale.current.language.languageCode?.identifier,
            current: currentReq,
            job: job
        )
        do {
            return try await client.send(
                .post("/api/groups/draft", body: body),
                as: GroupDraftReplyDTO.self,
                timeout: 120
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func pollDraftStep(client: MagpieAPIClient, job: String) async -> GroupDraftStepDTO? {
        try? await client.send(
            .get("/api/groups/draft", query: [URLQueryItem(name: "job", value: job)]),
            as: GroupDraftStepDTO.self,
            timeout: 10
        )
    }

    func replayGroup(
        client: MagpieAPIClient,
        request: GroupSaveRequest,
        of groupID: String?
    ) async -> GroupReplayResultDTO? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            return try await client.send(
                .post("/api/groups/replay", body: GroupReplayRequest(group: request, of: groupID)),
                as: GroupReplayResultDTO.self,
                timeout: 45
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func loadHistory(client: MagpieAPIClient, id: String) async -> [GroupVersionDTO] {
        do {
            let res: GroupHistoryResponseDTO = try await client.send(
                .post("/api/groups/history", body: GroupActionBody(id: id)),
                as: GroupHistoryResponseDTO.self
            )
            return res.versions
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return []
        }
    }

    func restoreVersion(client: MagpieAPIClient, id: String, version: Int) async -> Bool {
        await perform(client: client, path: "/api/groups/restore", body: GroupActionBody(id: id, version: version))
    }

    func hideSavingsCard(client: MagpieAPIClient, showCard: Bool) async -> Bool {
        struct Body: Encodable { let card: Bool }
        do {
            _ = try await client.sendData(try Endpoint.post("/api/settings/savings", body: Body(card: showCard)))
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    private func apply(_ res: GroupsResponseDTO) {
        groups = res.groups
        models = res.models ?? []
        pools = res.pools ?? []
        deciders = res.deciders ?? []
        drawers = res.drawers ?? []
        skippable = res.skippable ?? []
        skip = res.skip ?? []
        templates = res.templates ?? []
        accounts = res.accounts ?? [:]
        gatewayKeys = res.gatewayKeys ?? []
        defaults = res.defaults ?? GroupDefaultsDTO()
        if let f = res.found { found = f }
        if let o = res.ofOne { ofOne = o }
        jsRoutings = res.jsRoutings ?? []
        links = res.links ?? [:]
        fromLinks = res.from ?? [:]
    }

    // MARK: - 动作

    func save(
        client: MagpieAPIClient,
        draft: GroupDraft,
        editing: GroupDTO? = nil,
        from: String?
    ) async -> Bool {
        let request = GroupSaveRequest.saving(draft: draft, editing: editing, from: from)
        return await perform(client: client, path: "/api/groups/save", body: request)
    }

    /// 调整路由组内部模型来源（成员）的优先级与故障转移顺序。
    func reorderMembers(
        client: MagpieAPIClient,
        group: GroupDTO,
        members: [String]
    ) async -> Bool {
        let request = GroupSaveRequest.reordering(group: group, members: members)
        return await perform(client: client, path: "/api/groups/save", body: request)
    }

    /// 调整路由组列表的展示顺序与 Agent 模型选择器中的排列顺序（官方 `POST /api/groups/arrange`）。
    func arrange(client: MagpieAPIClient, order: [String]) async -> Bool {
        let hiddenIDs = groups.filter { $0.hidden == true }.map(\.id)
        let fullOrder = order + hiddenIDs.filter { !order.contains($0) }
        return await perform(client: client, path: "/api/groups/arrange", body: GroupActionBody(order: fullOrder))
    }

    func setOfOne(client: MagpieAPIClient, on: Bool) async -> Bool {
        await perform(client: client, path: "/api/groups/ofone", body: GroupActionBody(on: on))
    }

    func testMember(client: MagpieAPIClient, providerID: String, modelID: String) async -> ProviderTestResultDTO? {
        do {
            let res: ProviderTestResponseDTO = try await client.send(
                .post(
                    "/api/provider/test",
                    body: ProviderTestRequest(id: providerID, account: nil, test: [modelID], run: nil)
                ),
                as: ProviderTestResponseDTO.self,
                timeout: 120
            )
            return res.results.first
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func delete(client: MagpieAPIClient, id: String) async -> Bool {
        await perform(client: client, path: "/api/groups/delete", body: GroupActionBody(id: id))
    }

    func copy(client: MagpieAPIClient, id: String, name: String) async -> Bool {
        await perform(client: client, path: "/api/groups/copy", body: GroupActionBody(id: id, name: name))
    }

    func switchGroup(client: MagpieAPIClient, id: String, on: Bool) async -> Bool {
        await perform(client: client, path: "/api/groups/switch", body: GroupActionBody(id: id, on: on))
    }

    func pick(client: MagpieAPIClient, id: String, member: String) async -> Bool {
        await perform(client: client, path: "/api/groups/pick", body: GroupActionBody(id: id, pick: member))
    }

    func setFound(client: MagpieAPIClient, on: Bool) async -> Bool {
        await perform(client: client, path: "/api/groups/found", body: GroupActionBody(on: on))
    }

    /// 自动发现组里排除某些 Provider。
    func setSkip(client: MagpieAPIClient, skip: [String]) async -> Bool {
        await perform(client: client, path: "/api/groups/skip", body: GroupActionBody(skip: skip))
    }

    func addTemplate(client: MagpieAPIClient, kind: String, name: String) async -> Bool {
        await perform(
            client: client,
            path: "/api/groups/template",
            body: GroupActionBody(id: name, name: name, kind: kind)
        )
    }

    /// 每个组共同的默认值（限流后置、首 token 与耐心时长）。
    func setDefaults(client: MagpieAPIClient, sink: Bool, firstToken: Int, patience: Int) async -> Bool {
        await perform(
            client: client,
            path: "/api/groups/defaults",
            body: GroupActionBody(
                sink: sink,
                firstToken: firstToken,
                patience: patience
            )
        )
    }

    /// 分享组：返回可粘贴到另一台 magpie 的文本。
    func share(client: MagpieAPIClient, id: String) async -> String? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            let data = try await client.sendData(try Endpoint.post("/api/groups/share", body: GroupActionBody(id: id)))
            // 响应是最新 groupsState，shared 字段在顶层。
            if let res = try? JSONDecoder().decode(GroupsResponseDTO.self, from: data) {
                apply(res)
                sharedText = res.shared
                return res.shared
            }
            return nil
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 从文本或分享链接导入组。
    func importGroup(
        client: MagpieAPIClient,
        text: String,
        source: String? = nil,
        into: String? = nil,
        use: [String: String]? = nil,
        replaceExisting: Bool
    ) async -> Bool {
        await perform(
            client: client,
            path: "/api/groups/import",
            body: GroupActionBody(
                text: text,
                replace: replaceExisting,
                source: source,
                into: into,
                use: use
            )
        )
    }

    /// 预览导入计划（`POST /api/groups/preview`）。
    func previewImport(
        client: MagpieAPIClient,
        text: String,
        source: String? = nil,
        into: String? = nil,
        use: [String: String]? = nil,
        replaceExisting: Bool
    ) async -> GroupSharePreviewDTO? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            return try await client.send(
                .post(
                    "/api/groups/preview",
                    body: GroupActionBody(
                        text: text,
                        replace: replaceExisting,
                        source: source,
                        into: into,
                        use: use
                    )
                ),
                as: GroupSharePreviewDTO.self,
                timeout: 30
            )
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 发布或更新分享链接到 usemagpie.ai（`POST /api/groups/publish`）。
    func publishGroup(client: MagpieAPIClient, id: String, meta: GroupShareMetaDTO) async -> GroupShareMineDTO? {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            let res: GroupsResponseDTO = try await client.send(
                .post("/api/groups/publish", body: GroupActionBody(id: id, meta: meta)),
                as: GroupsResponseDTO.self,
                timeout: 30
            )
            apply(res)
            MagpieHaptics.success()
            return res.published ?? res.links?[id]
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// 撤下已分享的路由组链接（`POST /api/groups/unpublish`）。
    func unpublishGroup(client: MagpieAPIClient, id: String) async -> Bool {
        await perform(client: client, path: "/api/groups/unpublish", body: GroupActionBody(id: id))
    }

    private struct GroupActionBody: Encodable {
        var id: String? = nil
        var name: String? = nil
        var on: Bool? = nil
        var pick: String? = nil
        var kind: String? = nil
        var sink: Bool? = nil
        var firstToken: Int? = nil
        var patience: Int? = nil
        var text: String? = nil
        var replace: Bool? = nil
        var skip: [String]? = nil
        var order: [String]? = nil
        var meta: GroupShareMetaDTO? = nil
        var source: String? = nil
        var into: String? = nil
        var use: [String: String]? = nil
        var version: Int? = nil
        var ids: [String]? = nil
    }

    private func perform<Body: Encodable>(client: MagpieAPIClient, path: String, body: Body) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            let data = try await client.sendData(try Endpoint.post(path, body: body))
            if let res = try? JSONDecoder().decode(GroupsResponseDTO.self, from: data) {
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

    func group(ref: String) -> GroupDTO? {
        groups.first { $0.ref == ref }
    }

    func group(id: String) -> GroupDTO? {
        groups.first { $0.id == id }
    }
}
