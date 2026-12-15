import SwiftUI

// MARK: - 1. 自定义 Provider 分组管理（POST /api/providers/groups）

struct ProviderGroupsManagerSheet: View {
    @Bindable var viewModel: ProvidersViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var groups: [ProviderGroupDTO] = []
    @State private var newGroupName = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        TextField(String(localized: "新分组名称，例如：国内中转"), text: $newGroupName)
                        Button {
                            let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !name.isEmpty else { return }
                            let id = "grp-\(UUID().uuidString.prefix(8).lowercased())"
                            groups.append(ProviderGroupDTO(id: id, name: name, members: [], folded: false))
                            newGroupName = ""
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                                .foregroundStyle(MagpieTheme.accent)
                        }
                        .buttonStyle(.plain)
                        .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } header: {
                    Text(String(localized: "新建分组"))
                } footer: {
                    Text(String(localized: "自定义分组仅用于组织模型列表展示，不影响路由顺序与调用行为。"))
                }

                if groups.isEmpty {
                    Section {
                        Text(String(localized: "尚未创建自定义分组。"))
                            .font(.subheadline)
                            .foregroundStyle(MagpieTheme.textMuted)
                    }
                } else {
                    ForEach($groups) { $group in
                        Section {
                            TextField(String(localized: "分组名称"), text: $group.name)
                                .font(.subheadline.weight(.semibold))

                            ForEach(viewModel.providers) { p in
                                let isInGroup = group.members.contains(p.id)
                                Button {
                                    toggleMembership(providerID: p.id, groupID: group.id)
                                } label: {
                                    HStack(spacing: 10) {
                                        MagpieIconView(icon: p.icon ?? p.id, name: p.name, size: 22, cornerRadius: 5)
                                        Text(p.name)
                                            .font(.subheadline)
                                            .foregroundStyle(MagpieTheme.textPrimary)
                                        Spacer()
                                        Image(systemName: isInGroup ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(isInGroup ? MagpieTheme.accent : MagpieTheme.textMuted)
                                    }
                                }
                                .buttonStyle(.plain)
                            }

                            Button(role: .destructive) {
                                groups.removeAll { $0.id == group.id }
                            } label: {
                                Label(String(localized: "删除此分组"), systemImage: "trash")
                                    .font(.caption)
                            }
                        } header: {
                            Text("\(group.name) (\(group.members.count))")
                        }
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
            .navigationTitle(String(localized: "自定义分组"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        if isSaving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "保存")).fontWeight(.semibold)
                        }
                    }
                    .disabled(isSaving)
                }
            }
            .onAppear {
                groups = viewModel.providerGroups
            }
        }
    }

    private func toggleMembership(providerID: String, groupID: String) {
        guard let targetIdx = groups.firstIndex(where: { $0.id == groupID }) else { return }
        if groups[targetIdx].members.contains(providerID) {
            groups[targetIdx].members.removeAll { $0 == providerID }
        } else {
            // 上游约定：每个 Provider 最多属于一个分组
            for i in groups.indices {
                groups[i].members.removeAll { $0 == providerID }
            }
            groups[targetIdx].members.append(providerID)
        }
    }

    private func save() {
        guard let client = app.client else { return }
        isSaving = true
        errorMessage = nil
        Task {
            let ok = await viewModel.saveProviderGroups(client: client, groups: groups)
            isSaving = false
            if ok {
                dismiss()
            } else {
                errorMessage = viewModel.errorMessage ?? String(localized: "保存分组失败")
            }
        }
    }
}

// MARK: - 2. API Key 提供商周期预算（日/周/月：POST /api/provider/budget）

struct ProviderBudgetsSheet: View {
    let provider: ProviderDTO
    @Bindable var viewModel: ProvidersViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var dayAmount = ""
    @State private var weekAmount = ""
    @State private var monthAmount = ""
    @State private var useCNY = false
    @State private var workingPeriod: String?
    @State private var errorMessage: String?

    private var currentProvider: ProviderDTO {
        viewModel.providers.first { $0.id == provider.id } ?? provider
    }

