import SwiftUI

struct LoopDecisionsList: View {
    @State private var window = WindowedHistorySlice()
    let decisions: [LoopDecision]
    let jumpToLatest: () -> Void
    private struct Call: Identifiable {
        let id: String
        let latest: LoopDecision
        let rows: [LoopDecision]
    }
    private var calls: [Call] {
        Dictionary(grouping: decisions, by: \.callId).compactMap { id, rows in
            rows.last.map { Call(id: id, latest: $0, rows: rows) }
        }.sorted { $0.latest.id < $1.latest.id }
    }
    var body: some View {
        if decisions.isEmpty { Text("暂无模型调用").foregroundStyle(.secondary) }
        let rows = calls
        HistoryWindowControls(window: $window, count: rows.count, jump: jumpToLatest)
        ForEach(window.visible(rows).reversed()) { call in
            let latest = call.latest
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    if latest.status == "started" { MagpiePulseDot(color: MagpieTheme.cyan) }
                    else { Circle().fill(Self.statusColor(latest.status)).frame(width: 8, height: 8) }
                    Text(latest.project ?? "全局任务").font(.headline)
                    LoopBadge(text: latest.tier.rawValue)
                }
                if let key = latest.pr { Text(key).font(.caption.monospaced()) }
                Text(latest.model + " · " + latest.reasoningEffort).font(.body.weight(.medium))
                Text([latest.host == latest.executionHost ? host(latest.host) : host(latest.host) + " → " + host(latest.executionHost), latest.taskType, latest.role].joined(separator: " · ")).font(.caption)
                LoopBadge(text: latest.host == "magpie" ? latest.magpieRouteGroup : "直连 · 配置组 " + latest.magpieRouteGroup, tint: MagpieTheme.cyan)
                Text(call.rows.map(\.status).joined(separator: " → ") + (latest.durationMs.map { " · \($0) ms" } ?? ""))
                    .font(.caption.monospacedDigit())
                if let reason = latest.reason { Text(reason).font(.caption) }
                Text(latest.at).font(.caption2).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).magpieLiquidCard()
        }
    }
    private func host(_ raw: String) -> String {
        ["t3code": "T3 Code", "magpie": "Magpie", "codex": "Codex", "dsh": "DSH"][raw] ?? raw
    }
    /// 决策终态三色：通过=绿、拒绝/失败=红、其余待定=琥珀。
    private static func statusColor(_ status: String) -> Color {
        switch status {
        case "approved", "completed", "done": MagpieTheme.green
        case "rejected", "failed", "blocked", "error", "denied": MagpieTheme.red
        default: MagpieTheme.amber
        }
    }
}
