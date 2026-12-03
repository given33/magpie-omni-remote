import ActivityKit
import Foundation

@MainActor enum LoopLiveActivity {
    static func reconcile(_ rows: [String: LoopWorkflow], node: LoopNodeRole) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, !Task.isCancelled else { return }
        let existing = Activity<OmniLoopAttributes>.activities
        let terminal = ["completed", "budget-paused", "blocked"]
        let current = rows.values.filter { !terminal.contains($0.status) }.max { $0.createdAt < $1.createdAt }
        for activity in existing {
            let id = activity.attributes.workflowId
            if let row = rows[id], current?.id == id, activity.attributes.nodeLabel == node.title {
                let content = content(for: row, terminal: false)
                let old = activity.content.state, next = content.state
                if old.phase != next.phase || old.detail != next.detail || old.completedSteps != next.completedSteps ||
                    old.totalSteps != next.totalSteps || old.activeModel != next.activeModel || old.activeTier != next.activeTier {
                    await activity.update(content)
                }
            } else {
                let end = rows[id].map { content(for: $0, terminal: true) }
                await activity.end(end, dismissalPolicy: .immediate)
            }
        }
        guard !Task.isCancelled, let row = current, !existing.contains(where: {
            $0.attributes.workflowId == row.id && $0.attributes.nodeLabel == node.title
        }) else { return }
        let attributes = OmniLoopAttributes(workflowId: row.id, title: row.title, nodeLabel: node.title)
        _ = try? Activity.request(attributes: attributes, content: content(for: row, terminal: false), pushType: nil)
    }
    private static func content(for row: LoopWorkflow, terminal: Bool) -> ActivityContent<OmniLoopAttributes.ContentState> {
        let task = row.subTasks.first { ["running", "retrying", "verifying", "awaiting-dsh"].contains($0.status) }
        let state = OmniLoopAttributes.ContentState(completedSteps: row.subTasks.filter { $0.status == "done" }.count,
            totalSteps: row.subTasks.count, activeTier: task?.difficultyTier.rawValue ?? "orchestration",
            activeModel: task?.assignedModel ?? "gemini-4-neon", phase: row.status, detail: task?.title ?? row.status,
            terminal: terminal, updatedAt: Int64(Date().timeIntervalSince1970 * 1000))
        return ActivityContent(state: state, staleDate: Date().addingTimeInterval(300))
    }
}
