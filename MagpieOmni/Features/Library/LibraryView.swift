import SwiftUI
import UIKit

/// Library（扩展库）页：管理共享技能、MCP 服务、环境变量、规则、命令、子代理、Hooks、指令、记忆与作品。
/// 所有分区与弹层拆分为独立轻量结构体，严格控制在真机 1MB 主线程栈安全预算内。
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @State private var viewModel = LibraryViewModel()
    @State private var piRTK = PiRTKViewModel()
    @State private var tab: LibraryTab = LibraryView.initialTab
    @State private var searchText = ""
    @State private var modals = LibraryModalState()

    /// 联调支持：`MAGPIE_DEV_LIB_TAB=env` 等直接打开指定分区。
    private static var initialTab: LibraryTab {
        #if DEBUG || targetEnvironment(simulator)
        if let raw = ProcessInfo.processInfo.environment["MAGPIE_DEV_LIB_TAB"],
           let value = LibraryTab(rawValue: raw) {
            return value
        }
        #endif
        return .skills
    }

    enum LibraryTab: String, CaseIterable, Identifiable {
        case skills
        case servers
        case env
        case rules
        case commands
        case subagents
        case hooks
        case instructions
        case memory
        case artifacts
        case pi
        case rtk
        case bili
        case browser

        var id: String { rawValue }

        var title: String {
            switch self {
            case .skills: return String(localized: "技能")
            case .servers: return String(localized: "MCP")
            case .env: return String(localized: "环境变量")
            case .rules: return String(localized: "规则")
            case .commands: return String(localized: "命令")
            case .subagents: return String(localized: "子代理")
            case .hooks: return "Hooks"
            case .instructions: return String(localized: "指令")
            case .memory: return String(localized: "记忆")
            case .artifacts: return String(localized: "产物")
            case .pi: return "Pi"
            case .rtk: return "RTK"
            case .bili: return "billion"
            case .browser: return String(localized: "浏览器")
            }
        }

        var icon: String {
            switch self {
            case .skills: return "sparkles"
            case .servers: return "server.rack"
            case .env: return "key.horizontal"
            case .rules: return "checklist"
            case .commands: return "slash.circle"
            case .subagents: return "person.2.wave.2"
            case .hooks: return "bolt.horizontal"
            case .instructions: return "text.alignleft"
            case .memory: return "brain"
            case .artifacts: return "doc.richtext"
            case .pi: return "terminal"
            case .rtk: return "arrow.triangle.branch"
            case .bili: return "rectangle.stack.fill"
            case .browser: return "safari.fill"
            }
        }
    }

    var body: some View {
        MagpieNavigationContainer {
            LibraryPageContent(
                viewModel: viewModel,
                piRTK: piRTK,
                tab: $tab,
                searchText: $searchText,
                modals: $modals
            )
            .modifier(
                LibraryPresentationsModifier(
                    viewModel: viewModel,
                    tab: tab,
                    modals: $modals
                )
            )
        }
    }
}

struct LibraryModalState {
    var selectedSkill: LibrarySkillDTO?
    var selectedServer: LibraryServerDTO?
    var editingServer: LibraryServerEditTarget?
    var showingCreateSkill = false
    var showingMarket = false
    var showingSecurityScan = false
    var securityScanTarget: LibrarySecurityScanTarget?
    var viewingSkillFilesName: String?
    var oauthServerName: String?
    var showingShareMarket = false
    var showingBiliSettings = false
}

struct LibrarySecurityScanTarget: Identifiable {
    let id = UUID()
    let kind: String
    let name: String
}

struct LibraryServerEditTarget: Identifiable {
    let id = UUID()
    let existing: LibraryServerDTO?
}

// MARK: - 主体滚动容器

struct LibraryPageContent: View {
    @Environment(AppModel.self) private var app
    var viewModel: LibraryViewModel
    var piRTK: PiRTKViewModel
    @Binding var tab: LibraryView.LibraryTab
    @Binding var searchText: String
    @Binding var modals: LibraryModalState

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                LibraryTabStrip(viewModel: viewModel, piRTK: piRTK, tab: $tab)

                if let action = viewModel.lastAction, !action.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                        Text(action)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                    }
                    .foregroundStyle(MagpieTheme.green)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .magpieCard(padding: 0, cornerRadius: 12)
                }

                if let error = viewModel.errorMessage {
                    LibraryErrorBanner(message: error)
                }

                LibraryActiveSectionView(
                    tab: tab,
                    viewModel: viewModel,
                    piRTK: piRTK,
                    searchText: searchText,
                    modals: $modals
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .padding(.bottom, 28)
            .magpieReadableContent()
        }
        .magpiePageBackground()
        .navigationTitle(String(localized: "知识库"))
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .searchable(
            text: $searchText,
            prompt: String(localized: "搜索当前分区…")
        )
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                LibraryToolbarMenu(
                    viewModel: viewModel,
                    tab: tab,
                    modals: $modals
                )
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    if let client = app.client {
                        Task { await viewModel.sync(client: client) }
                    }
                } label: {
                    if viewModel.isWorking {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(viewModel.isWorking)
                .accessibilityLabel(String(localized: "同步到全部 Agent"))
            }
        }
        .refreshable {
            if let client = app.client { await viewModel.load(client: client) }
        }
        .task {
            if let client = app.client, viewModel.library == nil {
                await viewModel.load(client: client)
            }
        }
    }
}

private struct LibraryToolbarMenu: View {
    @Environment(AppModel.self) private var app
    var viewModel: LibraryViewModel
    let tab: LibraryView.LibraryTab
    @Binding var modals: LibraryModalState

