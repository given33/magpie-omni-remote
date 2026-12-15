import SwiftUI

// MARK: - 服务端实时更新日志 DTO（`GET /api/whatsnew`）

struct ServerWhatsNewDTO: Codable, Sendable {
    var show: Bool?
    var current: String?
    var releases: [ServerReleaseNoteDTO]?
    var total: Int?
    var error: String?
    var url: String?
}

struct ServerReleaseNoteDTO: Codable, Sendable, Identifiable, Hashable {
    var version: String
    var title: String?
    var body: String?
    var date: String?
    var pending: Bool?

    var id: String { version }
}

// MARK: - 安全、证书与远程组网面板（HTTPS / mTLS / Passkeys / Remote）

struct SettingsSecuritySheet: View {
    @Bindable var viewModel: SettingsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var httpsState: HTTPSStateDTO?
    @State private var passkeys: PasskeysResponseDTO?
    @State private var remoteConfig: RemoteServerConfigDTO?
    @State private var newCertName = ""
    @State private var remoteURL = ""
    @State private var remoteKey = ""
    @State private var isLoading = false
    @State private var localNotice: String?

    private var mtlsOn: Bool {
        (viewModel.settings ?? app.state?.settings)?.mtls == true
    }

    private var mtlsCerts: [MTLSCertDTO] {
        (viewModel.settings ?? app.state?.settings)?.mtlsCerts ?? []
    }

