import Foundation
import Observation

/// 全局应用状态：当前连接、API 客户端、主数据 state。经 `.environment()` 注入。
@Observable
@MainActor
final class AppModel {
    enum Phase: Sendable {
        case idle, loading, loaded, error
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

    private let defaults: UserDefaults
    private let lastActiveIDKey = "magpie_last_active_connection_id"
    private let lastFXRateKey = "magpie_last_valid_fx_rate"

    typealias ConnectionLoader = @MainActor (UUID, URL, String?) async throws -> (MagpieAPIClient, StateDTO)
    private let loadConnection: ConnectionLoader

    init(defaults: UserDefaults = .standard, loadConnection: ConnectionLoader? = nil) {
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
    private var activationToken = UUID()
    private(set) var manuallySelectedID: UUID?

    @discardableResult
    func activate(id: UUID, name: String, urlString: String, fingerprint: String? = nil, manual: Bool = true) async -> Bool {
        let token = UUID()
        activationToken = token
        activationInFlight = true
        defer { if activationToken == token { activationInFlight = false } }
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
            activeURL = url
            client = candidate
            apply(snapshot)
            lastActiveID = id
            activeID = id
            await hydrateFXFromSettingsIfNeeded(client: candidate)
            guard activationToken == token else { return false }
            MagpieHaptics.success()
            return true
        } catch {
            guard activationToken == token else { return false }
            if client == nil { phase = .error }
            errorMessage = error.localizedDescription
            MagpieHaptics.error()
            return false
        }
    }

    /// 重新拉取 state（下拉刷新 / 写操作后）。
    func refresh() async {
        guard let client else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let loadedState = try await client.send(.get("/api/state"), as: StateDTO.self)
            guard self.client === client else { return }
            apply(loadedState)
            await hydrateFXFromSettingsIfNeeded(client: client)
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
        let byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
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
    private func hydrateFXFromSettingsIfNeeded(client: MagpieAPIClient) async {
        let code = state?.settings?.currency?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard code == "cny",
              positiveRate(state?.fx?.rate) == nil,
              positiveRate(state?.settings?.fx?.rate) == nil
        else { return }
        if let settings = try? await client.send(.get("/api/settings"), as: SettingsDTO.self) {
            guard self.client === client else { return }
            syncSettings(settings)
        }
    }

    func disconnect() {
        activationToken = UUID()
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