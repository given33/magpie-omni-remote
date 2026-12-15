import SwiftUI
import UIKit

// MARK: - 上游 Agent CLI / 安装命令 / 漂移 / 断开预览 DTO

/// `GET /api/agents/cli` 响应体。
struct AgentCLIsResponseDTO: Codable, Sendable {
    var agents: [String: AgentCLIDTO]
    var pending: Bool

    init(agents: [String: AgentCLIDTO] = [:], pending: Bool = false) {
        self.agents = agents
        self.pending = pending
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.agents = (try? c.decode([String: AgentCLIDTO].self, forKey: .agents)) ?? [:]
        self.pending = (try? c.decode(Bool.self, forKey: .pending)) ?? false
    }

    enum CodingKeys: String, CodingKey { case agents, pending }
}

/// 单个 Agent 的 CLI 版本、升级途径与路径状态（`agent.CLI`）。
struct AgentCLIDTO: Codable, Sendable, Hashable {
    var version: String?
    var latest: String?
    var via: String?
    var command: String?
    var update: Bool?
    var app: String?
    var admin: Bool?
    var path: String?
    var offPath: Bool?
    var inDesktop: Bool?
    var desktopVersion: String?

    var hasUpdate: Bool { update == true }

    var summaryVersion: String {
        if let version, !version.isEmpty { return "v\(version)" }
        if let app, !app.isEmpty { return "App v\(app)" }
        if let dv = desktopVersion, !dv.isEmpty { return "Desktop v\(dv)" }
        return String(localized: "未检测到版本")
    }
}

/// `GET /api/agents/install` 单个未安装 Agent 及其官方安装命令（`agent.Install`）。
struct AgentInstallDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var icon: String?
    var commands: [AgentInstallCmdDTO]
    var missing: Bool?

    init(id: String, name: String, icon: String? = nil, commands: [AgentInstallCmdDTO] = [], missing: Bool? = nil) {
        self.id = id
        self.name = name
        self.icon = icon
        self.commands = commands
        self.missing = missing
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(String.self, forKey: .id)) ?? ""
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.icon = try? c.decodeIfPresent(String.self, forKey: .icon)
        self.commands = (try? c.decode([AgentInstallCmdDTO].self, forKey: .commands)) ?? []
        self.missing = try? c.decodeIfPresent(Bool.self, forKey: .missing)
    }

    enum CodingKeys: String, CodingKey { case id, name, icon, commands, missing }
}

struct AgentInstallCmdDTO: Codable, Sendable, Identifiable, Hashable {
    var via: String
    var command: String
    var admin: String?

    var id: String { "\(via)|\(command)" }
}

/// `GET /api/drift` 单个 Agent 的实时配置漂移详情（`agent.Drift`）。
struct AgentDriftDetailDTO: Codable, Sendable, Hashable {
    var kind: String?
    var field: String?
    var now: String?
    var want: String?
    var detail: String?
    var addr: String?
    var move: String?

    var kindTitle: String {
        switch kind ?? "" {
        case "unwired": return String(localized: "配置已脱离网关")
        case "outside": return String(localized: "被外部环境变量覆盖")
        case "replaced": return String(localized: "模型已被替换为自带值")
        case "bypassed": return String(localized: "调用未经过网关")
        case "unreachable": return String(localized: "网关地址不可达")
        case "proxied": return String(localized: "网关流量被代理拦截")
        default: return String(localized: "配置发生漂移")
        }
    }
}

/// `GET /api/agents/preview/{id}` 响应体。
struct AgentDisconnectPreviewDTO: Codable, Sendable, Hashable {
    var changes: [AgentPreviewFileDTO]
    var revision: String?
    var error: String?

    init(changes: [AgentPreviewFileDTO] = [], revision: String? = nil, error: String? = nil) {
        self.changes = changes
        self.revision = revision
        self.error = error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.changes = (try? c.decode([AgentPreviewFileDTO].self, forKey: .changes)) ?? []
        self.revision = try? c.decodeIfPresent(String.self, forKey: .revision)
        self.error = try? c.decodeIfPresent(String.self, forKey: .error)
    }

    enum CodingKeys: String, CodingKey { case changes, revision, error }
}

struct AgentPreviewFileDTO: Codable, Sendable, Identifiable, Hashable {
    var path: String
    var removed: Bool?
    var created: Bool?
    var lines: [AgentPreviewLineDTO]?

    var id: String { path }
}

