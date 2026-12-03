import SwiftUI
import UIKit

// MARK: - Agent 详情页的环境变量管理区块与原生运行时开关

private struct AgentEnvErrorBanner: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(MagpieTheme.red)
            Text(message)
                .font(.caption)
                .foregroundStyle(MagpieTheme.red)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(String(localized: "重试"), action: onRetry)
                .font(.caption.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(MagpieTheme.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .magpieCard(padding: 0)
    }
}

struct AgentEnvSectionView: View {
    @Environment(AppModel.self) private var app
    let agentID: String

    @State private var libraryVM = LibraryViewModel()
    @State private var editingTarget: EnvEditTarget?
    @State private var pendingDelete: LibraryEnvVarDTO?

    private var envSupport: LibraryEnvAgentDTO? {
        libraryVM.resolvedEnvAgents.first { $0.id == agentID }
    }

    private var isSupported: Bool {
        guard let envSupport else { return true }
        return envSupport.isSupported
    }

    private var allVars: [LibraryEnvVarDTO] {
        libraryVM.library?.env ?? []
    }

    private var activeVars: [LibraryEnvVarDTO] {
        allVars.filter { $0.agents.contains(agentID) }
    }

    private var inactiveVars: [LibraryEnvVarDTO] {
        allVars.filter { !$0.agents.contains(agentID) }
    }