    var body: some View {
        Menu {
            Button {
                if let client = app.client {
                    Task { await viewModel.load(client: client) }
                }
            } label: {
                Label(String(localized: "刷新"), systemImage: "arrow.clockwise")
            }

            if tab == .servers {
                Button {
                    modals.editingServer = LibraryServerEditTarget(existing: nil)
                } label: {
                    Label(String(localized: "添加 MCP 服务"), systemImage: "plus")
                }
            }

            if tab == .skills {
                Button {
                    modals.showingCreateSkill = true
                } label: {
                    Label(String(localized: "新建技能"), systemImage: "plus")
                }
                Divider()
                Button {
                    if let client = app.client {
                        Task { await viewModel.checkSkills(client: client) }
                    }
                } label: {
                    Label(String(localized: "检查技能更新"), systemImage: "arrow.triangle.2.circlepath")
                }
                Button {
                    if let client = app.client {
                        Task { await viewModel.updateAllSkills(client: client) }
                    }
                } label: {
                    Label(String(localized: "更新全部技能"), systemImage: "arrow.down.circle")
                }
                Button {
                    if let client = app.client {
                        Task { _ = await viewModel.regroupSkills(client: client) }
                    }
                } label: {
                    Label(String(localized: "按仓库重新归类技能"), systemImage: "folder.badge.gearshape")
                }
                Button {
                    if let client = app.client {
                        Task { _ = await viewModel.checkClaudePlugins(client: client) }
                    }
                } label: {
                    Label(String(localized: "检查 Claude 插件更新"), systemImage: "puzzlepiece.extension")
                }
            }

            if tab == .bili {
                Button {
                    modals.showingBiliSettings = true
                } label: {
                    Label(String(localized: "压缩与摘要模型设置…"), systemImage: "slider.horizontal.3")
                }
            }

            Divider()
            Button {
                modals.showingSecurityScan = true
            } label: {
                Label(String(localized: "安全扫描（技能与 MCP）…"), systemImage: "checkmark.shield")
            }
            Button {
                modals.showingMarket = true
            } label: {
                Label(String(localized: "浏览技能 / MCP 市场…"), systemImage: "storefront")
            }
            Button {
                modals.showingShareMarket = true
            } label: {
                Label(String(localized: "社区规则与指令市场…"), systemImage: "globe")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }
}

private struct LibraryActiveSectionView: View {
    let tab: LibraryView.LibraryTab
    var viewModel: LibraryViewModel
    var piRTK: PiRTKViewModel
    let searchText: String
    @Binding var modals: LibraryModalState

    var body: some View {
        switch tab {
        case .skills:
            LibrarySkillsSection(
                viewModel: viewModel,
                searchText: searchText,
                onSelectSkill: { modals.selectedSkill = $0 },
                onCreateSkill: { modals.showingCreateSkill = true }
            )
        case .servers:
            LibraryServersSection(
                viewModel: viewModel,
                searchText: searchText,
                onSelectServer: { modals.selectedServer = $0 },
                onAddServer: { modals.editingServer = LibraryServerEditTarget(existing: nil) }
            )
        case .env:
            LibraryEnvSection(viewModel: viewModel, searchText: searchText)
        case .rules:
            LibraryRulesSection(viewModel: viewModel, searchText: searchText)
        case .commands:
            LibraryCommandsSection(viewModel: viewModel, searchText: searchText)
        case .subagents:
            LibrarySubagentsSection(viewModel: viewModel, searchText: searchText)
        case .hooks:
            LibraryHooksSection(viewModel: viewModel, searchText: searchText)
        case .instructions:
            LibraryInstructionsSection(viewModel: viewModel)
        case .memory:
            MemorySection(externalSearchText: searchText)
        case .artifacts:
            ArtifactsSection(searchText: searchText)
        case .pi:
            LibraryPiSection().environment(piRTK)
        case .rtk:
            LibraryRTKSection().environment(piRTK)
        case .bili:
            LibraryBiliSection(onOpenSettings: { modals.showingBiliSettings = true }).environment(piRTK)
        case .browser:
            LibraryBrowserSection().environment(piRTK)
        }
    }
}

// MARK: - 顶部概览与横向分区条

private struct LibrarySummaryBar: View {
    var viewModel: LibraryViewModel

    private var skillCount: Int { viewModel.library?.skills?.count ?? 0 }
    private var serverCount: Int { viewModel.library?.servers?.count ?? 0 }
    private var envCount: Int { viewModel.library?.env?.count ?? 0 }

    var body: some View {
        HStack(spacing: 8) {
            statChip("\(skillCount)", String(localized: "技能"), icon: "sparkles")
            statChip("\(serverCount)", "MCP", icon: "server.rack")
            statChip("\(envCount)", String(localized: "变量"), icon: "key.horizontal")

            Spacer()

            if viewModel.isWorking {
                ProgressView().controlSize(.small)
            } else if let action = viewModel.lastAction {
                Text(action)
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.green)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .magpieCard(padding: 0, cornerRadius: 14)
    }

    private func statChip(_ value: String, _ title: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .bold))
            Text(value)
                .font(.system(size: 12, weight: .bold, design: .rounded))
            Text(title)
                .font(.system(size: 9, weight: .medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(MagpieTheme.pill)
        .foregroundStyle(MagpieTheme.textSecondary)
        .clipShape(Capsule())
    }
}

private struct LibraryTabStrip: View {
    var viewModel: LibraryViewModel
    var piRTK: PiRTKViewModel
    @Binding var tab: LibraryView.LibraryTab

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LibraryView.LibraryTab.allCases) { item in
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                tab = item
                            }
                            MagpieHaptics.light()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(item.title)
                                    .font(.system(size: 13, weight: .semibold))
                                if let cnt = count(for: item) {
                                    Text("\(cnt)")
                                        .font(.system(size: 9, weight: .bold, design: .rounded))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(tab == item ? Color.white.opacity(0.22) : MagpieTheme.pill)
                                        .clipShape(Capsule())
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(tab == item ? MagpieTheme.accent : MagpieTheme.card, in: Capsule())
                            .foregroundStyle(tab == item ? .white : MagpieTheme.textSecondary)
                            .overlay(
                                Capsule().stroke(
                                    tab == item ? Color.white.opacity(0.2) : MagpieTheme.borderSubtle,
                                    lineWidth: 0.6
                                )
                            )
                        }
                        .buttonStyle(.plain)
                        .id(item)
                    }
                }
            }
            .scrollClipDisabled()
            .onAppear {
                proxy.scrollTo(tab, anchor: .center)
            }
            .onChange(of: tab) { _, next in
                withAnimation(.snappy(duration: 0.25)) {
                    proxy.scrollTo(next, anchor: .center)
                }
            }
        }
    }

    private func count(for item: LibraryView.LibraryTab) -> Int? {
        let lib = viewModel.library
        switch item {
        case .skills: return lib?.skills?.count
        case .servers: return lib?.servers?.count
        case .env: return lib?.env?.count
        case .rules: return lib?.rules?.count
        case .commands: return lib?.commands?.count
        case .subagents: return lib?.subagents?.count
        case .hooks: return lib?.hooks?.count
        case .instructions: return lib?.instructions?.agents?.count
        case .memory, .artifacts: return nil
        case .pi: return piRTK.piView?.pis.count
        case .rtk: return piRTK.rtk?.agents?.count
        case .bili: return piRTK.bili?.agents?.count
        case .browser: return piRTK.browserState?.connected == true ? 1 : nil
        }
    }
}

private struct LibraryErrorBanner: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(message).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(MagpieTheme.red)
        .frame(maxWidth: .infinity, alignment: .leading)
        .magpieCard(padding: 12)
    }
}

// MARK: - 弹窗挂载修饰符

private struct LibraryPresentationsModifier: ViewModifier {
    @Environment(AppModel.self) private var app
    var viewModel: LibraryViewModel
    let tab: LibraryView.LibraryTab
    @Binding var modals: LibraryModalState

    private var agents: [LibraryAgentDTO] { viewModel.activeAgents }
    private var envVarNames: [String] { (viewModel.library?.env ?? []).map(\.name).sorted() }

