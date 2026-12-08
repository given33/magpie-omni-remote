import SwiftUI
import UIKit

/// Agent 详情：字段编辑器（model / effort / opus / sonnet …），支持切换模型、接入控制与行操作。
struct AgentDetailView: View {
    let agentID: String
    @Environment(AppModel.self) private var app
    @State private var actionVM = AgentsViewModel()
    @State private var actionMessage: String?
    @State private var showingDisconnectPreview = false
    private var liveDrift: AgentDriftDetailDTO? { actionVM.drifts[agentID] }

    private var agent: AgentDTO? {
        app.state?.agents.first { $0.id == agentID }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let agent {
                    // MARK: - Agent 头部概要卡片
                    headerCard(agent)

                    NavigationLink(value: AgentModelsRoute(agentID: agentID)) {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(MagpieTheme.purple.opacity(0.13))
                                    .frame(width: 34, height: 34)
                                Image(systemName: "square.grid.2x2.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(MagpieTheme.purple)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(localized: "模型列表"))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                if let mc = agent.models,
                                   let menu = mc.menu, menu > 0,
                                   let shown = mc.shown, shown > menu {
                                    Text(String(localized: "当前显示 \(shown) 个模型，菜单上限前 \(menu) 个"))
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(MagpieTheme.amber)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            Spacer(minLength: 6)

                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(MagpieTheme.textMuted)
                        }
                        .magpieCard(padding: 13)
                    }
                    .buttonStyle(MagpiePressableStyle())

                    actionGrid(agent)

                    if let actionMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                            Text(actionMessage)
                            Spacer(minLength: 0)
                        }
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .magpieCard(padding: 12)
                    }

                    AgentRuntimeSwitchesCard(
                        agent: agent,
                        actionVM: actionVM,
                        onMessage: { actionMessage = $0 }
                    )

                    upstreamAgentHintsCard(agent)

                    // MARK: - 字段列表卡片
                    if !agent.fields.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(String(localized: "配置字段"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(MagpieTheme.textSecondary)

                            VStack(spacing: 0) {
                                ForEach(Array(agent.fields.enumerated()), id: \.element.id) { index, field in
                                    AgentPluginSettingRow(
                                        agentID: agentID,
                                        field: field,
                                        actionVM: actionVM,
                                        onMessage: { actionMessage = $0 }
                                    )

                                    if index < agent.fields.count - 1 {
                                        Divider()
                                            .background(MagpieTheme.borderSubtle)
                                    }
                                }
                            }
                            .magpieCard(padding: 0)
                        }
                    }

                    // MARK: - 高级设置（用户自己的字段）
                    if let own = agent.own, !own.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(String(localized: "高级设置"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(MagpieTheme.textSecondary)

                            VStack(spacing: 0) {
                                ForEach(Array(own.enumerated()), id: \.element.id) { index, field in
                                    AgentPluginSettingRow(
                                        agentID: agentID,
                                        field: field,
                                        actionVM: actionVM,
                                        onMessage: { actionMessage = $0 }
                                    )

                                    if index < own.count - 1 {
                                        Divider()
                                            .background(MagpieTheme.borderSubtle)
                                    }
                                }
                            }
                            .magpieCard(padding: 0)
                        }
                    }

                    // MARK: - Agent 环境变量管理
                    AgentEnvSectionView(agentID: agentID)

                    if agent.cliMissing == true {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text(String(localized: "已找到配置文件，但未检测到对应的 CLI。安装后即可通过 magpie 启动。"))
                                .font(.caption)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(MagpieTheme.amber)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .magpieCard(padding: 12)
                    }

                    // MARK: - 配置文件路径信息
                    if let path = agent.path {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.text")
                                .font(.caption)
                            Text(String(localized: "配置源：\(path)"))
                                .font(.caption)
                        }
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .padding(.bottom, 28)
            .magpieReadableContent()
        }
        .magpiePageBackground()
        .navigationTitle(agent?.name ?? String(localized: "Agent"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task {
                        await app.refresh()
                        if let client = app.client {
                            await actionVM.loadDrifts(client: client, app: app)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(String(localized: "刷新状态"))
            }
        }
        .task(id: app.activationToken) {
            actionVM.drifts = [:]
            if let client = app.client {
                await actionVM.loadDrifts(client: client, app: app)
            }
        }
        .sheet(isPresented: $showingDisconnectPreview) {
            if let agent {
                AgentDisconnectPreviewSheet(agent: agent, viewModel: actionVM) {
                    agentAction(agent.id, action: "disconnect")
                }
            }
        }
    }

    // MARK: - 行操作
    private func actionGrid(_ agent: AgentDTO) -> some View {
        let canOpen = (agent.command?.isEmpty == false) || (agent.launch?.isEmpty == false)
        let canCopy = canOpen || (agent.typed?.isEmpty == false) || !agent.id.isEmpty
        return VStack(spacing: 8) {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                spacing: 8
            ) {
                actionButton(
                    String(localized: "打开终端"),
                    icon: "terminal.fill",
                    tint: canOpen ? MagpieTheme.accent : MagpieTheme.textMuted,
                    enabled: canOpen
                ) {
                    openAgent(agent)
                }
                actionButton(
                    String(localized: "复制命令"),
                    icon: "doc.on.doc.fill",
                    tint: Color(hex: "0284c7"),
                    enabled: canCopy
                ) {
                    copyCommand(agent)
                }
                actionButton(
                    String(localized: "重启"),
                    icon: "arrow.clockwise",
                    tint: MagpieTheme.amber
                ) {
                    restartAgent(agent)
                }
                if agent.wired == true {
                    actionButton(
                        String(localized: "断开离线副本"),
                        icon: "wifi.slash",
                        tint: MagpieTheme.red
                    ) {
                        disconnectOffline(agent)
                    }
                } else {
                    actionButton(
                        String(localized: "接入 magpie"),
                        icon: "bolt.fill",
                        tint: MagpieTheme.green
                    ) {
                        agentAction(agent.id, action: "connect")
                    }
                }
            }

            if agent.wired == true {
                actionButton(
                    String(localized: "预览断开文件变更"),
                    icon: "doc.text.magnifyingglass",
                    tint: MagpieTheme.textSecondary
                ) {
                    showingDisconnectPreview = true
                }
            }

            if agent.drift?.field != nil || liveDrift != nil {
                actionButton(
                    String(localized: "重新应用配置"),
                    icon: "arrow.counterclockwise",
                    tint: MagpieTheme.drift
                ) {
                    agentAction(agent.id, action: "reapply")
                }
            }
        }
    }