    var body: some View {
        Group {
            if isSupported || !activeVars.isEmpty || (libraryVM.errorMessage?.isEmpty == false) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        MagpieSectionLabel(
                            title: String(localized: "环境变量"),
                            detail: "\(activeVars.count)"
                        )
                        Spacer()

                        if !inactiveVars.isEmpty && isSupported {
                            Menu {
                                ForEach(inactiveVars) { item in
                                    Button {
                                        attachExisting(item)
                                    } label: {
                                        Label(item.name, systemImage: "plus.circle")
                                    }
                                }
                            } label: {
                                Label(String(localized: "启用已有"), systemImage: "checkmark.circle")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(MagpieTheme.textSecondary)
                            }
                        }

                        if isSupported {
                            Button {
                                editingTarget = EnvEditTarget(existing: nil)
                            } label: {
                                Label(String(localized: "添加"), systemImage: "plus")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(MagpieTheme.accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let err = libraryVM.errorMessage, !err.isEmpty {
                        AgentEnvErrorBanner(message: err) {
                            if let client = app.client {
                                Task { await libraryVM.load(client: client) }
                            }
                        }
                    }

                    if libraryVM.isLoading && libraryVM.library == nil {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(String(localized: "正在加载环境变量…"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textMuted)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .magpieCard(padding: 0)
                    } else if activeVars.isEmpty && libraryVM.library != nil {
                        HStack {
                            Image(systemName: "key.horizontal")
                                .foregroundStyle(MagpieTheme.textMuted)
                            Text(String(localized: "暂未启用环境变量"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textMuted)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .magpieCard(padding: 0)
                    } else if !activeVars.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(activeVars) { item in
                                AgentEnvVarRow(
                                    item: item,
                                    agentID: agentID,
                                    onEdit: { editingTarget = EnvEditTarget(existing: item) },
                                    onDetach: { detachFromAgent(item) },
                                    onDelete: { pendingDelete = item }
                                )
                            }
                        }
                    }
                }
            }
        }
        .task(id: agentID) {
            if let client = app.client {
                await libraryVM.load(client: client)
            }
        }
        .sheet(item: $editingTarget) { target in
            LibraryEnvEditorSheet(
                existing: target.existing,
                envAgents: libraryVM.resolvedEnvAgents,
                defaultSelectedAgentID: agentID,
                displayName: { libraryVM.agentName($0) },
                displayIcon: { libraryVM.agentIcon($0) },
                shortPath: shortPath,
                onSave: { old, name, value, agents in
                    guard let client = app.client else { return (false, String(localized: "未连接")) }
                    let ok = await libraryVM.saveEnv(
                        client: client,
                        old: old,
                        name: name,
                        value: value,
                        agents: agents
                    )
                    return (ok, libraryVM.errorMessage)
                },
                onDelete: { name in
                    guard let client = app.client else { return false }
                    return await libraryVM.removeEnv(client: client, name: name)
                }
            )
        }
        .alert(
            String(localized: "全局删除变量 \(pendingDelete?.name ?? "")？"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            Button(String(localized: "删除"), role: .destructive) {
                if let item = pendingDelete, let client = app.client {
                    Task { _ = await libraryVM.removeEnv(client: client, name: item.name) }
                }
                pendingDelete = nil
            }
            Button(String(localized: "取消"), role: .cancel) { pendingDelete = nil }
        }
    }

    private func attachExisting(_ item: LibraryEnvVarDTO) {
        guard let client = app.client else { return }
        var next = Set(item.agents)
        next.insert(agentID)
        MagpieHaptics.light()
        Task {
            _ = await libraryVM.setEnvAgents(client: client, name: item.name, agents: Array(next).sorted())
        }
    }

    private func detachFromAgent(_ item: LibraryEnvVarDTO) {
        guard let client = app.client else { return }
        var next = Set(item.agents)
        next.remove(agentID)
        MagpieHaptics.light()
        Task {
            _ = await libraryVM.setEnvAgents(client: client, name: item.name, agents: Array(next).sorted())
        }
    }

    private func shortPath(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        if let home = libraryVM.library?.home, !home.isEmpty, path.hasPrefix(home) {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }
}

private struct AgentEnvVarRow: View {
    let item: LibraryEnvVarDTO
    let agentID: String
    let onEdit: () -> Void
    let onDetach: () -> Void
    let onDelete: () -> Void

    @State private var isRevealed = false
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onEdit) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textPrimary)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)

                if item.agents.count > 1 {
                    MagpieStatusChip(
                        text: String(localized: "共享 \(item.agents.count)"),
                        color: MagpieTheme.cyan
                    )
                }

                Spacer(minLength: 4)

                Button {
                    isRevealed.toggle()
                    MagpieHaptics.selection()
                } label: {
                    Image(systemName: isRevealed ? "eye.slash.fill" : "eye")
                        .font(.system(size: 12.5))
                        .foregroundStyle(isRevealed ? MagpieTheme.accent : MagpieTheme.textMuted)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)

                Button {
                    UIPasteboard.general.string = item.value
                    withAnimation(.snappy(duration: 0.2)) { isCopied = true }
                    MagpieHaptics.success()
                    Task {
                        try? await Task.sleep(for: .milliseconds(1400))
                        withAnimation(.snappy(duration: 0.2)) { isCopied = false }
                    }
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12))
                        .foregroundStyle(isCopied ? MagpieTheme.green : MagpieTheme.textMuted)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)

                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .font(.system(size: 12))
                        .foregroundStyle(MagpieTheme.textMuted)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)

                Button(action: onDetach) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(MagpieTheme.accent)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "在此 Agent 停用"))
            }

            EnvMaskedValueBox(value: item.value, isRevealed: isRevealed)
        }
        .magpieLiquidCard(padding: 11, cornerRadius: 16)
        .contextMenu {
            Button(action: onEdit) {
                Label(String(localized: "编辑变量"), systemImage: "pencil")
            }
            Button(action: onDetach) {
                Label(String(localized: "在此 Agent 停用"), systemImage: "minus.circle")
            }
            Divider()
            Button(role: .destructive, action: onDelete) {
                Label(String(localized: "从库中彻底删除"), systemImage: "trash")
            }
        }
    }
}

// MARK: - Agent 遥测与独立应用开关卡片

struct AgentRuntimeSwitchesCard: View {
    @Environment(AppModel.self) private var app
    let agent: AgentDTO
    var actionVM: AgentsViewModel
    let onMessage: (String) -> Void