    func body(content: Content) -> some View {
        content
            .sheet(item: $modals.selectedSkill) { skill in
                LibrarySkillDetailSheet(
                    skill: skill,
                    agents: agents,
                    skillRouterEnabled: viewModel.library?.skillRouter == true,
                    onSaveAgents: { names in
                        guard let client = app.client else { return }
                        await viewModel.setSkillAgents(client: client, name: skill.name, agents: names)
                    },
                    onToggleHere: { on in
                        guard let client = app.client else { return }
                        await viewModel.setSkillHere(client: client, name: skill.name, on: on)
                    },
                    onToggleDirectRouter: { direct in
                        guard let client = app.client else { return }
                        await viewModel.setSkillRouterDirect(client: client, name: skill.name, direct: direct)
                    },
                    onViewFiles: {
                        modals.selectedSkill = nil
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(220))
                            modals.viewingSkillFilesName = skill.name
                        }
                    },
                    onScanSkill: {
                        modals.selectedSkill = nil
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(220))
                            modals.securityScanTarget = LibrarySecurityScanTarget(kind: "skills", name: skill.name)
                        }
                    },
                    onRemove: {
                        guard let client = app.client else { return false }
                        await viewModel.removeSkill(client: client, name: skill.name)
                        return true
                    }
                )
            }
            .sheet(item: $modals.selectedServer) { server in
                let latestServer = viewModel.library?.servers?.first(where: { $0.name == server.name }) ?? server
                LibraryServerDetailSheet(
                    server: latestServer,
                    agents: agents,
                    mcpHubEnabled: viewModel.library?.mcpHub == true,
                    onEdit: {
                        modals.selectedServer = nil
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(220))
                            modals.editingServer = LibraryServerEditTarget(existing: latestServer)
                        }
                    },
                    onCheck: {
                        guard let client = app.client else { return nil }
                        let res = await viewModel.checkMCPServers(client: client, names: [latestServer.name], fresh: true)
                        return res[latestServer.name]
                    },
                    onToggleOn: { on in
                        guard let client = app.client else { return }
                        await viewModel.setServerOn(client: client, name: latestServer.name, on: on)
                    },
                    onSaveAgents: { names in
                        guard let client = app.client else { return }
                        await viewModel.setServerAgents(client: client, name: latestServer.name, agents: names)
                    },
                    onToggleRouter: { on in
                        guard let client = app.client else { return }
                        await viewModel.setServerRouter(client: client, name: latestServer.name, on: on)
                    },
                    onOAuth: {
                        modals.selectedServer = nil
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(220))
                            modals.oauthServerName = latestServer.name
                        }
                    },
                    onScanServer: {
                        modals.selectedServer = nil
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(220))
                            modals.securityScanTarget = LibrarySecurityScanTarget(kind: "servers", name: latestServer.name)
                        }
                    },
                    onRemove: {
                        guard let client = app.client else { return false }
                        await viewModel.removeServer(client: client, name: latestServer.name)
                        return true
                    }
                )
            }
            .sheet(item: $modals.editingServer) { target in
                LibraryServerEditorSheet(
                    existing: target.existing,
                    agents: agents,
                    availableEnvNames: envVarNames
                ) { old, name, transport, command, args, env, url, headers, note, assigned in
                    guard let client = app.client else { return (false, String(localized: "未连接")) }
                    let ok = await viewModel.saveServer(
                        client: client,
                        old: old,
                        name: name,
                        transport: transport,
                        command: command,
                        args: args,
                        env: env,
                        url: url,
                        headers: headers,
                        note: note,
                        agents: assigned
                    )
                    return (ok, viewModel.errorMessage)
                }
            }
            .sheet(isPresented: $modals.showingCreateSkill) {
                LibraryCreateSkillSheet(agents: agents) { name, desc, assigned in
                    guard let client = app.client else { return (false, String(localized: "未连接")) }
                    let ok = await viewModel.createSkill(
                        client: client,
                        name: name,
                        description: desc,
                        agents: assigned
                    )
                    return (ok, viewModel.errorMessage)
                }
            }
            .sheet(isPresented: $modals.showingMarket) {
                LibraryMarketSheet(initialKind: tab == .servers ? "servers" : "skills")
                    .environment(viewModel)
            }
            .sheet(isPresented: $modals.showingSecurityScan) {
                LibrarySecurityScanSheet(viewModel: viewModel)
            }
            .sheet(item: $modals.securityScanTarget) { target in
                LibrarySecurityScanSheet(viewModel: viewModel, initialTarget: (target.kind, target.name))
            }
            .sheet(isPresented: Binding(
                get: { modals.viewingSkillFilesName != nil },
                set: { if !$0 { modals.viewingSkillFilesName = nil } }
            )) {
                if let name = modals.viewingSkillFilesName {
                    LibrarySkillFileViewerSheet(skillName: name, viewModel: viewModel)
                }
            }
            .sheet(isPresented: Binding(
                get: { modals.oauthServerName != nil },
                set: { if !$0 { modals.oauthServerName = nil } }
            )) {
                if let name = modals.oauthServerName {
                    LibraryMCPOAuthSheet(serverName: name, viewModel: viewModel)
                }
            }
            .sheet(isPresented: $modals.showingShareMarket) {
                LibraryShareMarketSheet(
                    initialKind: tab == .instructions ? "instructions" : "rules",
                    viewModel: viewModel
                )
            }
            .sheet(isPresented: $modals.showingBiliSettings) {
                LibraryBiliSettingsSheet(viewModel: viewModel)
            }
    }
}

// MARK: - 技能分区

struct LibrarySkillsSection: View {
    @Environment(AppModel.self) private var app
    var viewModel: LibraryViewModel
    let searchText: String
    let onSelectSkill: (LibrarySkillDTO) -> Void
    let onCreateSkill: () -> Void

    private var skills: [LibrarySkillDTO] { viewModel.library?.skills ?? [] }
    private var foundSkills: [LibraryFoundSkillDTO] { viewModel.library?.foundSkills ?? [] }

    private var filteredSkills: [LibrarySkillDTO] {
        guard !searchText.isEmpty else { return skills }
        let q = searchText.lowercased()
        return skills.filter {
            $0.name.lowercased().contains(q)
                || $0.description.lowercased().contains(q)
                || ($0.note?.lowercased().contains(q) ?? false)
        }
    }