    var body: some View {
        NavigationStack {
            List {
                if let localNotice {
                    Section {
                        Text(localNotice)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.green)
                    }
                }
                if let err = viewModel.errorMessage {
                    Section {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }

                // 1. HTTPS
                Section {
                    Toggle(String(localized: "启用 HTTPS 服务"), isOn: Binding(
                        get: { httpsState?.on ?? false },
                        set: { next in
                            guard let client = app.client else { return }
                            Task {
                                if let updated = await viewModel.setHTTPS(client: client, on: next) {
                                    httpsState = updated
                                }
                            }
                        }
                    ))
                    .disabled(viewModel.isSaving)

                    if let hs = httpsState {
                        LabeledContent(String(localized: "TLS 状态")) {
                            Text(hs.served ? String(localized: "已启用") : String(localized: "未启用"))
                                .foregroundStyle(hs.served ? MagpieTheme.green : MagpieTheme.textMuted)
                        }
                        if let cert = hs.cert {
                            if let subject = cert.subject, !subject.isEmpty {
                                LabeledContent(String(localized: "证书主体")) { Text(subject).font(.caption) }
                            }
                            if let expires = cert.expires, !expires.isEmpty {
                                LabeledContent(String(localized: "有效期至")) { Text(String(expires.prefix(10))).font(.caption) }
                            }
                        }
                        if let ca = hs.ca, !ca.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(localized: "Magpie CA 指纹 (SHA-256)"))
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.textMuted)
                                Text(ca)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                        if let certErr = hs.certError, !certErr.isEmpty {
                            Text(certErr).font(.caption2).foregroundStyle(MagpieTheme.red)
                        }
                        if let saved = hs.saved, !saved.isEmpty {
                            Text(String(localized: "已保存 CA 证书：\(saved)"))
                                .font(.caption2)
                                .foregroundStyle(MagpieTheme.green)
                        }
                        Button {
                            guard let client = app.client else { return }
                            Task {
                                if let updated = await viewModel.exportHTTPSCA(client: client) {
                                    httpsState = updated
                                }
                            }
                        } label: {
                            Label(String(localized: "导出根证书 (magpie-ca.crt) 到服务器"), systemImage: "doc.badge.arrow.up")
                        }
                        .disabled(viewModel.isSaving)

                        Button {
                            guard let client = app.client else { return }
                            Task {
                                if let updated = await viewModel.trustHTTPS(client: client, on: true) {
                                    httpsState = updated
                                }
                            }
                        } label: {
                            Label(String(localized: "在宿主机系统信任此根证书"), systemImage: "checkmark.shield")
                        }
                        .disabled(viewModel.isSaving)
                    }
                } header: {
                    Text("HTTPS")
                } footer: {
                    Text(String(localized: "切换 HTTPS 会改变远程连接协议；跨设备远程打开时服务端可能拒绝自切以免断联。"))
                }

                // 2. mTLS 客户端证书
                Section {
                    Toggle(String(localized: "要求客户端证书 (mTLS)"), isOn: Binding(
                        get: { mtlsOn },
                        set: { next in
                            guard let client = app.client else { return }
                            Task {
                                if await viewModel.setMTLS(client: client, on: next) {
                                    await app.refresh()
                                }
                            }
                        }
                    ))
                    .disabled(viewModel.isSaving)

                    HStack {
                        TextField(String(localized: "新设备证书名（如 iphone-pro）"), text: $newCertName)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(String(localized: "签发")) {
                            issueCert()
                        }
                        .disabled(newCertName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSaving)
                    }

                    ForEach(mtlsCerts) { cert in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cert.name)
                                    .font(.subheadline.weight(.medium))
                                Text(String(localized: "序列号 \(cert.serial)"))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }
                            Spacer()
                            Button(String(localized: "吊销"), role: .destructive) {
                                guard let client = app.client else { return }
                                Task {
                                    if await viewModel.revokeMTLS(client: client, serial: cert.serial) {
                                        await app.refresh()
                                    }
                                }
                            }
                            .font(.caption)
                            .disabled(viewModel.isSaving)
                        }
                    }
                } header: {
                    Text("mTLS 双向认证")
                } footer: {
                    Text(String(localized: "签发的新证书将导出至服务端 Downloads 目录的 magpie-<设备名> 文件夹。"))
                }

                // 3. Passkeys
                Section(String(localized: "Passkeys 通行密钥")) {
                    let list = passkeys?.passkeys ?? []
                    if list.isEmpty {
                        Text(String(localized: "服务端暂无已注册的 Passkey。"))
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.textMuted)
                    } else {
                        ForEach(list) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.subheadline.weight(.medium))
                                    if let origin = item.origin, !origin.isEmpty {
                                        Text(origin)
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.textMuted)
                                    }
                                }
                                Spacer()
                                Button(String(localized: "移除"), role: .destructive) {
                                    guard let client = app.client else { return }
                                    Task {
                                        if let updated = await viewModel.removePasskey(client: client, id: item.id) {
                                            passkeys = updated
                                        }
                                    }
                                }
                                .font(.caption)
                                .disabled(viewModel.isSaving)
                            }
                        }
                    }
                }

                // 4. 上级 Remote 节点
                Section {
                    TextField(String(localized: "远程 Magpie 地址（如 https://magpie.example.invalid:3425）"), text: $remoteURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField(
                        remoteConfig?.hasKey == true
                            ? String(localized: "Web Key（已保存，留空保持）")
                            : String(localized: "Web Key"),
                        text: $remoteKey
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    HStack {
                        Button(String(localized: "保存远程节点")) {
                            saveRemote()
                        }
                        .disabled(remoteURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSaving)

                        Spacer()

                        if !(remoteConfig?.url ?? "").isEmpty {
                            Button(String(localized: "断开远程"), role: .destructive) {
                                guard let client = app.client else { return }
                                Task {
                                    if let cleared = await viewModel.forgetRemoteConfig(client: client) {
                                        remoteConfig = cleared
                                        remoteURL = ""
                                        remoteKey = ""
                                        localNotice = String(localized: "已清除上级远程节点配置。")
                                    }
                                }
                            }
                            .disabled(viewModel.isSaving)
                        }
                    }
                } header: {
                    Text(String(localized: "上级远程 Magpie"))
                } footer: {
                    Text(String(localized: "配置本服务端对接的上级远程 Magpie 实例（`/api/remote`）。"))
                }
            }
            .navigationTitle(String(localized: "安全、证书与远程"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .overlay {
                if isLoading {
                    ProgressView().padding(14).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .task { await loadAll() }
        }
    }

    private func loadAll() async {
        guard let client = app.client else { return }
        isLoading = true
        defer { isLoading = false }
        async let h = viewModel.loadHTTPS(client: client)
        async let p = viewModel.loadPasskeys(client: client)
        async let r = viewModel.loadRemoteConfig(client: client)
        httpsState = await h
        passkeys = await p
        if let rc = await r {
            remoteConfig = rc
            remoteURL = rc.url ?? ""
        }
    }

    private func issueCert() {
        guard let client = app.client else { return }
        let name = newCertName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task {
            if let savedDir = await viewModel.issueMTLS(client: client, name: name) {
                newCertName = ""
                localNotice = String(localized: "已签发设备证书，导出至：\(savedDir)")
                await app.refresh()
            }
        }
    }

    private func saveRemote() {
        guard let client = app.client else { return }
        let u = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let k = remoteKey.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            if let updated = await viewModel.saveRemoteConfig(client: client, url: u, key: k) {
                remoteConfig = updated
                remoteKey = ""
                localNotice = String(localized: "远程节点配置已保存。")
            }
        }
    }
}

// MARK: - 本地隐私脱敏模型面板（`GET/POST /api/privacy-model`）

struct SettingsPrivacyModelSheet: View {
    @Bindable var viewModel: SettingsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var state: PrivacyModelStateDTO?
    @State private var scoreDraft = ""
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            List {
                if let err = viewModel.errorMessage {
                    Section {
                        Text(err).font(.caption).foregroundStyle(MagpieTheme.red)
                    }
                }

                if let st = state {
                    Section {
                        Toggle(String(localized: "启用本地 PII 脱敏模型"), isOn: Binding(
                            get: { st.on },
                            set: { next in
                                run(action: next ? "on" : "off")
                            }
                        ))
                        .disabled(viewModel.isSaving)

                        if let name = st.name ?? st.id {
                            LabeledContent(String(localized: "当前模型")) { Text(name) }
                        }
                        if st.downloading == true {
                            HStack {
                                Text(String(localized: "下载中…"))
                                Spacer()
                                if let p = st.progress {
                                    Text(String(format: "%.0f%%", p * 100))
                                        .font(.caption.monospacedDigit())
                                }
                                Button(String(localized: "取消")) {
                                    run(action: "cancel")
                                }
                                .font(.caption)
                            }
                        }
                        if let folder = st.folder, !folder.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(localized: "模型目录"))
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.textMuted)
                                Text(folder)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.textSecondary)
                            }
                        }
                        if let failed = st.failed, !failed.isEmpty {
                            Text(failed).font(.caption2).foregroundStyle(MagpieTheme.red)
                        }
                    }

                    if let models = st.models, !models.isEmpty {
                        Section(String(localized: "可选本地模型")) {
                            ForEach(models) { item in
                                Button {
                                    run(action: "pick", model: item.id)
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.displayName)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(MagpieTheme.textPrimary)
                                            HStack(spacing: 6) {
                                                if let size = item.size, !size.isEmpty {
                                                    Text(size)
                                                }
                                                Text(item.installed == true ? String(localized: "已下载") : String(localized: "未下载"))
                                            }
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.textMuted)
                                        }
                                        Spacer()
                                        if st.id == item.id {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(MagpieTheme.accent)
                                        }
                                    }
                                }
                                .disabled(viewModel.isSaving)
                            }
                        }
                    }

                    if let devices = st.devices, !devices.isEmpty {
                        Section {
                            Picker(String(localized: "计算设备 (GPU / CPU)"), selection: Binding(
                                get: { st.runOn ?? "" },
                                set: { dev in run(action: "device", device: dev) }
                            )) {
                                Text(String(localized: "自动选择")).tag("")
                                Text("CPU").tag("cpu")
                                ForEach(devices) { dev in
                                    Text(dev.displayName).tag(dev.id)
                                }
                            }
                            .disabled(viewModel.isSaving)
                        } header: {
                            Text(String(localized: "隐私过滤运行设备"))
                        } footer: {
                            Text(String(localized: "如本地模型占用显示 GPU 导致卡顿，可切换至 CPU 或指定独立显卡。"))
                        }
                    }

                    Section {
                        HStack {
                            TextField(
                                String(format: "%.2f", st.defaultScore ?? 0.5),
                                text: $scoreDraft
                            )
                            .keyboardType(.decimalPad)
                            Button(String(localized: "保存阈值")) {
                                let val = Double(scoreDraft.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                                run(action: "score", model: st.id ?? "", score: val)
                            }
                            .disabled(viewModel.isSaving)
                        }
                    } header: {
                        Text(String(localized: "识别置信度阈值（0 为默认）"))
                    }

                    Section {
                        Button(role: .destructive) {
                            run(action: "remove")
                        } label: {
                            Text(String(localized: "停用并删除所有已下载模型"))
                        }
                        .disabled(viewModel.isSaving)
                    }
                } else if !isLoading {
                    Text(String(localized: "未能获取本地脱敏模型状态。"))
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
            }
            .navigationTitle(String(localized: "本地脱敏模型"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .overlay {
                if isLoading { ProgressView() }
            }
            .task { await reload() }
        }
    }

    private func reload() async {
        guard let client = app.client else { return }
        isLoading = true
        defer { isLoading = false }
        if let st = await viewModel.loadPrivacyModel(client: client) {
            state = st
            if let s = st.minScore, s > 0 {
                scoreDraft = String(format: "%.2f", s)
            }
        }
    }

    private func run(action: String, model: String = "", score: Double = 0, device: String = "") {
        guard let client = app.client else { return }
        Task {
            if let updated = await viewModel.postPrivacyModel(
                client: client,
                action: action,
                model: model,
                score: score,
                device: device
            ) {
                state = updated
            }
        }
    }
}

