import SwiftUI
import Charts

// MARK: - 1. 配额历史走势、每日签到触发与 Codex 额度重置 Sheet

struct UsageQuotaHistorySheet: View {
    var viewModel: UsageViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var days = 7
    @State private var history: [JSONValue] = []
    @State private var offCheckins: [QuotaItemDTO] = []
    @State private var isLoading = true
    @State private var notice: String?
    @State private var errorMessage: String?

    private static let checkinVendors: [(id: String, name: String)] = [
        ("workbuddy", "WorkBuddy"),
        ("trae", "Trae CN"),
        ("minimax", "MiniMax Code"),
        ("qoder", "Qoder")
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker(String(localized: "周期"), selection: $days) {
                        Text(String(localized: "近 7 天")).tag(7)
                        Text(String(localized: "近 30 天")).tag(30)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: days) { _, _ in
                        Task { await reload() }
                    }
                }

                Section(String(localized: "一键每日签到")) {
                    ForEach(Self.checkinVendors, id: \.id) { v in
                        Button {
                            triggerCheckin(vendor: v.id, label: v.name)
                        } label: {
                            HStack {
                                Label(String(localized: "\(v.name) 立即签到"), systemImage: "calendar.badge.checkmark")
                                Spacer()
                                if viewModel.isOperating { ProgressView().controlSize(.small) }
                            }
                        }
                        .disabled(viewModel.isOperating)
                    }
                }

                let codexQuotas = viewModel.quotas.filter { $0.provider.lowercased().contains("codex") }
                if !codexQuotas.isEmpty {
                    Section(String(localized: "Codex 额度重置")) {
                        ForEach(codexQuotas) { q in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(q.user ?? q.name)
                                        .font(.subheadline.weight(.medium))
                                    Text(q.provider)
                                        .font(.caption2)
                                        .foregroundStyle(MagpieTheme.textMuted)
                                }
                                Spacer()
                                Button(String(localized: "使用重置额度")) {
                                    guard let client = app.client else { return }
                                    Task {
                                        if let msg = await viewModel.spendCodexReset(
                                            client: client,
                                            provider: q.provider,
                                            user: q.user ?? ""
                                        ) {
                                            notice = msg
                                        } else {
                                            errorMessage = viewModel.errorMessage
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(viewModel.isOperating)
                            }
                        }
                    }
                }

                Section(String(localized: "历史配额曲线（\(history.count)）")) {
                    if isLoading {
                        ProgressView(String(localized: "加载历史曲线…"))
                            .frame(maxWidth: .infinity)
                    } else if history.isEmpty {
                        Text(String(localized: "当前周期暂无历史配额采样点。"))
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.textMuted)
                    } else {
                        ForEach(Array(history.enumerated()), id: \.offset) { _, item in
                            QuotaHistorySeriesRow(raw: item)
                        }
                    }
                }

                if !offCheckins.isEmpty {
                    Section(String(localized: "已停用提供方的签到账号（\(offCheckins.count)）")) {
                        ForEach(offCheckins) { item in
                            HStack {
                                Text(item.name)
                                    .font(.subheadline)
                                Spacer()
                                Text(item.user ?? "")
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }
                        }
                    }
                }

                if let notice {
                    Section {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.green)
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).font(.caption).foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .navigationTitle(String(localized: "配额走势与每日签到"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task { await reload() }
        }
    }

    private func reload() async {
        guard let client = app.client else {
            isLoading = false
            return
        }
        isLoading = true
        async let histTask = viewModel.loadQuotaHistory(client: client, days: days)
        async let offTask = viewModel.loadOffCheckins(client: client)
        history = await histTask
        offCheckins = await offTask
        isLoading = false
    }

    private func triggerCheckin(vendor: String, label: String) {
        guard let client = app.client else { return }
        notice = nil
        errorMessage = nil
        Task {
            if let results = await viewModel.triggerVendorCheckin(client: client, vendor: vendor) {
                if results.isEmpty {
                    notice = String(localized: "\(label)：未发现需要签到的账号")
                } else {
                    let okCount = results.filter { $0.ok == true || $0.already == true }.count
                    notice = String(localized: "\(label)：已完成 \(okCount)/\(results.count) 个账号签到")
                }
            } else {
                errorMessage = viewModel.errorMessage
            }
        }
    }
}

private struct QuotaHistorySeriesRow: View {
    let raw: JSONValue

