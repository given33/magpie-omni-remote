import Foundation
import Observation

/// 全局应用状态：当前连接、API 客户端、主数据 state。经 `.environment()` 注入。
@Observable
@MainActor
final class AppModel {
    enum Phase: Sendable {
        case idle, loading, loaded, error
    }

    private enum PrefetchItem: Sendable {
        case usage30d(UsageDTO?)
        case usageToday(UsageDTO?)
        case quotas([QuotaItemDTO]?)
        case groups(GroupsResponseDTO?)
        case providers(ProvidersResponseDTO?)
        case gatewayDays([String]?)
    }

    var showingServerSwitcher = false
    var activeID: UUID?
    var activeName: String = ""
    var activeURL: URL?
    private(set) var client: MagpieAPIClient?
    var state: StateDTO?
    var phase: Phase = .idle
    var errorMessage: String?
    var isRefreshing = false
    /// 最近一次从 `/api/state` 或 `/api/settings` 获取到的有效 USD→CNY 汇率缓存。
    private(set) var cachedFXRate: Double?

    // Live DTOs stay in RAM; the disk cache writes only explicit display fields.
    var prefetchedUsage30d: UsageDTO?
    var prefetchedUsageToday: UsageDTO?
    var prefetchedQuotas: [QuotaItemDTO]?
    var prefetchedGroups: GroupsResponseDTO?
    var prefetchedProviders: ProvidersResponseDTO?
    var prefetchedGatewayDays: [String]?
    @ObservationIgnored private var prefetchTask: Task<Void, Never>?
    @ObservationIgnored private var fxTask: Task<Void, Never>?

    private let swrCache: MagpieSWRCache
    private let defaults: UserDefaults
    private let lastActiveIDKey = "magpie_last_active_connection_id"
    private let lastFXRateKey = "magpie_last_valid_fx_rate"

    typealias ConnectionLoader = @MainActor (UUID, URL, String?) async throws -> (MagpieAPIClient, StateDTO)
    private let prefetchOnActivation: Bool
    @ObservationIgnored private(set) var lastConnectionSuccess: ContinuousClock.Instant?
    private(set) var activatingID: UUID?
    private(set) var activeFingerprint: String?
    private let loadConnection: ConnectionLoader

    init(defaults: UserDefaults = .standard, prefetchOnActivation: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
         swrCache: MagpieSWRCache = .shared, loadConnection: ConnectionLoader? = nil) {
        self.swrCache = swrCache
        self.prefetchOnActivation = prefetchOnActivation
        self.loadConnection = loadConnection ?? { id, url, fingerprint in
            let candidate = try MagpieAPIClient.configured(id: id, url: url, fingerprint: fingerprint)
            try await candidate.signIn()
            let snapshot = try await candidate.send(.get("/api/state"), as: StateDTO.self)
            return (candidate, snapshot)
        }
        self.defaults = defaults
        let saved = defaults.double(forKey: lastFXRateKey)
        if saved > 0, saved.isFinite {
            self.cachedFXRate = saved
        }
    }

    private func positiveRate(_ value: Double?) -> Double? {
        guard let value, value > 0, value.isFinite else { return nil }
        return value
    }

    private func recordFXRateIfValid(_ value: Double?) {
        guard let valid = positiveRate(value) else { return }
        cachedFXRate = valid
        defaults.set(valid, forKey: lastFXRateKey)
    }

    /// 当前全局生效的计价货币与汇率配置（驱动所有视图的金额与符号响应式刷新）。
    var currency: MagpieCurrency {
        let code = state?.settings?.currency
        let rate = positiveRate(state?.fx?.rate)
            ?? positiveRate(state?.settings?.fx?.rate)
            ?? positiveRate(cachedFXRate)
        return MagpieCurrency(currencyCode: code, fxRate: rate)
    }

    var lastActiveID: UUID? {
        get {
            guard let str = defaults.string(forKey: lastActiveIDKey) else { return nil }
            return UUID(uuidString: str)
        }
        set {
            if let newValue {
                defaults.set(newValue.uuidString, forKey: lastActiveIDKey)
            } else {
                defaults.removeObject(forKey: lastActiveIDKey)
            }
        }
    }

    var isConnected: Bool { activeID != nil && phase == .loaded }

    /// 激活一个连接：从 Keychain 取 Key → 登录 → 拉取 state。
    private(set) var activationInFlight = false
    private(set) var activationToken = UUID()
    private(set) var manuallySelectedID: UUID?

