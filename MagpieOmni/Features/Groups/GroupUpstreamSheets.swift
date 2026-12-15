import SwiftUI

// MARK: - 路由组节省总览卡片（对齐 upstream group_savings.go + 折叠/周期切换/分账证据）

struct RoutingSavingsSummaryCard: View {
    @Environment(AppModel.self) private var app
    var viewModel: GroupsViewModel
    @AppStorage("magpie_savings_folded") private var folded = false
    @State private var selectedProofGroupID: String?
    @State private var dismissed = false

    private static let periods: [(id: String, title: String)] = [
        ("7d", String(localized: "7 天")),
        ("30d", String(localized: "30 天")),
        ("all", String(localized: "全部"))
    ]

    var body: some View {
        if !dismissed,
           app.state?.settings?.noSavings != true,
           let saved = viewModel.routingSaved,
           saved.calls > 0 {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(MagpieTheme.greenSoft)
                            .frame(width: 36, height: 36)
                        Image(systemName: "sparkles.rectangle.stack.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(MagpieTheme.green)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "路由组累计节省"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MagpieTheme.textMuted)

                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(app.currency.formatSummary(saved.saved))
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundStyle(MagpieTheme.green)
                                .monospacedDigit()

                            if saved.savingsRatio > 0.005 {
                                MagpieStatusChip(
                                    text: String(format: "-%.0f%%", saved.savingsRatio * 100),
                                    color: MagpieTheme.green
                                )
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            folded.toggle()
                        }
                    } label: {
                        Image(systemName: folded ? "chevron.down.circle.fill" : "chevron.up.circle.fill")
                            .font(.title3)
                            .foregroundStyle(MagpieTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(folded ? String(localized: "展开节省明细") : String(localized: "折叠节省明细"))
                }

                if !folded {
                    HStack(spacing: 6) {
                        ForEach(Self.periods, id: \.id) { item in
                            Button {
                                guard let client = app.client else { return }
                                MagpieHaptics.light()
                                Task { await viewModel.loadRoutingSaved(client: client, period: item.id) }
                            } label: {
                                Text(item.title)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule().fill(
                                            viewModel.savingsPeriod == item.id ? MagpieTheme.greenSoft : MagpieTheme.pill
                                        )
                                    )
                                    .foregroundStyle(
                                        viewModel.savingsPeriod == item.id ? MagpieTheme.green : MagpieTheme.textSecondary
                                    )
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer()

                        Text(
                            String(
                                localized: "实付 \(app.currency.formatSummary(saved.cost)) · 基准 \(app.currency.formatSummary(saved.alone))"
                            )
                        )
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                        .lineLimit(1)
                    }

                    if !saved.days.isEmpty {
                        dailySavingsSparkline(saved.days)
                    }

                    if !saved.groups.isEmpty {
                        Divider().background(MagpieTheme.borderSubtle)
                        VStack(spacing: 8) {
                            ForEach(saved.groups.prefix(5)) { item in
                                Button {
                                    selectedProofGroupID = item.id
                                } label: {
                                    HStack(spacing: 8) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.displayName)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(MagpieTheme.textPrimary)
                                                .lineLimit(1)
                                            Text(String(localized: "\(item.calls) 次调用 · 对比 \(item.member)"))
                                                .font(.caption2)
                                                .foregroundStyle(MagpieTheme.textMuted)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 6)
                                        Text(app.currency.formatSummary(item.saved))
                                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.green)
                                        Image(systemName: "chevron.right")
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.textMuted)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack {
                        Text(String(localized: "共统计 \(saved.calls) 次已定价路由调用"))
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.textMuted)
                        Spacer()
                        Button {
                            dismissed = true
                            if let client = app.client {
                                Task { _ = await viewModel.hideSavingsCard(client: client, showCard: false) }
                            }
                        } label: {
                            Text(String(localized: "隐藏卡片"))
                                .font(.caption2)
                                .foregroundStyle(MagpieTheme.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .magpieLiquidCard(padding: 14, cornerRadius: 20)
            .sheet(
                isPresented: Binding(
                    get: { selectedProofGroupID != nil },
                    set: { if !$0 { selectedProofGroupID = nil } }
                )
            ) {
                if let gid = selectedProofGroupID {
                    RoutingSavingsProofSheet(
                        groupID: gid,
                        period: viewModel.savingsPeriod,
                        viewModel: viewModel
                    )
                }
            }
        }
    }

    private func dailySavingsSparkline(_ days: [DaySavedDTO]) -> some View {
        let slice = days.suffix(14).filter { $0.saved.isFinite }
        let maxVal = max(slice.map(\.saved).max() ?? 0, 0.001)
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(slice) { d in
                let ratio = CGFloat(max(0, d.saved) / maxVal)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(d.saved > 0 ? MagpieTheme.green.opacity(0.75) : MagpieTheme.pill)
                    .frame(maxWidth: .infinity)
                    .frame(height: max(3, ratio * 24))
            }
        }
        .frame(height: 26, alignment: .bottom)
    }
}

// MARK: - 路由组节省证据分账 Sheet（GET /api/groups/saved/proof）

struct RoutingSavingsProofSheet: View {
    let groupID: String
    let period: String
    var viewModel: GroupsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var proof: SavedProofDTO?
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    ProgressView(String(localized: "加载节省明细…"))
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                } else if let proof {
                    Section {
                        LabeledContent(String(localized: "累计节省"), value: app.currency.formatSummary(proof.saved))
                        LabeledContent(String(localized: "实际花费"), value: app.currency.formatSummary(proof.cost))
                        LabeledContent(String(localized: "基准花费（全程最贵成员）"), value: app.currency.formatSummary(proof.alone))
                        LabeledContent(String(localized: "基准成员"), value: proof.memberName ?? proof.member)
                        LabeledContent(String(localized: "已定价调用"), value: "\(proof.calls)")
                    } header: {
                        Text(String(localized: "分账总览"))
                    }

                    if !proof.members.isEmpty {
                        Section {
                            ForEach(proof.members) { m in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(m.displayName)
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text(app.currency.formatSummary(m.saved))
                                            .font(.subheadline.weight(.bold).monospacedDigit())
                                            .foregroundStyle(MagpieTheme.green)
                                    }
                                    HStack {
                                        Text(String(localized: "\(m.calls) 次 · 实付 \(app.currency.formatSummary(m.cost))"))
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.textMuted)
                                        Spacer()
                                        Text("In \(UsageDTO.formatTokens(m.inputTokens)) / Out \(UsageDTO.formatTokens(m.outputTokens))")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.textMuted)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        } header: {
                            Text(String(localized: "按实际命中成员"))
                        }
                    }

                    if !proof.recent.isEmpty {
                        Section {
                            ForEach(proof.recent.prefix(15)) { call in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(call.name ?? call.member ?? "—")
                                            .font(.caption.weight(.semibold))
                                        if let agent = call.agent, !agent.isEmpty {
                                            Text(agent)
                                                .font(.caption2)
                                                .foregroundStyle(MagpieTheme.textMuted)
                                        }
                                    }
                                    Spacer()
                                    Text(app.currency.formatSummary(call.saved))
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(MagpieTheme.green)
                                }
                            }
                        } header: {
                            Text(String(localized: "近期调用样例"))
                        }
                    }
                } else {
                    Text(String(localized: "当前周期暂无该路由组的节省记录。"))
                        .font(.subheadline)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
            }
            .navigationTitle(proof?.name ?? groupID)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task {
                if let client = app.client {
                    proof = await viewModel.fetchSavedProof(client: client, groupID: groupID, period: period)
                }
                isLoading = false
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 路由组卡片 14 天 Token 微型柱状图（GET /api/usage/groups）

struct GroupMiniTokenChart: View {
    let series: [Int64]

    private var last7Total: Int64 {
        series.suffix(7).reduce(0) { total, value in total + min(max(0, value), Int64.max - total) }
    }

    var body: some View {
        let maxVal = max(series.max() ?? 0, 1)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(String(localized: "近 7 天"))
                    .font(.system(size: 9))
                    .foregroundStyle(MagpieTheme.textMuted)
                Text(UsageDTO.formatTokens(Int(clamping: last7Total)))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(MagpieTheme.textSecondary)
            }

            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(series.suffix(14).enumerated()), id: \.offset) { idx, value in
                    let height = max(2, CGFloat(Double(value) / Double(maxVal)) * 18)
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(idx >= max(0, series.suffix(14).count - 7) ? MagpieTheme.accent.opacity(0.8) : MagpieTheme.pill)
                        .frame(width: 4, height: height)
                }
            }
            .frame(height: 18, alignment: .bottom)
        }
    }
}