    private var filteredFoundSkills: [LibraryFoundSkillDTO] {
        guard !searchText.isEmpty else { return foundSkills }
        let q = searchText.lowercased()
        return foundSkills.filter {
            $0.name.lowercased().contains(q)
                || ($0.description?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(MagpieTheme.purple.opacity(0.14))
                            .frame(width: 32, height: 32)
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(MagpieTheme.purple)
                    }
                    Text("Skill Router")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { viewModel.library?.skillRouter ?? false },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { await viewModel.setSkillRouter(client: client, on: on) }
                        }
                    ))
                    .labelsHidden()
                    .tint(MagpieTheme.green)
                    .disabled(viewModel.isWorking)
                }

                Divider().background(MagpieTheme.borderSubtle)

                HStack {
                    Text(String(localized: "自动更新技能"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { viewModel.library?.autoUpdateSkills ?? false },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { await viewModel.setAutoUpdateSkills(client: client, on: on) }
                        }
                    ))
                    .labelsHidden()
                    .tint(MagpieTheme.green)
                    .disabled(viewModel.isWorking)
                }
            }
            .magpieCard(padding: 12)

            HStack {
                MagpieSectionLabel(title: String(localized: "技能"), detail: "\(filteredSkills.count)")
                Spacer()
                Button(action: onCreateSkill) {
                    Label(String(localized: "新建"), systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(MagpieTheme.accent)
            }

            if filteredSkills.isEmpty {
                LibraryCompactEmptyCard(
                    icon: "sparkles",
                    title: searchText.isEmpty ? String(localized: "暂无技能") : String(localized: "无匹配技能"),
                    actionTitle: searchText.isEmpty ? String(localized: "新建技能") : nil,
                    onAction: onCreateSkill
                )
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredSkills) { skill in
                        Button {
                            onSelectSkill(skill)
                        } label: {
                            LibrarySkillRowCard(skill: skill, viewModel: viewModel)
                        }
                        .buttonStyle(MagpiePressableStyle())
                    }
                }
            }

            if !filteredFoundSkills.isEmpty {
                MagpieSectionLabel(title: String(localized: "Agent 现有技能"), detail: "\(filteredFoundSkills.count)")
                LazyVStack(spacing: 0) {
                    ForEach(Array(filteredFoundSkills.enumerated()), id: \.element.id) { idx, found in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(found.name)
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                if let desc = found.description, !desc.isEmpty {
                                    Text(desc)
                                        .font(.caption2)
                                        .foregroundStyle(MagpieTheme.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Button(String(localized: "纳管")) {
                                guard let client = app.client else { return }
                                Task { _ = await viewModel.importFoundSkills(client: client, names: [found.name]) }
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(MagpieTheme.accent)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        if idx < filteredFoundSkills.count - 1 {
                            Divider().background(MagpieTheme.borderSubtle).padding(.leading, 14)
                        }
                    }
                }
                .magpieCard(padding: 0)
            }
        }
    }
}

private struct LibrarySkillRowCard: View {
    let skill: LibrarySkillDTO
    var viewModel: LibraryViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            skill.isOff
                                ? AnyShapeStyle(MagpieTheme.pill)
                                : AnyShapeStyle(LinearGradient(
                                    colors: [MagpieTheme.accent.opacity(0.9), MagpieTheme.purple.opacity(0.65)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ))
                        )
                        .frame(width: 36, height: 36)
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(skill.isOff ? MagpieTheme.textMuted : .white)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(skill.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(MagpieTheme.textPrimary)
                            .lineLimit(1)

                        if skill.isOff {
                            MagpieStatusChip(text: String(localized: "本机停用"), color: MagpieTheme.textMuted)
                        }
                        if skill.isDirectRouter && viewModel.library?.skillRouter == true {
                            MagpieStatusChip(text: String(localized: "直连"), color: MagpieTheme.cyan)
                        }
                        if !(skill.behind ?? []).isEmpty {
                            MagpieStatusChip(text: String(localized: "可更新"), color: MagpieTheme.amber)
                        }
                    }

                    if !skill.description.isEmpty {
                        Text(skill.description)
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MagpieTheme.textMuted.opacity(0.7))
            }

            LibraryAssignedAgentsBar(agentIDs: skill.agents ?? [], viewModel: viewModel)
        }
        .magpieLiquidCard(padding: 12, cornerRadius: 18)
    }
}

// MARK: - MCP 服务分区

struct LibraryServersSection: View {
    @Environment(AppModel.self) private var app
    var viewModel: LibraryViewModel
    let searchText: String
    let onSelectServer: (LibraryServerDTO) -> Void
    let onAddServer: () -> Void

    @State private var serverChecks: [String: LibraryMCPServerStatusDTO] = [:]
    @State private var checkingAll = false

    private var servers: [LibraryServerDTO] { viewModel.library?.servers ?? [] }
    private var foundServers: [LibraryFoundServerDTO] {
        (viewModel.library?.foundServers ?? []).filter { $0.own != true }
    }

    private var filteredServers: [LibraryServerDTO] {
        guard !searchText.isEmpty else { return servers }
        let q = searchText.lowercased()
        return servers.filter {
            $0.name.lowercased().contains(q)
                || $0.commandLine.lowercased().contains(q)
                || ($0.note?.lowercased().contains(q) ?? false)
        }
    }

    private var filteredFoundServers: [LibraryFoundServerDTO] {
        guard !searchText.isEmpty else { return foundServers }
        let q = searchText.lowercased()
        return foundServers.filter {
            $0.server.name.lowercased().contains(q)
                || $0.server.commandLine.lowercased().contains(q)
        }
    }

    private var hubAllToolsOn: Bool {
        viewModel.library?.hubAllTools ?? app.state?.settings?.routerAllTools ?? false
    }

