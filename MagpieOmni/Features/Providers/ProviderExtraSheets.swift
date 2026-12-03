import SwiftUI

/// 为单个 Key 配置独立的余额查询凭证（`POST /api/keys/balance`）。
struct KeyBalanceAuthSheet: View {
    let keyItem: ProviderDTO.KeyItemDTO
    let onSave: (_ user: String, _ token: String, _ clear: Bool) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var userDraft = ""
    @State private var tokenDraft = ""
    @State private var isWorking = false
    @State private var primed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "用户 ID（例如 New-Api-User）"), text: $userDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(
                        keyItem.balanceAuth?.token == true
                            ? String(localized: "访问令牌（已保存，留空保持）")
                            : String(localized: "访问令牌（Access Token）"),
                        text: $tokenDraft
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                } header: {
                    Text(keyItem.displayName)
                } footer: {
                    Text(String(localized: "覆盖 Provider 默认的余额查询凭证，以便各自读取不同账号的余额；已保存的令牌不会明文回传。"))
                }

                if keyItem.balanceAuth?.token == true || !(keyItem.balanceAuth?.user ?? "").isEmpty {
                    Section {
                        Button(role: .destructive) {
                            submit(clear: true)
                        } label: {
                            Text(String(localized: "清除此 Key 的独立凭证"))
                        }
                        .disabled(isWorking)
                    }
                }
            }
            .navigationTitle(String(localized: "Key 余额认证"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        submit(clear: false)
                    } label: {
                        if isWorking { ProgressView().controlSize(.small) }
                        else { Text(String(localized: "保存")).fontWeight(.semibold) }
                    }
                    .disabled(isWorking)
                }
            }
            .onAppear {
                guard !primed else { return }
                primed = true
                userDraft = keyItem.balanceAuth?.user ?? ""
            }
        }
        .presentationDetents([.medium])
    }

    private func submit(clear: Bool) {
        isWorking = true
        let user = userDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let ok = await onSave(clear ? "" : user, clear ? "" : token, clear)
            isWorking = false
            if ok { dismiss() }
        }
    }
}

/// 按 Agent 固定此 Provider 的默认账号 / Key（`POST /api/provider/agentaccount`）。
struct AgentAccountBindingSheet: View {
    let provider: ProviderDTO
    @Bindable var viewModel: ProvidersViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private var accountChoices: [(id: String, label: String)] {
        if let keys = provider.keyList, !keys.isEmpty {
            return keys.map { ($0.id, $0.displayName) }
        }
        let logins = provider.accountLogins
        return logins.map { ($0, $0) }
    }

    var body: some View {
        NavigationStack {
            List {
                let choices = provider.agentChoices ?? []
                if choices.isEmpty || accountChoices.isEmpty {
                    Text(String(localized: "当前没有可绑定的 Agent 或多账号选项。"))
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textMuted)
                } else {
                    ForEach(choices) { agent in
                        let current = provider.agentAccounts?[agent.id] ?? ""
                        HStack {
                            MagpieIconView(icon: agent.id, name: agent.name, size: 24, cornerRadius: 6)
                            Text(agent.name)
                                .font(.subheadline)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { current },
                                set: { next in
                                    guard let client = app.client else { return }
                                    Task {
                                        await viewModel.setAgentAccount(
                                            client: client,
                                            id: provider.id,
                                            agent: agent.id,
                                            account: next
                                        )
                                    }
                                }
                            )) {
                                Text(String(localized: "跟随默认")).tag("")
                                ForEach(accountChoices, id: \.id) { acc in
                                    Text(acc.label).tag(acc.id)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "按 Agent 固定账号"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 管理可访问此 Provider 的 Gateway Key（`GET/POST /api/provider-keys`）。
struct ProviderGatewayKeysSheet: View {
    let provider: ProviderDTO
    @Bindable var viewModel: ProvidersViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var keys: [ProviderGatewayKeyDTO] = []
    @State private var selected: Set<String> = []
    @State private var initialSelected: Set<String> = []
    @State private var isLoading = true
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    ProgressView(String(localized: "读取网关密钥…"))
                        .frame(maxWidth: .infinity)
                } else if keys.isEmpty {
                    Text(String(localized: "当前没有可分配的 Gateway Key。"))
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textMuted)
                } else {
                    ForEach(keys) { item in
                        let isChecked = selected.contains(item.id)
                        Button {
                            guard item.only != true else { return }
                            if selected.contains(item.id) {
                                selected.remove(item.id)
                            } else {
                                selected.insert(item.id)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: (isChecked || item.only == true) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(
                                        item.only == true
                                            ? MagpieTheme.textMuted
                                            : (isChecked ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.5))
                                    )
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(item.name.isEmpty ? item.id : item.name)
                                            .foregroundStyle(MagpieTheme.textPrimary)
                                        if item.off == true {
                                            MagpieStatusChip(text: String(localized: "已停用"), color: MagpieTheme.amber)
                                        }
                                        if item.only == true {
                                            MagpieStatusChip(text: String(localized: "唯一来源"), color: MagpieTheme.cyan)
                                        }
                                    }
                                    if let via = item.via, !via.isEmpty {
                                        Text(String(localized: "经规则：\(via.joined(separator: ", "))"))
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.textMuted)
                                    } else if !item.reach.isEmpty {
                                        Text(item.reach)
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.textMuted)
                                    }
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(item.only == true)
                    }
                }
            }
            .navigationTitle(String(localized: "网关密钥访问范围"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        if isSaving { ProgressView().controlSize(.small) }
                        else { Text(String(localized: "保存")).fontWeight(.semibold) }
                    }
                    .disabled(isLoading || isSaving)
                }
            }
            .task {
                guard let client = app.client else { return }
                let loaded = await viewModel.loadProviderGatewayKeys(client: client, providerID: provider.id) ?? []
                keys = loaded
                let activeIDs = Set(loaded.filter { $0.reach != "none" }.map(\.id))
                selected = activeIDs
                initialSelected = activeIDs
                isLoading = false
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let client = app.client else { return }
        let add = Array(selected.subtracting(initialSelected)).sorted()
        let remove = Array(initialSelected.subtracting(selected)).filter { id in
            keys.first(where: { $0.id == id })?.only != true
        }.sorted()
        if add.isEmpty && remove.isEmpty {
            dismiss()
            return
        }
        isSaving = true
        Task {
            let ok = await viewModel.updateProviderGatewayKeys(client: client, providerID: provider.id, add: add, remove: remove)
            isSaving = false
            if ok { dismiss() }
        }
    }
}