// MARK: - AI 智能创建 / 智能编辑路由组（POST /api/groups/draft + Replay）

struct GroupSmartDraftSheet: View {
    let editing: GroupDTO?
    var viewModel: GroupsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var prompt = ""
    @State private var isDrafting = false
    @State private var stepStatus: String?
    @State private var reply: GroupDraftReplyDTO?
    @State private var replayResult: GroupReplayResultDTO?
    @State private var isReplaying = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    private static let samplePrompts: [String] = [
        String(localized: "优先用免费模型和便宜模型处理简单提问，复杂重构和调试走最强推理模型"),
        String(localized: "多账号按额度优先自动负载均衡，限流自动切到备用模型"),
        String(localized: "图片理解和长上下文走大窗口模型，日常问答走响应最快的节点")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        editing == nil
                            ? String(localized: "描述你想要的路由策略与成员分配…")
                            : String(localized: "描述你想如何修改「\(editing!.name)」…"),
                        text: $prompt,
                        axis: .vertical
                    )
                    .lineLimit(3...6)

                    if editing == nil {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Self.samplePrompts, id: \.self) { sample in
                                    Button {
                                        prompt = sample
                                    } label: {
                                        Text(sample)
                                            .font(.caption2)
                                            .lineLimit(1)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(MagpieTheme.pill, in: Capsule())
                                            .foregroundStyle(MagpieTheme.textSecondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    Button {
                        runDraft()
                    } label: {
                        HStack {
                            Image(systemName: "wand.and.stars")
                            Text(isDrafting ? (stepStatus ?? String(localized: "正在起草路由方案…")) : String(localized: "生成路由草案"))
                            Spacer()
                            if isDrafting { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(isDrafting || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text(editing == nil ? String(localized: "自然语言需求") : String(localized: "智能修改指令"))
                } footer: {
                    if let model = reply?.model, !model.isEmpty {
                        Text(String(localized: "起草模型：\(model)"))
                    } else {
                        Text(String(localized: "将基于你当前已启用的供应商模型生成路由组配置，不会立即保存。"))
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }

                if let drafted = reply?.group {
                    Section {
                        LabeledContent(String(localized: "名称"), value: drafted.name)
                        LabeledContent(String(localized: "标识"), value: drafted.id)
                        LabeledContent(String(localized: "策略"), value: drafted.routingDisplayName)
                        if let note = reply?.note, !note.isEmpty {
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textSecondary)
                        }
                        if let unmet = reply?.unmet, !unmet.isEmpty {
                            ForEach(unmet, id: \.self) { item in
                                Label(item, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(MagpieTheme.amber)
                            }
                        }
                    } header: {
                        Text(String(localized: "草案预览"))
                    }

                    Section {
                        ForEach(drafted.orderedMembers, id: \.self) { member in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(member)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                if let role = reply?.roles?[member], !role.isEmpty {
                                    Text(role)
                                        .font(.caption2)
                                        .foregroundStyle(MagpieTheme.textSecondary)
                                }
                            }
                        }
                    } header: {
                        Text(String(localized: "成员模型（\(drafted.orderedMembers.count)）"))
                    }

                    Section {
                        Button {
                            runReplay(for: drafted)
                        } label: {
                            HStack {
                                Label(String(localized: "在近期请求上试跑（Replay）"), systemImage: "play.circle")
                                Spacer()
                                if isReplaying { ProgressView().controlSize(.small) }
                            }
                        }
                        .disabled(isReplaying)

                        if let replayResult {
                            GroupReplaySummaryBlock(result: replayResult)
                        }
                    } header: {
                        Text(String(localized: "历史回放验证"))
                    }
                }
            }
            .navigationTitle(editing == nil ? String(localized: "AI 智能创建") : String(localized: "AI 智能编辑"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                if let drafted = reply?.group {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            saveDrafted(drafted)
                        } label: {
                            if isSaving {
                                ProgressView().controlSize(.small)
                            } else {
                                Text(editing == nil ? String(localized: "创建") : String(localized: "应用修改"))
                                    .fontWeight(.semibold)
                            }
                        }
                        .disabled(isSaving)
                    }
                }
            }
        }
    }

    private func runDraft() {
        guard let client = app.client else { return }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isDrafting = true
        errorMessage = nil
        replayResult = nil
        let jobID = UUID().uuidString

        let poller = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(700))
                if let step = await viewModel.pollDraftStep(client: client, job: jobID),
                   let model = step.model, !model.isEmpty {
                    stepStatus = (step.tryCount ?? 0) > 1
                        ? String(localized: "正由 \(model) 第 \(step.tryCount!) 次修正草案…")
                        : String(localized: "正由 \(model) 起草方案…")
                }
            }
        }

