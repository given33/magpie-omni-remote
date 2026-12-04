import SwiftUI

struct LoopWorkflowsSection: View {
    let store: LoopStore

    var body: some View {
        let workflows = (store.snapshot?.workflows ?? [:]).values.sorted { $0.createdAt > $1.createdAt }
        if workflows.isEmpty {
            ContentUnavailableView {
                Label("暂无编排任务", systemImage: "list.bullet.rectangle")
            } description: {
                Text("主控节点收到目标后，会在这里显示拆分与执行进度。")
            }
        }
        ForEach(workflows) { workflow in
            NavigationLink {
                LoopWorkflowDetailView(store: store, id: workflow.id)
            } label: {
                card(workflow)
            }.buttonStyle(.plain)
        }
        if store.state == .loading || store.state == .retrying {
            ProgressView("读取节点快照").frame(maxWidth: .infinity)
        }
    }

    private func card(_ workflow: LoopWorkflow) -> some View {
        let done = workflow.subTasks.filter { $0.status == "done" }.count
        return VStack(alignment: .leading, spacing: 8) {
            Text(workflow.title)
                .font(.headline)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            LoopTokenBadge(usage: workflow.tokenUsage, budget: workflow.tokenBudget)
            Text(workflow.goal)
                .font(.callout)
                .foregroundStyle(MagpieTheme.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                LoopBadge(text: "\(done)/\(workflow.subTasks.count) · \(workflow.status)").lineLimit(1)
                Text(Self.kindTitle(workflow.kind)).font(.caption).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: MagpieCardMetrics.minimumHit)
        .magpieLiquidCard()
    }

    /// 任务类型标题用字面量本地化，与 LoopWorkflowKind.title 的文案保持一致。
    static func kindTitle(_ kind: LoopWorkflowKind) -> String {
        switch kind {
        case .general_task: return String(localized: "研发任务")
        case .upstream_pr: return String(localized: "上游 PR")
        case .incident_repair: return String(localized: "故障修复")
        case .scheduled_goal: return String(localized: "计划目标")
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
                .lineLimit(1)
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
                    TextField("标题", text: $title).frame(minHeight: MagpieCardMetrics.minimumHit)
                    TextField("目标", text: $goal, axis: .vertical)
                        .lineLimit(3...8)
                        .frame(minHeight: MagpieCardMetrics.minimumHit)
                    OmniVoiceInput(draft: $goal)
                    Picker("类型", selection: $kind) {
                        ForEach(LoopWorkflowKind.allCases, id: \.self) { Text(LoopWorkflowsSection.kindTitle($0)).tag($0) }
                    }
                    if let message { problem(message) }
                    submitButton
                } else {
                    Label("当前节点只读。请在主控节点设置中添加任务提交写凭据。", systemImage: "lock")
                }
            }.navigationTitle("发起新编排任务").toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }.interactiveDismissDisabled(submitting)
        }
    }

    private var submitButton: some View {
        Button {
            submitting = true
            Task {
                defer { submitting = false }
                do { try await store.submitWorkflow(title: title, goal: goal, kind: kind); dismiss() }
                catch { message = (error as? LoopAPIError)?.localizedDescription ?? String(localized: "提交失败，请检查节点连接。") }
            }
        } label: {
            HStack(spacing: 8) {
                if submitting { ProgressView().controlSize(.small) }
                Text(submitting ? String(localized: "正在提交…") : String(localized: "提交目标"))
            }.frame(minHeight: MagpieCardMetrics.minimumHit)
        }
        .disabled(submitting || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 120 || goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || goal.count > 2000)
    }

    /// 提交失败用错误语义红，而不是与提示混用的琥珀色。
    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(MagpieTheme.red)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
    }
}
