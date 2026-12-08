import SwiftUI
import UIKit

// MARK: - 上游 Library 扩展 DTO（安全扫描、技能文件、MCP OAuth、Bili 设置、规则/指令共享市场）

struct LibrarySkillFileDTO: Codable, Sendable, Hashable {
    var file: String
    var text: String
    var path: String?
    var files: [String]

    init(file: String = "", text: String = "", path: String? = nil, files: [String] = []) {
        self.file = file
        self.text = text
        self.path = path
        self.files = files
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.file = (try? c.decode(String.self, forKey: .file)) ?? ""
        self.text = (try? c.decode(String.self, forKey: .text)) ?? ""
        self.path = try? c.decodeIfPresent(String.self, forKey: .path)
        self.files = (try? c.decode([String].self, forKey: .files)) ?? []
    }

    enum CodingKeys: String, CodingKey { case file, text, path, files }
}

struct SkillScanSummaryDTO: Codable, Sendable, Hashable {
    var warns: Int
    var notes: Int
    var kinds: [String]

    init(warns: Int = 0, notes: Int = 0, kinds: [String] = []) {
        self.warns = warns
        self.notes = notes
        self.kinds = kinds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.warns = (try? c.decode(Int.self, forKey: .warns)) ?? 0
        self.notes = (try? c.decode(Int.self, forKey: .notes)) ?? 0
        self.kinds = (try? c.decode([String].self, forKey: .kinds)) ?? []
    }

    enum CodingKeys: String, CodingKey { case warns, notes, kinds }
}

struct SkillScanFindingDTO: Codable, Sendable, Identifiable, Hashable {
    var kind: String
    var level: String
    var file: String
    var line: Int?
    var text: String

    var id: String { "\(kind)|\(file)|\(line ?? 0)|\(text)" }
    var isWarn: Bool { level == "warn" || level == "warning" }
}

struct SkillScanReportDTO: Codable, Sendable, Hashable {
    var findings: [SkillScanFindingDTO]
    var more: Int?

    init(findings: [SkillScanFindingDTO] = [], more: Int? = nil) {
        self.findings = findings
        self.more = more
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.findings = (try? c.decode([SkillScanFindingDTO].self, forKey: .findings)) ?? []
        self.more = try? c.decodeIfPresent(Int.self, forKey: .more)
    }

    enum CodingKeys: String, CodingKey { case findings, more }
}

/// `POST /api/library/mcp-signin` 与 `GET /api/library/mcp-signin/{id}` 响应（`mcpauth.State`）。
struct LibraryMCPSignInStateDTO: Codable, Sendable, Hashable {
    var id: String
    var server: String
    var url: String?
    var state: String
    var error: String?
    var pasteCallback: Bool?
}

/// `GET/POST /api/library/bili/settings` 响应（`biliSettingsView`）。
struct BiliSettingsViewDTO: Codable, Sendable, Hashable {
    var path: String?
    var bad: String?
    var growth: Int?
    var nudge: Bool?
    var summary: Bool?
    var targets: [String]?
    var recipes: [String]?
    var philosophy: String?
    var risk: Bool?
    var markers: Bool?
    var reloaded: Int?
    var running: Int?
    var models: [ModelRefOptionDTO]?
}

struct BiliSettingsChangeRequest: Encodable, Sendable {
    var growth: Int?
    var nudge: Bool?
    var summary: Bool?
    var target: String?
    var model: String?
    var philosophy: String?
    var markers: Bool?
}

/// `POST /api/library/share/list` 响应（`libshare.Market`）。
struct LibShareMarketDTO: Codable, Sendable {
    var items: [LibShareCardDTO]
    var more: Bool?

    init(items: [LibShareCardDTO] = [], more: Bool? = nil) {
        self.items = items
        self.more = more
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.items = (try? c.decode([LibShareCardDTO].self, forKey: .items)) ?? []
        self.more = try? c.decodeIfPresent(Bool.self, forKey: .more)
    }

