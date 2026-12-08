import Foundation
import Observation
import SwiftUI

// MARK: - 插件分类与排序（对齐官方 plugins.js / plugins.css）

enum PluginKindFilter: String, CaseIterable, Identifiable, Hashable {
    case all
    case provider
    case middleware
    case agent
    case tools
    case page

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return String(localized: "全部")
        case .provider: return String(localized: "提供方")
        case .middleware: return String(localized: "中间件")
        case .agent: return String(localized: "智能体")
        case .tools: return String(localized: "工具")
        case .page: return String(localized: "页面")
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .provider: return "powerplug"
        case .middleware: return "slider.horizontal.below.square.and.square.filled"
        case .agent: return "terminal"
        case .tools: return "wrench.and.screwdriver"
        case .page: return "rectangle.on.rectangle"
        }
    }

    /// 克制的语义着色（对齐原版 plugins.css .pm-chip.kind.*，避免刺眼实心色块）。
    var semanticTint: Color {
        switch self {
        case .all: return MagpieTheme.textSecondary
        case .provider: return MagpieTheme.accent
        case .middleware: return MagpieTheme.cyan
        case .agent: return MagpieTheme.amber
        case .tools: return MagpieTheme.purple
        case .page: return MagpieTheme.textSecondary
        }
    }

    static func of(_ listing: PluginListingDTO) -> PluginKindFilter {
        switch listing.kind?.lowercased() {
        case "middleware", "hooks": return .middleware
        case "agent": return .agent
        case "tools": return .tools
        case "page": return .page
        default: return .provider
        }
    }

    static func of(_ entry: PluginEntryDTO) -> PluginKindFilter {
        if entry.isMiddleware == true { return .middleware }
        if entry.isAgent == true { return .agent }
        if entry.isPage == true { return .page }
        if let tools = entry.tools, !tools.isEmpty, (entry.providers ?? []).isEmpty { return .tools }
        return .provider
    }
}

enum PluginSortOrder: String, CaseIterable, Identifiable, Hashable {
    case popular
    case weekly
    case likes
    case name

    var id: String { rawValue }

    var title: String {
        switch self {
        case .popular: return String(localized: "综合热度")
        case .weekly: return String(localized: "每周下载")
        case .likes: return String(localized: "点赞最多")
        case .name: return String(localized: "名称 A-Z")
        }
    }
}

struct PluginWeeklyPicks: Sendable {
    let featured: PluginListingDTO
    let topUsed: [PluginListingDTO]
    let topLiked: [PluginListingDTO]
    let usesNpmDownloads: Bool
}

enum PluginFormat {
    static func compactCount(_ value: Int) -> String {
        if value >= 1_000_000 {
            let m = Double(value) / 1_000_000.0
            return String(format: value >= 10_000_000 ? "%.0fM" : "%.1fM", m)
        }
        if value >= 1_000 {
            let k = Double(value) / 1_000.0
            return String(format: value >= 10_000 ? "%.0fK" : "%.1fK", k)
        }
        return "\(max(0, value))"
    }

    static func isGitSpec(_ spec: String) -> Bool {
        let lower = spec.lowercased()
        if lower.hasPrefix("github:") || lower.hasPrefix("gitlab:") || lower.hasPrefix("bitbucket:")
            || lower.hasPrefix("git+") || lower.hasPrefix("git://") {
            return true
        }
        guard let url = URLComponents(string: spec),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              ["github.com", "gitlab.com"].contains(host),
              url.user == nil, url.password == nil, url.port == nil,
              url.path.hasPrefix("/") else { return false }
        return true
    }

    static func isLocalPath(_ spec: String) -> Bool {
        spec.hasPrefix("/") || spec.hasPrefix("./") || spec.hasPrefix("../") || spec.hasPrefix("file://")
    }
}

@Observable
@MainActor
final class PluginsViewModel {
    var plugins: [PluginEntryDTO] = []
    var leftovers: [PluginLeftoverDTO] = []
    var listings: [PluginListingDTO] = []
    var searchHits: [PluginSearchHitDTO] = []
    var updates: PluginUpdatesDTO?
    var changesByPackage: [String: [PluginChangeDTO]] = [:]
    var builtins: [BuiltinPluginDTO] = []
    var pluginPages: [PluginPageDTO] = []
    var pluginPanels: [PluginPanelDTO] = []
    var pluginCounts: [String: PluginStatCountDTO] = [:]
    var likedPlugins: Set<String> = []
    var hasBun = false
    var bunVersion: String?
    var isMirrorOn = false
    var registry: PluginRegistryDTO?
    var isLoading = false
    var isOperating = false
    var installingSpec: String?
    var errorMessage: String?
    var lastAction: String?

