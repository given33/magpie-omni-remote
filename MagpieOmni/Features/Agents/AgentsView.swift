import SwiftUI
import UIKit
import SwiftData

/// Agents 页：1:1 对齐官方 Web / 客户端设计。
/// 支持 Profiles 预设切换与创建、Wired 接入控制、一键修复配置漂移（Reapply）。
struct AgentsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.magpieEmbeddedNavigation) private var embedded
    @Namespace private var zoomNamespace
    @State private var viewModel = AgentsViewModel()
    @State private var isRescanning = false
    @State private var showSaveProfileSheet = false
    @State private var newProfileName = ""
    @State private var actionError: String?
    @State private var renamingProfile: String?
    @State private var renameProfileText = ""
    @State private var showingAgentOrder = false
    @State private var showingCLIManager = false
    @State private var navPath = NavigationPath()
    @State private var didPushInitialAgent = false

    // Each panel can render as soon as its activation request finishes.
    private var panelUsage: [UsageGroupDTO] { app.prefetchedUsage30d?.agents ?? viewModel.usageAgents }
    private var panelGroups: [GroupDTO] { app.prefetchedGroups?.groups ?? viewModel.groups }
    private var panelQuotas: [QuotaItemDTO] { app.prefetchedQuotas ?? viewModel.quotas }

    private var agents: [AgentDTO] { app.state?.agents ?? [] }
    private var profiles: [ProfileDTO] { app.state?.profiles ?? [] }

    var body: some View {
        if embedded {
            pageContent
        } else {
            NavigationStack(path: $navPath) { pageContent }
        }
    }

    private var pageContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let error = actionError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(error)
                    }
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .magpieCard()
                }

                // MARK: - CLI 落后更新提示条
                if let behind = app.state?.cliBehind, !behind.isEmpty {
                    Button {
                        showingCLIManager = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundStyle(MagpieTheme.amber)
                            Text(String(localized: "检测到 CLI 版本（\(behind)）落后于服务端"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(MagpieTheme.textPrimary)
                            Spacer()
                            Text(String(localized: "查看升级"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(MagpieTheme.accent)
                        }
                        .magpieCard(padding: 12)
                    }
                    .buttonStyle(.plain)
                }

                // MARK: - Profiles 快照方案横滑栏（对齐原版）
                profilesSection

                // MARK: - Agent 列表卡片
                if agents.isEmpty {
                    emptyState
                } else {
                    MagpieGlassGroup(spacing: 12) {
                        LazyVStack(spacing: 12) {
                            ForEach(agents) { agent in
                                NavigationLink(value: AgentRoute(id: agent.id)) {
                                    AgentCard(
                                        agent: agent,
                                        onReapply: {
                                            agentAction(agent.id, action: "reapply")
                                        },
                                        onToggleWired: { turnOn in
                                            agentAction(agent.id, action: turnOn ? "connect" : "disconnect")
                                        },
                                        onOpen: {
                                            openAgent(agent)
                                        },
                                        onCopyCommand: {
                                            copyCommand(agent)
                                        },
                                        onRestart: {
                                            restartAgent(agent)
                                        },
                                        onDisconnectOffline: {
                                            disconnectOffline(agent)
                                        }
                                    )
                                }
                                .magpieZoomSource(id: agent.id, in: zoomNamespace)
                                .buttonStyle(.plain)
                                .transition(.magpieContent)
                            }
                        }
                    }
                    .animation(.spring(response: 0.34, dampingFraction: 0.86), value: agents.map(\.id))
                }

                if !panelQuotas.isEmpty {
                    quotaPanel
                }
                if !panelGroups.isEmpty {
                    routingPanel
                }
                if !panelUsage.isEmpty {
                    usagePanel
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .padding(.bottom, 28)
            .magpieReadableContent()
        }
        .magpiePageBackground()
        .navigationTitle(String(localized: "Agents"))
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .navigationDestination(for: AgentRoute.self) { route in
            AgentDetailView(agentID: route.id)
                .magpieZoomDestination(id: route.id, in: zoomNamespace)
        }
        .navigationDestination(for: AgentModelsRoute.self) { route in
            AgentModelsView(agentID: route.agentID)
        }
        .navigationDestination(for: PickerRoute.self) { route in
            ModelPickerView(agentID: route.agentID, fieldKey: route.fieldKey)
        }
        .refreshable {
            await app.refresh()
            if let client = app.client {
                await viewModel.loadPanels(client: client, app: app, force: true)
                await viewModel.loadDrifts(client: client, app: app)
            }
        }
        .task {
            #if DEBUG || targetEnvironment(simulator)
            if !embedded, !didPushInitialAgent,
               let id = ProcessInfo.processInfo.environment["MAGPIE_DEV_AGENT_ID"],
               !id.isEmpty {
                didPushInitialAgent = true
                try? await Task.sleep(for: .milliseconds(450))
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    var path = NavigationPath()
                    path.append(AgentRoute(id: id))
                    if let pickerField = ProcessInfo.processInfo.environment["MAGPIE_DEV_PICKER_FIELD"],
                       !pickerField.isEmpty {
                        path.append(PickerRoute(agentID: id, fieldKey: pickerField))
                    }
                    navPath = path
                }
            }
            #endif
        }
        .task(id: app.client.map(ObjectIdentifier.init)) {
            if let client = app.client {
                await viewModel.loadPanels(client: client, app: app)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    app.showingServerSwitcher = true
                } label: {
                    MagpieLogoView(size: 22, showText: false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "多服务器管理"))
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        rescanAgents()
                    } label: {
                        Label(String(localized: "重新扫描 Agent"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(isRescanning)
                    Button {
                        showingCLIManager = true
                    } label: {
                        Label(String(localized: "CLI 版本与安装…"), systemImage: "terminal.fill")
                    }
                    Button {
                        if let client = app.client {
                            Task { await viewModel.loadDrifts(client: client, app: app) }
                        }
                    } label: {
                        Label(String(localized: "立即检查配置漂移"), systemImage: "stethoscope")
                    }
                    Divider()
                    Button {
                        showingAgentOrder = true
                    } label: {
                        Label(String(localized: "调整 Agent 顺序…"), systemImage: "arrow.up.arrow.down")
                    }
                } label: {
                    if isRescanning {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "ellipsis.circle")
                            .font(.body.weight(.medium))
                    }
                }
                .accessibilityLabel(String(localized: "Agent 操作"))
            }
        }
        .sheet(isPresented: $showSaveProfileSheet) {
            saveProfileSheet
        }
        .alert(
            String(localized: "重命名快照"),
            isPresented: Binding(
                get: { renamingProfile != nil },
                set: { if !$0 { renamingProfile = nil } }
            )
        ) {
            TextField(String(localized: "新的快照名称"), text: $renameProfileText)
            Button(String(localized: "取消"), role: .cancel) { renamingProfile = nil }
            Button(String(localized: "保存")) {
                if let from = renamingProfile {
                    renameProfile(from: from, to: renameProfileText)
                }
                renamingProfile = nil
            }
        }
        .sheet(isPresented: $showingCLIManager) {
            AgentCLIManagerSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $showingAgentOrder) {
            MagpieOrderSheet(
                title: String(localized: "Agent 顺序"),
                footerText: String(localized: "按住右侧手柄拖动调整顺序，决定 Agents 页与菜单栏面板的展示顺序。"),
                items: agents.map { agent in
                    MagpieOrderItem(
                        id: agent.id,
                        title: agent.name,
                        subtitle: agent.id,
                        icon: agent.icon,
                        iconName: agent.name
                    )
                }
            ) { order in
                await arrangeAgents(order)
            }
        }
    }

    private func arrangeAgents(_ order: [String]) async -> String? {
        guard let client = app.client else { return String(localized: "未连接到服务器") }
        do {
            let body = AgentArrangeRequest(order: order, preserving: app.state?.settings)
            let data = try await client.sendData(try Endpoint.post("/api/agents/arrange", body: body))
            if let updatedSettings = try? JSONDecoder().decode(SettingsDTO.self, from: data) {
                app.syncSettings(updatedSettings, from: client)
                app.applyAgentOrder(updatedSettings.agentOrder ?? order, from: client)
            } else {
                await app.refresh()
            }
            MagpieHaptics.success()
            return nil
        } catch {
            let message = (error as? APIError)?.errorDescription ?? error.localizedDescription
            actionError = message
            return message
        }
    }

    // MARK: - 行操作
    private func openAgent(_ agent: AgentDTO) {
        guard let client = app.client else { return }
        Task {
            if !(await viewModel.openAgent(client: client, id: agent.id)) {
                actionError = viewModel.saveError
            }
        }
    }

    private func copyCommand(_ agent: AgentDTO) {
        let command = agent.command ?? agent.launch ?? agent.typed
        guard let command, !command.isEmpty else {
            actionError = String(localized: "这个 Agent 没有可复制的启动命令。")
            return
        }
        UIPasteboard.general.string = command
        MagpieHaptics.success()
    }

    private func restartAgent(_ agent: AgentDTO) {
        guard let client = app.client else { return }
        Task {
            if await viewModel.restartAgent(client: client, id: agent.id) {
                await app.refresh()
                MagpieHaptics.success()
            } else {
                actionError = viewModel.saveError
            }
        }
    }

    private func disconnectOffline(_ agent: AgentDTO) {
        guard let client = app.client else { return }
        Task {
            if await viewModel.disconnectOffline(client: client, id: agent.id) {
                await app.refresh()
                MagpieHaptics.success()
            } else {
                actionError = viewModel.saveError
            }
        }
    }

    // MARK: - 配额面板
    private var quotaPanel: some View {
        let displayedQuotas = Array(panelQuotas.prefix(6))
        return VStack(alignment: .leading, spacing: 8) {
            MagpieSectionLabel(
                title: String(localized: "服务商配额"),
                detail: "\(displayedQuotas.count)"
            )

            VStack(spacing: 0) {
                ForEach(Array(displayedQuotas.enumerated()), id: \.offset) { item in
                    let index = item.offset
                    let quota = item.element
                    HStack(spacing: 10) {
                        MagpieIconView(icon: quota.icon ?? quota.provider, name: quota.name, size: 28, cornerRadius: 6)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                Text(quota.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                    .lineLimit(1)
                                if let balance = quota.balance, !balance.isEmpty {
                                    MagpieStatusChip(text: balance, color: MagpieTheme.green)
                                }
                            }

                            if let window = quota.windows?.first {
                                let winTitle = MagpieQuotaFormat.localizedWindow(name: window.name, periodLabel: window.periodLabel).title
                                HStack(spacing: 6) {
                                    Text(winTitle)
                                        .font(.system(size: 10))
                                        .foregroundStyle(MagpieTheme.textSecondary)
                                    ProgressView(value: min(window.percentUsed, 100), total: 100)
                                        .tint(window.percentUsed > 80 ? MagpieTheme.red : MagpieTheme.accent)
                                    Text(String(format: "%.0f%%", window.percentUsed))
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(MagpieTheme.textSecondary)
                                }
                            } else {
                                Text(quota.user.map { "\(quota.provider) · \(MagpiePrivacyMask.maskAccount($0, isMasked: true))" } ?? quota.provider)
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.textSecondary)
                            }
                        }

                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if index < displayedQuotas.count - 1 {
                        Divider().background(MagpieTheme.borderSubtle).padding(.leading, 52)
                    }
                }
            }
            .magpieCard(padding: 0)
        }
    }

    // MARK: - 路由面板
    private var routingPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            MagpieSectionLabel(
                title: String(localized: "路由组"),
                detail: "\(panelGroups.count)"
            )

            VStack(spacing: 0) {
                ForEach(Array(panelGroups.prefix(4).enumerated()), id: \.element.id) { item in
                    let index = item.offset
                    let group = item.element
                    HStack(spacing: 10) {
                        Image(systemName: group.isAuto ? "wand.and.stars" : "square.3.layers.3d")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(group.isAuto ? MagpieTheme.accent : MagpieTheme.cyan)
                            .frame(width: 30, height: 30)
                            .background(MagpieTheme.pill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(MagpieTheme.textPrimary)
                                .lineLimit(1)
                            Text("\(group.members?.count ?? 0) 个成员")
                                .font(.caption2)
                                .foregroundStyle(MagpieTheme.textSecondary)
                        }

                        Spacer()

                        Text(group.routingDisplayName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(MagpieTheme.accentSoft)
                            .foregroundStyle(MagpieTheme.accent)
                            .clipShape(Capsule())
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if index < min(panelGroups.count, 4) - 1 {
                        Divider().background(MagpieTheme.borderSubtle).padding(.leading, 54)
                    }
                }
            }
            .magpieCard(padding: 0)
        }
    }

    // MARK: - 用量面板
    private var usagePanel: some View {
        let agents = panelUsage.sorted { $0.totalTokens > $1.totalTokens }
        return VStack(alignment: .leading, spacing: 8) {
            MagpieSectionLabel(
                title: String(localized: "Agent 用量"),
                detail: String(localized: "最近 30 天")
            )

            VStack(spacing: 0) {
                ForEach(Array(agents.prefix(5).enumerated()), id: \.offset) { item in
                    let index = item.offset
                    let group = item.element
                    HStack(spacing: 10) {
                        MagpieIconView(icon: group.icon, name: group.displayName, size: 28, cornerRadius: 6)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.displayName)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(MagpieTheme.textPrimary)
                                .lineLimit(1)
                            Text("\(group.calls ?? 0) 次调用")
                                .font(.caption2)
                                .foregroundStyle(MagpieTheme.textSecondary)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(UsageDTO.formatTokens(group.totalTokens))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textPrimary)
                            Text(group.formattedCost(in: app.currency))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(MagpieTheme.green)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if index < min(agents.count, 5) - 1 {
                        Divider().background(MagpieTheme.borderSubtle).padding(.leading, 52)
                    }
                }
            }
            .magpieCard(padding: 0)
        }
    }

    // MARK: - Profiles 横滑栏
    private var profilesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "方案快照"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textSecondary)

                Spacer()

                Button {
                    newProfileName = ""
                    showSaveProfileSheet = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                        Text(String(localized: "保存快照"))
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(MagpieTheme.accent)
                }
            }
            .padding(.horizontal, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(profiles) { profile in
                        Button {
                            useProfile(profile.name)
                        } label: {
                            HStack(spacing: 6) {
                                if profile.inUse == true {
                                    MagpiePulseDot(color: MagpieTheme.accent)
                                }
                                Text(profile.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                if let summary = profile.summary {
                                    Text(summary)
                                        .font(.caption2)
                                        .foregroundStyle(profile.inUse == true ? MagpieTheme.accent : MagpieTheme.textSecondary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }
                            .magpieChip(isSelected: profile.inUse == true)
                            .frame(maxWidth: 250, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                renamingProfile = profile.name
                                renameProfileText = profile.name
                            } label: {
                                Label(String(localized: "重命名快照…"), systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                deleteProfile(profile.name)
                            } label: {
                                Label(String(localized: "删除快照"), systemImage: "trash")
                            }
                        }
                    }

                    Button {
                        newProfileName = ""
                        showSaveProfileSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                            Text(String(localized: "新建"))
                        }
                        .magpieChip(isSelected: false)
                    }
                    .buttonStyle(.plain)
                }
            }
            .scrollClipDisabled()
        }
    }

    private var saveProfileSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "例如 Work / CodeReview"), text: $newProfileName)
                } header: {
                    Text(String(localized: "快照名称"))
                }
            }
            .navigationTitle(String(localized: "保存当前快照"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { showSaveProfileSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "保存")) {
                        saveProfile(newProfileName)
                    }
                    .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.height(220), .medium])
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 72, height: 72)
                    .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 0.8))
                    .shadow(color: MagpieTheme.accent.opacity(0.1), radius: 10, y: 4)
                Image(systemName: "terminal.slash")
                    .font(.system(size: 28))
                    .foregroundStyle(MagpieTheme.textMuted)
            }
            Text(String(localized: "未检测到编码 Agent"))
                .font(.headline)
                .foregroundStyle(MagpieTheme.textPrimary)
            Text(String(localized: "当前 magpie 所在设备上尚未检测到 Claude Code、Codex、Gemini CLI 等支持的 Agent。"))
                .font(.subheadline)
                .foregroundStyle(MagpieTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - API 操作
    private func useProfile(_ name: String) {
        guard let client = app.client else { return }
        MagpieHaptics.light()
        Task {
            struct UseBody: Encodable { var Name: String }
            do {
                let newState: StateDTO = try await client.send(.post("/api/profile/use", body: UseBody(Name: name)), as: StateDTO.self)
                app.apply(newState, from: client)
                MagpieHaptics.success()
            } catch {
                actionError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func saveProfile(_ name: String) {
        guard let client = app.client else { return }
        Task {
            struct SaveBody: Encodable { var Name: String }
            do {
                let newState: StateDTO = try await client.send(.post("/api/profile/save", body: SaveBody(Name: name)), as: StateDTO.self)
                app.apply(newState, from: client)
                showSaveProfileSheet = false
                MagpieHaptics.success()
            } catch {
                actionError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func renameProfile(from: String, to: String) {
        guard let client = app.client else { return }
        let newName = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != from else { return }
        Task {
            struct RenameBody: Encodable {
                var Name: String
                var To: String
            }
            do {
                let newState: StateDTO = try await client.send(
                    .post("/api/profile/rename", body: RenameBody(Name: from, To: newName)),
                    as: StateDTO.self
                )
                app.apply(newState, from: client)
                MagpieHaptics.success()
            } catch {
                actionError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func deleteProfile(_ name: String) {
        guard let client = app.client else { return }
        Task {
            struct DelBody: Encodable { var Name: String }
            do {
                let newState: StateDTO = try await client.send(.post("/api/profile/delete", body: DelBody(Name: name)), as: StateDTO.self)
                app.apply(newState, from: client)
            } catch {
                actionError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func agentAction(_ id: String, action: String) {
        guard let client = app.client else { return }
        MagpieHaptics.medium()
        Task {
            do {
                let newState: StateDTO = try await client.send(.post("/api/agents/\(action)/\(id)"), as: StateDTO.self)
                app.apply(newState, from: client)
                MagpieHaptics.success()
            } catch {
                actionError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func rescanAgents() {
        guard let client = app.client else { return }
        isRescanning = true
        Task {
            defer { isRescanning = false }
            do {
                let newState: StateDTO = try await client.send(.post("/api/agents/rescan"), as: StateDTO.self)
                app.apply(newState, from: client)
            } catch {
                await app.refresh()
            }
        }
    }
}

// MARK: - 原版风格 Agent 卡片
private struct AgentCard: View {
    let agent: AgentDTO
    var onReapply: () -> Void
    var onToggleWired: (Bool) -> Void
    var onOpen: () -> Void
    var onCopyCommand: () -> Void
    var onRestart: () -> Void
    var onDisconnectOffline: () -> Void

    private var primaryModel: String {
        agent.fields.first { $0.key == "model" }?.value ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                MagpieIconView(icon: agent.icon, name: agent.name, size: 36, cornerRadius: 8)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(agent.name)
                            .font(.system(size: 16, weight: .semibold, design: .default))
                            .foregroundStyle(MagpieTheme.textPrimary)

                        if agent.wired == true {
                            HStack(spacing: 4) {
                                MagpiePulseDot(color: MagpieTheme.green)
                                Text(String(localized: "已接入"))
                            }
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(MagpieTheme.greenSoft)
                            .foregroundStyle(MagpieTheme.green)
                            .clipShape(Capsule())
                        } else if let source = agent.source, !source.isEmpty {
                            Text(source)
                                .font(.system(size: 10))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(MagpieTheme.pill)
                                .foregroundStyle(MagpieTheme.textSecondary)
                                .clipShape(Capsule())
                        }

                        if agent.failover == true {
                            Text(String(localized: "故障转移"))
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(MagpieTheme.cyan.opacity(0.13))
                                .foregroundStyle(MagpieTheme.cyan)
                                .clipShape(Capsule())
                        }
                        if agent.appOut != nil {
                            Text(String(localized: "额度用尽"))
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(MagpieTheme.amberSoft)
                                .foregroundStyle(MagpieTheme.amber)
                                .clipShape(Capsule())
                        }
                        if agent.joined == true {
                            Text(String(localized: "自带模型"))
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(MagpieTheme.greenSoft)
                                .foregroundStyle(MagpieTheme.green)
                                .clipShape(Capsule())
                        }
                    }

                    if let path = agent.path {
                        Text(path)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                // 快捷接入开关
                Button {
                    MagpieHaptics.light()
                    onToggleWired(!(agent.wired ?? false))
                } label: {
                    Image(systemName: agent.wired == true ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20))
                        .foregroundStyle(agent.wired == true ? MagpieTheme.green : MagpieTheme.textMuted)
                }
                .buttonStyle(.plain)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.textMuted)
            }

            Divider()
                .background(MagpieTheme.borderSubtle)

            // 底部当前配置模型与状态提示
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Text(String(localized: "模型:"))
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textSecondary)
                    Text(primaryModel.isEmpty ? String(localized: "默认") : primaryModel)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(primaryModel.isEmpty ? MagpieTheme.textMuted : MagpieTheme.accent)
                        .lineLimit(1)
                }

                Spacer()

                if let drift = agent.drift, drift.field != nil {
                    Button {
                        MagpieHaptics.medium()
                        onReapply()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.counterclockwise")
                            Text(String(localized: "恢复设置"))
                        }
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(MagpieTheme.driftSoft)
                        .foregroundStyle(MagpieTheme.drift)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else if let stale = agent.stale, stale > 0 {
                    Text(String(localized: "\(stale) 副本待重启"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.amber)
                }
            }
        }
        .magpieLiquidCard(padding: 14, cornerRadius: 20)
        .contextMenu {
            if agent.command?.isEmpty == false || agent.launch?.isEmpty == false {
                Button(action: onOpen) {
                    Label(String(localized: "打开终端"), systemImage: "terminal")
                }
                Button(action: onCopyCommand) {
                    Label(String(localized: "复制启动命令"), systemImage: "doc.on.doc")
                }
            }
            if agent.drift?.field != nil {
                Button(action: onReapply) {
                    Label(String(localized: "重新应用设置"), systemImage: "arrow.counterclockwise")
                }
            }
            Button(action: onRestart) {
                Label(String(localized: "重启 Agent"), systemImage: "arrow.clockwise")
            }
            if agent.wired == true {
                Button(action: onDisconnectOffline) {
                    Label(String(localized: "断开离线副本"), systemImage: "wifi.slash")
                }
                Button(role: .destructive) {
                    onToggleWired(false)
                } label: {
                    Label(String(localized: "断开 magpie"), systemImage: "bolt.slash")
                }
            } else {
                Button {
                    onToggleWired(true)
                } label: {
                    Label(String(localized: "接入 magpie"), systemImage: "bolt.fill")
                }
            }
        }
    }
}