    private func actionButton(
        _ title: String,
        icon: String,
        tint: Color,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .foregroundStyle(tint)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(tint.opacity(0.14), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.72)
    }

    private func openAgent(_ agent: AgentDTO) {
        guard let client = app.client else { return }
        Task {
            if await actionVM.openAgent(client: client, id: agent.id) {
                actionMessage = String(localized: "已在服务器上打开 \(agent.name)。")
            } else {
                actionMessage = actionVM.saveError
            }
        }
    }

    private func copyCommand(_ agent: AgentDTO) {
        let command = agent.command ?? agent.launch ?? agent.typed ?? agent.id
        guard !command.isEmpty else {
            actionMessage = String(localized: "没有可复制的启动命令。")
            return
        }
        UIPasteboard.general.string = command
        actionMessage = String(localized: "启动命令已复制：\(command)")
        MagpieHaptics.success()
    }

    private func restartAgent(_ agent: AgentDTO) {
        guard let client = app.client else { return }
        Task {
            if await actionVM.restartAgent(client: client, id: agent.id) {
                await app.refresh()
                actionMessage = String(localized: "已请求重启 \(agent.name)。")
                MagpieHaptics.success()
            } else {
                actionMessage = actionVM.saveError
            }
        }
    }

    private func disconnectOffline(_ agent: AgentDTO) {
        guard let client = app.client else { return }
        Task {
            if await actionVM.disconnectOffline(client: client, id: agent.id) {
                await app.refresh()
                actionMessage = String(localized: "已断开离线副本。")
                MagpieHaptics.success()
            } else {
                actionMessage = actionVM.saveError
            }
        }
    }