    private var hubCodeOn: Bool {
        if let code = viewModel.library?.hubCode { return code }
        return !(app.state?.settings?.routerNoCode ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(MagpieTheme.cyan.opacity(0.14))
                            .frame(width: 32, height: 32)
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(MagpieTheme.cyan)
                    }
                    Text("MCP Router")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { viewModel.library?.mcpHub ?? false },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { await viewModel.setMCPHub(client: client, on: on) }
                        }
                    ))
                    .labelsHidden()
                    .tint(MagpieTheme.green)
                    .disabled(viewModel.isWorking)
                }

                if viewModel.library?.mcpHub == true {
                    Divider().background(MagpieTheme.borderSubtle)

                    HStack {
                        Text(String(localized: "按需暴露工具"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(MagpieTheme.textPrimary)
                        Spacer(minLength: 8)
                        Toggle("", isOn: Binding(
                            get: { !hubAllToolsOn },
                            set: { onDemand in
                                guard let client = app.client else { return }
                                Task {
                                    await viewModel.setHubAllTools(client: client, allTools: !onDemand)
                                    await app.refresh()
                                }
                            }
                        ))
                        .labelsHidden()
                        .tint(MagpieTheme.green)
                        .disabled(viewModel.isWorking)
                    }

                    HStack {
                        Text(String(localized: "代码模式 (run_code)"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(MagpieTheme.textPrimary)
                        Spacer(minLength: 8)
                        Toggle("", isOn: Binding(
                            get: { hubCodeOn },
                            set: { on in
                                guard let client = app.client else { return }
                                Task {
                                    await viewModel.setHubCode(client: client, on: on)
                                    await app.refresh()
                                }
                            }
                        ))
                        .labelsHidden()
                        .tint(MagpieTheme.green)
                        .disabled(viewModel.isWorking)
                    }
                }
            }
            .magpieCard(padding: 12)

            HStack(spacing: 12) {
                MagpieSectionLabel(title: String(localized: "MCP 服务"), detail: "\(filteredServers.count)")
                Spacer()
                if !servers.isEmpty {
                    Button {
                        guard let client = app.client else { return }
                        checkingAll = true
                        Task {
                            serverChecks = await viewModel.checkMCPServers(
                                client: client,
                                names: servers.map(\.name),
                                fresh: true
                            )
                            checkingAll = false
                        }
                    } label: {
                        if checkingAll {
                            ProgressView().controlSize(.mini)
                        } else {
                            Label(String(localized: "检测"), systemImage: "bolt.horizontal")
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .disabled(checkingAll)
                }

                Button(action: onAddServer) {
                    Label(String(localized: "添加"), systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(MagpieTheme.accent)
            }

            if filteredServers.isEmpty {
                LibraryCompactEmptyCard(
                    icon: "server.rack",
                    title: searchText.isEmpty ? String(localized: "暂无 MCP 服务") : String(localized: "无匹配服务"),
                    actionTitle: searchText.isEmpty ? String(localized: "添加 MCP 服务") : nil,
                    onAction: onAddServer
                )
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredServers) { server in
                        Button {
                            onSelectServer(server)
                        } label: {
                            LibraryServerRowCard(
                                server: server,
                                checkStatus: serverChecks[server.name],
                                mcpHubEnabled: viewModel.library?.mcpHub == true,
                                viewModel: viewModel
                            )
                        }
                        .buttonStyle(MagpiePressableStyle())
                    }
                }
            }

            if !filteredFoundServers.isEmpty {
                MagpieSectionLabel(title: String(localized: "Agent 现有 MCP"), detail: "\(filteredFoundServers.count)")
                LazyVStack(spacing: 0) {
                    ForEach(Array(filteredFoundServers.enumerated()), id: \.element.id) { idx, found in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(found.server.name)
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                Text(MagpiePrivacyMask.maskSensitiveURL(found.server.commandLine))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button(String(localized: "纳管")) {
                                guard let client = app.client else { return }
                                Task { _ = await viewModel.importFoundServer(client: client, name: found.server.name) }
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(MagpieTheme.accent)

                            Button(role: .destructive) {
                                guard let client = app.client else { return }
                                Task { _ = await viewModel.removeFoundServer(client: client, name: found.server.name) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(MagpieTheme.red.opacity(0.82))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        if idx < filteredFoundServers.count - 1 {
                            Divider().background(MagpieTheme.borderSubtle).padding(.leading, 14)
                        }
                    }
                }
                .magpieCard(padding: 0)
            }
        }
    }
}

private struct LibraryServerRowCard: View {
    let server: LibraryServerDTO
    let checkStatus: LibraryMCPServerStatusDTO?
    let mcpHubEnabled: Bool
    var viewModel: LibraryViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            server.isPaused
                                ? AnyShapeStyle(MagpieTheme.pill)
                                : AnyShapeStyle(LinearGradient(
                                    colors: [MagpieTheme.cyan.opacity(0.9), Color(hex: "2563eb").opacity(0.7)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ))
                        )
                        .frame(width: 36, height: 36)
                    Image(systemName: "server.rack")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(server.isPaused ? MagpieTheme.textMuted : .white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(server.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(MagpieTheme.textPrimary)
                            .lineLimit(1)
                        Text(server.transportName)
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(MagpieTheme.pill)
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        if server.isPaused {
                            MagpieStatusChip(text: String(localized: "已停用"), color: MagpieTheme.textMuted)
                        }
                        if server.envCount > 0 {
                            MagpieStatusChip(text: "ENV \(server.envCount)", color: MagpieTheme.accent)
                        }
                        if server.headerCount > 0 {
                            MagpieStatusChip(text: "HDR \(server.headerCount)", color: MagpieTheme.purple)
                        }
                        if mcpHubEnabled && server.isDirect {
                            MagpieStatusChip(text: String(localized: "直连"), color: MagpieTheme.amber)
                        }
                        if let checkStatus {
                            MagpieStatusChip(
                                text: checkStatus.ok == true
                                    ? "\(checkStatus.tools?.count ?? 0) tools"
                                    : String(localized: "异常"),
                                color: checkStatus.ok == true ? MagpieTheme.green : MagpieTheme.red
                            )
                        }
                    }

                    Text(server.commandLine)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MagpieTheme.textMuted.opacity(0.7))
            }

            LibraryAssignedAgentsBar(agentIDs: server.agents ?? [], viewModel: viewModel)
        }
        .magpieLiquidCard(padding: 12, cornerRadius: 18)
    }
}

// MARK: - 共享指令分区

struct LibraryInstructionsSection: View {
    @Environment(AppModel.self) private var app
    @Bindable var viewModel: LibraryViewModel

    private var instructions: LibraryInstructionsDTO? { viewModel.library?.instructions }
    private var instructionAgentList: [LibraryInstructionsAgentDTO] { instructions?.agents ?? [] }
    private var isInstructionsDirty: Bool {
        viewModel.instructionsDraft != (instructions?.shared ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    MagpieSectionLabel(title: String(localized: "共享指令"))
                    Spacer()
                    Button {
                        saveInstructions()
                    } label: {
                        Text(String(localized: "保存"))
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(MagpiePrimaryButtonStyle(tint: MagpieTheme.accent))
                    .disabled(viewModel.isWorking || !isInstructionsDirty)
                    .opacity(isInstructionsDirty ? 1 : 0.45)
                }

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $viewModel.instructionsDraft)
                        .font(.system(size: 12.5, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 165)

                    if viewModel.instructionsDraft.isEmpty {
                        Text(String(localized: "输入跨 Agent 共享的全局指令（自动同步至 CLAUDE.md / AGENTS.md / GEMINI.md）…"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(MagpieTheme.textMuted.opacity(0.8))
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
                .padding(10)
                .background(MagpieTheme.cardSecondary)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(MagpieTheme.borderSubtle, lineWidth: 1)
                )
            }
            .magpieCard()

            VStack(alignment: .leading, spacing: 8) {
                MagpieSectionLabel(title: String(localized: "生效 Agent"), detail: "\(instructionAgentList.count)")

                VStack(spacing: 0) {
                    ForEach(Array(instructionAgentList.enumerated()), id: \.element.id) { index, agent in
                        HStack(spacing: 11) {
                            MagpieIconView(icon: agent.icon, name: agent.displayName, size: 28, cornerRadius: 7)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(agent.displayName)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                if let path = agent.path, !path.isEmpty {
                                    Text(shortPath(path))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(MagpieTheme.textSecondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer()

                            Toggle("", isOn: Binding(
                                get: { viewModel.instructionAgentsDraft.contains(agent.agent) },
                                set: { on in
                                    var next = viewModel.instructionAgentsDraft
                                    if on { next.insert(agent.agent) } else { next.remove(agent.agent) }
                                    viewModel.instructionAgentsDraft = next
                                    saveInstructions(agents: Array(next))
                                }
                            ))
                            .labelsHidden()
                            .tint(MagpieTheme.green)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)

                        if index < instructionAgentList.count - 1 {
                            Divider()
                                .background(MagpieTheme.borderSubtle)
                                .padding(.leading, 55)
                        }
                    }
                }
                .magpieCard(padding: 0)
            }
        }
        .onAppear { viewModel.primeInstructionsIfNeeded() }
        .onChange(of: viewModel.revision) { _, _ in viewModel.primeInstructionsIfNeeded() }
    }

    private func saveInstructions(agents: [String]? = nil) {
        guard let client = app.client else { return }
        let names = agents ?? Array(viewModel.instructionAgentsDraft)
        Task {
            _ = await viewModel.saveInstructions(client: client, shared: viewModel.instructionsDraft, agents: names)
        }
    }

    private func shortPath(_ path: String) -> String {
        guard let home = viewModel.library?.home, !home.isEmpty, path.hasPrefix(home) else { return path }
        return "~" + String(path.dropFirst(home.count))
    }
}

// MARK: - 技能详情与新建技能 Sheet

private struct LibrarySkillDetailSheet: View {
    let skill: LibrarySkillDTO
    let agents: [LibraryAgentDTO]
    let skillRouterEnabled: Bool
    let onSaveAgents: ([String]) async -> Void
    let onToggleHere: (Bool) async -> Void
    let onToggleDirectRouter: (Bool) async -> Void
    let onViewFiles: () -> Void
    let onScanSkill: () -> Void
    let onRemove: () async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String>
    @State private var isOff: Bool
    @State private var isDirect: Bool
    @State private var working = false
    @State private var showingRemoveConfirm = false

    init(
        skill: LibrarySkillDTO,
        agents: [LibraryAgentDTO],
        skillRouterEnabled: Bool,
        onSaveAgents: @escaping ([String]) async -> Void,
        onToggleHere: @escaping (Bool) async -> Void,
        onToggleDirectRouter: @escaping (Bool) async -> Void,
        onViewFiles: @escaping () -> Void,
        onScanSkill: @escaping () -> Void,
        onRemove: @escaping () async -> Bool
    ) {
        self.skill = skill
        self.agents = agents
        self.skillRouterEnabled = skillRouterEnabled
        self.onSaveAgents = onSaveAgents
        self.onToggleHere = onToggleHere
        self.onToggleDirectRouter = onToggleDirectRouter
        self.onViewFiles = onViewFiles
        self.onScanSkill = onScanSkill
        self.onRemove = onRemove
        _selected = State(initialValue: Set(skill.agents ?? []))
        _isOff = State(initialValue: skill.isOff)
        _isDirect = State(initialValue: skill.isDirectRouter)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 12) {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [MagpieTheme.accent, MagpieTheme.purple.opacity(0.7)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 44, height: 44)
                                Image(systemName: "sparkles")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(.white)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text(skill.name)
                                    .font(.headline)
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                if let source = skill.source, !source.isEmpty {
                                    Text(source)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(MagpieTheme.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if working { ProgressView().controlSize(.small) }
                        }

                        Divider().background(MagpieTheme.borderSubtle)

                        HStack {
                            Text(String(localized: "在本机启用"))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(MagpieTheme.textPrimary)
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { !isOff },
                                set: { on in
                                    isOff = !on
                                    Task { await onToggleHere(on) }
                                }
                            ))
                            .labelsHidden()
                            .tint(MagpieTheme.green)
                        }

                        if skillRouterEnabled {
                            Divider().background(MagpieTheme.borderSubtle)
                            HStack {
                                Text(String(localized: "直接暴露给 Agent（绕过 Skill Router）"))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { isDirect },
                                    set: { direct in
                                        isDirect = direct
                                        Task { await onToggleDirectRouter(direct) }
                                    }
                                ))
                                .labelsHidden()
                                .tint(MagpieTheme.green)
                            }
                        }
                    }
                    .magpieCard()

                    if !skill.description.isEmpty {
                        Text(skill.description)
                            .font(.subheadline)
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .magpieCard()
                    }

                    HStack(spacing: 10) {
                        Button(action: onViewFiles) {
                            Label(String(localized: "查看源码文件"), systemImage: "doc.text.magnifyingglass")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)

                        Button(action: onScanSkill) {
                            Label(String(localized: "安全扫描"), systemImage: "checkmark.shield")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        MagpieSectionLabel(title: String(localized: "分配给 Agent"))
                        VStack(spacing: 0) {
                            ForEach(Array(agents.enumerated()), id: \.element.id) { index, agent in
                                Button {
                                    var next = selected
                                    if next.contains(agent.id) { next.remove(agent.id) } else { next.insert(agent.id) }
                                    selected = next
                                    Task { await onSaveAgents(Array(next).sorted()) }
                                    MagpieHaptics.light()
                                } label: {
                                    HStack(spacing: 11) {
                                        MagpieIconView(icon: agent.icon, name: agent.displayName, size: 26, cornerRadius: 7)
                                        Text(agent.displayName)
                                            .font(.subheadline)
                                            .foregroundStyle(MagpieTheme.textPrimary)
                                        Spacer()
                                        Image(systemName: selected.contains(agent.id) ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 18))
                                            .foregroundStyle(selected.contains(agent.id) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.5))
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if index < agents.count - 1 {
                                    Divider().background(MagpieTheme.borderSubtle).padding(.leading, 50)
                                }
                            }
                        }
                        .magpieCard(padding: 0)
                    }

                    Button(role: .destructive) {
                        showingRemoveConfirm = true
                    } label: {
                        Label(String(localized: "从库中移除技能"), systemImage: "trash")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(MagpieTheme.red)
                    .background(MagpieTheme.redSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(16)
            }
            .magpiePageBackground()
            .navigationTitle(skill.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .alert(String(localized: "移除这个技能？"), isPresented: $showingRemoveConfirm) {
                Button(String(localized: "移除"), role: .destructive) {
                    working = true
                    Task {
                        let removed = await onRemove()
                        working = false
                        if removed { dismiss() }
                    }
                }
                Button(String(localized: "取消"), role: .cancel) {}
            }
        }
    }
}

private struct LibraryCreateSkillSheet: View {
    let agents: [LibraryAgentDTO]
    let onCreate: (String, String, [String]) async -> (Bool, String?)

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var desc = ""
    @State private var selected: Set<String>
    @State private var working = false
    @State private var errorMessage: String?

    init(
        agents: [LibraryAgentDTO],
        onCreate: @escaping (String, String, [String]) async -> (Bool, String?)
    ) {
        self.agents = agents
        self.onCreate = onCreate
        _selected = State(initialValue: Set(agents.map(\.id)))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "技能")) {
                    TextField(String(localized: "名称（如 code-style）"), text: $name)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField(String(localized: "描述"), text: $desc, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section(String(localized: "生效 Agent")) {
                    ForEach(agents) { agent in
                        Button {
                            if selected.contains(agent.id) { selected.remove(agent.id) } else { selected.insert(agent.id) }
                        } label: {
                            HStack(spacing: 10) {
                                MagpieIconView(icon: agent.icon, name: agent.displayName, size: 24, cornerRadius: 6)
                                Text(agent.displayName).foregroundStyle(MagpieTheme.textPrimary)
                                Spacer()
                                Image(systemName: selected.contains(agent.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(agent.id) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.45))
                            }
                        }
                    }
                }

                if let errorMessage, !errorMessage.isEmpty {
                    Section { Text(errorMessage).font(.caption).foregroundStyle(MagpieTheme.red) }
                }
            }
            .navigationTitle(String(localized: "新建技能"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        working = true
                        errorMessage = nil
                        Task {
                            let (ok, err) = await onCreate(
                                name.trimmingCharacters(in: .whitespacesAndNewlines),
                                desc.trimmingCharacters(in: .whitespacesAndNewlines),
                                Array(selected).sorted()
                            )
                            working = false
                            if ok { dismiss() } else { errorMessage = err }
                        }
                    } label: {
                        if working { ProgressView().controlSize(.small) } else { Text(String(localized: "创建")).fontWeight(.semibold) }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
                }
            }
        }
    }
}

// MARK: - MCP 详情与完整编辑 Sheet（含密文 env / headers 管理、${VAR} 插入与连通性探测）

private struct LibraryServerDetailSheet: View {
    let server: LibraryServerDTO
    let agents: [LibraryAgentDTO]
    let mcpHubEnabled: Bool
    let onEdit: () -> Void
    let onCheck: () async -> LibraryMCPServerStatusDTO?
    let onToggleOn: (Bool) async -> Void
    let onSaveAgents: ([String]) async -> Void
    let onToggleRouter: (Bool) async -> Void
    let onOAuth: () -> Void
    let onScanServer: () -> Void
    let onRemove: () async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String>
    @State private var isEnabled: Bool
    @State private var viaRouter: Bool
    @State private var checkStatus: LibraryMCPServerStatusDTO?
    @State private var checking = false
    @State private var showingRemoveConfirm = false
    @State private var working = false

    init(
        server: LibraryServerDTO,
        agents: [LibraryAgentDTO],
        mcpHubEnabled: Bool,
        onEdit: @escaping () -> Void,
        onCheck: @escaping () async -> LibraryMCPServerStatusDTO?,
        onToggleOn: @escaping (Bool) async -> Void,
        onSaveAgents: @escaping ([String]) async -> Void,
        onToggleRouter: @escaping (Bool) async -> Void,
        onOAuth: @escaping () -> Void,
        onScanServer: @escaping () -> Void,
        onRemove: @escaping () async -> Bool
    ) {
        self.server = server
        self.agents = agents
        self.mcpHubEnabled = mcpHubEnabled
        self.onEdit = onEdit
        self.onCheck = onCheck
        self.onToggleOn = onToggleOn
        self.onSaveAgents = onSaveAgents
        self.onToggleRouter = onToggleRouter
        self.onOAuth = onOAuth
        self.onScanServer = onScanServer
        self.onRemove = onRemove
        _selected = State(initialValue: Set(server.agents ?? []))
        _isEnabled = State(initialValue: !server.isPaused)
        _viaRouter = State(initialValue: !server.isDirect)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [MagpieTheme.cyan, Color(hex: "2563eb").opacity(0.75)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 44, height: 44)
                                Image(systemName: "server.rack")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(.white)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text(server.name)
                                    .font(.headline)
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                Text(server.transportName)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(MagpieTheme.textSecondary)
                            }
                            Spacer()

                            Button {
                                checking = true
                                Task {
                                    checkStatus = await onCheck()
                                    checking = false
                                }
                            } label: {
                                if checking {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label(String(localized: "检测"), systemImage: "bolt.horizontal.fill")
                                        .font(.caption.weight(.semibold))
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(checking)
                        }

                        Divider().background(MagpieTheme.borderSubtle)

                        Text(server.commandLine)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if let checkStatus {
                            HStack(spacing: 6) {
                                Image(systemName: checkStatus.ok == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                if checkStatus.ok == true {
                                    Text(String(localized: "连通正常 · \(checkStatus.tools?.count ?? 0) 个工具"))
                                } else {
                                    Text(checkStatus.error ?? String(localized: "连接失败"))
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(checkStatus.ok == true ? MagpieTheme.green : MagpieTheme.red)
                        }

                        Divider().background(MagpieTheme.borderSubtle)

                        HStack {
                            Text(String(localized: "启用服务"))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(MagpieTheme.textPrimary)
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { isEnabled },
                                set: { on in
                                    isEnabled = on
                                    Task { await onToggleOn(on) }
                                }
                            ))
                            .labelsHidden()
                            .tint(MagpieTheme.green)
                        }

                        if mcpHubEnabled {
                            Divider().background(MagpieTheme.borderSubtle)
                            HStack {
                                Text(String(localized: "通过 MCP Router 共享"))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { viaRouter },
                                    set: { on in
                                        viaRouter = on
                                        Task { await onToggleRouter(on) }
                                    }
                                ))
                                .labelsHidden()
                                .tint(MagpieTheme.green)
                            }
                        }
                    }
                    .magpieCard()

                    HStack(spacing: 10) {
                        if server.isRemote {
                            Button(action: onOAuth) {
                                Label(String(localized: "OAuth 登录 / 退出"), systemImage: "person.badge.key.fill")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.bordered)
                        }

                        Button(action: onScanServer) {
                            Label(String(localized: "安全扫描"), systemImage: "checkmark.shield")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                    }

                    if let env = server.env, !env.isEmpty {
                        MagpieMaskedKeyValueCard(title: String(localized: "环境变量 (env)"), items: env)
                    }

                    if let headers = server.headers, !headers.isEmpty {
                        MagpieMaskedKeyValueCard(title: String(localized: "请求头 (headers)"), items: headers)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        MagpieSectionLabel(title: String(localized: "分配给 Agent"))
                        VStack(spacing: 0) {
                            ForEach(Array(agents.enumerated()), id: \.element.id) { index, agent in
                                let lacksEnvRef = !server.referencedEnvNames.isEmpty && agent.noEnvRefs == true
                                Button {
                                    guard !lacksEnvRef else { return }
                                    var next = selected
                                    if next.contains(agent.id) { next.remove(agent.id) } else { next.insert(agent.id) }
                                    selected = next
                                    Task { await onSaveAgents(Array(next).sorted()) }
                                    MagpieHaptics.light()
                                } label: {
                                    HStack(spacing: 11) {
                                        MagpieIconView(icon: agent.icon, name: agent.displayName, size: 26, cornerRadius: 7)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(agent.displayName)
                                                .font(.subheadline)
                                                .foregroundStyle(lacksEnvRef ? MagpieTheme.textMuted : MagpieTheme.textPrimary)
                                            if lacksEnvRef {
                                                Text(String(localized: "不支持展开 ${VAR} 引用"))
                                                    .font(.caption2)
                                                    .foregroundStyle(MagpieTheme.amber)
                                            }
                                        }
                                        Spacer()
                                        Image(systemName: selected.contains(agent.id) ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 18))
                                            .foregroundStyle(selected.contains(agent.id) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.5))
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(lacksEnvRef)

                                if index < agents.count - 1 {
                                    Divider().background(MagpieTheme.borderSubtle).padding(.leading, 50)
                                }
                            }
                        }
                        .magpieCard(padding: 0)
                    }

                    Button(role: .destructive) {
                        showingRemoveConfirm = true
                    } label: {
                        Label(String(localized: "从库中移除服务"), systemImage: "trash")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(MagpieTheme.red)
                    .background(MagpieTheme.redSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(16)
            }
            .magpiePageBackground()
            .navigationTitle(server.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(String(localized: "编辑"), action: onEdit)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .alert(String(localized: "移除这个 MCP 服务？"), isPresented: $showingRemoveConfirm) {
                Button(String(localized: "移除"), role: .destructive) {
                    working = true
                    Task {
                        let removed = await onRemove()
                        working = false
                        if removed { dismiss() }
                    }
                }
                Button(String(localized: "取消"), role: .cancel) {}
            }
        }
    }
}

