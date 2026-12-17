import SwiftUI
import UIKit

// MARK: - 1. 辅助模型、语音（STT/TTS）与网关行为设置 Sheet

struct SettingsHelperModelsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel: SettingsViewModel

    @State private var contextCapDraft = ""

    private var st: SettingsDTO? {
        viewModel.settings ?? app.state?.settings
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    modelPickerRow(
                        title: String(localized: "语音转写 (Speech-to-Text)"),
                        current: st?.speechToText ?? "",
                        autoLabel: st?.speechToTextAuto,
                        missing: st?.speechToTextMissing,
                        options: st?.speechToTextModels ?? []
                    ) { updateSetting("speechToText", $0) }

                    modelPickerRow(
                        title: String(localized: "语音合成 (Text-to-Speech)"),
                        current: st?.textToSpeech ?? "",
                        autoLabel: st?.textToSpeechAuto,
                        missing: st?.textToSpeechMissing,
                        options: st?.textToSpeechModels ?? []
                    ) { updateSetting("textToSpeech", $0) }

                    modelPickerRow(
                        title: String(localized: "图片识别 (Vision)"),
                        current: st?.visionAutoModel ?? "",
                        autoLabel: nil,
                        missing: st?.visionMissing,
                        options: st?.visionModels ?? []
                    ) { updateSetting("visionAuto", $0) }

                    modelPickerRow(
                        title: String(localized: "生图模型 (Image Gen)"),
                        current: st?.imageGen ?? "",
                        autoLabel: st?.imageGenAuto,
                        missing: st?.imageGenMissing,
                        options: st?.imageGenModels ?? []
                    ) { updateSetting("imageGen", $0) }

                    modelPickerRow(
                        title: String(localized: "生视频模型 (Video Gen)"),
                        current: st?.videoGen ?? "",
                        autoLabel: st?.videoGenAuto,
                        missing: st?.videoGenMissing,
                        options: st?.videoGenModels ?? []
                    ) { updateSetting("videoGen", $0) }

                    modelPickerRow(
                        title: String(localized: "市场简介翻译模型"),
                        current: st?.translate ?? "",
                        autoLabel: st?.translateAuto,
                        missing: st?.translateMissing,
                        options: st?.titleModels ?? []
                    ) { updateSetting("translate", $0) }

                    modelPickerRow(
                        title: String(localized: "路由组 AI 起草模型"),
                        current: st?.groupDraft ?? "",
                        autoLabel: st?.translateAuto,
                        missing: st?.groupDraftMissing,
                        options: st?.titleModels ?? []
                    ) { updateSetting("groupDraft", $0) }
                } header: {
                    Text(String(localized: "多模态与内置辅助模型"))
                } footer: {
                    Text(String(localized: "选择「自动」时由 magpie 按可用列表自动挑选；语音模型可在 Provider 的单模型设置中手动标注。"))
                }

                Section {
                    Toggle(String(localized: "简洁输出模式 (Concise Output)"), isOn: Binding(
                        get: { st?.conciseOutput ?? false },
                        set: { updateSetting("conciseOutput", $0) }
                    ))
                    Toggle(String(localized: "显示路由组节省统计"), isOn: Binding(
                        get: { !(st?.noSavings ?? false) },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.setSavings(client: client, on: on) }
                        }
                    ))
                    Toggle(String(localized: "更新后跳过自动弹出更新说明"), isOn: Binding(
                        get: { st?.noWhatsNew ?? false },
                        set: { updateSetting("noWhatsNew", $0) }
                    ))
                    Toggle(String(localized: "禁用 MCP 服务遥测"), isOn: Binding(
                        get: { st?.mcpTelemetry == false },
                        set: { updateSetting("mcpTelemetry", !$0) }
                    ))
                    Toggle(String(localized: "禁用账号自动发现"), isOn: Binding(
                        get: { st?.noAccountDiscovery ?? false },
                        set: { updateSetting("noAccountDiscovery", $0) }
                    ))
                    Toggle(String(localized: "保留全量上下文（关闭截断）"), isOn: Binding(
                        get: { st?.fullContext ?? false },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.setFullContext(client: client, on: on) }
                        }
                    ))
                } header: {
                    Text(String(localized: "网关与界面偏好"))
                }

                Section {
                    Picker(String(localized: "模型展示命名方式"), selection: Binding(
                        get: { currentNamingMode },
                        set: { mode in
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.setPlainNames(client: client, mode: mode) }
                        }
                    )) {
                        Text(String(localized: "标准（模型名 + 供应商）")).tag("off")
                        Text(String(localized: "简洁名称（无供应商后缀）")).tag("on")
                        Text(String(localized: "仅隐藏内置供应商后缀")).tag("own")
                        Text(String(localized: "直接使用模型 ID")).tag("id")
                        Text(String(localized: "供应商名在前")).tag("first")
                    }

                    HStack {
                        TextField(String(localized: "上下文上限（Token，0=不限）"), text: $contextCapDraft)
                            .keyboardType(.numberPad)
                        Button(String(localized: "应用")) {
                            guard let client = app.client else { return }
                            let cap = Int(contextCapDraft.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                            Task { _ = await viewModel.setContextCap(client: client, cap: cap) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Toggle(String(localized: "上下文上限作用于全部模型"), isOn: Binding(
                        get: { st?.contextCapAll ?? false },
                        set: { all in
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.setContextCapAll(client: client, all: all) }
                        }
                    ))
                } header: {
                    Text(String(localized: "命名与上下文上限"))
                }
            }
            .navigationTitle(String(localized: "多模态与辅助模型"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .onAppear {
                if let cap = st?.contextCap, cap > 0 {
                    contextCapDraft = "\(cap)"
                }
            }
        }
    }

    private var currentNamingMode: String {
        if st?.idNames == true { return "id" }
        if st?.providerFirst == true { return "first" }
        if st?.plainOwnNames == true { return "own" }
        if st?.plainNames == true { return "on" }
        return "off"
    }

    @ViewBuilder
    private func modelPickerRow(
        title: String,
        current: String,
        autoLabel: String?,
        missing: String?,
        options: [ModelRefOptionDTO],
        onPick: @escaping (String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Picker(title, selection: Binding(
                get: { current },
                set: { onPick($0) }
            )) {
                Text(
                    (autoLabel?.isEmpty == false)
                        ? String(localized: "自动 (\(autoLabel!))")
                        : String(localized: "自动")
                ).tag("")
                Text(String(localized: "停用")).tag("off")
                ForEach(options) { opt in
                    Text(opt.providerName.map { "\(opt.displayName) · \($0)" } ?? opt.displayName)
                        .tag(opt.id)
                }
            }
            if let missing, !missing.isEmpty {
                Text(String(localized: "当前已选「\(missing)」暂不可用，将回退至自动选择。"))
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.amber)
            }
        }
    }

    private func updateSetting<V: Encodable & Sendable>(_ key: String, _ value: V) {
        guard let client = app.client else { return }
        Task {
            await viewModel.update(client: client, key: key, value: value)
            if let updated = viewModel.settings {
                app.syncSettings(updated, from: client)
            }
        }
    }
}

