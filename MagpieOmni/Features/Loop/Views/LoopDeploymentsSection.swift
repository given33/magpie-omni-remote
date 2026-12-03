import SwiftUI

struct LoopDeploymentsSection: View {
    let store: LoopStore
    var body: some View {
        ForEach(LoopNodeRole.allCases) { role in
            VStack(alignment: .leading, spacing: 8) {
                Label(role.title, systemImage: "server.rack").font(.headline)
                let services = store.snapshot?.deployments[role.node] ?? [:]
                if services.isEmpty { Text("尚无服务发布记录").foregroundStyle(.secondary) }
                ForEach(services.keys.sorted(), id: \.self) { service in
                    if let deployment = services[service] { record(deployment) }
                }
                let trail = store.deploymentTrail.filter { $0.node == role.node }
                if !trail.isEmpty {
                    DisclosureGroup("本次订阅发布轨迹 · \(trail.count)") {
                        ForEach(Array(trail.reversed().enumerated()), id: \.offset) { _, deployment in record(deployment) }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).magpieLiquidCard()
        }
        let affected = (store.snapshot?.prs ?? [:]).filter { $0.value.steps?.contains { $0.status == "rolling-back" } == true }
        if !affected.isEmpty {
            Text("有回滚记录的 PR").font(.headline)
            ForEach(affected.keys.sorted(), id: \.self) { key in
                NavigationLink(key) { LoopPRDetailView(store: store, key: key) }
            }
        }
    }
    private func record(_ item: LoopDeployment) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.service + " · " + item.status).font(.subheadline.bold())
            Text((item.status == "deploying" ? "目标 SHA · " : "激活 SHA · ") + item.revision).font(.caption.monospaced())
            // 回滚不是「冒烟通过」：必须明确告诉用户这一版已经撤下。
            Text(item.status == "healthy" ? "冒烟已通过" : item.status == "rolled-back" ? "已回滚到上一版本" : "等待冒烟结果")
                .font(.caption)
                .foregroundStyle(item.status == "rolled-back" ? MagpieTheme.amber : MagpieTheme.textSecondary)
            Text([item.pr, item.at].compactMap { $0 }.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
        }
    }
}