struct LibraryServerEditorSheet: View {
    let existing: LibraryServerDTO?
    let agents: [LibraryAgentDTO]
    let availableEnvNames: [String]
    let onSave: (String, String, String, String, [String], [String: String], String, [String: String], String, [String]) async -> (Bool, String?)

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var transport: String
    @State private var command: String
    @State private var arguments: String
    @State private var envPairs: [EditableKeyValuePair]
    @State private var url: String
    @State private var headerPairs: [EditableKeyValuePair]
    @State private var note: String
    @State private var selected: Set<String>
    @State private var working = false
    @State private var errorMessage: String?

    init(
        existing: LibraryServerDTO?,
        agents: [LibraryAgentDTO],
        availableEnvNames: [String],
        onSave: @escaping (String, String, String, String, [String], [String: String], String, [String: String], String, [String]) async -> (Bool, String?)
    ) {
        self.existing = existing
        self.agents = agents
        self.availableEnvNames = availableEnvNames
        self.onSave = onSave
        _name = State(initialValue: existing?.name ?? "")
        _transport = State(initialValue: existing?.transport ?? "stdio")
        _command = State(initialValue: existing?.command ?? "")
        _arguments = State(initialValue: MCPArgumentSerializer.format(existing?.args ?? []))
        _envPairs = State(initialValue: EditableKeyValuePair.fromDictionary(existing?.env))
        _url = State(initialValue: existing?.url ?? "")
        _headerPairs = State(initialValue: EditableKeyValuePair.fromDictionary(existing?.headers))
        _note = State(initialValue: existing?.note ?? "")
        if let existing {
            _selected = State(initialValue: Set(existing.agents ?? []))
        } else {
            _selected = State(initialValue: Set(agents.map(\.id)))
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (transport == "stdio"
                ? !command.trimmingCharacters(in: .whitespaces).isEmpty
                : !url.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "连接")) {
                    TextField(String(localized: "名称（例如 github）"), text: $name)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.system(.body, design: .monospaced))

                    Picker(String(localized: "传输方式"), selection: $transport) {
                        Text("stdio").tag("stdio")
                        Text("HTTP").tag("http")
                        Text("SSE").tag("sse")
                    }

                    if transport == "stdio" {
                        TextField(String(localized: "命令（例如 npx）"), text: $command)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .font(.system(.body, design: .monospaced))
                        TextField(String(localized: "参数（空格分隔，含空格请加引号）"), text: $arguments)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .font(.system(.body, design: .monospaced))
                    } else {
                        TextField(String(localized: "服务 URL"), text: $url)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            .font(.system(.body, design: .monospaced))
                    }

                    TextField(String(localized: "备注（选填）"), text: $note)
                }