/// 后台隐藏运行的 Claude Code 桥接进程与实时终端画面（`GET /api/claude/screens`）。
struct ClaudeScreensSheet: View {
    @Bindable var viewModel: ProvidersViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var snapshot: ClaudeRunsDTO?
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let snapshot {
                        HStack(spacing: 10) {
                            MagpieStatusChip(text: String(localized: "运行中 \(snapshot.runs.count)"), color: MagpieTheme.green)
                            if let live = snapshot.live {
                                MagpieStatusChip(text: String(localized: "总进程 \(live)"), color: MagpieTheme.cyan)
                            }
                            if let most = snapshot.most, most > 0 {
                                MagpieStatusChip(text: String(localized: "并发上限 \(most)"), color: MagpieTheme.amber)
                            }
                            Spacer()
                        }

                        if let why = snapshot.mostWhy, !why.isEmpty {
                            Text(why)
                                .font(.caption2)
                                .foregroundStyle(MagpieTheme.textMuted)
                        }

                        if snapshot.runs.isEmpty {
                            Text(String(localized: "当前没有正在后台运行的 Claude Code 桥接进程。"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .magpieCard()
                        } else {
                            ForEach(snapshot.runs) { run in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 8) {
                                        Text("PID \(run.pid)")
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.accent)
                                        MagpieStatusChip(text: run.state, color: run.state == "answering" ? MagpieTheme.green : MagpieTheme.amber)
                                        if let account = run.account, !account.isEmpty {
                                            Text(account)
                                                .font(.caption2)
                                                .foregroundStyle(MagpieTheme.textMuted)
                                        }
                                        Spacer()
                                        if let rss = run.rss, rss > 0 {
                                            Text(ByteCountFormatter.string(fromByteCount: rss, countStyle: .memory))
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(MagpieTheme.textMuted)
                                        }
                                    }

                                    Text(run.model)
                                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(MagpieTheme.textPrimary)

                                    if let screen = run.screen, !screen.isEmpty {
                                        Text(screen.joined(separator: "\n"))
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.textPrimary)
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(10)
                                            .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    } else if let why = run.screenWhy, !why.isEmpty {
                                        Text(why)
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.textMuted)
                                    }
                                }
                                .magpieCard()
                            }
                        }
                    } else if isLoading {
                        ProgressView(String(localized: "读取 Claude 运行画面…"))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else {
                        Text(String(localized: "未能获取 Claude 运行信息。"))
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.textMuted)
                            .frame(maxWidth: .infinity)
                            .magpieCard()
                    }
                }
                .padding(16)
            }
            .magpiePageBackground()
            .navigationTitle(String(localized: "Claude 运行画面"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task { reload() }
        }
    }

    private func reload() {
        guard let client = app.client else { return }
        isLoading = true
        Task {
            snapshot = await viewModel.loadClaudeScreens(client: client)
            isLoading = false
        }
    }
}