    enum CodingKeys: String, CodingKey { case items, more }
}

struct LibShareCardDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var url: String?
    var title: String
    var description: String?
    var author: String?
    var version: Int?
    var name: String?
    var paths: [String]?
    var excerpt: String?
    var chars: Int?
    var uses: Int?
    var likes: Int?
    var mine: Bool?
    var imported: String?
    var liked: Bool?
}

struct LibSharePageDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var url: String?
    var kind: String?
    var title: String
    var description: String?
    var author: String?
    var version: Int?
    var item: LibShareItemDTO?
    var uses: Int?
    var likes: Int?
    var liked: Bool?
    var imported: String?
    var mine: Bool?
    var free: String?
}

struct LibShareItemDTO: Codable, Sendable, Hashable {
    var magpie: String?
    var version: Int?
    var rule: LibShareRuleItemDTO?
    var instructions: LibShareInstrItemDTO?
}

struct LibShareRuleItemDTO: Codable, Sendable, Hashable {
    var name: String
    var paths: [String]?
    var body: String?
}

struct LibShareInstrItemDTO: Codable, Sendable, Hashable {
    var name: String?
    var text: String?
}

struct LibShareStateDTO: Codable, Sendable {
    var shared: [String: JSONValue]?
    var from: [String: JSONValue]?
    var liked: [String]?
}

struct LibShareMetaRequest: Encodable, Sendable {
    var title: String
    var description: String
    var author: String
    var `public`: Bool
}

// MARK: - 1. 技能与 MCP 安全扫描 Sheet

