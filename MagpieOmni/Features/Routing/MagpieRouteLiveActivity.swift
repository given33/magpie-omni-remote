import ActivityKit
import Foundation

/// 只投影网关实际提供的数据：三步为选择账号、上游响应、请求结束。
/// 网关没有任务子步骤流，不把候选账号数或重试次数伪装成任务完成度。
enum MagpieRouteProjection {
    static func state(
        for route: GatewayRouteDTO,
        masked: Bool,
        previous: MagpieRouteTaskAttributes.ContentState? = nil,
        now: Date = Date()
    ) -> MagpieRouteTaskAttributes.ContentState {
        let chosen = route.order?.first { $0.id == route.actualCandidateID }
        let backup = route.order?.first { $0.id != chosen?.id && $0.aside != true }
        let finished = !route.isPending
        let failed = route.isError || route.canceled == true
        let hasAccount = route.actualCandidateID != nil || route.actualProvider != nil
        let hasResponse = (route.ttft ?? 0) > 0 || (route.out ?? 0) > 0 || route.isSuccess
        let retrying = route.isPending && !hasResponse && (failed || (route.tries?.count ?? 0) > 1 || route.moved != nil)
        let phase: MagpieRouteTaskAttributes.Phase = finished
            ? (failed ? .failed : .completed) : (retrying ? .failover : .running)
        let completed = route.isSuccess ? 3 : (hasResponse ? 2 : (hasAccount ? 1 : 0))
        let detail: String
        switch phase {
        case .completed: detail = String(localized: "请求已完成")
        case .failed: detail = route.canceled == true ? String(localized: "请求已取消") : String(localized: "请求失败")
        case .failover: detail = String(localized: "正在切换备选账号")
        case .running:
            detail = hasResponse ? String(localized: "正在接收响应")
                : (hasAccount ? String(localized: "等待上游响应") : String(localized: "正在选择账号"))
        }
        func accountName(_ account: GatewayWeighedDTO?) -> String? {
            guard let account else { return nil }
            if masked { return String(localized: "已隐藏账号") }
            return String((account.name ?? account.provider ?? account.id).prefix(48))
        }
        let selectedName = accountName(chosen)
            ?? (masked && route.actualProvider != nil ? String(localized: "已隐藏账号") : route.actualProvider)
            ?? String(localized: "等待选择")
        let title = masked ? String(localized: "路由请求") : (route.sessionTitle ?? String(localized: "路由请求"))
        return .init(
            agentName: String((route.agent ?? "magpie").prefix(32)),
            modelName: String((route.model ?? "—").prefix(80)),
            strategyLabel: String((RoutingStagePalette.strategyShort(route.group?.routing ?? chosen?.routing) ?? "—").prefix(24)),
            chosenAccount: String(selectedName.prefix(48)), backupAccount: accountName(backup),
            accentHex: MagpieRouteBrand.hex(for: route.agent ?? "magpie"),
            providerColor: route.actualProvider.map { MagpieRouteBrand.hex(for: $0) },
            isRoutingActive: route.isPending, flightPhase: finished ? 0.94 : (retrying ? 0.6 : (hasResponse ? 0.74 : (hasAccount ? 0.48 : 0.2))),
            taskTitle: String(title.prefix(96)), stepDetail: detail,
            completedSteps: completed, totalSteps: 3,
            startedAt: route.date ?? previous?.startedAt ?? now, phase: phase,
            endedAt: finished ? (previous?.endedAt ?? now) : nil, hasChosenAccount: hasAccount
        )
    }
}

/// 默认关闭，由路由页显式启用。只跟随当前实例的实时请求，不为历史或冷启动空列表创建活动。
@MainActor final class MagpieRouteLiveActivity {
    struct Input: Hashable {
        let enabled: Bool
        let masked: Bool
        let isLive: Bool
        let sourceID: UUID?
        let routes: [GatewayRouteDTO]
    }

    private var revision = 0

    func reconcile(_ input: Input) async {
        revision += 1
        let requestRevision = revision
        let existing = Activity<MagpieRouteTaskAttributes>.activities
        guard input.enabled, input.isLive, let sourceID = input.sourceID else {
            for activity in existing {
                guard !Task.isCancelled, revision == requestRevision else { return }
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled, !Task.isCancelled else { return }
        let current = input.routes.first(where: \.isPending)
        for activity in existing {
            guard !Task.isCancelled, revision == requestRevision else { return }
            guard activity.attributes.sourceID == sourceID,
                  let route = input.routes.first(where: { $0.id == activity.attributes.routeID }) else {
                await activity.end(nil, dismissalPolicy: .immediate)
                continue
            }
            let next = MagpieRouteProjection.state(for: route, masked: input.masked, previous: activity.content.state)
            let content = ActivityContent(state: next, staleDate: Date().addingTimeInterval(120))
            if next.phase.isTerminal {
                await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(60)))
            } else if current?.id != route.id {
                await activity.end(nil, dismissalPolicy: .immediate)
            } else if activity.content.state != next ||
                        (activity.content.staleDate ?? .distantPast).timeIntervalSinceNow < 60 {
                await activity.update(content)
            }
        }
        guard !Task.isCancelled, revision == requestRevision, let current,
              !Activity<MagpieRouteTaskAttributes>.activities.contains(where: {
                  $0.attributes.sourceID == sourceID && $0.attributes.routeID == current.id
              }) else { return }
        let state = MagpieRouteProjection.state(for: current, masked: input.masked)
        // 系统拒绝、超限、后台请求失败均安全返回，不影响路由页和现有 UI 测试。
        _ = try? Activity.request(
            attributes: MagpieRouteTaskAttributes(routeID: current.id, sourceID: sourceID),
            content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(120)), pushType: nil
        )
    }
}