/// 单个模型的全局自定义定价面板（`GET/POST /api/model-price`，可在 Provider 与 Usage 页面复用）。
struct ModelPriceSheet: View {
    let modelID: String
    @Bindable var viewModel: ProvidersViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var inputDraft = ""
    @State private var outputDraft = ""
    @State private var cacheReadDraft = ""
    @State private var cacheWriteDraft = ""
    @State private var cacheWrite1hDraft = ""
    @State private var currentData: ModelPriceResponseDTO?
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if let maker = currentData?.maker {
                    Section {
                        LabeledContent(String(localized: "输入")) { Text(formatPrice(maker.input)) }
                        LabeledContent(String(localized: "输出")) { Text(formatPrice(maker.output)) }
                        LabeledContent(String(localized: "缓存读取")) { Text(formatPrice(maker.cacheRead)) }
                        LabeledContent(String(localized: "缓存写入")) { Text(formatPrice(maker.cacheWrite)) }
                    } header: {
                        Text(String(localized: "厂商参考价（USD / 百万 Token）"))
                    }
                }

                Section {
                    priceRow(String(localized: "输入单价"), text: $inputDraft, placeholder: currentData?.maker.map { String($0.input) } ?? "0")
                    priceRow(String(localized: "输出单价"), text: $outputDraft, placeholder: currentData?.maker.map { String($0.output) } ?? "0")
                    priceRow(String(localized: "缓存读取"), text: $cacheReadDraft, placeholder: currentData?.maker.map { String($0.cacheRead) } ?? "0")
                    priceRow(String(localized: "缓存写入"), text: $cacheWriteDraft, placeholder: currentData?.maker.map { String($0.cacheWrite) } ?? "0")
                    priceRow(String(localized: "1h 缓存写入（可选）"), text: $cacheWrite1hDraft, placeholder: String(localized: "留空=自动"))
                } header: {
                    Text(modelID)
                } footer: {
                    Text(String(localized: "单位为美元 / 百万 Token（USD / 1M tokens），应用于任何未单独定价的提供商与会话成本统计。"))
                }

                if currentData?.price != nil {
                    Section {
                        Button(role: .destructive) {
                            save(clear: true)
                        } label: {
                            Text(String(localized: "清除自定义单价，恢复默认"))
                        }
                        .disabled(isSaving)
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
            .navigationTitle(String(localized: "自定义单价"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save(clear: false)
                    } label: {
                        if isSaving { ProgressView().controlSize(.small) }
                        else { Text(String(localized: "保存")).fontWeight(.semibold) }
                    }
                    .disabled(isSaving || isLoading)
                }
            }
            .overlay {
                if isLoading {
                    ProgressView(String(localized: "加载定价…"))
                        .padding(16)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .task { await load() }
        }
    }

    private func priceRow(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(placeholder, text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 130)
        }
    }

    private func formatPrice(_ value: Double) -> String {
        String(format: "$%.4g", value)
    }

    private func load() async {
        guard let client = app.client else { return }
        isLoading = true
        defer { isLoading = false }
        if let res = await viewModel.fetchModelPrice(client: client, model: modelID) {
            currentData = res
            if let p = res.price {
                inputDraft = String(p.input)
                outputDraft = String(p.output)
                cacheReadDraft = String(p.cacheRead)
                cacheWriteDraft = String(p.cacheWrite)
                if let h1 = p.cacheWrite1h, h1 > 0 {
                    cacheWrite1hDraft = String(h1)
                }
            }
        }
    }