struct LibrarySecurityScanSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var viewModel: LibraryViewModel
    var initialTarget: (kind: String, name: String)? = nil

    @State private var skillSummaries: [String: SkillScanSummaryDTO] = [:]
    @State private var serverSummaries: [String: SkillScanSummaryDTO] = [:]
    @State private var selectedTarget: ScanTarget?
    @State private var report: SkillScanReportDTO?
    @State private var isLoading = true
    @State private var isLoadingReport = false
    @State private var errorMessage: String?

    private struct ScanTarget: Identifiable, Hashable {
        let kind: String // "skills" | "servers"
        let name: String
        var id: String { "\(kind)|\(name)" }
    }

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage, !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }

                if let target = selectedTarget {
                    Section {
                        if isLoadingReport {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(String(localized: "正在扫描 \(target.name)…"))
                                    .font(.caption)
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }
                        } else if let report, !report.findings.isEmpty {
                            ForEach(report.findings) { finding in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        MagpieStatusChip(
                                            text: finding.isWarn ? String(localized: "警告") : String(localized: "提示"),
                                            color: finding.isWarn ? MagpieTheme.red : MagpieTheme.amber
                                        )
                                        Text(finding.kind)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(MagpieTheme.textPrimary)
                                        Spacer()
                                        Text(finding.line.map { "\(finding.file):\($0)" } ?? finding.file)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.textMuted)
                                            .lineLimit(1)
                                    }
                                    Text(finding.text)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(MagpieTheme.textSecondary)
                                        .textSelection(.enabled)
                                }
                                .padding(.vertical, 3)
                            }
                            if let more = report.more, more > 0 {
                                Text(String(localized: "还有 \(more) 条未展开的扫描发现。"))
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }
                        } else {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.shield.fill")
                                    .foregroundStyle(MagpieTheme.green)
                                Text(String(localized: "\(target.name) 未发现广告、遥测、远程脚本下载或可疑命令。"))
                                    .font(.caption)
                                    .foregroundStyle(MagpieTheme.textSecondary)
                            }
                        }
                    } header: {
                        HStack {
                            Text(String(localized: "扫描详情：\(target.name)"))
                            Spacer()
                            if initialTarget == nil {
                                Button(String(localized: "返回总览")) {
                                    selectedTarget = nil
                                    report = nil
                                }
                                .font(.caption2.weight(.semibold))
                            }
                        }
                    }
                } else {
                    if isLoading {
                        Section {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text(String(localized: "正在扫描本地技能与 MCP 服务…"))
                                    .font(.caption)
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }
                        }
                    } else if skillSummaries.isEmpty && serverSummaries.isEmpty {
                        Section {
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark.shield.fill")
                                    .font(.title3)
                                    .foregroundStyle(MagpieTheme.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(String(localized: "全部安全通过"))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(MagpieTheme.textPrimary)
                                    Text(String(localized: "已扫描所有本地技能与 MCP 服务，未检测到风险项。"))
                                        .font(.caption2)
                                        .foregroundStyle(MagpieTheme.textMuted)
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    } else {
                        if !skillSummaries.isEmpty {
                            Section(String(localized: "有风险提示的技能 (\(skillSummaries.count))")) {
                                ForEach(skillSummaries.keys.sorted(), id: \.self) { name in
                                    if let sum = skillSummaries[name] {
                                        summaryRow(kind: "skills", name: name, summary: sum)
                                    }
                                }
                            }
                        }
                        if !serverSummaries.isEmpty {
                            Section(String(localized: "有风险提示的 MCP 服务 (\(serverSummaries.count))")) {
                                ForEach(serverSummaries.keys.sorted(), id: \.self) { name in
                                    if let sum = serverSummaries[name] {
                                        summaryRow(kind: "servers", name: name, summary: sum)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "技能与 MCP 安全扫描"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await runScan() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading || isLoadingReport)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task {
                if let initial = initialTarget {
                    let target = ScanTarget(kind: initial.kind, name: initial.name)
                    selectedTarget = target
                    isLoading = false
                    await loadDetail(target)
                } else {
                    await runScan()
                }
            }
        }
    }

    private func summaryRow(kind: String, name: String, summary: SkillScanSummaryDTO) -> some View {
        Button {
            let target = ScanTarget(kind: kind, name: name)
            selectedTarget = target
            Task { await loadDetail(target) }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    if !summary.kinds.isEmpty {
                        Text(summary.kinds.joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.textMuted)
                    }
                }
                Spacer()
                if summary.warns > 0 {
                    MagpieStatusChip(text: String(localized: "\(summary.warns) 警告"), color: MagpieTheme.red)
                }
                if summary.notes > 0 {
                    MagpieStatusChip(text: String(localized: "\(summary.notes) 提示"), color: MagpieTheme.amber)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textMuted)
            }
        }
        .buttonStyle(.plain)
    }

    private func runScan() async {
        guard let client = app.client else { return }
        isLoading = true
        errorMessage = nil
        async let sTask = viewModel.scanSkillsSummary(client: client)
        async let mTask = viewModel.scanServersSummary(client: client)
        skillSummaries = await sTask
        serverSummaries = await mTask
        isLoading = false
    }

    private func loadDetail(_ target: ScanTarget) async {
        guard let client = app.client else { return }
        isLoadingReport = true
        errorMessage = nil
        if target.kind == "skills" {
            report = await viewModel.scanSkill(client: client, name: target.name)
        } else {
            report = await viewModel.scanServer(client: client, name: target.name)
        }
        isLoadingReport = false
    }
}

// MARK: - 2. 技能源码文件浏览器 Sheet

struct LibrarySkillFileViewerSheet: View {
    let skillName: String
    var viewModel: LibraryViewModel

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var currentFile: LibrarySkillFileDTO?
    @State private var selectedFileName = ""
    @State private var isLoading = true
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let files = currentFile?.files, files.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(files, id: \.self) { file in
                                Button {
                                    selectedFileName = file
                                    Task { await load(file: file) }
                                } label: {
                                    Text(file)
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .magpieChip(isSelected: currentFile?.file == file)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    }
                    Divider().background(MagpieTheme.borderSubtle)
                }

                if isLoading {
                    ProgressView(String(localized: "读取技能文件…"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let currentFile {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if let path = currentFile.path, !path.isEmpty {
                                Text(path)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }
                            Text(currentFile.text)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textPrimary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .padding(16)
                    }
                } else {
                    Text(String(localized: "无法读取该技能文件内容。"))
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .magpiePageBackground()
            .navigationTitle(currentFile?.file.isEmpty == false ? currentFile!.file : skillName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let text = currentFile?.text, !text.isEmpty {
                        Button {
                            UIPasteboard.general.string = text
                            copied = true
                            MagpieHaptics.light()
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task {
                await load(file: "")
            }
        }
    }

    private func load(file: String) async {
        guard let client = app.client else {
            isLoading = false
            return
        }
        isLoading = true
        currentFile = await viewModel.fetchSkillFile(client: client, name: skillName, file: file)
        isLoading = false
    }
}

// MARK: - 3. 远程 MCP 服务器 OAuth 登录与退出 Sheet

struct LibraryMCPOAuthSheet: View {
    let serverName: String
    var viewModel: LibraryViewModel

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    @State private var flow: LibraryMCPSignInStateDTO?
    @State private var callbackURL = ""
    @State private var isWorking = false
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let flow {
                        LabeledContent(String(localized: "登录状态")) {
                            MagpieStatusChip(
                                text: flow.state,
                                color: flow.state == "done" ? MagpieTheme.green : (flow.state == "failed" ? MagpieTheme.red : MagpieTheme.amber)
                            )
                        }

                        if let urlStr = flow.url, let url = URL(string: urlStr) {
                            Button {
                                openURL(url)
                            } label: {
                                Label(String(localized: "在浏览器打开授权页"), systemImage: "safari.fill")
                            }
                        }

                        if flow.pasteCallback == true || flow.state == "waiting" {
                            TextField(String(localized: "粘贴授权回调完整 URL（远程/Docker 时需要）"), text: $callbackURL)
                                .font(.system(size: 11, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button(String(localized: "提交回调地址")) {
                                submitCallback()
                            }
                            .disabled(callbackURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isWorking)
                        }

                        if flow.state == "waiting" {
                            Button(String(localized: "刷新授权状态")) {
                                pollStatus()
                            }
                            Button(String(localized: "取消本次登录"), role: .destructive) {
                                cancelFlow()
                            }
                        }

                        if let err = flow.error, !err.isEmpty {
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.red)
                        }
                    } else {
                        Button {
                            startSignIn()
                        } label: {
                            HStack {
                                Label(String(localized: "发起 OAuth 登录"), systemImage: "person.badge.key.fill")
                                Spacer()
                                if isWorking { ProgressView().controlSize(.small) }
                            }
                        }
                        .disabled(isWorking)
                    }
                } header: {
                    Text(String(localized: "远程 MCP OAuth 授权"))
                } footer: {
                    Text(String(localized: "由 magpie 统一替所有 Agent 完成一次 OAuth 授权；如果 magpie 运行在远程主机或容器中，请在浏览器登录完成后复制跳转 URL 粘贴回此处。"))
                }

                Section {
                    Button(role: .destructive) {
                        signOut()
                    } label: {
                        Label(String(localized: "退出该 MCP 服务登录"), systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .disabled(isWorking)
                }

                if let notice {
                    Section {
                        Text(notice)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.green)
                    }
                }
            }
            .navigationTitle(serverName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
        }
    }

    private func startSignIn() {
        guard let client = app.client else { return }
        isWorking = true
        notice = nil
        Task {
            defer { isWorking = false }
            if let st = await viewModel.startMCPSignIn(client: client, name: serverName) {
                flow = st
                if let urlStr = st.url, let url = URL(string: urlStr) {
                    openURL(url)
                }
            }
        }
    }

    private func pollStatus() {
        guard let client = app.client, let id = flow?.id else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            if let st = await viewModel.pollMCPSignIn(client: client, id: id) {
                flow = st
                if st.state == "done" {
                    notice = String(localized: "授权已完成。")
                    await viewModel.refresh(client: client)
                    MagpieHaptics.success()
                }
            }
        }
    }

    private func submitCallback() {
        guard let client = app.client, let id = flow?.id else { return }
        let url = callbackURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            if await viewModel.submitMCPSignInCallback(client: client, id: id, url: url) {
                callbackURL = ""
                pollStatus()
            }
        }
    }

    private func cancelFlow() {
        guard let client = app.client, let id = flow?.id else { return }
        Task {
            await viewModel.cancelMCPSignIn(client: client, id: id)
            flow = nil
        }
    }

    private func signOut() {
        guard let client = app.client else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            if await viewModel.signOutMCP(client: client, name: serverName) {
                flow = nil
                notice = String(localized: "已退出 \(serverName) 的登录态。")
            }
        }
    }
}

// MARK: - 4. billion-context 压缩与摘要模型设置 Sheet

struct LibraryBiliSettingsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var viewModel: LibraryViewModel

    @State private var settings: BiliSettingsViewDTO?
    @State private var growthText = ""
    @State private var nudge = false
    @State private var summary = false
    @State private var selectedModel = ""
    @State private var philosophy = ""
    @State private var markers = true
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            Form {
                if isLoading {
                    ProgressView(String(localized: "读取 billion-context 配置…"))
                } else if let settings {
                    if let bad = settings.bad, !bad.isEmpty {
                        Section {
                            Text(bad)
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.red)
                        }
                    }

                    Section {
                        LabeledContent(String(localized: "触发压缩增长阈值 (Tokens)")) {
                            TextField("50000", text: $growthText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                        }
                        Toggle(String(localized: "要求 Agent 主动确认压缩 (requireNudge)"), isOn: $nudge)
                            .tint(MagpieTheme.green)
                        Toggle(String(localized: "展示压缩可见标记 (📦/❌)"), isOn: $markers)
                            .tint(MagpieTheme.green)
                    } header: {
                        Text(String(localized: "上下文折叠策略"))
                    }

                    Section {
                        Toggle(String(localized: "启用外部摘要模型"), isOn: $summary)
                            .tint(MagpieTheme.accent)
                        if summary {
                            Picker(String(localized: "摘要模型"), selection: $selectedModel) {
                                Text(String(localized: "保持原配置")).tag("")
                                ForEach(settings.models ?? []) { model in
                                    Text(model.displayName).tag(model.id)
                                }
                            }
                        }
                    } header: {
                        Text(String(localized: "外部摘要"))
                    } footer: {
                        Text(String(localized: "开启后使用指定廉价/快速模型生成压缩摘要，降低主对话模型开销。"))
                    }

                    Section {
                        TextEditor(text: $philosophy)
                            .font(.caption)
                            .frame(minHeight: 80)
                    } header: {
                        Text(String(localized: "自定义压缩原则 (compressPhilosophy)"))
                    } footer: {
                        Text(String(localized: "留空恢复 billion-context 默认压缩提示词。"))
                    }

                    if let path = settings.path, !path.isEmpty {
                        Section(String(localized: "配置文件")) {
                            Text(path)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textMuted)
                                .textSelection(.enabled)
                        }
                    }
                }

                if let notice {
                    Section {
                        Text(notice)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.green)
                    }
                }
            }
            .navigationTitle(String(localized: "billion-context 设置"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        if isSaving { ProgressView().controlSize(.small) } else { Text(String(localized: "保存")).fontWeight(.semibold) }
                    }
                    .disabled(isSaving || isLoading || settings?.bad?.isEmpty == false)
                }
            }
            .task {
                await load()
            }
        }
    }

    private func load() async {
        guard let client = app.client else {
            isLoading = false
            return
        }
        isLoading = true
        if let v = await viewModel.loadBiliSettings(client: client) {
            settings = v
            growthText = (v.growth ?? 0) > 0 ? "\(v.growth ?? 0)" : ""
            nudge = v.nudge ?? false
            summary = v.summary ?? false
            philosophy = v.philosophy ?? ""
            markers = v.markers ?? true
            selectedModel = ""
        }
        isLoading = false
    }

    private func save() {
        guard let client = app.client else { return }
        isSaving = true
        notice = nil
        let growth = Int(growthText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let req = BiliSettingsChangeRequest(
            growth: growth,
            nudge: nudge,
            summary: summary,
            target: nil,
            model: selectedModel.isEmpty ? nil : selectedModel,
            philosophy: philosophy.trimmingCharacters(in: .whitespacesAndNewlines),
            markers: markers
        )
        Task {
            defer { isSaving = false }
            if let updated = await viewModel.saveBiliSettings(client: client, change: req) {
                settings = updated
                let reloaded = updated.reloaded ?? 0
                let running = updated.running ?? 0
                notice = running > 0
                    ? String(localized: "已保存并热重载 \(reloaded)/\(running) 个运行中的实例。")
                    : String(localized: "设置已保存。")
                MagpieHaptics.success()
            }
        }
    }
}