        Task {
            let res = await viewModel.draftGroup(client: client, prompt: trimmed, editing: editing, job: jobID)
            poller.cancel()
            isDrafting = false
            stepStatus = nil
            if let res {
                reply = res
            } else {
                errorMessage = viewModel.errorMessage ?? String(localized: "起草失败，请确认已启用可用的起草模型。")
            }
        }
    }

    private func runReplay(for drafted: GroupDTO) {
        guard let client = app.client else { return }
        isReplaying = true
        errorMessage = nil
        let req = GroupSaveRequest.saving(draft: drafted.draft, editing: drafted, from: editing?.id)
        Task {
            let res = await viewModel.replayGroup(client: client, request: req, of: editing?.id)
            isReplaying = false
            if let res {
                replayResult = res
            } else {
                errorMessage = viewModel.errorMessage ?? String(localized: "回放失败")
            }
        }
    }

    private func saveDrafted(_ drafted: GroupDTO) {
        guard let client = app.client else { return }
        isSaving = true
        errorMessage = nil
        Task {
            let ok = await viewModel.save(client: client, draft: drafted.draft, editing: drafted, from: editing?.id)
            isSaving = false
            if ok {
                dismiss()
            } else {
                errorMessage = viewModel.errorMessage ?? String(localized: "保存失败")
            }
        }
    }
}