struct AgentPreviewLineDTO: Codable, Sendable, Identifiable, Hashable {
    var op: String
    var text: String
    var was: String?

    var id: String { "\(op)|\(text)|\(was ?? "")" }
}

// MARK: - Agent CLI 版本管理 & 未安装 Agent 安装指引 Sheet

struct AgentCLIManagerSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var viewModel: AgentsViewModel

    @State private var updatingID: String?
    @State private var copiedCommand: String?
    @State private var statusMessage: String?

    private var installedAgents: [AgentDTO] { app.state?.agents ?? [] }

    private var sortedCLIKeys: [String] {
        let knownOrder = installedAgents.map(\.id)
        let extra = viewModel.clis.keys.filter { !knownOrder.contains($0) }.sorted()
        let ordered = knownOrder.filter { viewModel.clis[$0] != nil } + extra
        return ordered.sorted { lhs, rhs in
            let lUp = viewModel.clis[lhs]?.hasUpdate == true
            let rUp = viewModel.clis[rhs]?.hasUpdate == true
            if lUp != rUp { return lUp }
            return false
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.green)
                    }
                }

                if let error = viewModel.saveError, !error.isEmpty {
                    Section {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }

                Section {
                    if viewModel.isLoadingCLIs && viewModel.clis.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(String(localized: "正在检测各 Agent CLI 版本…"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textMuted)
                        }
                    } else if sortedCLIKeys.isEmpty {
                        Text(String(localized: "暂未检测到可管理的 Agent CLI。"))
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.textMuted)
                    } else {
                        ForEach(sortedCLIKeys, id: \.self) { agentID in
                            if let cli = viewModel.clis[agentID] {
                                cliRow(agentID: agentID, cli: cli)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(String(localized: "已检测到的 Agent CLI"))
                        if viewModel.clisPending {
                            Spacer()
                            ProgressView().controlSize(.mini)
                        }
                    }
                } footer: {
                    Text(String(localized: "更新将使用服务器当初安装该 CLI 的包管理器（npm / bun / pnpm / brew / 自带更新器）执行。"))
                }

                if !viewModel.installs.isEmpty {
                    Section {
                        ForEach(viewModel.installs) { item in
                            installRow(item)
                        }
                    } header: {
                        Text(String(localized: "安装其他支持的 Agent"))
                    } footer: {
                        Text(String(localized: "点击命令即可复制到剪贴板，在服务器终端执行安装后重新扫描即可自动接入。"))
                    }
                }
            }
            .navigationTitle(String(localized: "Agent CLI 与安装"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await reload() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoadingCLIs)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task {
                await reload()
            }
        }
    }

    private func cliRow(agentID: String, cli: AgentCLIDTO) -> some View {
        let agent = installedAgents.first { $0.id == agentID }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                MagpieIconView(
                    icon: agent?.icon ?? agentID,
                    name: agent?.name ?? agentID,
                    size: 28,
                    cornerRadius: 6
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(agent?.name ?? agentID)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(MagpieTheme.textPrimary)

                        if cli.hasUpdate, let latest = cli.latest, !latest.isEmpty {
                            MagpieStatusChip(text: "→ v\(latest)", color: MagpieTheme.amber)
                        }
                    }

                    HStack(spacing: 5) {
                        Text(cli.summaryVersion)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textSecondary)
                        if let via = cli.via, !via.isEmpty {
                            Text("· \(via)")
                                .font(.caption2)
                                .foregroundStyle(MagpieTheme.textMuted)
                        }
                    }
                }

                Spacer(minLength: 6)

                if cli.hasUpdate {
                    Button {
                        upgrade(agentID)
                    } label: {
                        if updatingID == agentID {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "升级"))
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(updatingID != nil)
                }
            }

            if cli.offPath == true {
                Text(String(localized: "提示：CLI 位于非默认终端 PATH（\(cli.path ?? "")），终端中直接输入命令可能找不到。"))
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.amber)
            } else if cli.inDesktop == true {
                Text(String(localized: "由桌面客户端内置提供（无独立 CLI）"))
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textMuted)
            }

            if let cmd = cli.command, !cmd.isEmpty, cli.hasUpdate {
                Button {
                    copy(cmd)
                } label: {
                    HStack(spacing: 6) {
                        Text(cmd)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textMuted)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: copiedCommand == cmd ? "checkmark" : "doc.on.doc")
                            .font(.caption2)
                            .foregroundStyle(copiedCommand == cmd ? MagpieTheme.green : MagpieTheme.textMuted)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 3)
    }

    private func installRow(_ item: AgentInstallDTO) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                MagpieIconView(icon: item.icon ?? item.id, name: item.name, size: 22, cornerRadius: 5)
                Text(item.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(MagpieTheme.textPrimary)
                if item.missing == true {
                    MagpieStatusChip(text: String(localized: "缺少 CLI"), color: MagpieTheme.amber)
                }
            }

            ForEach(item.commands) { cmd in
                Button {
                    copy(cmd.command)
                } label: {
                    HStack(spacing: 8) {
                        Text(cmd.via)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(MagpieTheme.pill, in: Capsule())
                            .foregroundStyle(MagpieTheme.textSecondary)
                        Text(cmd.command)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: copiedCommand == cmd.command ? "checkmark" : "doc.on.doc")
                            .font(.caption2)
                            .foregroundStyle(copiedCommand == cmd.command ? MagpieTheme.green : MagpieTheme.accent)
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 3)
    }

    private func reload() async {
        guard let client = app.client else { return }
        await viewModel.loadCLIs(client: client)
        await viewModel.loadInstalls(client: client)
        if viewModel.clisPending {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled {
                await viewModel.loadCLIs(client: client)
            }
        }
    }

    private func upgrade(_ agentID: String) {
        guard let client = app.client else { return }
        updatingID = agentID
        statusMessage = nil
        Task {
            defer { updatingID = nil }
            if let updated = await viewModel.updateCLI(client: client, id: agentID) {
                statusMessage = String(localized: "已更新 \(agentID) 至 \(updated.summaryVersion)。")
                await app.refresh()
                MagpieHaptics.success()
            }
        }
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        copiedCommand = text
        MagpieHaptics.light()
    }
}