    private var title: String {
        let p = raw.string("provider") ?? ""
        let u = raw.string("user") ?? ""
        let w = raw.string("window") ?? ""
        return [p, u, w].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var points: [(idx: Int, left: Double)] {
        guard let arr = raw.objectValue?["points"]?.arrayValue else { return [] }
        return arr.enumerated().compactMap { idx, item in
            let used = item.double("used") ?? 0
            guard used.isFinite else { return nil }
            let pct = used <= 1.0 ? (1.0 - used) * 100.0 : max(0, 100.0 - used)
            guard pct.isFinite else { return nil }
            return (idx, max(0, min(100, pct)))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title.isEmpty ? String(localized: "配额序列") : title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                if let last = points.last {
                    Text(String(format: "%.0f%%", last.left))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(MagpieTheme.accent)
                }
            }
            if points.count >= 2 {
                Chart(points, id: \.idx) { pt in
                    LineMark(
                        x: .value("Index", pt.idx),
                        y: .value("Left", pt.left)
                    )
                    .foregroundStyle(MagpieTheme.accent)
                    .interpolationMethod(.catmullRom)
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: 0...100)
                .frame(height: 54)
            } else {
                Text(String(localized: "采样点不足 (\(points.count))"))
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textMuted)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 2. MCP 工具调用统计 Sheet（GET /api/usage/mcp）

struct UsageMCPActivitySheet: View {
    var viewModel: UsageViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var period = "7d"
    @State private var data: JSONValue?
    @State private var isLoading = true

    private var servers: [(name: String, calls: Int, tools: [(name: String, calls: Int)])] {
        guard let arr = data?.objectValue?["servers"]?.arrayValue else { return [] }
        return arr.compactMap { obj in
            guard let name = obj.string("name") ?? obj.string("server") else { return nil }
            let calls = obj.int("calls") ?? 0
            let toolsArr = obj.objectValue?["tools"]?.arrayValue ?? []
            let tools = toolsArr.compactMap { t -> (String, Int)? in
                guard let tn = t.string("name") ?? t.string("tool") else { return nil }
                return (tn, t.int("calls") ?? 0)
            }
            return (name, calls, tools)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker(String(localized: "统计范围"), selection: $period) {
                        Text("24h").tag("24h")
                        Text(String(localized: "7 天")).tag("7d")
                        Text(String(localized: "30 天")).tag("30d")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: period) { _, _ in
                        Task { await reload() }
                    }
                }

                if isLoading {
                    ProgressView(String(localized: "加载 MCP 调用统计…"))
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                } else if servers.isEmpty {
                    Text(String(localized: "该周期内未记录到 MCP 工具调用。"))
                        .font(.subheadline)
                        .foregroundStyle(MagpieTheme.textMuted)
                } else {
                    ForEach(servers, id: \.name) { srv in
                        Section {
                            ForEach(srv.tools, id: \.name) { tool in
                                HStack {
                                    Text(tool.name)
                                        .font(.system(size: 12.5, design: .monospaced))
                                    Spacer()
                                    Text("\(tool.calls)")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(MagpieTheme.accent)
                                }
                            }
                        } header: {
                            HStack {
                                Text(srv.name)
                                Spacer()
                                Text(String(localized: "\(srv.calls) 次调用"))
                            }
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "MCP 工具用量"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task { await reload() }
        }
    }

    private func reload() async {
        guard let client = app.client else {
            isLoading = false
            return
        }
        isLoading = true
        data = await viewModel.loadMCPUsage(client: client, period: period)
        isLoading = false
    }
}

// MARK: - 3. 未定价模型快速定价 Sheet（POST /api/model-price）

struct UsageUnpricedQuickPriceSheet: View {
    var viewModel: UsageViewModel
    var initialModel: String = ""
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var modelID = ""
    @State private var inputPrice = ""
    @State private var outputPrice = ""
    @State private var cacheReadPrice = "0"
    @State private var cacheWritePrice = "0"
    @State private var errorMessage: String?

    private var unpricedModels: [String] {
        (viewModel.usage?.models ?? [])
            .filter { ($0.unpriced ?? 0) > 0 }
            .compactMap { $0.model ?? $0.name }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !unpricedModels.isEmpty {
                    Section(String(localized: "当前未定价模型")) {
                        ForEach(unpricedModels, id: \.self) { m in
                            Button {
                                modelID = m
                            } label: {
                                HStack {
                                    Text(m).font(.system(size: 12.5, design: .monospaced))
                                    Spacer()
                                    if modelID == m {
                                        Image(systemName: "checkmark").foregroundStyle(MagpieTheme.accent)
                                    }
                                }
                            }
                        }
                    }
                }

                Section {
                    TextField(String(localized: "模型 ID（如 deepseek-chat）"), text: $modelID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField(String(localized: "输入单价 (USD / 1M tokens)"), text: $inputPrice)
                        .keyboardType(.decimalPad)
                    TextField(String(localized: "输出单价 (USD / 1M tokens)"), text: $outputPrice)
                        .keyboardType(.decimalPad)
                    TextField(String(localized: "缓存读取单价 (USD / 1M tokens)"), text: $cacheReadPrice)
                        .keyboardType(.decimalPad)
                    TextField(String(localized: "缓存写入单价 (USD / 1M tokens)"), text: $cacheWritePrice)
                        .keyboardType(.decimalPad)
                } header: {
                    Text(String(localized: "设置百万 Token 单价（美元）"))
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).font(.caption).foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .navigationTitle(String(localized: "未定价模型快速定价"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "保存")) {
                        save()
                    }
                    .disabled(viewModel.isOperating || modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if !initialModel.isEmpty {
                    modelID = initialModel
                } else if let first = unpricedModels.first {
                    modelID = first
                }
            }
        }
    }

    private func save() {
        guard let client = app.client else { return }
        guard let inp = Double(inputPrice), let out = Double(outputPrice) else {
            errorMessage = String(localized: "请填写有效的输入与输出单价数字")
            return
        }
        let cr = Double(cacheReadPrice) ?? 0
        let cw = Double(cacheWritePrice) ?? 0
        Task {
            let ok = await viewModel.saveQuickModelPrice(
                client: client,
                model: modelID.trimmingCharacters(in: .whitespacesAndNewlines),
                input: inp,
                output: out,
                cacheRead: cr,
                cacheWrite: cw
            )
            if ok {
                dismiss()
            } else {
                errorMessage = viewModel.errorMessage ?? String(localized: "保存定价失败")
            }
        }
    }
}

// MARK: - 4. 已删除提供方用量归并 / 重命名 Sheet（GET /api/usage/deleted/into & POST /api/usage/deleted）

struct UsageDeletedProvidersSheet: View {
    var viewModel: UsageViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var targets: [UsageViewModel.DeletedMergeTargetDTO] = []
    @State private var deletedID = ""
    @State private var mergeIntoID = ""
    @State private var displayName = ""
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "已删除提供方 ID（账本中的原 provider）"), text: $deletedID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker(String(localized: "合并到现有提供方"), selection: $mergeIntoID) {
                        Text(String(localized: "不合并（保留独立）")).tag("")
                        ForEach(targets) { t in
                            Text("\(t.name) (\(t.id))").tag(t.id)
                        }
                    }
                    TextField(String(localized: "自定义显示名（可选）"), text: $displayName)
                } header: {
                    Text(String(localized: "归并历史用量"))
                } footer: {
                    Text(String(localized: "可将已删除提供方的历史用量归入现有提供方统一统计，或为其设置更易读的展示名称。"))
                }

                if let notice {
                    Section {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.green)
                    }
                }
            }
            .navigationTitle(String(localized: "已删除提供方归并"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "应用")) {
                        guard let client = app.client else { return }
                        let id = deletedID.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !id.isEmpty else { return }
                        Task {
                            let ok = await viewModel.updateDeletedProviderUsage(
                                client: client,
                                id: id,
                                into: mergeIntoID.isEmpty ? nil : mergeIntoID,
                                name: displayName.isEmpty ? nil : displayName
                            )
                            if ok {
                                notice = String(localized: "已更新历史用量归属")
                            }
                        }
                    }
                    .disabled(viewModel.isOperating || deletedID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task {
                if let client = app.client {
                    targets = await viewModel.loadDeletedMergeTargets(client: client)
                }
            }
        }
    }
}