    // MARK: - 已安装
    func load(client: MagpieAPIClient) async {
        isLoading = true
        errorMessage = nil
        do {
            let state = try await client.send(.get("/api/plugins"), as: PluginsResponseDTO.self, timeout: 90)
            apply(state)
            await loadChangesIfNeeded(client: client)
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    func apply(_ state: PluginsResponseDTO) {
        self.plugins = state.plugins
        self.leftovers = state.leftovers ?? []
        self.hasBun = state.bun ?? false
        self.bunVersion = state.bunVersion
        self.isMirrorOn = state.mirror ?? false
        self.registry = state.registry
        if let err = state.error, !err.isEmpty {
            self.errorMessage = err
        }
    }

    // MARK: - 商店
    func loadMarket(client: MagpieAPIClient) async {
        isLoading = true
        errorMessage = nil
        do {
            let market: PluginMarketResponseDTO = try await client.send(
                .get("/api/plugins/market"),
                as: PluginMarketResponseDTO.self,
                timeout: 90
            )
            self.listings = market.listings
            if let state = market.state {
                apply(state)
            }
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    func loadUpdates(client: MagpieAPIClient) async {
        do {
            updates = try await client.send(.get("/api/plugins/updates"), as: PluginUpdatesDTO.self)
        } catch {
            // 更新检查失败不覆盖主列表错误
        }
    }

    func loadChangesIfNeeded(client: MagpieAPIClient) async {
        let names = Array(Set(plugins.filter(\.hasUpdate).compactMap(\.packageName).filter { !$0.isEmpty })).sorted()
        guard !names.isEmpty else { return }
        do {
            let res = try await client.send(
                .get("/api/plugins/changes", query: [URLQueryItem(name: "names", value: names.joined(separator: ","))]),
                as: PluginChangesResponseDTO.self
            )
            changesByPackage = res.changes
        } catch {
            // 变更日志加载失败不影响插件列表
        }
    }

    func search(client: MagpieAPIClient, query: String) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchHits = []
            return
        }
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            let result: PluginSearchResponseDTO = try await client.send(
                .get("/api/plugins/search", query: [URLQueryItem(name: "q", value: q)]),
                as: PluginSearchResponseDTO.self,
                timeout: 30
            )
            searchHits = result.hits
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - 安装 / 更新 / 删除
    func install(client: MagpieAPIClient, spec: String) async -> Bool {
        await mutate(client: client, path: "/api/plugins/add", spec: spec, action: String(localized: "插件已安装"))
    }

    func upgrade(client: MagpieAPIClient, spec: String) async -> Bool {
        await mutate(client: client, path: "/api/plugins/upgrade", spec: spec, action: String(localized: "插件已更新"))
    }

    func updateAll(client: MagpieAPIClient) async -> Bool {
        isOperating = true
        installingSpec = nil
        errorMessage = nil
        defer { isOperating = false }
        do {
            let state: PluginsResponseDTO = try await client.send(
                .post("/api/plugins/update"),
                as: PluginsResponseDTO.self,
                timeout: 300
            )
            apply(state)
            lastAction = String(localized: "全部插件已更新")
            await loadUpdates(client: client)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    private func mutate(client: MagpieAPIClient, path: String, spec: String, action: String) async -> Bool {
        isOperating = true
        installingSpec = spec
        errorMessage = nil
        defer {
            isOperating = false
            installingSpec = nil
        }
        do {
            struct ActionBody: Encodable { var Spec: String }
            let state: PluginsResponseDTO = try await client.send(
                .post(path, body: ActionBody(Spec: spec)),
                as: PluginsResponseDTO.self,
                timeout: 300
            )
            apply(state)
            lastAction = action
            await loadUpdates(client: client)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func toggle(client: MagpieAPIClient, spec: String, turnOn: Bool) async {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct OffBody: Encodable {
                var Spec: String
                var Off: Bool
            }
            let state: PluginsResponseDTO = try await client.send(
                .post("/api/plugins/off", body: OffBody(Spec: spec, Off: !turnOn)),
                as: PluginsResponseDTO.self
            )
            apply(state)
            MagpieHaptics.light()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func remove(client: MagpieAPIClient, spec: String) async {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct RemoveBody: Encodable { var Spec: String }
            let state: PluginsResponseDTO = try await client.send(
                .post("/api/plugins/remove", body: RemoveBody(Spec: spec)),
                as: PluginsResponseDTO.self,
                timeout: 300
            )
            apply(state)
            await loadUpdates(client: client)
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 清理安装失败残留的未注册依赖包（`POST /api/plugins/leftover`）。
    func dropLeftover(client: MagpieAPIClient, spec: String) async {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct LeftoverBody: Encodable { var Spec: String }
            let state: PluginsResponseDTO = try await client.send(
                .post("/api/plugins/leftover", body: LeftoverBody(Spec: spec)),
                as: PluginsResponseDTO.self,
                timeout: 120
            )
            apply(state)
            lastAction = String(localized: "已清理残留依赖包")
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func checkUpdates(client: MagpieAPIClient) async {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            _ = try await client.sendData(Endpoint.post("/api/plugins/check"), timeout: 120)
            await load(client: client)
            await loadUpdates(client: client)
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - 设置
    func setMirror(client: MagpieAPIClient, enable: Bool) async {
        isOperating = true
        defer { isOperating = false }
        do {
            struct MirrorBody: Encodable { var On: Bool }
            _ = try await client.sendData(try Endpoint.post("/api/plugins/mirror", body: MirrorBody(On: enable)))
            isMirrorOn = enable
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func setRegistry(client: MagpieAPIClient, url: String) async {
        isOperating = true
        defer { isOperating = false }
        do {
            struct RegistryBody: Encodable { var URL: String }
            _ = try await client.sendData(try Endpoint.post("/api/plugins/registry", body: RegistryBody(URL: url)))
            let state: PluginsResponseDTO = try await client.send(.get("/api/plugins"), as: PluginsResponseDTO.self)
            registry = state.registry
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 保存 / 清除插件的运行选项（官方 `/api/plugins/options`）。
    func setOptions(client: MagpieAPIClient, spec: String, options: JSONValue?) async {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable {
                let spec: String
                let options: JSONValue?
            }
            let state: PluginsResponseDTO = try await client.send(
                .post("/api/plugins/options", body: Body(spec: spec, options: options)),
                as: PluginsResponseDTO.self
            )
            apply(state)
            lastAction = options == nil ? String(localized: "选项已清除") : String(localized: "选项已保存")
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 指定某 Provider 由这个插件运行（官方 `/api/plugins/prefer`）。
    func prefer(client: MagpieAPIClient, spec: String, provider: String) async {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable {
                let spec: String
                let provider: String
            }
            let state: PluginsResponseDTO = try await client.send(
                .post("/api/plugins/prefer", body: Body(spec: spec, provider: provider)),
                as: PluginsResponseDTO.self
            )
            apply(state)
            lastAction = String(localized: "已切换提供方")
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - 查询
    var installedSpecs: Set<String> {
        Set(plugins.map(\.spec))
    }

    func isInstalled(_ listing: PluginListingDTO) -> Bool {
        isInstalled(packageName: listing.packageName)
    }

    func isInstalled(packageName: String) -> Bool {
        installedSpecs.contains(packageName)
            || plugins.contains { $0.packageName == packageName || $0.spec == packageName }
    }

    var availableUpdates: [PluginEntryDTO] {
        plugins.filter { $0.hasUpdate }
    }

    var pendingWaits: [PluginWaitingDTO] {
        updates?.waiting ?? []
    }

    // MARK: - 内置插件 / 社区统计与点赞 / 插件页面

    func loadBuiltins(client: MagpieAPIClient) async {
        if let res = try? await client.send(.get("/api/plugins/builtin"), as: [BuiltinPluginDTO].self) {
            builtins = res
        }
    }

    func setBuiltin(client: MagpieAPIClient, id: String, on: Bool) async {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { let id: String; let on: Bool }
            builtins = try await client.send(
                try Endpoint.post("/api/plugins/builtin", body: Body(id: id, on: on)),
                as: [BuiltinPluginDTO].self
            )
            MagpieHaptics.success()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func loadCounts(client: MagpieAPIClient) async {
        if let res = try? await client.send(.get("/api/plugins/counts"), as: PluginCountsResponseDTO.self) {
            pluginCounts = res.plugins ?? [:]
            likedPlugins = Set(res.liked ?? [])
        }
    }

    func toggleLike(client: MagpieAPIClient, name: String) async {
        let next = !likedPlugins.contains(name)
        do {
            struct Body: Encodable { let name: String; let on: Bool }
            struct Res: Decodable { let likes: Int?; let liked: [String]? }
            let res = try await client.send(
                try Endpoint.post("/api/plugins/like", body: Body(name: name, on: next)),
                as: Res.self
            )
            if let liked = res.liked {
                likedPlugins = Set(liked)
            } else if next {
                likedPlugins.insert(name)
            } else {
                likedPlugins.remove(name)
            }
            if let likes = res.likes {
                var stat = pluginCounts[name] ?? PluginStatCountDTO()
                stat.likes = likes
                pluginCounts[name] = stat
            }
            MagpieHaptics.light()
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func loadPages(client: MagpieAPIClient) async {
        if let res = try? await client.send(.get("/api/plugin-pages"), as: [PluginPageDTO].self) {
            pluginPages = res
        }
    }

    func loadPanels(client: MagpieAPIClient) async {
        if let res = try? await client.send(.get("/api/plugin-panels"), as: [PluginPanelDTO].self) {
            pluginPanels = res
        }
    }

    /// 折叠或展开桌面侧边栏里的「插件页面」分组（`POST /api/plugin-pages/fold`）。
    func foldPages(client: MagpieAPIClient, app: AppModel, folded: Bool) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { let Folded: Bool }
            let updated: SettingsDTO = try await client.send(
                .post("/api/plugin-pages/fold", body: Body(Folded: folded)),
                as: SettingsDTO.self
            )
            app.syncSettings(updated)
            MagpieHaptics.light()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func arrangePages(client: MagpieAPIClient, order: [String]) async -> Bool {
        isOperating = true
        errorMessage = nil
        defer { isOperating = false }
        do {
            struct Body: Encodable { let Order: [String] }
            _ = try await client.sendData(try Endpoint.post("/api/plugin-pages/arrange", body: Body(Order: order)))
            await loadPages(client: client)
            MagpieHaptics.success()
            return true
        } catch {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    // MARK: - 商店精选、筛选与排序（对齐原版 pluginweek.js / plugins.js）

    var updateCount: Int {
        max(availableUpdates.count, pendingWaits.count)
    }

    func installedEntry(for packageName: String) -> PluginEntryDTO? {
        plugins.first { $0.packageName == packageName || $0.spec == packageName }
    }

    func listing(for entry: PluginEntryDTO) -> PluginListingDTO? {
        let pkg = entry.packageName ?? entry.spec
        return listings.first { $0.packageName == pkg || $0.packageName == entry.spec }
    }

    func usersCount(for packageName: String) -> Int {
        pluginCounts[packageName]?.users ?? 0
    }

    func likesCount(for packageName: String) -> Int {
        pluginCounts[packageName]?.likes ?? 0
    }

    /// 每日轮换「本周精选」：今日插件 + 最常用/周下载榜 + 最受欢迎榜（对齐原版 `pluginweek.js`）。
    func weeklyPicks(referenceDate: Date = Date()) -> PluginWeeklyPicks? {
        guard listings.count >= 2 else { return nil }
        let byHot: (PluginListingDTO, PluginListingDTO) -> Bool = { lhs, rhs in
            let lu = self.usersCount(for: lhs.packageName), ru = self.usersCount(for: rhs.packageName)
            if lu != ru { return lu > ru }
            let lw = lhs.npm?.weekly ?? 0, rw = rhs.npm?.weekly ?? 0
            if lw != rw { return lw > rw }
            let ll = self.likesCount(for: lhs.packageName), rl = self.likesCount(for: rhs.packageName)
            if ll != rl { return ll > rl }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }

        let used = listings.filter { usersCount(for: $0.packageName) > 0 }.sorted(by: byHot)
        let downloaded = used.isEmpty
            ? listings.filter { ($0.npm?.weekly ?? 0) > 0 }.sorted { ($0.npm?.weekly ?? 0) > ($1.npm?.weekly ?? 0) }
            : []
        let liked = listings.filter { likesCount(for: $0.packageName) > 0 }.sorted { lhs, rhs in
            let ll = likesCount(for: lhs.packageName), rl = likesCount(for: rhs.packageName)
            if ll != rl { return ll > rl }
            return byHot(lhs, rhs)
        }

        let eligible = !used.isEmpty ? used : (!downloaded.isEmpty ? downloaded : listings)
        guard !eligible.isEmpty else { return nil }

        let communityUninstalled = eligible.filter { $0.community == true && !isInstalled($0) }
        let pool = Array((communityUninstalled.isEmpty ? eligible : communityUninstalled).prefix(14))
        let dayBucket = max(0, Int(referenceDate.timeIntervalSince1970 / 86_400))
        let featured = pool[dayBucket % pool.count]

        return PluginWeeklyPicks(
            featured: featured,
            topUsed: Array((used.isEmpty ? downloaded : used).prefix(4)),
            topLiked: Array(liked.prefix(4)),
            usesNpmDownloads: used.isEmpty
        )
    }

    func discoverKindCounts(search: String) -> [PluginKindFilter: Int] {
        let base = matchedListings(search: search)
        var counts: [PluginKindFilter: Int] = [.all: base.count]
        for item in base {
            counts[PluginKindFilter.of(item), default: 0] += 1
        }
        return counts
    }

    func installedKindCounts(search: String) -> [PluginKindFilter: Int] {
        let base = matchedInstalled(search: search)
        var counts: [PluginKindFilter: Int] = [.all: base.count]
        for item in base {
            counts[PluginKindFilter.of(item), default: 0] += 1
        }
        return counts
    }

    func filteredListings(search: String, kind: PluginKindFilter, sort: PluginSortOrder) -> [PluginListingDTO] {
        var list = matchedListings(search: search)
        if kind != .all {
            list = list.filter { PluginKindFilter.of($0) == kind }
        }
        switch sort {
        case .popular:
            list.sort { lhs, rhs in
                let lu = usersCount(for: lhs.packageName), ru = usersCount(for: rhs.packageName)
                if lu != ru { return lu > ru }
                let lw = lhs.npm?.weekly ?? 0, rw = rhs.npm?.weekly ?? 0
                if lw != rw { return lw > rw }
                let ll = likesCount(for: lhs.packageName), rl = likesCount(for: rhs.packageName)
                if ll != rl { return ll > rl }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            }
        case .weekly:
            list.sort { lhs, rhs in
                let lw = lhs.npm?.weekly ?? 0, rw = rhs.npm?.weekly ?? 0
                if lw != rw { return lw > rw }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            }
        case .likes:
            list.sort { lhs, rhs in
                let ll = likesCount(for: lhs.packageName), rl = likesCount(for: rhs.packageName)
                if ll != rl { return ll > rl }
                let lu = usersCount(for: lhs.packageName), ru = usersCount(for: rhs.packageName)
                if lu != ru { return lu > ru }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            }
        case .name:
            list.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        }
        return list
    }

    func filteredInstalled(search: String, kind: PluginKindFilter) -> [PluginEntryDTO] {
        var list = matchedInstalled(search: search)
        if kind != .all {
            list = list.filter { PluginKindFilter.of($0) == kind }
        }
        list.sort { lhs, rhs in
            if lhs.hasUpdate != rhs.hasUpdate { return lhs.hasUpdate }
            if lhs.isOff != rhs.isOff { return !lhs.isOff }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
        return list
    }

    private func matchedListings(search: String) -> [PluginListingDTO] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return listings }
        return listings.filter {
            $0.displayName.lowercased().contains(q)
                || $0.packageName.lowercased().contains(q)
                || $0.summaryText.lowercased().contains(q)
                || ($0.npm?.publisher?.lowercased().contains(q) ?? false)
                || ($0.providers ?? []).joined(separator: " ").lowercased().contains(q)
        }
    }

    private func matchedInstalled(search: String) -> [PluginEntryDTO] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return plugins }
        return plugins.filter {
            $0.displayName.lowercased().contains(q)
                || $0.spec.lowercased().contains(q)
                || ($0.packageName?.lowercased().contains(q) ?? false)
                || ($0.providers ?? []).joined(separator: " ").lowercased().contains(q)
        }
    }
}