    var body: some View {
        if agent.telemetry != nil || (agent.id == "claude-desktop" && agent.isolated != nil) {
            VStack(spacing: 0) {
                if let telemetry = agent.telemetry {
                    HStack(spacing: 12) {
                        Image(systemName: "antenna.radiowaves.left.and.right.slash")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(MagpieTheme.green)
                            .frame(width: 30, height: 30)
                            .background(MagpieTheme.greenSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "关闭 Agent 遥测"))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(MagpieTheme.textPrimary)
                            if let keys = telemetry.keys, !keys.isEmpty {
                                Text(keys.joined(separator: " · "))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.textSecondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        Toggle("", isOn: Binding(
                            get: { telemetry.off == true },
                            set: { wantOff in
                                guard let client = app.client else { return }
                                MagpieHaptics.light()
                                Task {
                                    let ok = await actionVM.setTelemetry(
                                        client: client,
                                        app: app,
                                        agentID: agent.id,
                                        off: wantOff
                                    )
                                    if !ok, let err = actionVM.saveError {
                                        onMessage(err)
                                    }
                                }
                            }
                        ))
                        .labelsHidden()
                        .tint(MagpieTheme.green)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }

                if agent.telemetry != nil && agent.id == "claude-desktop" && agent.isolated != nil {
                    Divider().background(MagpieTheme.borderSubtle).padding(.leading, 56)
                }

                if agent.id == "claude-desktop", let isolated = agent.isolated {
                    HStack(spacing: 12) {
                        Image(systemName: "app.badge.checkmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(MagpieTheme.purple)
                            .frame(width: 30, height: 30)
                            .background(MagpieTheme.purple.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        Text("Claude Magpie")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(MagpieTheme.textPrimary)

                        Spacer()

                        Toggle("", isOn: Binding(
                            get: { isolated.on == true },
                            set: { on in
                                guard let client = app.client else { return }
                                MagpieHaptics.light()
                                Task {
                                    let ok = await actionVM.setDesktopIsolated(
                                        client: client,
                                        app: app,
                                        on: on
                                    )
                                    if !ok, let err = actionVM.saveError {
                                        onMessage(err)
                                    }
                                }
                            }
                        ))
                        .labelsHidden()
                        .tint(MagpieTheme.green)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }
            .magpieCard(padding: 0)
        }
    }
}

// MARK: - Agent 插件自定义字段行（toggle / choice）

struct AgentPluginSettingRow: View {
    @Environment(AppModel.self) private var app
    let agentID: String
    let field: FieldDTO
    var actionVM: AgentsViewModel
    let onMessage: (String) -> Void

    var body: some View {
        let displayTitle = MagpieFieldFormat.displayTitle(for: field)
        let showSubtitle = MagpieFieldFormat.shouldShowKeySubtitle(title: displayTitle, key: field.key)
        if let setting = field.setting, setting.isToggle {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayTitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    if showSubtitle {
                        Text(field.key)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textSecondary)
                    }
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { field.boolValue },
                    set: { on in
                        guard let client = app.client else { return }
                        Task {
                            let ok = await actionVM.pick(
                                client: client,
                                app: app,
                                agentID: agentID,
                                fieldKey: field.key,
                                value: on ? "true" : "false"
                            )
                            if !ok, let err = actionVM.saveError { onMessage(err) }
                        }
                    }
                ))
                .labelsHidden()
                .tint(MagpieTheme.green)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        } else if let setting = field.setting, setting.isChoice, let opts = setting.options, !opts.isEmpty {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayTitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    if showSubtitle {
                        Text(field.key)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textSecondary)
                    }
                }
                Spacer()
                Picker("", selection: Binding(
                    get: { field.effectiveValue },
                    set: { val in
                        guard let client = app.client else { return }
                        Task {
                            let ok = await actionVM.pick(
                                client: client,
                                app: app,
                                agentID: agentID,
                                fieldKey: field.key,
                                value: val
                            )
                            if !ok, let err = actionVM.saveError { onMessage(err) }
                        }
                    }
                )) {
                    ForEach(opts) { opt in
                        Text(opt.displayLabel).tag(opt.value)
                    }
                }
                .labelsHidden()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        } else {
            NavigationLink(value: PickerRoute(agentID: agentID, fieldKey: field.key)) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayTitle)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(MagpieTheme.textPrimary)
                        if showSubtitle {
                            Text(field.key)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textSecondary)
                        }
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
                .padding(.vertical, 13)
            }
            .buttonStyle(.plain)
        }
    }
}