    private func existingBudget(_ period: String) -> ProviderBudgetDTO? {
        currentProvider.budgets?.first { $0.period == period }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(String(localized: "输入货币"), selection: $useCNY) {
                        Text("USD ($)").tag(false)
                        Text("CNY (¥)").tag(true)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(String(localized: "预算单位"))
                } footer: {
                    Text(String(localized: "达到预算上限后，网关会自动暂停该提供方直到下个周期重置。留空保存可取消对应预算。"))
                }

                budgetSection(period: "day", title: String(localized: "每日预算"), text: $dayAmount)
                budgetSection(period: "week", title: String(localized: "每周预算"), text: $weekAmount)
                budgetSection(period: "month", title: String(localized: "每月预算"), text: $monthAmount)

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .navigationTitle(String(localized: "花费预算 · \(currentProvider.name)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .onAppear {
                useCNY = app.currency.isCNY
                prefill()
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func budgetSection(period: String, title: String, text: Binding<String>) -> some View {
        let existing = existingBudget(period)
        return Section {
            if let b = existing {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(String(localized: "已花 \(app.currency.formatSummary(b.spent)) / \(app.currency.formatSummary(b.usd))"))
                            .font(.caption.weight(.semibold).monospacedDigit())
                        Spacer()
                        if b.held == true {
                            MagpieStatusChip(text: String(localized: "已达上限"), color: MagpieTheme.red)
                        } else if b.unknown == true {
                            MagpieStatusChip(text: String(localized: "账本不可读"), color: MagpieTheme.amber)
                        }
                    }
                    ProgressView(value: b.progress)
                        .tint(b.held == true ? MagpieTheme.red : MagpieTheme.accent)
                }
            }

            HStack {
                Text(useCNY ? "¥" : "$")
                    .foregroundStyle(MagpieTheme.textMuted)
                TextField(String(localized: "不设上限"), text: text)
                    .keyboardType(.decimalPad)
                Button {
                    savePeriod(period, raw: text.wrappedValue)
                } label: {
                    if workingPeriod == period {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(String(localized: "应用"))
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(workingPeriod != nil)
            }

            if existing != nil {
                Button(role: .destructive) {
                    text.wrappedValue = ""
                    savePeriod(period, raw: "")
                } label: {
                    Text(String(localized: "清除\(title)"))
                        .font(.caption)
                }
                .disabled(workingPeriod != nil)
            }
        } header: {
            Text(title)
        }
    }

    private func prefill() {
        func format(_ b: ProviderBudgetDTO?) -> String {
            guard let b else { return "" }
            if useCNY, let c = b.cny { return String(format: "%.2f", c) }
            return String(format: "%.2f", b.usd)
        }
        dayAmount = format(existingBudget("day"))
        weekAmount = format(existingBudget("week"))
        monthAmount = format(existingBudget("month"))
    }

    private func savePeriod(_ period: String, raw: String) {
        guard let client = app.client else { return }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        workingPeriod = period
        errorMessage = nil
        Task {
            let ok: Bool
            if trimmed.isEmpty {
                ok = await viewModel.setBudget(client: client, providerID: provider.id, period: period, usd: nil, cny: nil)
            } else if let val = Double(trimmed), val > 0 {
                ok = await viewModel.setBudget(
                    client: client,
                    providerID: provider.id,
                    period: period,
                    usd: useCNY ? nil : val,
                    cny: useCNY ? val : nil
                )
            } else {
                errorMessage = String(localized: "请输入大于 0 的金额")
                workingPeriod = nil
                return
            }
            workingPeriod = nil
            if !ok {
                errorMessage = viewModel.errorMessage ?? String(localized: "保存预算失败")
            }
        }
    }
}

// MARK: - 3. 模型高级覆盖（媒体角色 TTS/STT/生图/生视频、推理决策模型、速度档与系统提示词）

struct ProviderModelAdvancedPrefsSheet: View {
    let providerID: String
    let model: ProviderModelDTO
    @Bindable var viewModel: ProvidersViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var mediaKind = ""
    @State private var effortBy = ""
    @State private var speedTier = ""
    @State private var apiKind = ""
    @State private var sameAs = ""
    @State private var systemPrompt = ""
    @State private var reasonless = false
    @State private var fastOffered = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    private static let kindOptions: [(id: String, title: String)] = [
        ("", String(localized: "自动（对话 / 厂商默认）")),
        ("image", String(localized: "生图模型 (Image)")),
        ("video", String(localized: "生视频模型 (Video)")),
        ("speech", String(localized: "语音合成 (Text-to-Speech)")),
        ("transcription", String(localized: "语音转写 (Speech-to-Text)"))
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(String(localized: "模型用途 / 媒体角色"), selection: $mediaKind) {
                        ForEach(Self.kindOptions, id: \.id) { opt in
                            Text(opt.title).tag(opt.id)
                        }
                    }
                } header: {
                    Text(model.id)
                } footer: {
                    Text(String(localized: "将模型标记为语音合成或语音转写后，可在「设置 › 辅助模型」中将其选为全局 TTS / STT 模型。"))
                }

                Section {
                    TextField(String(localized: "推理强度决策模型（留空=跟随 Agent）"), text: $effortBy)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Picker(String(localized: "默认速度档位"), selection: $speedTier) {
                        Text(String(localized: "标准")).tag("")
                        Text("Priority (Fast)").tag("priority")
                        Text("UltraFast").tag("ultrafast")
                    }

                    Toggle(String(localized: "标记为支持 Fast 档位"), isOn: $fastOffered)
                    Toggle(String(localized: "不发送推理参数 (Reasonless)"), isOn: $reasonless)
                } header: {
                    Text(String(localized: "推理与速度"))
                } footer: {
                    Text(String(localized: "填入决策模型引用（如 provider/model）后，网关会在每轮请求前自动判定推理档位。"))
                }

                Section {
                    Picker(String(localized: "接口协议覆盖"), selection: $apiKind) {
                        Text(String(localized: "跟随 Provider 默认")).tag("")
                        Text("Chat Completions").tag("chat")
                        Text("Responses").tag("responses")
                        Text("Anthropic Messages").tag("anthropic")
                        Text("Gemini").tag("gemini")
                    }

                    TextField(String(localized: "同款模型别名（用于合并自动组）"), text: $sameAs)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    TextField(String(localized: "附加系统提示词（留空=不附加）"), text: $systemPrompt, axis: .vertical)
                        .lineLimit(2...5)
                } header: {
                    Text(String(localized: "协议与提示词覆盖"))
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .navigationTitle(String(localized: "模型角色与高级覆盖"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        if isSaving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "保存")).fontWeight(.semibold)
                        }
                    }
                    .disabled(isSaving)
                }
            }
            .onAppear {
                mediaKind = model.kind ?? ""
                effortBy = model.effortBy ?? ""
                speedTier = model.tier ?? ""
                apiKind = model.api ?? ""
                sameAs = model.same ?? ""
                systemPrompt = model.system ?? ""
                reasonless = model.reasonless ?? false
                fastOffered = model.fastOffered ?? false
            }
        }
    }

    private func save() {
        guard let client = app.client else { return }
        isSaving = true
        errorMessage = nil
        let pref = ProviderModelPrefDTO(
            reasonless: reasonless,
            api: apiKind,
            same: sameAs.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: mediaKind,
            system: systemPrompt,
            tier: speedTier,
            fastOffered: fastOffered,
            effortBy: effortBy.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        Task {
            let ok = await viewModel.saveModelPref(client: client, providerID: providerID, modelID: model.id, pref: pref)
            isSaving = false
            if ok {
                dismiss()
            } else {
                errorMessage = viewModel.errorMessage ?? String(localized: "保存失败")
            }
        }
    }
}