    private func agentAction(_ id: String, action: String) {
        guard let client = app.client else { return }
        Task {
            do {
                let newState: StateDTO = try await client.send(
                    .post("/api/agents/\(action)/\(id)"),
                    as: StateDTO.self
                )
                app.apply(newState, from: client)
                actionMessage = String(localized: "操作已完成。")
                MagpieHaptics.success()
            } catch {
                actionMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    // MARK: - 上游 Agent 同步隔离 / 联动 / 实时漂移卡片
    @ViewBuilder
    private func upstreamAgentHintsCard(_ agent: AgentDTO) -> some View {
        let isHereOnly = (app.state?.settings?.agentsHere ?? []).contains(agent.id)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "模型选型仅保留在本机"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Text(String(localized: "开启后该 Agent 的模型与参数不参与跨设备云同步"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { isHereOnly },
                    set: { on in
                        guard let client = app.client else { return }
                        Task {
                            if await actionVM.setAgentHere(client: client, app: app, agentID: agent.id, on: on) {
                                actionMessage = on
                                    ? String(localized: "已将该 Agent 设为仅本机保留。")
                                    : String(localized: "已恢复该 Agent 参与跨设备同步。")
                            } else {
                                actionMessage = actionVM.saveError
                            }
                        }
                    }
                ))
                .labelsHidden()
                .tint(MagpieTheme.accent)
            }

            if let menuIn = agent.menuIn, !menuIn.isEmpty {
                Divider().background(MagpieTheme.borderSubtle)
                HStack(spacing: 8) {
                    Image(systemName: agent.menuOff == true ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .foregroundStyle(agent.menuOff == true ? MagpieTheme.amber : MagpieTheme.cyan)
                    Text(
                        agent.menuOff == true
                            ? String(localized: "该 Agent 的模型菜单依托于 \(menuIn)，请先接入或开启 \(menuIn)。")
                            : String(localized: "该 Agent 的模型菜单由 \(menuIn) 的列表提供。")
                    )
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textSecondary)
                }
            }

            if let along = agent.along, !along.isEmpty {
                Divider().background(MagpieTheme.borderSubtle)
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.accent)
                    Text(String(localized: "同步联动：\(along.joined(separator: "、"))"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
            }

            if let drift = liveDrift {
                Divider().background(MagpieTheme.borderSubtle)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.drift)
                        Text(drift.kindTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MagpieTheme.drift)
                    }
                    if let detail = drift.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.textSecondary)
                    }
                    if let move = drift.move, !move.isEmpty {
                        Text(String(localized: "建议切换到网关地址：\(move)"))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textMuted)
                    }
                }
            }
        }
        .magpieCard(padding: 13)
    }

    // MARK: - 头部概要
    private func headerCard(_ agent: AgentDTO) -> some View {
        HStack(spacing: 14) {
            MagpieIconView(icon: agent.icon, name: agent.name, size: 48, cornerRadius: 10)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(agent.name)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(MagpieTheme.textPrimary)

                    if agent.wired == true {
                        Text(String(localized: "已接入 magpie"))
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(MagpieTheme.greenSoft)
                            .foregroundStyle(MagpieTheme.green)
                            .clipShape(Capsule())
                    }
                }

                if let command = agent.command {
                    Text(command)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
            }
            Spacer()
        }
        .magpieCard()
    }

    // MARK: - 单个字段行
    private func fieldRow(_ field: FieldDTO) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(field.label)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(MagpieTheme.textPrimary)
                Text(field.key)
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textSecondary)
            }

            Spacer()

            Text(field.value.isEmpty ? String(localized: "默认") : field.value)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(field.value.isEmpty ? MagpieTheme.textMuted : MagpieTheme.accent)
                .lineLimit(1)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(MagpieTheme.textMuted)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}