// MARK: - 断开接入前的配置文件变更预览 Sheet

struct AgentDisconnectPreviewSheet: View {
    let agent: AgentDTO
    var viewModel: AgentsViewModel
    let onConfirmDisconnect: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var preview: AgentDisconnectPreviewDTO?
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(String(localized: "正在生成配置文件变更预览…"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textMuted)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 32)
                    } else if let preview {
                        if let err = preview.error, !err.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundStyle(MagpieTheme.amber)
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(MagpieTheme.textSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .magpieCard(padding: 12)
                        }

                        if preview.changes.isEmpty {
                            Text(String(localized: "未检测到需要改写的文件差异，或该 Agent 仅恢复默认状态。"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .magpieCard(padding: 14)
                        } else {
                            ForEach(preview.changes) { file in
                                fileChangeCard(file)
                            }
                        }

                        Button(role: .destructive) {
                            onConfirmDisconnect()
                            dismiss()
                        } label: {
                            Label(String(localized: "确认断开 \(agent.name)"), systemImage: "bolt.slash.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(MagpieTheme.red)
                        .background(MagpieTheme.redSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.top, 4)
                    }
                }
                .padding(16)
            }
            .magpiePageBackground()
            .navigationTitle(String(localized: "断开变更预览"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "关闭")) { dismiss() }
                }
            }
            .task {
                guard let client = app.client else {
                    isLoading = false
                    return
                }
                preview = await viewModel.fetchDisconnectPreview(client: client, id: agent.id)
                isLoading = false
            }
        }
    }

    private func fileChangeCard(_ file: AgentPreviewFileDTO) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text.fill")
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.accent)
                Text(file.path)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(MagpieTheme.textPrimary)
                    .lineLimit(2)
                Spacer()
                if file.removed == true {
                    MagpieStatusChip(text: String(localized: "删除文件"), color: MagpieTheme.red)
                } else if file.created == true {
                    MagpieStatusChip(text: String(localized: "新建文件"), color: MagpieTheme.green)
                }
            }

            if let lines = file.lines, !lines.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(lines) { line in
                        if line.op == "~", let was = line.was {
                            diffLine(prefix: "-", text: was, color: MagpieTheme.red)
                            diffLine(prefix: "+", text: line.text, color: MagpieTheme.green)
                        } else {
                            diffLine(
                                prefix: line.op,
                                text: line.text,
                                color: line.op == "-" ? MagpieTheme.red : (line.op == "+" ? MagpieTheme.green : MagpieTheme.textSecondary)
                            )
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .magpieCard(padding: 12)
    }

    private func diffLine(prefix: String, text: String, color: Color) -> some View {
        Text("\(prefix) \(text)")
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(color)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