// MARK: - 4. 专项登录与账号导入导出（OpenCode / StepFun / Qianfan / Sub2API / CLIProxyAPI）

struct ProviderExtraAuthSheet: View {
    let provider: ProviderDTO
    @Bindable var viewModel: ProvidersViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var opencodeURL: String?
    @State private var opencodeCode: String?
    @State private var opencodeStatus: String?
    @State private var sessionPaste = ""
    @State private var importText = ""
    @State private var exportFormat = "sub2api"
    @State private var noticeMessage: String?
    @State private var errorMessage: String?
    @State private var working = false

    private var presetOrID: String { (provider.preset ?? provider.id).lowercased() }

    var body: some View {
        NavigationStack {
            Form {
                if presetOrID.contains("opencode") || provider.opencodeAccount != nil {
                    Section(String(localized: "OpenCode 账号登录")) {
                        Button {
                            startOpenCode()
                        } label: {
                            Label(String(localized: "发起 OpenCode 设备登录"), systemImage: "person.badge.key")
                        }
                        .disabled(working)

                        if let url = opencodeURL, let code = opencodeCode {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(String(localized: "设备码：\(code)"))
                                    .font(.headline.monospaced())
                                if let destination = URL(string: url) {
                                    Link(url, destination: destination)
                                        .font(.caption)
                                } else {
                                    Text(url)
                                        .font(.caption)
                                }
                                if let status = opencodeStatus {
                                    Text(status)
                                        .font(.caption2)
                                        .foregroundStyle(MagpieTheme.textSecondary)
                                }
                            }
                        }

                        if provider.opencodeAccount != nil {
                            Button(role: .destructive) {
                                guard let client = app.client else { return }
                                Task {
                                    working = true
                                    _ = await viewModel.signOutOpenCode(client: client)
                                    working = false
                                }
                            } label: {
                                Label(String(localized: "退出 OpenCode 账号"), systemImage: "rectangle.portrait.and.arrow.right")
                            }
                        }
                    }
                }

                if presetOrID.contains("stepfun") || presetOrID.contains("qianfan") {
                    let vendor = presetOrID.contains("stepfun") ? "stepfun" : "qianfan"
                    Section {
                        TextField(String(localized: "粘贴浏览器 Cookie / 会话凭证…"), text: $sessionPaste, axis: .vertical)
                            .lineLimit(3...6)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            guard let client = app.client else { return }
                            working = true
                            Task {
                                let ok = await viewModel.saveVendorSession(
                                    client: client,
                                    vendor: vendor,
                                    providerID: provider.id,
                                    text: sessionPaste
                                )
                                working = false
                                if ok {
                                    noticeMessage = String(localized: "会话凭证已保存")
                                    sessionPaste = ""
                                } else {
                                    errorMessage = viewModel.errorMessage
                                }
                            }
                        } label: {
                            Text(String(localized: "保存会话凭证"))
                        }
                        .disabled(working || sessionPaste.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button(role: .destructive) {
                            guard let client = app.client else { return }
                            Task {
                                working = true
                                _ = await viewModel.signOutVendorSession(client: client, vendor: vendor, providerID: provider.id)
                                working = false
                                noticeMessage = String(localized: "已清除会话凭证")
                            }
                        } label: {
                            Text(String(localized: "退出当前会话"))
                        }
                    } header: {
                        Text(String(localized: "厂商套餐会话登录"))
                    }
                }

                if provider.isSubscription {
                    let agentID = provider.accountAgent ?? provider.id
                    Section {
                        Picker(String(localized: "导出格式"), selection: $exportFormat) {
                            Text("Sub2API JSON").tag("sub2api")
                            Text("CLIProxyAPI 文件夹").tag("cliproxyapi")
                        }
                        Button {
                            guard let client = app.client else { return }
                            working = true
                            Task {
                                noticeMessage = await viewModel.exportSignIns(client: client, agent: agentID, format: exportFormat)
                                errorMessage = noticeMessage == nil ? viewModel.errorMessage : nil
                                working = false
                            }
                        } label: {
                            Label(String(localized: "导出登录账号到服务器 Downloads"), systemImage: "square.and.arrow.up")
                        }
                        .disabled(working)
                    } header: {
                        Text(String(localized: "导出订阅账号"))
                    }

                    Section {
                        TextField(String(localized: "粘贴 auth.json / .credentials.json 内容…"), text: $importText, axis: .vertical)
                            .lineLimit(3...6)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            guard let client = app.client else { return }
                            working = true
                            Task {
                                if let list = await viewModel.importSignIns(client: client, agent: agentID, files: [importText]) {
                                    noticeMessage = String(localized: "已处理 \(list.count) 个账号")
                                    importText = ""
                                } else {
                                    errorMessage = viewModel.errorMessage
                                }
                                working = false
                            }
                        } label: {
                            Label(String(localized: "导入登录凭证"), systemImage: "square.and.arrow.down")
                        }
                        .disabled(working || importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } header: {
                        Text(String(localized: "导入订阅账号"))
                    }
                }

                if let noticeMessage {
                    Section {
                        Label(noticeMessage, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.green)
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
            .navigationTitle(String(localized: "账号与会话管理"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func startOpenCode() {
        guard let client = app.client else { return }
        working = true
        errorMessage = nil
        Task {
            if let started = await viewModel.startOpenCodeSignIn(client: client) {
                opencodeURL = started.url
                opencodeCode = started.code
                opencodeStatus = String(localized: "请在浏览器中打开链接并输入设备码…")
                working = false
                for _ in 0..<60 {
                    try? await Task.sleep(for: .seconds(2))
                    if let st = await viewModel.pollOpenCodeSignIn(client: client) {
                        if st.state == "done" {
                            opencodeStatus = String(localized: "登录成功")
                            await viewModel.load(client: client)
                            break
                        } else if st.state == "error" || st.state == "canceled" {
                            opencodeStatus = st.error ?? st.state
                            break
                        }
                    }
                }
            } else {
                errorMessage = viewModel.errorMessage
                working = false
            }
        }
    }
}

// MARK: - 5. 从其他应用导入提供商（CC Switch / Alma / OpenCode：GET/POST /api/importapps）

struct ProviderImportAppsSheet: View {
    @Bindable var viewModel: ProvidersViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var sources: [ImportAppSourceDTO] = []
    @State private var selectedKeys: Set<String> = []
    @State private var isLoading = true
    @State private var isImporting = false
    @State private var resultNotice: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    ProgressView(String(localized: "正在扫描本机其他应用配置…"))
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                } else if sources.isEmpty {
                    Text(String(localized: "未在服务端机器上发现可导入的其他应用（如 CC Switch / Alma / OpenCode）配置。"))
                        .font(.subheadline)
                        .foregroundStyle(MagpieTheme.textMuted)
                } else {
                    ForEach(sources) { src in
                        Section {
                            ForEach(src.items) { item in
                                let key = "\(src.id)|\(item.ref)"
                                let picked = selectedKeys.contains(key)
                                Button {
                                    if picked { selectedKeys.remove(key) } else { selectedKeys.insert(key) }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(picked ? MagpieTheme.accent : MagpieTheme.textMuted)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.provider?.displayName ?? item.ref)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(MagpieTheme.textPrimary)
                                            if let status = item.status, !status.isEmpty {
                                                Text(status)
                                                    .font(.caption2)
                                                    .foregroundStyle(MagpieTheme.textMuted)
                                            }
                                        }
                                        Spacer()
                                        if let keyMask = item.provider?.key, !keyMask.isEmpty {
                                            Text(keyMask)
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(MagpieTheme.textMuted)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .disabled(!item.isSelectable)
                            }
                        } header: {
                            Text(src.name)
                        }
                    }
                }

                if let resultNotice {
                    Section {
                        Label(resultNotice, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.green)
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
            .navigationTitle(String(localized: "从其他应用导入"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "关闭")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        importSelected()
                    } label: {
                        if isImporting {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "导入 (\(selectedKeys.count))"))
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(isImporting || selectedKeys.isEmpty)
                }
            }
            .task {
                if let client = app.client {
                    sources = await viewModel.loadImportApps(client: client)
                    for s in sources {
                        for it in s.items where it.isSelectable && (it.off ?? "").isEmpty {
                            selectedKeys.insert("\(s.id)|\(it.ref)")
                        }
                    }
                }
                isLoading = false
            }
        }
    }

    private func importSelected() {
        guard let client = app.client else { return }
        let picks: [(source: String, ref: String)] = selectedKeys.compactMap { k in
            let parts = k.split(separator: "|", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            return (String(parts[0]), String(parts[1]))
        }
        isImporting = true
        errorMessage = nil
        Task {
            if let added = await viewModel.importFromApps(client: client, picks: picks) {
                resultNotice = String(localized: "已成功导入 \(added.count) 个提供商")
                selectedKeys.removeAll()
            } else {
                errorMessage = viewModel.errorMessage ?? String(localized: "导入失败")
            }
            isImporting = false
        }
    }
}