    private func save(clear: Bool) {
        guard let client = app.client else { return }
        errorMessage = nil
        var spec: ModelPriceSpecDTO?
        if !clear {
            guard let input = Double(inputDraft.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let output = Double(outputDraft.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                errorMessage = String(localized: "请填写有效的输入与输出数字单价。")
                return
            }
            let cacheRead = Double(cacheReadDraft.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let cacheWrite = Double(cacheWriteDraft.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let cacheWrite1h = Double(cacheWrite1hDraft.trimmingCharacters(in: .whitespacesAndNewlines))
            spec = ModelPriceSpecDTO(
                input: input,
                output: output,
                cacheRead: cacheRead,
                cacheWrite: cacheWrite,
                cacheWrite1h: cacheWrite1h
            )
        }
        isSaving = true
        Task {
            let res = await viewModel.saveModelPrice(client: client, model: modelID, price: spec)
            isSaving = false
            if res != nil {
                dismiss()
            } else {
                errorMessage = viewModel.errorMessage ?? String(localized: "保存定价失败")
            }
        }
    }
}

/// OpenRouter 模型上游供应商选择面板（`GET /api/openrouter/endpoints`）。
struct OpenRouterEndpointsSheet: View {
    let providerID: String
    let modelID: String
    let currentUpstream: String
    @Bindable var viewModel: ProvidersViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var endpoints: [OpenRouterEndpointDTO] = []
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var customSlug = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        pick("")
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(localized: "OpenRouter 自动路由"))
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                Text(String(localized: "不指定固定上游供应商"))
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }
                            Spacer()
                            if currentUpstream.isEmpty {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(MagpieTheme.accent)
                            }
                        }
                    }
                    .disabled(isSaving)
                }

                if isLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(String(localized: "正在查询 OpenRouter 上游端点…"))
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.textMuted)
                    }
                } else if !endpoints.isEmpty {
                    Section(String(localized: "可用上游供应商 (\(endpoints.count))")) {
                        ForEach(endpoints) { ep in
                            Button {
                                pick(ep.slug)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(ep.name)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(MagpieTheme.textPrimary)
                                            if let quant = ep.quant, !quant.isEmpty {
                                                MagpieStatusChip(text: quant, color: MagpieTheme.cyan)
                                            }
                                        }
                                        Text(ep.slug)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.textMuted)
                                        if let inp = ep.input, let out = ep.output, inp > 0 || out > 0 {
                                            Text(String(format: "$%.3g / $%.3g per 1M", inp, out))
                                                .font(.caption2)
                                                .foregroundStyle(MagpieTheme.textSecondary)
                                        }
                                    }
                                    Spacer()
                                    if currentUpstream.caseInsensitiveCompare(ep.slug) == .orderedSame {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(MagpieTheme.accent)
                                    }
                                }
                            }
                            .disabled(isSaving)
                        }
                    }
                }

                Section(String(localized: "手动输入 Slug")) {
                    HStack {
                        TextField(String(localized: "例如 deepinfra/fp4"), text: $customSlug)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(String(localized: "应用")) {
                            pick(customSlug.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                        .disabled(customSlug.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                    }
                }
            }
            .navigationTitle(String(localized: "OpenRouter 上游"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "关闭")) { dismiss() }
                }
            }
            .task {
                guard let client = app.client else { return }
                isLoading = true
                endpoints = await viewModel.fetchOpenRouterEndpoints(client: client, providerID: providerID, model: modelID)
                isLoading = false
            }
        }
    }

    private func pick(_ slug: String) {
        guard let client = app.client else { return }
        isSaving = true
        Task {
            let ok = await viewModel.setModelUpstream(client: client, providerID: providerID, model: modelID, upstreamSlug: slug)
            isSaving = false
            if ok {
                await app.refresh()
                dismiss()
            }
        }
    }
}

/// 全局禁用模型管理面板（`POST /api/settings/disabled-models`）。
struct DisabledModelsSheet: View {
    @Bindable var viewModel: ProvidersViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var models: [String] = []
    @State private var newPattern = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField(String(localized: "模型 ID 或通配符（如 openai/gpt-4*）"), text: $newPattern)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(String(localized: "添加")) {
                            addPattern()
                        }
                        .disabled(newPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                    }
                } footer: {
                    Text(String(localized: "被全局禁用的模型将对所有经 magpie 转发的请求不可用，支持通配符（glob）。"))
                }

                if models.isEmpty {
                    Section {
                        Text(String(localized: "当前没有全局禁用的模型。"))
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.textMuted)
                    }
                } else {
                    Section(String(localized: "已禁用 (\(models.count))")) {
                        ForEach(models, id: \.self) { pat in
                            Text(pat)
                                .font(.system(size: 13, design: .monospaced))
                        }
                        .onDelete(perform: removePatterns)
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
            .navigationTitle(String(localized: "全局禁用模型"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task {
                models = app.state?.settings?.disabledModels ?? []
                if let client = app.client,
                   let st = try? await client.send(.get("/api/settings"), as: SettingsDTO.self) {
                    models = st.disabledModels ?? []
                }
            }
        }
    }

    private func addPattern() {
        let trimmed = newPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !models.contains(trimmed) else { return }
        var next = models
        next.append(trimmed)
        newPattern = ""
        save(next)
    }

    private func removePatterns(at offsets: IndexSet) {
        var next = models
        next.remove(atOffsets: offsets)
        save(next)
    }

    private func save(_ next: [String]) {
        guard let client = app.client else { return }
        isSaving = true
        errorMessage = nil
        Task {
            if let updated = await viewModel.setDisabledModels(client: client, models: next) {
                models = updated.disabledModels ?? next
                await app.refresh()
            } else {
                errorMessage = viewModel.errorMessage ?? String(localized: "保存失败")
            }
            isSaving = false
        }
    }
}
