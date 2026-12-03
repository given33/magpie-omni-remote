import SwiftUI

struct LoopWorkflowDetailView: View {
    let store: LoopStore
    let id: String

    var body: some View {
        ScrollView {
            if let workflow = store.snapshot?.workflows?[id] {
                VStack(alignment: .leading, spacing: 14) {
                    Text(workflow.title).font(.title2.bold())
                    Text(workflow.goal)
                    if let summary = engineSummary(workflow) {
                        Label(summary, systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    LoopBadge(text: workflow.status)
                    if let summary = workflow.summary { Text(summary).font(.callout) }
                    ForEach(Array(workflow.layers.enumerated()), id: \.offset) { level, tasks in
                        Text("依赖层 \(level + 1)").font(.headline)
                        ForEach(tasks) { task in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    // 只有真正在跑的任务呼吸；完成与待办保持静态点。
                                    if task.status == "running" { MagpiePulseDot(color: MagpieTheme.accent) }
                                    else {
                                        Circle()
                                            .fill(task.status == "done" ? MagpieTheme.green : MagpieTheme.textMuted)
                                            .frame(width: 7, height: 7)
                                    }
                                    Text(task.title).font(.headline)
                                }
                                LoopTokenBadge(usage: task.tokenUsage, budget: task.tokenBudget)
                                if let change = store.snapshot?.magpieAutoRouting?.switches.last(where: { $0.groupId == task.magpieRouteGroup }) {
                                    Text("路由组最近切换 · " + change.displayReason).font(.caption)
                                }
                                Text(task.description).font(.callout)
                                Text("\(task.delegateEngine == "dsh" ? "DSH" : task.assignedHost == "t3code" ? "T3 Code" : task.assignedHost == "dsh" ? "DSH" : "Codex") · \(task.assignedModel)")
                                LoopBadge(text: task.difficultyTier.rawValue + " · " + task.magpieRouteGroup, tint: RoutingStagePalette.color(for: task.assignedHost))
                                Text("\(task.status) · 执行 \(task.attempts) 次").font(.caption)
                                if !task.dependsOn.isEmpty { Text("依赖：" + task.dependsOn.joined(separator: "、")) }
                                Text("验收：" + task.acceptanceCriteria.joined(separator: "；")).font(.callout)
                                if !task.evidence.isEmpty { Text(task.evidence.joined(separator: "\n")).font(.caption).textSelection(.enabled) }
                            }.frame(maxWidth: .infinity, alignment: .leading).magpieLiquidCard()
                        }
                    }
                }.padding(16).magpieReadableContent()
            } else if store.snapshot == nil && (store.state == .loading || store.state == .retrying) {
                // 深链冷启动时快照还没回来：显示加载进度，而不是误报「任务不可用」。
                VStack(spacing: 12) {
                    ProgressView("读取节点快照")
                    Text("正在连接 \(store.selected.title)…").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 64)
            } else if store.active == nil {
                ContentUnavailableView("尚未配置节点", systemImage: "server.rack",
                                       description: Text("先在节点设置里添加 Loop 状态节点，再打开编排详情。"))
            } else {
                ContentUnavailableView("任务不可用", systemImage: "tray")
            }
        }.magpiePageBackground().navigationTitle("编排详情")
    }

    /// 执行引擎与模型一律由子任务推导，不再硬编码任何模型标签。
    private func engineSummary(_ workflow: LoopWorkflow) -> String? {
        guard !workflow.subTasks.isEmpty else { return nil }
        let hosts = Set(workflow.subTasks.map { hostLabel($0.assignedHost) }).sorted()
        let models = Set(workflow.subTasks.map(\.assignedModel)).sorted()
        return hosts.joined(separator: " / ") + " · " + models.joined(separator: " / ")
    }

    private func hostLabel(_ raw: String) -> String {
        ["t3code": "T3 Code", "magpie": "Magpie", "codex": "Codex", "dsh": "DSH"][raw] ?? raw
    }
}