// MARK: - 独立回放试跑 Sheet（POST /api/groups/replay）

struct GroupReplaySheet: View {
    let group: GroupDTO
    var viewModel: GroupsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var result: GroupReplayResultDTO?
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    ProgressView(String(localized: "正在回放近 7 日请求…"))
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                } else if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.red)
                } else if let result {
                    Section {
                        GroupReplaySummaryBlock(result: result)
                    } header: {
                        Text(String(localized: "命中分布（共 \(result.requests) 条请求）"))
                    }

                    if !result.rows.isEmpty {
                        Section {
                            ForEach(result.rows.prefix(40)) { row in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(row.use?.isEmpty == false ? row.use! : (row.named ?? String(localized: "走组默认路由")))
                                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(row.paused == true ? MagpieTheme.red : MagpieTheme.textPrimary)
                                        Spacer()
                                        if let rule = row.rule, rule > 0 {
                                            MagpieStatusChip(text: String(localized: "规则 #\(rule)"), color: MagpieTheme.accent)
                                        }
                                        if let unsure = row.unsure, !unsure.isEmpty {
                                            MagpieStatusChip(text: unsure, color: MagpieTheme.amber)
                                        }
                                    }
                                    HStack(spacing: 8) {
                                        if let agent = row.agent, !agent.isEmpty {
                                            Text(agent)
                                        }
                                        if let tokens = row.tokens, tokens > 0 {
                                            Text("\(UsageDTO.formatTokens(tokens)) tok")
                                        }
                                        if row.images == true {
                                            Text(String(localized: "含图"))
                                        }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.textMuted)
                                }
                                .padding(.vertical, 2)
                            }
                        } header: {
                            Text(String(localized: "近期请求样例"))
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "回放试跑 · \(group.name)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task {
                guard let client = app.client else {
                    isLoading = false
                    return
                }
                let req = GroupSaveRequest.saving(draft: group.draft, editing: group, from: group.id)
                result = await viewModel.replayGroup(client: client, request: req, of: group.id)
                errorMessage = result == nil ? viewModel.errorMessage : nil
                isLoading = false
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct GroupReplaySummaryBlock: View {
    let result: GroupReplayResultDTO

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(result.scope == "group" ? String(localized: "样本：本组近期请求") : String(localized: "样本：全网关近期请求"))
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textMuted)
                Spacer()
                Text(String(localized: "\(result.requests) 条"))
                    .font(.caption.weight(.semibold).monospacedDigit())
            }

            let total = max(result.requests, 1)
            ForEach(result.members) { item in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(item.member)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                        Spacer()
                        Text("\(item.n) (\(Int(Double(item.n) / Double(total) * 100))%)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(MagpieTheme.textSecondary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(MagpieTheme.pill)
                            Capsule()
                                .fill(MagpieTheme.accent)
                                .frame(width: max(4, geo.size.width * CGFloat(Double(item.n) / Double(total))))
                        }
                    }
                    .frame(height: 5)
                }
            }

            if (result.fallback ?? 0) > 0 || (result.unsure ?? 0) > 0 || (result.paused ?? 0) > 0 {
                HStack(spacing: 10) {
                    if let fb = result.fallback, fb > 0 {
                        Text(String(localized: "默认策略：\(fb)"))
                    }
                    if let unsure = result.unsure, unsure > 0 {
                        Text(String(localized: "待运行时判定：\(unsure)"))
                    }
                    if let paused = result.paused, paused > 0 {
                        Text(String(localized: "全部暂停：\(paused)"))
                            .foregroundStyle(MagpieTheme.red)
                    }
                }
                .font(.caption2)
                .foregroundStyle(MagpieTheme.textMuted)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 路由组版本历史与回滚 Sheet（POST /api/groups/history & /api/groups/restore）

struct GroupHistorySheet: View {
    let group: GroupDTO
    var viewModel: GroupsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var versions: [GroupVersionDTO] = []
    @State private var isLoading = true
    @State private var restoringVersion: Int?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    ProgressView(String(localized: "加载版本历史…"))
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                } else if versions.isEmpty {
                    Text(String(localized: "该路由组尚无历史版本快照。"))
                        .font(.subheadline)
                        .foregroundStyle(MagpieTheme.textMuted)
                } else {
                    ForEach(versions.reversed()) { ver in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("v\(ver.v)")
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.accent)
                                MagpieStatusChip(text: ver.kindLabel, color: MagpieTheme.cyan)
                                Spacer()
                                if let at = ver.at, !at.isEmpty {
                                    Text(at.prefix(19).replacingOccurrences(of: "T", with: " "))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(MagpieTheme.textMuted)
                                }
                            }

                            Text(String(localized: "策略：\(ver.group.routingDisplayName) · \(ver.group.orderedMembers.count) 个成员"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textSecondary)

                            if !ver.group.orderedMembers.isEmpty {
                                Text(ver.group.orderedMembers.prefix(4).joined(separator: ", "))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.textMuted)
                                    .lineLimit(2)
                            }

                            HStack {
                                Spacer()
                                Button {
                                    restore(ver.v)
                                } label: {
                                    if restoringVersion == ver.v {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Label(String(localized: "恢复到此版本"), systemImage: "arrow.uturn.backward")
                                            .font(.caption.weight(.semibold))
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(restoringVersion != nil)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .navigationTitle(String(localized: "版本历史 · \(group.name)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task {
                if let client = app.client {
                    versions = await viewModel.loadHistory(client: client, id: group.id)
                }
                isLoading = false
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func restore(_ v: Int) {
        guard let client = app.client else { return }
        restoringVersion = v
        errorMessage = nil
        Task {
            let ok = await viewModel.restoreVersion(client: client, id: group.id, version: v)
            restoringVersion = nil
            if ok {
                dismiss()
            } else {
                errorMessage = viewModel.errorMessage ?? String(localized: "恢复版本失败")
            }
        }
    }
}