// MARK: - 配置备份导入面板（`POST /api/backup/import`）

struct SettingsBackupImportSheet: View {
    @Bindable var viewModel: SettingsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var base64Data = ""
    @State private var passphrase = ""
    @State private var includeAgents = true
    @State private var includeLibrary = true
    @State private var includeSkills = true
    @State private var includeMCP = true
    @State private var includeMemory = true
    @State private var includeUsage = true
    @State private var includeSignIns = true
    @State private var includeAgentFiles = false
    @State private var resultMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $base64Data)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(minHeight: 110)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(String(localized: "备份密码（若加密则必填）"), text: $passphrase)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text(String(localized: "备份数据（Base64）"))
                } footer: {
                    Text(String(localized: "将导出的 magpie 备份文件进行 Base64 编码后粘贴到此处，服务端将解码并恢复所选数据。"))
                }

                Section(String(localized: "恢复内容")) {
                    Toggle(String(localized: "恢复 Agent 接入配置"), isOn: $includeAgents)
                    Toggle(String(localized: "恢复知识库设置"), isOn: $includeLibrary)
                    Toggle(String(localized: "恢复技能 (Skills)"), isOn: $includeSkills)
                    Toggle(String(localized: "恢复 MCP 服务器"), isOn: $includeMCP)
                    Toggle(String(localized: "合并记忆库 (Memory)"), isOn: $includeMemory)
                    Toggle(String(localized: "合并用量历史"), isOn: $includeUsage)
                    Toggle(String(localized: "恢复订阅登录态"), isOn: $includeSignIns)
                    Toggle(String(localized: "覆盖 Agent 原生配置文件"), isOn: $includeAgentFiles)
                }

                if let resultMessage {
                    Section {
                        Text(resultMessage).font(.caption).foregroundStyle(MagpieTheme.green)
                    }
                }
                if let err = viewModel.errorMessage {
                    Section {
                        Text(err).font(.caption).foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .navigationTitle(String(localized: "导入配置备份"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        runImport()
                    } label: {
                        if viewModel.isSaving { ProgressView().controlSize(.small) }
                        else { Text(String(localized: "导入")).fontWeight(.semibold) }
                    }
                    .disabled(base64Data.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSaving)
                }
            }
        }
    }

    private func runImport() {
        guard let client = app.client else { return }
        let cleaned = base64Data.components(separatedBy: .whitespacesAndNewlines).joined()
        Task {
            let ok = await viewModel.importBackup(
                client: client,
                base64Data: cleaned,
                passphrase: passphrase,
                agents: includeAgents,
                library: includeLibrary,
                skills: includeSkills,
                mcp: includeMCP,
                memory: includeMemory,
                usage: includeUsage,
                signIns: includeSignIns,
                agentFiles: includeAgentFiles
            )
            if ok {
                resultMessage = String(localized: "备份已成功导入至服务端。")
                await app.refresh()
            }
        }
    }
}