// MARK: - 2. 自动备份管理 Sheet（GET/POST /api/autobackup，含 iCloud Drive 一键设置）

struct SettingsAutoBackupSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel: SettingsViewModel

    @State private var state: AutoBackupViewDTO?
    @State private var isLoading = true
    @State private var passphrase = ""
    @State private var statusNotice: String?

    var body: some View {
        NavigationStack {
            Form {
                if isLoading {
                    ProgressView(String(localized: "读取自动备份配置…"))
                        .frame(maxWidth: .infinity)
                } else if let state {
                    Section {
                        Toggle(String(localized: "启用定时自动备份"), isOn: Binding(
                            get: { state.on },
                            set: { on in setAuto(["on": on]) }
                        ))

                        Picker(String(localized: "备份间隔"), selection: Binding(
                            get: { state.hours },
                            set: { h in setAuto(["hours": h]) }
                        )) {
                            Text(String(localized: "每 1 小时")).tag(1)
                            Text(String(localized: "每 6 小时")).tag(6)
                            Text(String(localized: "每天 (24h)")).tag(24)
                            Text(String(localized: "每周 (168h)")).tag(168)
                        }

                        Picker(String(localized: "保留份数"), selection: Binding(
                            get: { state.keep },
                            set: { k in setAuto(["keep": k]) }
                        )) {
                            Text("3").tag(3)
                            Text("7").tag(7)
                            Text("14").tag(14)
                            Text("30").tag(30)
                        }

                        Toggle(String(localized: "包含技能库 (Skills)"), isOn: Binding(
                            get: { state.skills ?? true },
                            set: { v in setAuto(["skills": v]) }
                        ))
                        Toggle(String(localized: "包含 MCP 服务配置"), isOn: Binding(
                            get: { state.mcp ?? true },
                            set: { v in setAuto(["mcp": v]) }
                        ))
                        Toggle(String(localized: "加密包含订阅登录凭证"), isOn: Binding(
                            get: { state.signIns ?? false },
                            set: { v in setAuto(["signIns": v]) }
                        ))

                        if state.signIns == true {
                            HStack {
                                SecureField(
                                    state.passphraseSet == true
                                        ? String(localized: "已设加密口令（留空保持）")
                                        : String(localized: "设置备份加密口令"),
                                    text: $passphrase
                                )
                                Button(String(localized: "保存")) {
                                    guard !passphrase.isEmpty else { return }
                                    setAuto(["passphrase": passphrase])
                                    passphrase = ""
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    } header: {
                        Text(String(localized: "定时策略"))
                    }

                    Section {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(String(localized: "当前目录"))
                                .font(.caption2)
                                .foregroundStyle(MagpieTheme.textMuted)
                            Text(state.dir)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textSecondary)
                        }

                        if state.icloud == true {
                            Button {
                                setAuto(["iCloud": true])
                            } label: {
                                Label(String(localized: "一键切换到 iCloud Drive 备份目录"), systemImage: "icloud.and.arrow.up")
                            }
                        }

                        Button {
                            runAction("now")
                        } label: {
                            Label(String(localized: "立即执行一次备份"), systemImage: "clock.arrow.circlepath")
                        }
                        .disabled(viewModel.isSaving)
                    } header: {
                        Text(String(localized: "存储位置与操作"))
                    }

                    if !state.backups.isEmpty {
                        Section(String(localized: "历史自动备份（\(state.backups.count)）")) {
                            ForEach(state.backups) { file in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(file.name)
                                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                            .lineLimit(1)
                                        if let at = file.at {
                                            Text(at)
                                                .font(.caption2)
                                                .foregroundStyle(MagpieTheme.textMuted)
                                        }
                                    }
                                    Spacer()
                                    Button(String(localized: "恢复")) {
                                        runAction("restore", body: ["name": file.name])
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }

                    if let err = state.error, !err.isEmpty {
                        Section {
                            Text(err).font(.caption).foregroundStyle(MagpieTheme.red)
                        }
                    }
                } else {
                    Button("重试读取自动备份配置") { Task { await reload() } }
                }

                if let statusNotice {
                    Section {
                        Label(statusNotice, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.green)
                    }
                }
                if let err = viewModel.errorMessage {
                    Section {
                        Text(err).font(.caption).foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .navigationTitle(String(localized: "定时自动备份"))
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
            viewModel.errorMessage = String(localized: "请先连接 Magpie 服务器。")
            isLoading = false
            return
        }
        isLoading = true
        viewModel.errorMessage = nil
        state = await viewModel.loadAutoBackup(client: client)
        isLoading = false
    }

    private func setAuto(_ body: [String: Any]) {
        runAction("set", body: body)
    }

    private func runAction(_ action: String, body: [String: Any] = [:]) {
        guard let client = app.client else { return }
        statusNotice = nil
        Task {
            if let updated = await viewModel.postAutoBackup(client: client, action: action, body: body) {
                state = updated
                guard updated.error?.isEmpty != false else { return }
                if action == "now" { statusNotice = String(localized: "已生成最新自动备份") }
                if action == "restore" { statusNotice = String(localized: "已恢复所选备份（恢复前已自动快照当前状态）") }
            }
        }
    }
}

// MARK: - 3. 多后端云端同步 Sheet（WebDAV / S3 / Git / Azure Blob：GET/POST /api/davsync）

struct SettingsCloudSyncSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel: SettingsViewModel

    @State private var status: DavSyncStatusDTO?
    @State private var plan: DavSyncPlanDTO?
    @State private var kind = "webdav"
    @State private var url = ""
    @State private var user = ""
    @State private var password = ""
    @State private var passphrase = ""
    @State private var endpoint = ""
    @State private var region = ""
    @State private var branch = ""
    @State private var container = ""
    @State private var syncKeys = true
    @State private var syncAgents = true
    @State private var syncLibrary = true
    @State private var syncMemory = true
    @State private var syncUsage = false
    @State private var syncSignIns = false
    @State private var autoMinutes = 30
    @State private var followServer = false
    @State private var isLoading = true
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            Form {
                if isLoading {
                    ProgressView(String(localized: "读取云端同步状态…"))
                        .frame(maxWidth: .infinity)
                } else if status == nil {
                    Button("重试读取云端同步状态") { Task { await reload() } }
                } else {
                    Section {
                        Picker(String(localized: "存储后端"), selection: $kind) {
                            Text("WebDAV").tag("webdav")
                            Text("S3 / R2 / OSS").tag("s3")
                            Text("Azure Blob Storage").tag("azure")
                            Text("Git").tag("git")
                        }
                        .pickerStyle(.segmented)

                        TextField(urlPlaceholder, text: $url)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        if kind == "s3" {
                            TextField("Endpoint (https://...)", text: $endpoint)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            TextField("Region (us-east-1 / auto)", text: $region)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else if kind == "azure" {
                            TextField(String(localized: "Container 名称"), text: $container)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else if kind == "git" {
                            TextField(String(localized: "分支（默认 main）"), text: $branch)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }

                        TextField(
                            kind == "s3" ? "Access Key ID" : (kind == "azure" ? String(localized: "存储账号名") : String(localized: "用户名 / Token")),
                            text: $user
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                        SecureField(
                            status?.passwordSet == true
                                ? String(localized: "已保存密钥/密码（留空保持）")
                                : String(localized: "密码 / Secret Key / SAS Token"),
                            text: $password
                        )
                        SecureField(
                            status?.passphraseSet == true
                                ? String(localized: "已设端到端加密口令（留空保持）")
                                : String(localized: "端到端加密口令"),
                            text: $passphrase
                        )
                    } header: {
                        Text(String(localized: "云端同步目标"))
                    }

                    Section(String(localized: "同步范围与策略")) {
                        Toggle(String(localized: "同步 API 密钥"), isOn: $syncKeys)
                        Toggle(String(localized: "同步 Agent 配置"), isOn: $syncAgents)
                        Toggle(String(localized: "同步知识库 (Skills / MCP)"), isOn: $syncLibrary)
                        Toggle(String(localized: "同步记忆库 (Memory)"), isOn: $syncMemory)
                        Toggle(String(localized: "同步用量统计"), isOn: $syncUsage)
                        Toggle(String(localized: "加密同步订阅登录态"), isOn: $syncSignIns)
                        Toggle(String(localized: "仅跟随云端（本机只拉取不上传）"), isOn: $followServer)
                        Picker(String(localized: "自动同步间隔"), selection: $autoMinutes) {
                            Text(String(localized: "手动")).tag(0)
                            Text(String(localized: "每 15 分钟")).tag(15)
                            Text(String(localized: "每 30 分钟")).tag(30)
                            Text(String(localized: "每小时")).tag(60)
                        }
                    }

                    Section(String(localized: "操作")) {
                        Button {
                            saveAndSync()
                        } label: {
                            Label(String(localized: "保存配置并立即同步"), systemImage: "icloud.and.arrow.up")
                        }
                        .disabled(viewModel.isSaving || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button {
                            previewSync()
                        } label: {
                            Label(String(localized: "预览同步变更计划"), systemImage: "eye")
                        }
                        .disabled(viewModel.isSaving)

                        if status?.on == true {
                            Button {
                                runSimple("now")
                            } label: {
                                Label(String(localized: "立即同步"), systemImage: "arrow.triangle.2.circlepath")
                            }
                            .disabled(viewModel.isSaving)

                            if status?.applied != nil {
                                Button {
                                    runSimple("undo-sync", body: ["force": false])
                                } label: {
                                    Label(String(localized: "撤销上次同步"), systemImage: "arrow.uturn.backward")
                                }
                            }

                            Button {
                                copySetupText()
                            } label: {
                                Label(String(localized: "复制加密配置文本（供其他设备导入）"), systemImage: "doc.on.doc")
                            }

                            Button(role: .destructive) {
                                runSimple("off")
                            } label: {
                                Label(String(localized: "关闭云端同步"), systemImage: "icloud.slash")
                            }
                        }
                    }

                    if let plan {
                        Section(String(localized: "预览计划")) {
                            if plan.nothing == true {
                                Text(String(localized: "云端与本地完全一致，无需变更。"))
                                    .font(.caption)
                                    .foregroundStyle(MagpieTheme.green)
                            } else {
                                if let up = plan.upload, !up.isEmpty {
                                    LabeledContent(String(localized: "将上传"), value: up.joined(separator: ", "))
                                }
                                if let down = plan.download, !down.isEmpty {
                                    LabeledContent(String(localized: "将拉取"), value: down.joined(separator: ", "))
                                }
                                if let token = plan.token, !token.isEmpty {
                                    Button(String(localized: "按此预览执行同步")) {
                                        runSimple("sync-previewed", body: ["token": token])
                                        self.plan = nil
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                    }

                    if let last = status?.last, !last.isEmpty {
                        Section(String(localized: "状态")) {
                            LabeledContent(String(localized: "上次同步"), value: last)
                            if let err = status?.error, !err.isEmpty {
                                Text(err).font(.caption).foregroundStyle(MagpieTheme.red)
                            }
                            if let n = status?.notice, !n.isEmpty {
                                Text(n).font(.caption).foregroundStyle(MagpieTheme.textSecondary)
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
                if let err = viewModel.errorMessage {
                    Section {
                        Text(err).font(.caption).foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .navigationTitle(String(localized: "云端同步"))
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
            viewModel.errorMessage = String(localized: "请先连接 Magpie 服务器。")
            isLoading = false
            return
        }
        isLoading = true
        viewModel.errorMessage = nil
        applyLoaded(await viewModel.loadDavSyncStatus(client: client))
        isLoading = false
    }

    private var urlPlaceholder: String {
        switch kind {
        case "s3": return "s3://bucket/prefix"
        case "azure": return "https://<account>.blob.core.windows.net/<container>"
        case "git": return "https://github.com/user/repo.git"
        default: return "https://dav.invalid/magpie/"
        }
    }

    private func applyLoaded(_ s: DavSyncStatusDTO?) {
        status = s
        guard let s else { return }
        if let k = s.kind, !k.isEmpty { kind = k.lowercased() }
        url = s.url ?? ""
        user = s.user ?? ""
        endpoint = s.endpoint ?? ""
        region = s.region ?? ""
        branch = s.branch ?? ""
        container = s.container ?? ""
        syncKeys = s.keys ?? true
        syncAgents = s.agents ?? true
        syncLibrary = s.library ?? true
        syncMemory = s.memory ?? true
        syncUsage = s.usage ?? false
        syncSignIns = s.signIns ?? false
        autoMinutes = s.auto ?? 30
        followServer = s.followServer ?? false
    }

    private func formPayload() -> [String: Any] {
        var b: [String: Any] = [
            "kind": kind,
            "url": url.trimmingCharacters(in: .whitespacesAndNewlines),
            "user": user.trimmingCharacters(in: .whitespacesAndNewlines),
            "keys": syncKeys,
            "agents": syncAgents,
            "library": syncLibrary,
            "memory": syncMemory,
            "usage": syncUsage,
            "signIns": syncSignIns,
            "followServer": followServer
        ]
        if !password.isEmpty { b["password"] = password }
        if !passphrase.isEmpty { b["passphrase"] = passphrase }
        if !endpoint.isEmpty { b["endpoint"] = endpoint }
        if !region.isEmpty { b["region"] = region }
        if !branch.isEmpty { b["branch"] = branch }
        if !container.isEmpty { b["container"] = container }
        return b
    }

    private func saveAndSync() {
        guard let client = app.client else { return }
        notice = nil
        Task {
            if let s = await viewModel.postDavSync(client: client, action: "save", body: formPayload()) {
                status = s
                guard s.error?.isEmpty != false else { viewModel.errorMessage = s.error; return }
                guard let updated = await viewModel.postDavSync(client: client, action: "auto", body: ["minutes": autoMinutes]) else { return }
                guard updated.error?.isEmpty != false else { viewModel.errorMessage = updated.error; return }
                applyLoaded(updated)
                password = ""
                passphrase = ""
                notice = String(localized: "已保存云端同步配置和自动同步间隔")
            }
        }
    }

    private func previewSync() {
        guard let client = app.client else { return }
        Task {
            plan = await viewModel.previewDavSync(client: client, form: status?.on == true ? nil : formPayload())
        }
    }

    private func runSimple(_ action: String, body: [String: Any] = [:]) {
        guard let client = app.client else { return }
        notice = nil
        Task {
            if let s = await viewModel.postDavSync(client: client, action: action, body: body) {
                applyLoaded(s)
                guard s.error?.isEmpty != false else { viewModel.errorMessage = s.error; return }
                notice = String(localized: "操作已完成")
            }
        }
    }

    private func copySetupText() {
        guard let client = app.client else { return }
        Task {
            if let text = await viewModel.fetchDavSyncSetupText(client: client), !text.isEmpty {
                UIPasteboard.general.string = text
                notice = String(localized: "已复制加密配置文本到剪贴板")
            } else if viewModel.errorMessage == nil {
                viewModel.errorMessage = String(localized: "服务器未返回加密配置，请先保存配置后重试。")
            }
        }
    }
}

// MARK: - 4. 网络搜索、网页阅读器与每日签到设置 Sheet

struct SettingsSearchAndCheckinSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel: SettingsViewModel

    @State private var checkinAtDraft = ""
    @State private var notice: String?

    private var st: SettingsDTO? { viewModel.settings ?? app.state?.settings }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(String(localized: "为所有无联网能力的模型补充搜索"), isOn: Binding(
                        get: { st?.searchAll ?? false },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.setSearchAll(client: client, on: on) }
                        }
                    ))

                    Stepper(
                        String(localized: "每次搜索返回条数：\(st?.searchCount ?? 5)"),
                        value: Binding(
                            get: { st?.searchCount ?? 5 },
                            set: { v in
                                guard let client = app.client else { return }
                                Task { _ = await viewModel.setSearchCount(client: client, count: v) }
                            }
                        ),
                        in: 1...20
                    )

                    Picker(String(localized: "网页阅读器 (web_fetch)"), selection: Binding(
                        get: { st?.pageReader ?? "" },
                        set: { v in
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.setPageReader(client: client, reader: v) }
                        }
                    )) {
                        Text(String(localized: "内置抓取（默认）")).tag("")
                        Text(String(localized: "关闭")).tag("off")
                        ForEach(st?.searchAPIs ?? []) { api in
                            Text(api.name).tag(api.vendor)
                        }
                    }

                    if let apis = st?.searchAPIs, !apis.isEmpty {
                        ForEach(apis) { api in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(api.name).font(.subheadline.weight(.medium))
                                    if let key = api.key, !key.isEmpty {
                                        Text(key).font(.caption2.monospaced()).foregroundStyle(MagpieTheme.textMuted)
                                    }
                                }
                                Spacer()
                                MagpieStatusChip(
                                    text: api.off == true ? String(localized: "已停用") : (api.ready == true ? String(localized: "就绪") : String(localized: "未配置")),
                                    color: api.off == true ? MagpieTheme.amber : (api.ready == true ? MagpieTheme.green : MagpieTheme.textMuted)
                                )
                            }
                        }
                    }
                } header: {
                    Text(String(localized: "联网搜索与网页抓取"))
                }

                Section {
                    HStack {
                        TextField(String(localized: "每日签到时间（如 08:30）"), text: $checkinAtDraft)
                            .keyboardType(.numbersAndPunctuation)
                        Button(String(localized: "保存")) {
                            guard let client = app.client else { return }
                            Task {
                                if await viewModel.setCheckinAt(client: client, by: "", at: checkinAtDraft.trimmingCharacters(in: .whitespacesAndNewlines)) {
                                    notice = String(localized: "每日签到时间已更新")
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Toggle(String(localized: "WorkBuddy 自动签到"), isOn: Binding(
                        get: { st?.workbuddyCheckin ?? false },
                        set: { on in toggleCheckin("workbuddy", on) }
                    ))
                    Toggle(String(localized: "Trae CN 自动签到"), isOn: Binding(
                        get: { st?.traeCheckin ?? false },
                        set: { on in toggleCheckin("trae", on) }
                    ))
                    Toggle(String(localized: "MiniMax Code 自动签到"), isOn: Binding(
                        get: { st?.minimaxCheckin ?? false },
                        set: { on in toggleCheckin("minimax", on) }
                    ))
                    Toggle(String(localized: "Qoder 自动签到"), isOn: Binding(
                        get: { st?.qoderCheckin ?? false },
                        set: { on in toggleCheckin("qoder", on) }
                    ))

                    ForEach(st?.checkinRelays ?? []) { relay in
                        Toggle(String(localized: "中转站 \(relay.displayName) 自动签到"), isOn: Binding(
                            get: { relay.on ?? false },
                            set: { on in
                                guard let client = app.client else { return }
                                Task { _ = await viewModel.setRelayCheckin(client: client, provider: relay.provider, on: on) }
                            }
                        ))
                    }

                    ForEach(st?.checkinPlugins ?? []) { plug in
                        Toggle(String(localized: "插件 \(plug.displayName) 自动签到"), isOn: Binding(
                            get: { plug.on ?? false },
                            set: { on in
                                guard let client = app.client else { return }
                                Task { _ = await viewModel.setPluginCheckin(client: client, provider: plug.provider, on: on) }
                            }
                        ))
                    }
                } header: {
                    Text(String(localized: "每日自动签到"))
                }

                if let accounts = st?.checkinAccounts, !accounts.isEmpty {
                    Section(String(localized: "按账号签到控制")) {
                        ForEach(accounts) { acc in
                            HStack(spacing: 8) {
                                Toggle(isOn: Binding(
                                    get: { acc.on },
                                    set: { on in
                                        guard let client = app.client else { return }
                                        Task { _ = await viewModel.setCheckinAccount(client: client, key: acc.key, on: on) }
                                    }
                                )) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(acc.displayName).font(.subheadline.weight(.medium))
                                        Text(acc.by).font(.caption2).foregroundStyle(MagpieTheme.textMuted)
                                    }
                                }
                                Button(String(localized: "立即签到")) {
                                    guard let client = app.client else { return }
                                    Task {
                                        if let res = await viewModel.triggerCheckinAccount(client: client, by: acc.by, key: acc.key) {
                                            notice = res.message ?? res.error ?? String(localized: "已触发签到")
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(viewModel.isSaving)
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
            }
            .navigationTitle(String(localized: "联网搜索与每日签到"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .onAppear {
                checkinAtDraft = st?.checkinAt ?? ""
            }
        }
    }

    private func toggleCheckin(_ vendor: String, _ on: Bool) {
        guard let client = app.client else { return }
        Task { _ = await viewModel.setCheckinToggle(client: client, vendor: vendor, on: on) }
    }
}

// MARK: - 5. Bark/钉钉/Server酱、Codex/Claude 进阶与网络访问控制 Sheet

struct SettingsAdvancedGatewayAndAlertsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel: SettingsViewModel

    @State private var barkServer = ""
    @State private var barkKey = ""
    @State private var barkDaily = ""
    @State private var dingtalkWebhook = ""
    @State private var dingtalkSecret = ""
    @State private var serverChanKey = ""
    @State private var joinPassword = ""
    @State private var allowIPsText = ""
    @State private var corsText = ""
    @State private var githubToken = ""
    @State private var updateMirror = ""
    @State private var notice: String?

    private var st: SettingsDTO? { viewModel.settings ?? app.state?.settings }

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "Codex 与 Claude 进阶")) {
                    Picker(String(localized: "Codex 服务层级"), selection: Binding(
                        get: { st?.codexServiceTier ?? "" },
                        set: { tier in
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.setCodexServiceTier(client: client, tier: tier) }
                        }
                    )) {
                        Text(String(localized: "默认")).tag("")
                        Text("Priority (Fast)").tag("priority")
                        Text("Flex").tag("flex")
                    }

                    Toggle(String(localized: "Codex 后台异步压缩"), isOn: Binding(
                        get: { st?.codexAsyncCompact ?? false },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.setCodexAsyncCompact(client: client, on: on) }
                        }
                    ))

                    Toggle(String(localized: "Claude Desktop 独立隔离模式"), isOn: Binding(
                        get: { st?.desktopIsolatedClaude ?? false },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.setDesktopIsolatedClaude(client: client, on: on) }
                        }
                    ))

                    Toggle(String(localized: "桌面端默认展示最长窗口"), isOn: Binding(
                        get: { st?.desktopLongest ?? false },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.setDesktopLongest(client: client, on: on) }
                        }
                    ))

                    HStack {
                        Button(String(localized: "立即预热 Codex")) {
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.warmNow(client: client, agent: "codex") }
                        }
                        .buttonStyle(.bordered)
                        Spacer()
                        Button(String(localized: "立即预热 Claude")) {
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.warmNow(client: client, agent: "claude") }
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Section {
                    TextField(String(localized: "Bark 服务器（留空默认官方）"), text: $barkServer)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(
                        st?.barkKeySet == true ? String(localized: "已设置 Bark Key（留空保持）") : String(localized: "Bark Device Key"),
                        text: $barkKey
                    )
                    TextField(String(localized: "每日汇总时间（如 21:00）"), text: $barkDaily)
                    HStack {
                        Button(String(localized: "保存 Bark")) {
                            guard let client = app.client else { return }
                            Task {
                                if await viewModel.setBark(
                                    client: client,
                                    server: barkServer,
                                    key: barkKey.isEmpty ? nil : barkKey,
                                    daily: barkDaily
                                ) {
                                    barkKey = ""
                                    notice = String(localized: "Bark 配置已保存")
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button(String(localized: "发送测试")) {
                            guard let client = app.client else { return }
                            Task { _ = await viewModel.testBark(client: client) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } header: {
                    Text(String(localized: "Bark 推送"))
                }

                Section(String(localized: "钉钉与 Server 酱通道")) {
                    SecureField(
                        st?.dingtalkSet == true ? String(localized: "已配置钉钉 Webhook（留空保持）") : String(localized: "钉钉机器人 Webhook"),
                        text: $dingtalkWebhook
                    )
                    SecureField(String(localized: "钉钉加签 Secret（可选）"), text: $dingtalkSecret)
                    SecureField(
                        st?.serverChanSet == true ? String(localized: "已配置 Server 酱 SendKey（留空保持）") : String(localized: "Server 酱 SendKey"),
                        text: $serverChanKey
                    )
                    Button(String(localized: "保存钉钉 / Server 酱")) {
                        guard let client = app.client else { return }
                        Task {
                            let ok = await viewModel.saveAlertChannels(
                                client: client,
                                telegramToken: nil,
                                telegramChat: nil,
                                discordWebhook: nil,
                                dingtalkWebhook: dingtalkWebhook.isEmpty ? nil : dingtalkWebhook,
                                dingtalkSecret: dingtalkSecret.isEmpty ? nil : dingtalkSecret,
                                serverChanKey: serverChanKey.isEmpty ? nil : serverChanKey
                            )
                            if ok {
                                dingtalkWebhook = ""
                                dingtalkSecret = ""
                                serverChanKey = ""
                                notice = String(localized: "推送通道已保存")
                            }
                        }
                    }
                }

                Section(String(localized: "访问控制与系统源")) {
                    HStack {
                        SecureField(
                            st?.joinOn == true ? String(localized: "已设接入密码（输入新密码或留空清空）") : String(localized: "设置 /join 局域网接入密码"),
                            text: $joinPassword
                        )
                        Button(String(localized: "应用")) {
                            guard let client = app.client else { return }
                            Task {
                                if await viewModel.setJoinPassword(client: client, password: joinPassword) {
                                    joinPassword = ""
                                    notice = String(localized: "局域网接入密码已更新")
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    TextField(String(localized: "IP 白名单（逗号分隔 CIDR / IP）"), text: $allowIPsText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(String(localized: "保存 IP 白名单")) {
                        guard let client = app.client else { return }
                        let list = allowIPsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        Task { if await viewModel.setAllowIPs(client: client, ips: list) { notice = String(localized: "IP 白名单已更新") } }
                    }

                    TextField(String(localized: "CORS 允许来源（逗号分隔）"), text: $corsText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(String(localized: "保存 CORS 来源")) {
                        guard let client = app.client else { return }
                        let list = corsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        Task { if await viewModel.setCORS(client: client, origins: list) { notice = String(localized: "CORS 配置已更新") } }
                    }

                    HStack {
                        SecureField(
                            (st?.githubTokenMask?.isEmpty == false)
                                ? String(localized: "GitHub Token (\(st!.githubTokenMask!))")
                                : String(localized: "GitHub Token（提升市场/技能限额）"),
                            text: $githubToken
                        )
                        Button(String(localized: "保存")) {
                            guard let client = app.client else { return }
                            Task {
                                if await viewModel.setGitHubToken(client: client, token: githubToken) {
                                    githubToken = ""
                                    notice = String(localized: "GitHub Token 已更新")
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    HStack {
                        TextField(String(localized: "服务端更新镜像地址（留空=官方）"), text: $updateMirror)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(String(localized: "保存")) {
                            guard let client = app.client else { return }
                            Task {
                                if await viewModel.setUpdateMirror(client: client, mirror: updateMirror) {
                                    notice = String(localized: "更新镜像地址已更新")
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button {
                        guard let client = app.client else { return }
                        Task { _ = await viewModel.syncAllAgents(client: client) }
                    } label: {
                        Label(String(localized: "立即同步全部 Agent 与模型目录"), systemImage: "arrow.triangle.2.circlepath")
                    }
                }

                if let notice {
                    Section {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.green)
                    }
                }
            }
            .navigationTitle(String(localized: "进阶与安全通道"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .onAppear {
                barkServer = st?.barkServer ?? ""
                barkDaily = st?.barkDaily ?? ""
                allowIPsText = (st?.allowIPs ?? []).joined(separator: ", ")
                corsText = (st?.corsOrigins ?? []).joined(separator: ", ")
                updateMirror = st?.updateMirror ?? ""
            }
        }
    }
}