                if transport == "stdio" {
                    MagpieKeyValueFormSection(
                        header: String(localized: "环境变量 (env)"),
                        keyPlaceholder: "GITHUB_TOKEN",
                        valuePlaceholder: String(localized: "值或 ${VAR}"),
                        availableEnvNames: availableEnvNames,
                        pairs: $envPairs
                    )
                } else {
                    MagpieKeyValueFormSection(
                        header: String(localized: "自定义请求头 (headers)"),
                        keyPlaceholder: "Authorization",
                        valuePlaceholder: "Bearer ${TOKEN}",
                        availableEnvNames: availableEnvNames,
                        pairs: $headerPairs
                    )
                }

                Section(String(localized: "分配给 Agent")) {
                    ForEach(agents) { agent in
                        Button {
                            if selected.contains(agent.id) { selected.remove(agent.id) } else { selected.insert(agent.id) }
                        } label: {
                            HStack(spacing: 10) {
                                MagpieIconView(icon: agent.icon, name: agent.displayName, size: 24, cornerRadius: 6)
                                Text(agent.displayName)
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                Spacer()
                                Image(systemName: selected.contains(agent.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(agent.id) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.5))
                            }
                        }
                    }
                }

                if let errorMessage, !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .navigationTitle(existing == nil ? String(localized: "添加 MCP 服务") : existing!.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        if working { ProgressView().controlSize(.small) } else { Text(String(localized: "保存")).fontWeight(.semibold) }
                    }
                    .disabled(!canSave || working)
                }
            }
        }
    }

    private func save() {
        working = true
        errorMessage = nil
        Task {
            let args = MCPArgumentSerializer.parse(arguments)
            let (ok, err) = await onSave(
                existing?.name ?? "",
                name.trimmingCharacters(in: .whitespaces),
                transport,
                command.trimmingCharacters(in: .whitespaces),
                args,
                EditableKeyValuePair.toDictionary(envPairs),
                url.trimmingCharacters(in: .whitespaces),
                EditableKeyValuePair.toDictionary(headerPairs),
                note,
                Array(selected).sorted()
            )
            working = false
            if ok {
                dismiss()
            } else {
                errorMessage = err ?? String(localized: "保存失败")
            }
        }
    }
}