    @discardableResult
    func activate(id: UUID, name: String, urlString: String, fingerprint: String? = nil, manual: Bool = true) async -> Bool {
        let token = UUID()
        activationToken = token
        if client != nil || activeID != id { clearPrefetch() }
        activatingID = id
        activationInFlight = true
        defer { if activationToken == token { activationInFlight = false; activatingID = nil } }
        if activeID == nil { hydratePreview(id: id, name: name, urlString: urlString, fingerprint: fingerprint) }
        if !isConnected { phase = .loading }
        errorMessage = nil
        do {
            guard let url = URL(string: urlString) else { throw APIError.invalidURL }
            let (candidate, snapshot) = try await loadConnection(id, url, fingerprint)
            guard activationToken == token else { return false }
            if Task.isCancelled {
                if client == nil { phase = .idle }
                return false
            }
            // Commit the new connection on the main actor without a suspension point.
            manuallySelectedID = manual ? id : nil
            activeName = name
            lastConnectionSuccess = .now
            activeFingerprint = fingerprint
            activeURL = url
            client = candidate
            activeID = id
            apply(snapshot)
            lastActiveID = id
            fxTask = Task { [weak self] in
                guard let self else { return }
                await self.hydrateFXFromSettingsIfNeeded(client: candidate, token: token)
            }
            if prefetchOnActivation {
                prefetchTask = Task { [weak self] in
                    guard let self else { return }
                    await self.prefetch(client: candidate, token: token)
                    if self.activationToken == token { self.prefetchTask = nil }
                }
            }
            MagpieHaptics.success()
            return true
        } catch {
            guard activationToken == token else { return false }
            if client == nil && state == nil { phase = .error }
            errorMessage = error.localizedDescription
            MagpieHaptics.error()
            return false
        }
    }

    /// 重新拉取 state（下拉刷新 / 写操作后）。
    func refresh() async {
        guard let client else { return }
        let token = activationToken
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let loadedState = try await client.send(.get("/api/state"), as: StateDTO.self)
            guard self.client === client else { return }
            lastConnectionSuccess = .now
            apply(loadedState)
            await hydrateFXFromSettingsIfNeeded(client: client, token: token)
            errorMessage = nil
        } catch {
            guard self.client === client else { return }
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 应用一次写操作返回的最新 state。
    func apply(_ newState: StateDTO, from source: MagpieAPIClient? = nil) {
        if let source, source !== client { return }
        recordFXRateIfValid(newState.fx?.rate ?? newState.settings?.fx?.rate)
        state = newState
        phase = .loaded
        persistPreview()
    }

    /// 同步设置页加载或修改后的最新 `SettingsDTO`（即时更新 `currency` 与 `fx`）。
    func syncSettings(_ settings: SettingsDTO, from source: MagpieAPIClient? = nil) {
        if let source, source !== client { return }
        recordFXRateIfValid(settings.fx?.rate)
        if state != nil {
            state?.settings = settings
            if let fx = settings.fx, positiveRate(fx.rate) != nil {
                state?.fx = fx
            }
        }
    }

    /// 本地按新顺序重排当前 `state.agents`，与 `/api/agents/arrange` 响应即时保持一致。
    func applyAgentOrder(_ order: [String], from source: MagpieAPIClient? = nil) {
        if let source, source !== client { return }
        guard var current = state?.agents, !current.isEmpty else { return }
        let byID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        var seen = Set<String>()
        var sorted: [AgentDTO] = []
        for id in order where seen.insert(id).inserted {
            if let agent = byID[id] {
                sorted.append(agent)
            }
        }
        for agent in current where seen.insert(agent.id).inserted {
            sorted.append(agent)
        }
        current = sorted
        state?.agents = current
    }

    /// 当计价货币为 `cny` 但 `/api/state` 暂未携带有效 `fx.rate` 时，主动从 `/api/settings` 补齐汇率。
    private func hydrateFXFromSettingsIfNeeded(client: MagpieAPIClient, token: UUID) async {
        guard activationToken == token, self.client === client, !Task.isCancelled else { return }
        let code = state?.settings?.currency?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard code == "cny",
              positiveRate(state?.fx?.rate) == nil,
              positiveRate(state?.settings?.fx?.rate) == nil
        else { return }
        if let settings = try? await client.send(.get("/api/settings"), as: SettingsDTO.self) {
            guard activationToken == token, self.client === client, !Task.isCancelled else { return }
            syncSettings(settings)
        }
    }

    /// Reject responses from the previous activation, even when its client is still on screen.
    func acceptsPrefetch(from source: MagpieAPIClient, token: UUID) -> Bool {
        client === source && activationToken == token && !activationInFlight
    }

    func awaitPrefetchIfNeeded(client: MagpieAPIClient, token: UUID) async {
        guard acceptsPrefetch(from: client, token: token) else { return }
        await prefetchTask?.value
    }

    private func clearPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
        fxTask?.cancel()
        fxTask = nil
        prefetchedUsage30d = nil
        prefetchedUsageToday = nil
        prefetchedQuotas = nil
        prefetchedGroups = nil
        prefetchedProviders = nil
        prefetchedGatewayDays = nil
    }