// MARK: - 5. 请求详情正文按需加载区（GET /api/usage/requests/content）

struct UsageRequestContentSection: View {
    let row: UsageLedgerRowDTO
    var viewModel: UsageViewModel
    @Environment(AppModel.self) private var app

    @State private var content: JSONValue?
    @State private var isLoading = false
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                MagpieSectionLabel(title: String(localized: "会话正文快照"))
                Spacer()
                if !loaded {
                    Button(String(localized: "读取内容")) {
                        loadContent()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isLoading)
                }
            }

            if isLoading {
                ProgressView().controlSize(.small)
            } else if let content {
                if let text = content.string("text") ?? content.string("prompt") ?? content.string("reply"), !text.isEmpty {
                    Text(text)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(String(localized: "该时间段会话文件未记录可展示文本。"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
            } else if loaded {
                Text(String(localized: "无法从对应 Agent 会话文件读取正文（可能已清理或不在宿主机本地）。"))
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .magpieCard()
    }

    private func loadContent() {
        guard let client = app.client,
              let agent = row.agent, !agent.isEmpty,
              let session = row.session, !session.isEmpty,
              let time = row.time, !time.isEmpty else {
            loaded = true
            return
        }
        isLoading = true
        Task {
            content = await viewModel.fetchRequestContent(
                client: client,
                agent: agent,
                session: session,
                from: time,
                to: ""
            )
            isLoading = false
            loaded = true
        }
    }
}