// MARK: - 5. 社区规则与指令共享市场 Sheet（`/api/library/share/*`）

struct LibraryShareMarketSheet: View {
    var initialKind: String = "rules"
    var viewModel: LibraryViewModel

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var kind = "rules"
    @State private var sort = "top"
    @State private var query = ""
    @State private var cards: [LibShareCardDTO] = []
    @State private var selectedPage: LibSharePageDTO?
    @State private var isLoading = false
    @State private var isWorking = false
    @State private var notice: String?
    @State private var primed = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Picker("", selection: $kind) {
                        Text(String(localized: "规则市场")).tag("rules")
                        Text(String(localized: "指令集市场")).tag("instructions")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Picker("", selection: $sort) {
                        Text(String(localized: "热门")).tag("top")
                        Text(String(localized: "最新")).tag("new")
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textMuted)
                    TextField(String(localized: "搜索社区共享的规则或指令…"), text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { Task { await load() } }
                    Button(String(localized: "搜索")) {
                        Task { await load() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MagpieTheme.accent)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

                if let notice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.green)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                }

                if let err = viewModel.errorMessage, !err.isEmpty {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                }

                if isLoading && cards.isEmpty {
                    ProgressView(String(localized: "加载共享市场…"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if cards.isEmpty {
                    ContentUnavailableView(
                        String(localized: "暂无共享内容"),
                        systemImage: "globe",
                        description: Text(String(localized: "可换个关键词重试，或确认服务器允许访问共享市场。"))
                    )
                    .frame(maxHeight: .infinity)
                } else {
                    List {
                        ForEach(cards) { card in
                            cardRow(card)
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .magpiePageBackground()
            .navigationTitle(String(localized: "规则与指令市场"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task {
                guard !primed else { return }
                primed = true
                kind = initialKind
                await load()
            }
            .onChange(of: kind) { _, _ in Task { await load() } }
            .onChange(of: sort) { _, _ in Task { await load() } }
            .sheet(item: $selectedPage) { page in
                shareDetailSheet(page)
            }
        }
    }

    private func cardRow(_ card: LibShareCardDTO) -> some View {
        Button {
            Task { await openDetail(card) }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(card.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MagpieTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    if card.imported?.isEmpty == false {
                        MagpieStatusChip(text: String(localized: "已导入"), color: MagpieTheme.green)
                    }
                }
                if let desc = card.description, !desc.isEmpty {
                    Text(desc)
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .lineLimit(2)
                } else if let excerpt = card.excerpt, !excerpt.isEmpty {
                    Text(excerpt)
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .lineLimit(2)
                }
                HStack(spacing: 8) {
                    if let author = card.author, !author.isEmpty {
                        Text(author)
                    }
                    if let uses = card.uses, uses > 0 {
                        Text("· \(uses) \(String(localized: "次使用"))")
                    }
                    if let likes = card.likes, likes > 0 {
                        Text("· ♥ \(likes)")
                    }
                }
                .font(.caption2)
                .foregroundStyle(MagpieTheme.textMuted)
            }
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
    }

    private func shareDetailSheet(_ page: LibSharePageDTO) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(page.title)
                            .font(.headline)
                            .foregroundStyle(MagpieTheme.textPrimary)
                        if let desc = page.description, !desc.isEmpty {
                            Text(desc)
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textSecondary)
                        }
                        HStack(spacing: 12) {
                            if let author = page.author, !author.isEmpty {
                                Text(author).font(.caption2).foregroundStyle(MagpieTheme.textMuted)
                            }
                            Button {
                                toggleLike(page)
                            } label: {
                                Label(
                                    "\(page.likes ?? 0)",
                                    systemImage: page.liked == true ? "heart.fill" : "heart"
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(page.liked == true ? MagpieTheme.red : MagpieTheme.textSecondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .magpieCard()

                    let contentText = page.item?.rule?.body ?? page.item?.instructions?.text ?? ""
                    if !contentText.isEmpty {
                        Text(contentText)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Button {
                        importItem(page)
                    } label: {
                        HStack {
                            Spacer()
                            if isWorking {
                                ProgressView().controlSize(.small)
                            } else {
                                Label(String(localized: "导入到我的知识库"), systemImage: "square.and.arrow.down")
                                    .font(.subheadline.weight(.semibold))
                            }
                            Spacer()
                        }
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(MagpiePrimaryButtonStyle(tint: MagpieTheme.accent))
                    .disabled(isWorking)
                }
                .padding(16)
            }
            .magpiePageBackground()
            .navigationTitle(String(localized: "共享详情"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "关闭")) { selectedPage = nil }
                }
            }
        }
    }

    private func load() async {
        guard let client = app.client else { return }
        isLoading = true
        let market = await viewModel.listShareMarket(client: client, kind: kind, sort: sort, query: query, page: 1)
        cards = market?.items ?? []
        isLoading = false
    }

    private func openDetail(_ card: LibShareCardDTO) async {
        guard let client = app.client else { return }
        if let page = await viewModel.getSharePage(client: client, kind: kind, id: card.id) {
            selectedPage = page
        }
    }

    private func toggleLike(_ page: LibSharePageDTO) {
        guard let client = app.client else { return }
        let next = !(page.liked == true)
        Task {
            if let newLikes = await viewModel.toggleShareLike(client: client, id: page.id, on: next) {
                var updated = page
                updated.liked = next
                updated.likes = newLikes
                selectedPage = updated
                if let idx = cards.firstIndex(where: { $0.id == page.id }) {
                    cards[idx].liked = next
                    cards[idx].likes = newLikes
                }
            }
        }
    }

    private func importItem(_ page: LibSharePageDTO) {
        guard let client = app.client else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            let ok: Bool
            if kind == "instructions" {
                ok = await viewModel.importSharedInstructions(client: client, id: page.id)
            } else if let rule = page.item?.rule {
                let targetName = (page.free?.isEmpty == false ? page.free! : rule.name)
                ok = await viewModel.saveRule(
                    client: client,
                    old: "",
                    name: targetName,
                    paths: rule.paths ?? [],
                    body: rule.body ?? "",
                    agents: viewModel.activeAgents.map(\.id)
                )
            } else {
                ok = false
            }
            if ok {
                notice = String(localized: "已导入「\(page.title)」。")
                selectedPage = nil
                MagpieHaptics.success()
            }
        }
    }
}
