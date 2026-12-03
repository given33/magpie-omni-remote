import SwiftUI
import UIKit

struct LoopPRDetailView: View {
    @State private var decisions = WindowedHistorySlice()
    @State private var steps = WindowedHistorySlice()
    let store: LoopStore
    let key: String
    var body: some View {
        ScrollViewReader { proxy in
        List {
            if let pr = store.snapshot?.prs[key] {
                Section("候选 PR") {
                    LoopTokenBadge(usage: pr.tokenUsage, budget: pr.tokenBudget)
                    if let tier = pr.difficultyTier, let reason = store.snapshot?.magpieAutoRouting?.switches.last(where: { store.snapshot?.routing[tier.rawValue]?.magpieRouteGroup == $0.groupId }) {
                        field("路由组最近切换", reason.displayReason)
                    }
                    field("项目", pr.project); field("状态", pr.status); field("档位", pr.difficultyTier?.rawValue)
                    field("Base SHA", pr.base); field("Head SHA", pr.head)
                    field("工作树", pr.worktreeStatus); field("冲突预检", pr.conflictPreflight); field("CI", pr.ci)
                }
                Section("更新记忆") {
                    if let memory = pr.memory {
                        field("旧 SHA", memory.oldSha); field("新 SHA", memory.newSha); field("Release", memory.release)
                        field("模块", memory.modules.joined(separator: "、")); lines("提交摘要", memory.commits)
                    } else { Text("暂无更新记忆") }
                }
                Section("Look for Harm") {
                    field("检查", pr.harmCheck?.status); field("检查 SHA", pr.harmCheck?.reviewedHeadSha)
                    if let reason = pr.harmCheck?.reason { Text(reason) }
                    ForEach(Array((pr.harmCheck?.findings ?? []).enumerated()), id: \.offset) { _, item in
                        field(item.rule, [item.path, item.diffLine.map { "diff:\($0)" }].compactMap { $0 }.joined(separator: " · "))
                    }
                }
                Section("编排轨迹") {
                    let rows = pr.orchestrationSteps ?? []
                    HistoryWindowControls(window: $decisions, count: rows.count) { withAnimation { proxy.scrollTo("decisions-end", anchor: .bottom) } }
                    ForEach(decisions.visible(rows)) { step in
                        field(step.taskType + " · " + step.model, [step.at, step.role, step.status, step.reason].compactMap { $0 }.joined(separator: " · "))
                    }
                    Color.clear.frame(height: 1).id("decisions-end")
                }
                Section("模型审查 Findings") {
                    ForEach((store.snapshot?.reviews ?? []).filter { $0.key == key }) { review in
                        VStack(alignment: .leading, spacing: 4) {
                            field(review.data.model ?? review.data.role, [review.data.action, review.data.step, review.data.summary, review.data.reason].compactMap { $0 }.joined(separator: " · "))
                            if let findings = review.data.findings {
                                ForEach(findings.keys.sorted(), id: \.self) { field($0, findings[$0]) }
                            }
                        }
                    }
                }
                Section("审查证据") {
                    if let proof = pr.evidenceSummary {
                        field("reviewedBaseSha", proof.reviewedBaseSha); field("reviewedHeadSha", proof.reviewedHeadSha)
                        field("GitHub commentId", String(proof.commentId))
                        ForEach(Array((proof.routes + [proof.final]).enumerated()), id: \.offset) { _, verdict in
                            field(verdict.model + (verdict.approved ? " · 通过" : " · 拒绝"), verdict.summary ?? verdict.summaries?.joined(separator: "\n"))
                        }
                        lines("已执行", proof.ran); lines("反例", proof.counterexamples); lines("未执行", proof.notRun)
                    } else { Text("当前候选尚无已发布证据") }
                }
                Section("部署、回滚与自愈") {
                    field("尝试", "部署 \(pr.deployAttempts ?? 0) · 修复 \(pr.repairs ?? 0) · 错误 \(pr.errors ?? 0)")
                    if let retry = pr.retryAfter { field("下次重试", Date(timeIntervalSince1970: retry).formatted()) }
                    field("诊断", pr.diagnostic ?? pr.reason)
                    if let sha = pr.mergeSha { field("合并 SHA", sha) }
                    if let sha = pr.repairHead { field("修复 SHA", sha) }
                    if let link = pr.parent { field("原 PR", link) }
                    if let link = pr.replacement { field("后续修复 PR", link) }
                    lines("待回滚节点 / 服务 / SHA", (pr.undo ?? []).map { $0.joined(separator: " · ") })
                    let rows = pr.steps ?? []
                    HistoryWindowControls(window: $steps, count: rows.count) { withAnimation { proxy.scrollTo("steps-end", anchor: .bottom) } }
                    ForEach(steps.visible(rows)) { step in
                        field(step.status, [step.at, step.reason, step.diagnostic, step.replacement, step.head].compactMap { $0 }.joined(separator: " · "))
                    }
                    Color.clear.frame(height: 1).id("steps-end")
                }
            } else { Text("当前节点暂无此 PR") }
        }
        }.listStyle(.insetGrouped).navigationTitle(key).navigationBarTitleDisplayMode(.inline)
            .textSelection(.enabled).modifier(LoopObservation(store: store))
    }
    /// 字段行：SHA 一律等宽并可一键复制，状态走语义胶囊，其余补等宽数字避免读数跳动。
    @ViewBuilder private func field(_ name: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            if name.contains("SHA"), let value, !value.isEmpty {
                HStack(spacing: 8) {
                    Text(value)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = value
                        MagpieHaptics.light()
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("复制 \(name)")
                }
            } else if name == "状态", let value, !value.isEmpty {
                LoopBadge(text: value, tint: Self.statusTint(value))
            } else {
                Text(value ?? "—").font(.callout.monospacedDigit())
            }
        }
    }
    private static func statusTint(_ status: String) -> Color {
        switch status {
        case "merged", "complete", "deployed", "healthy": MagpieTheme.green
        case "budget-paused", "harm-blocked", "circuit-open", "failed", "rolled-back": MagpieTheme.red
        default: MagpieTheme.amber
        }
    }
    @ViewBuilder private func lines(_ name: String, _ items: [String]) -> some View {
        if !items.isEmpty { field(name, items.joined(separator: "\n")) }
    }
}
