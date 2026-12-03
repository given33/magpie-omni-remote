import SwiftUI

struct LoopWorkflowsSection: View {
    let store: LoopStore
    var body: some View {
        let workflows = (store.snapshot?.workflows ?? [:]).values.sorted { $0.createdAt > $1.createdAt }
        if workflows.isEmpty {
            ContentUnavailableView("暂无编排任务", systemImage: "list.bullet.rectangle")
        }
        ForEach(workflows) { workflow in
            NavigationLink {
                LoopWorkflowDetailView(store: store, id: workflow.id)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(workflow.title).font(.headline)
                    LoopTokenBadge(usage: workflow.tokenUsage, budget: workflow.tokenBudget)
                    Text(workflow.goal).font(.callout).lineLimit(2)
                    let done = workflow.subTasks.filter { $0.status == "done" }.count
                    HStack {
                        LoopBadge(text: "\(done)/\(workflow.subTasks.count) · \(workflow.status)")
                        Text(workflow.kind.title).font(.caption)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).magpieLiquidCard()
            }.buttonStyle(.plain)
        }
    }
}

struct LoopTokenBadge: View {
    let usage: LoopTokenUsage?
    let budget: Int?
    var body: some View {
        if let budget, budget > 0 {
            let used = usage?.totalTokens ?? 0
            LoopBadge(text: "Token \(used) / \(budget)", tint: used >= budget ? MagpieTheme.amber : MagpieTheme.accent)
        }
    }
}

struct LoopWorkflowComposer: View {
    let store: LoopStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var goal = ""
    @State private var kind = LoopWorkflowKind.general_task
    @State private var submitting = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                if store.canSubmitWorkflow {
                    TextField("标题", text: $title)
                    TextField("目标", text: $goal, axis: .vertical).lineLimit(3...8)
                    OmniVoiceInput(draft: $goal)
                    Picker("类型", selection: $kind) {
                        ForEach(LoopWorkflowKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    if let message { Text(message).foregroundStyle(MagpieTheme.amber) }
                    Button(submitting ? "正在提交…" : "提交目标") {
                        submitting = true
                        Task {
                            defer { submitting = false }
                            do { try await store.submitWorkflow(title: title, goal: goal, kind: kind); dismiss() }
                            catch { message = (error as? LoopAPIError)?.localizedDescription ?? "提交失败，请检查节点连接。" }
                        }
                    }.disabled(submitting || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 120 || goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || goal.count > 2000)
                } else {
                    Label("当前节点只读。请在主控节点设置中添加任务提交写凭据。", systemImage: "lock")
                }
            }.navigationTitle("发起新编排任务").toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }.interactiveDismissDisabled(submitting)
        }
    }
}