    private func prefetch(client: MagpieAPIClient, token: UUID) async {
        guard acceptsPrefetch(from: client, token: token), !Task.isCancelled else { return }
        let timeZone = state?.settings?.timeZone ?? ""
        let usageQuery = [URLQueryItem(name: "tz", value: timeZone.isEmpty ? TimeZone.current.identifier : timeZone)]
        // Publish each result as it arrives: one slow or failing endpoint cannot hold up the others.
        await withTaskGroup(of: PrefetchItem.self) { group in
            group.addTask { [client, usageQuery] in
                let value = try? await client.send(.get("/api/usage", query: usageQuery + [URLQueryItem(name: "period", value: "30d")]), as: UsageDTO.self, timeout: 60)
                return .usage30d(value)
            }
            group.addTask { [client, usageQuery] in
                let value = try? await client.send(.get("/api/usage", query: usageQuery + [URLQueryItem(name: "period", value: "today")]), as: UsageDTO.self, timeout: 60)
                return .usageToday(value)
            }
            group.addTask { [client] in
                let value = try? await client.send(.get("/api/usage/quotas"), as: [QuotaItemDTO].self, timeout: 60)
                return .quotas(value)
            }
            group.addTask { [client] in
                let value = try? await client.send(.get("/api/groups"), as: GroupsResponseDTO.self)
                return .groups(value)
            }
            group.addTask { [client] in
                let value = try? await client.send(.get("/api/providers"), as: ProvidersResponseDTO.self)
                return .providers(value)
            }
            group.addTask { [client] in
                let value = try? await client.send(.get("/api/gateway/history"), as: GatewayHistoryDTO.self)
                return .gatewayDays(value?.days)
            }
            for await item in group {
                guard acceptsPrefetch(from: client, token: token), !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                switch item {
                case .usage30d(let value):
                    if let value { prefetchedUsage30d = value }
                case .usageToday(let value):
                    if let value { prefetchedUsageToday = value }
                case .quotas(let value):
                    if let value { prefetchedQuotas = value }
                case .groups(let value):
                    if let value { prefetchedGroups = value }
                case .providers(let value):
                    if let value { prefetchedProviders = value }
                case .gatewayDays(let value):
                    if let value { prefetchedGatewayDays = value }
                }
                persistPreview()
            }
        }
    }

    func hydratePreview(id: UUID, name: String, urlString: String, fingerprint: String?) {
        guard activeID == nil, let url = URL(string: urlString),
              let snapshot = swrCache.load(id: id, binding: MagpieSWRCache.binding(url: urlString, fingerprint: fingerprint)) else { return }
        activeID = id; activeName = name; activeURL = url; activeFingerprint = fingerprint
        state = snapshot.state; prefetchedProviders = snapshot.providers
        prefetchedUsage30d = snapshot.usage30d; prefetchedGroups = snapshot.groups
        phase = .loaded
    }

    private func persistPreview() {
        guard let id = activeID, let url = activeURL, let state else { return }
        swrCache.save(id: id, binding: MagpieSWRCache.binding(url: url.absoluteString, fingerprint: activeFingerprint),
                      state: state, providers: prefetchedProviders, usage30d: prefetchedUsage30d, groups: prefetchedGroups)
    }

    func removePreview(id: UUID) { swrCache.remove(id: id) }

    func disconnect() {
        if let activeID { swrCache.remove(id: activeID) }
        activatingID = nil
        lastConnectionSuccess = nil
        activeFingerprint = nil
        activationToken = UUID()
        clearPrefetch()
        activationInFlight = false
        manuallySelectedID = nil
        activeID = nil
        activeName = ""
        activeURL = nil
        client = nil
        state = nil
        phase = .idle
        errorMessage = nil
        lastActiveID = nil
    }
}