// MARK: - 服务端实时更新日志与开源许可面板（`/api/whatsnew` & `/api/notices`）

struct SettingsServerWhatsNewSheet: View {
    @Bindable var viewModel: SettingsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var tab = 0
    @State private var whatsNew: ServerWhatsNewDTO?
    @State private var noticesText = ""
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text(String(localized: "服务端更新日志")).tag(0)
                    Text(String(localized: "开源许可")).tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if tab == 0 {
                    whatsNewContent
                } else {
                    noticesContent
                }
            }
            .navigationTitle(String(localized: "服务端公告与许可"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task { await loadAll() }
        }
    }

    @ViewBuilder
    private var whatsNewContent: some View {
        List {
            if let current = whatsNew?.current, !current.isEmpty {
                Section {
                    LabeledContent(String(localized: "服务端当前版本")) {
                        Text(current).font(.system(.caption, design: .monospaced))
                    }
                    if whatsNew?.show == true {
                        Button(String(localized: "标记更新已读")) {
                            guard let client = app.client else { return }
                            Task {
                                await viewModel.markWhatsNewSeen(client: client)
                                whatsNew?.show = false
                            }
                        }
                    }
                }
            }

            if let err = whatsNew?.error, !err.isEmpty {
                Section {
                    Text(err).font(.caption).foregroundStyle(MagpieTheme.amber)
                }
            }

            let list = whatsNew?.releases ?? []
            if list.isEmpty && !isLoading {
                Section {
                    Text(String(localized: "暂无可展示的服务端发行说明。"))
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
            } else {
                ForEach(list) { note in
                    Section {
                        if let body = note.body, !body.isEmpty {
                            Text(body)
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textSecondary)
                                .textSelection(.enabled)
                        }
                    } header: {
                        HStack {
                            Text(note.version)
                            if note.pending == true {
                                Text(String(localized: "（待更新）"))
                                    .foregroundStyle(MagpieTheme.amber)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var noticesContent: some View {
        ScrollView {
            if noticesText.isEmpty && !isLoading {
                Text(String(localized: "未能获取服务端第三方开源许可声明。"))
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.textMuted)
                    .padding(24)
            } else {
                Text(noticesText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        }
    }

    private func loadAll() async {
        guard let client = app.client else { return }
        isLoading = true
        defer { isLoading = false }
        async let wn = viewModel.loadServerWhatsNew(client: client)
        async let nt = viewModel.loadNotices(client: client)
        whatsNew = await wn
        noticesText = await nt ?? ""
    }
}
