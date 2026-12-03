import SwiftUI
import UIKit

// MARK: - 1. Library 共享规则 (`rules` / `ruleAgents`)

struct LibraryRulesSection: View {
    @Environment(AppModel.self) private var app
    var viewModel: LibraryViewModel
    let searchText: String

    @State private var editingTarget: RuleEditTarget?

    private var rules: [LibraryRuleDTO] { viewModel.library?.rules ?? [] }
    private var ruleAgents: [LibraryRuleAgentDTO] { viewModel.library?.ruleAgents ?? [] }

    private var filteredRules: [LibraryRuleDTO] {
        guard !searchText.isEmpty else { return rules }
        let q = searchText.lowercased()
        return rules.filter {
            $0.name.lowercased().contains(q)
                || $0.body.lowercased().contains(q)
                || ($0.paths ?? []).contains(where: { $0.lowercased().contains(q) })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                MagpieSectionLabel(title: String(localized: "规则"), detail: "\(filteredRules.count)")
                Spacer()
                Button {
                    editingTarget = RuleEditTarget(existing: nil)
                } label: {
                    Label(String(localized: "添加"), systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(MagpieTheme.accent)
            }

            if filteredRules.isEmpty {
                LibraryCompactEmptyCard(
                    icon: "checklist",
                    title: searchText.isEmpty ? String(localized: "暂无共享规则") : String(localized: "无匹配规则"),
                    actionTitle: searchText.isEmpty ? String(localized: "新建规则") : nil
                ) {
                    editingTarget = RuleEditTarget(existing: nil)
                }
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredRules) { rule in
                        Button {
                            editingTarget = RuleEditTarget(existing: rule)
                        } label: {
                            ruleCard(rule)
                        }
                        .buttonStyle(MagpiePressableStyle())
                    }
                }
            }
        }
        .sheet(item: $editingTarget) { target in
            LibraryRuleEditorSheet(
                existing: target.existing,
                ruleAgents: ruleAgents,
                displayName: { viewModel.agentName($0) },
                displayIcon: { viewModel.agentIcon($0) },
                onSave: { old, name, paths, body, agents in
                    guard let client = app.client else { return (false, String(localized: "未连接")) }
                    let ok = await viewModel.saveRule(
                        client: client,
                        old: old,
                        name: name,
                        paths: paths,
                        body: body,
                        agents: agents
                    )
                    return (ok, viewModel.errorMessage)
                },
                onDelete: { name in
                    guard let client = app.client else { return false }
                    return await viewModel.removeRule(client: client, name: name)
                }
            )
        }
    }

    private func ruleCard(_ rule: LibraryRuleDTO) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "checklist")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.accent)
                    .frame(width: 32, height: 32)
                    .background(MagpieTheme.accentSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(rule.name)
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textPrimary)
                        if let paths = rule.paths, !paths.isEmpty {
                            MagpieStatusChip(text: "\(paths.count) glob", color: MagpieTheme.cyan)
                        }
                    }
                    Text(rule.body)
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textMuted)
            }

            LibraryAssignedAgentsBar(agentIDs: rule.agents, viewModel: viewModel)
        }
        .magpieLiquidCard(padding: 12, cornerRadius: 18)
    }
}

private struct RuleEditTarget: Identifiable {
    let id = UUID()
    let existing: LibraryRuleDTO?
}

private struct LibraryRuleEditorSheet: View {
    let existing: LibraryRuleDTO?
    let ruleAgents: [LibraryRuleAgentDTO]
    let displayName: (String) -> String
    let displayIcon: (String) -> String?
    let onSave: (String, String, [String], String, [String]) async -> (Bool, String?)
    let onDelete: (String) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var pathsText: String
    @State private var ruleBody: String
    @State private var selectedAgents: Set<String>
    @State private var working = false
    @State private var errorMessage: String?

    init(
        existing: LibraryRuleDTO?,
        ruleAgents: [LibraryRuleAgentDTO],
        displayName: @escaping (String) -> String,
        displayIcon: @escaping (String) -> String?,
        onSave: @escaping (String, String, [String], String, [String]) async -> (Bool, String?),
        onDelete: @escaping (String) async -> Bool
    ) {
        self.existing = existing
        self.ruleAgents = ruleAgents
        self.displayName = displayName
        self.displayIcon = displayIcon
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: existing?.name ?? "")
        _pathsText = State(initialValue: (existing?.paths ?? []).joined(separator: "\n"))
        _ruleBody = State(initialValue: existing?.body ?? "")
        if let existing {
            _selectedAgents = State(initialValue: Set(existing.agents))
        } else {
            _selectedAgents = State(initialValue: Set(ruleAgents.filter(\.isSupported).map(\.id)))
        }
    }

    private var parsedPaths: [String] {
        pathsText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !ruleBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "规则")) {
                    TextField(String(localized: "名称（小写字母、数字、-、_）"), text: $name)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    TextField(String(localized: "匹配路径 glob（选填，每行一条，如 **/*.swift）"), text: $pathsText, axis: .vertical)
                        .font(.system(size: 12.5, design: .monospaced))
                        .lineLimit(1...4)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    TextEditor(text: $ruleBody)
                        .font(.system(size: 12.5, design: .monospaced))
                        .frame(minHeight: 160)
                }

                Section(String(localized: "生效 Agent")) {
                    ForEach(ruleAgents.filter { $0.isSupported || selectedAgents.contains($0.id) }) { agent in
                        let blockedByPaths = !parsedPaths.isEmpty && agent.paths != true
                        Button {
                            guard agent.isSupported && !blockedByPaths else { return }
                            if selectedAgents.contains(agent.id) {
                                selectedAgents.remove(agent.id)
                            } else {
                                selectedAgents.insert(agent.id)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                MagpieIconView(icon: displayIcon(agent.id), name: displayName(agent.id), size: 24, cornerRadius: 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(displayName(agent.id))
                                        .foregroundStyle(MagpieTheme.textPrimary)
                                    if blockedByPaths {
                                        Text(String(localized: "不支持按路径过滤"))
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.amber)
                                    }
                                }
                                Spacer()
                                Image(systemName: selectedAgents.contains(agent.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedAgents.contains(agent.id) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.45))
                            }
                        }
                        .disabled(!agent.isSupported || blockedByPaths)
                    }
                }

                if let errorMessage, !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage).font(.caption).foregroundStyle(MagpieTheme.red)
                    }
                }

                if let existing {
                    Section {
                        Button(role: .destructive) {
                            working = true
                            Task {
                                let ok = await onDelete(existing.name)
                                working = false
                                if ok { dismiss() }
                            }
                        } label: {
                            HStack { Spacer(); Label(String(localized: "删除规则"), systemImage: "trash"); Spacer() }
                        }
                        .disabled(working)
                    }
                }
            }
            .navigationTitle(existing == nil ? String(localized: "新建规则") : existing!.name)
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
                            let validAgents = selectedAgents.filter { id in
                                guard let a = ruleAgents.first(where: { $0.id == id }) else { return true }
                                return a.isSupported && (parsedPaths.isEmpty || a.paths == true)
                            }
                            let (ok, err) = await onSave(
                                existing?.name ?? "",
                                name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                                parsedPaths,
                                ruleBody,
                                Array(validAgents).sorted()
                            )
                            working = false
                            if ok { dismiss() } else { errorMessage = err }
                        }
                    } label: {
                        if working { ProgressView().controlSize(.small) } else { Text(String(localized: "保存")).fontWeight(.semibold) }
                    }
                    .disabled(!canSave || working)
                }
            }
        }
    }
}

// MARK: - 2. Library 共享斜杠命令 (`commands` / `commandAgents` / `commands/probe`)

struct LibraryCommandsSection: View {
    @Environment(AppModel.self) private var app
    var viewModel: LibraryViewModel
    let searchText: String

    @State private var editingTarget: CommandEditTarget?
    @State private var showingImport = false

    private var commands: [LibraryCommandDTO] { viewModel.library?.commands ?? [] }
    private var commandAgents: [LibraryCommandAgentDTO] { viewModel.library?.commandAgents ?? [] }

    private var filteredCommands: [LibraryCommandDTO] {
        guard !searchText.isEmpty else { return commands }
        let q = searchText.lowercased()
        return commands.filter {
            $0.name.lowercased().contains(q)
                || $0.description.lowercased().contains(q)
                || $0.prompt.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                MagpieSectionLabel(title: String(localized: "斜杠命令"), detail: "\(filteredCommands.count)")
                Spacer()
                Button {
                    showingImport = true
                } label: {
                    Label(String(localized: "从 Agent 导入"), systemImage: "square.and.arrow.down")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(MagpieTheme.textSecondary)

                Button {
                    editingTarget = CommandEditTarget(existing: nil)
                } label: {
                    Label(String(localized: "添加"), systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(MagpieTheme.accent)
            }

            if filteredCommands.isEmpty {
                LibraryCompactEmptyCard(
                    icon: "slash.circle",
                    title: searchText.isEmpty ? String(localized: "暂无共享斜杠命令") : String(localized: "无匹配命令"),
                    actionTitle: searchText.isEmpty ? String(localized: "新建命令") : nil
                ) {
                    editingTarget = CommandEditTarget(existing: nil)
                }
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredCommands) { cmd in
                        Button {
                            editingTarget = CommandEditTarget(existing: cmd)
                        } label: {
                            commandCard(cmd)
                        }
                        .buttonStyle(MagpiePressableStyle())
                    }
                }
            }
        }
        .sheet(item: $editingTarget) { target in
            LibraryCommandEditorSheet(
                existing: target.existing,
                commandAgents: commandAgents,
                displayName: { viewModel.agentName($0) },
                displayIcon: { viewModel.agentIcon($0) },
                onSave: { old, name, desc, prompt, agents in
                    guard let client = app.client else { return (false, String(localized: "未连接")) }
                    let ok = await viewModel.saveCommand(
                        client: client,
                        old: old,
                        name: name,
                        description: desc,
                        prompt: prompt,
                        agents: agents
                    )
                    return (ok, viewModel.errorMessage)
                },
                onDelete: { name in
                    guard let client = app.client else { return false }
                    return await viewModel.removeCommand(client: client, name: name)
                }
            )
        }
        .sheet(isPresented: $showingImport) {
            LibraryCommandImportSheet(viewModel: viewModel)
        }
    }

    private func commandCard(_ cmd: LibraryCommandDTO) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "slash.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(MagpieTheme.purple)
                    .frame(width: 32, height: 32)
                    .background(MagpieTheme.purple.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(cmd.slashName)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    if !cmd.description.isEmpty {
                        Text(cmd.description)
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textMuted)
            }

            LibraryAssignedAgentsBar(agentIDs: cmd.agents, viewModel: viewModel)
        }
        .magpieLiquidCard(padding: 12, cornerRadius: 18)
    }
}

private struct CommandEditTarget: Identifiable {
    let id = UUID()
    let existing: LibraryCommandDTO?
}

private struct LibraryCommandEditorSheet: View {
    let existing: LibraryCommandDTO?
    let commandAgents: [LibraryCommandAgentDTO]
    let displayName: (String) -> String
    let displayIcon: (String) -> String?
    let onSave: (String, String, String, String, [String]) async -> (Bool, String?)
    let onDelete: (String) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var desc: String
    @State private var prompt: String
    @State private var selectedAgents: Set<String>
    @State private var working = false
    @State private var errorMessage: String?

    init(
        existing: LibraryCommandDTO?,
        commandAgents: [LibraryCommandAgentDTO],
        displayName: @escaping (String) -> String,
        displayIcon: @escaping (String) -> String?,
        onSave: @escaping (String, String, String, String, [String]) async -> (Bool, String?),
        onDelete: @escaping (String) async -> Bool
    ) {
        self.existing = existing
        self.commandAgents = commandAgents
        self.displayName = displayName
        self.displayIcon = displayIcon
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: existing?.name ?? "")
        _desc = State(initialValue: existing?.description ?? "")
        _prompt = State(initialValue: existing?.prompt ?? "")
        if let existing {
            _selectedAgents = State(initialValue: Set(existing.agents))
        } else {
            _selectedAgents = State(initialValue: Set(commandAgents.filter(\.isSupported).map(\.id)))
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "命令")) {
                    HStack(spacing: 4) {
                        Text("/").font(.system(.body, design: .monospaced)).foregroundStyle(MagpieTheme.textMuted)
                        TextField("review-pr", text: $name)
                            .font(.system(.body, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                    TextField(String(localized: "简短描述（选填）"), text: $desc)
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $prompt)
                            .font(.system(size: 12.5, design: .monospaced))
                            .frame(minHeight: 160)
                        if prompt.isEmpty {
                            Text(String(localized: "输入命令提示词内容（可使用 $ARGUMENTS 接收参数）…"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(MagpieTheme.textMuted)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                }

                Section(String(localized: "生效 Agent")) {
                    ForEach(commandAgents.filter { $0.isSupported || selectedAgents.contains($0.id) }) { agent in
                        Button {
                            guard agent.isSupported else { return }
                            if selectedAgents.contains(agent.id) {
                                selectedAgents.remove(agent.id)
                            } else {
                                selectedAgents.insert(agent.id)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                MagpieIconView(icon: displayIcon(agent.id), name: displayName(agent.id), size: 24, cornerRadius: 6)
                                Text(displayName(agent.id))
                                    .foregroundStyle(agent.isSupported ? MagpieTheme.textPrimary : MagpieTheme.textMuted)
                                Spacer()
                                Image(systemName: selectedAgents.contains(agent.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedAgents.contains(agent.id) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.45))
                            }
                        }
                        .disabled(!agent.isSupported)
                    }
                }

                if let errorMessage, !errorMessage.isEmpty {
                    Section { Text(errorMessage).font(.caption).foregroundStyle(MagpieTheme.red) }
                }

                if let existing {
                    Section {
                        Button(role: .destructive) {
                            working = true
                            Task {
                                let ok = await onDelete(existing.name)
                                working = false
                                if ok { dismiss() }
                            }
                        } label: {
                            HStack { Spacer(); Label(String(localized: "删除命令"), systemImage: "trash"); Spacer() }
                        }
                        .disabled(working)
                    }
                }
            }
            .navigationTitle(existing == nil ? String(localized: "新建斜杠命令") : existing!.slashName)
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
                            let valid = selectedAgents.filter { id in
                                commandAgents.first(where: { $0.id == id })?.isSupported ?? true
                            }
                            let (ok, err) = await onSave(
                                existing?.name ?? "",
                                name,
                                desc,
                                prompt,
                                Array(valid).sorted()
                            )
                            working = false
                            if ok { dismiss() } else { errorMessage = err }
                        }
                    } label: {
                        if working { ProgressView().controlSize(.small) } else { Text(String(localized: "保存")).fontWeight(.semibold) }
                    }
                    .disabled(!canSave || working)
                }
            }
        }
    }
}

struct LibraryCommandImportSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var viewModel: LibraryViewModel

    @State private var candidates: [LibraryCommandCandidateDTO] = []
    @State private var selectedPaths: Set<String> = []
    @State private var probing = true
    @State private var working = false
    @State private var probeError: String?
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            Group {
                if probing {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let probeError, !probeError.isEmpty {
                    ContentUnavailableView {
                        Label(String(localized: "扫描斜杠命令失败"), systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(probeError)
                    } actions: {
                        Button(String(localized: "重试")) {
                            Task { await runProbe() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if candidates.isEmpty {
                    ContentUnavailableView(
                        String(localized: "未发现可导入命令"),
                        systemImage: "slash.circle"
                    )
                } else {
                    List {
                        if let importError, !importError.isEmpty {
                            Section {
                                HStack(spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(MagpieTheme.red)
                                    Text(importError)
                                        .font(.caption)
                                        .foregroundStyle(MagpieTheme.red)
                                }
                            }
                        }

                        Section {
                            ForEach(candidates) { item in
                                Button {
                                    guard item.isPickable else { return }
                                    if selectedPaths.contains(item.path) {
                                        selectedPaths.remove(item.path)
                                    } else {
                                        selectedPaths.insert(item.path)
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("/\(item.name)")
                                                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(MagpieTheme.textPrimary)
                                            if let desc = item.description, !desc.isEmpty {
                                                Text(desc).font(.caption2).foregroundStyle(MagpieTheme.textSecondary).lineLimit(1)
                                            }
                                            if let agents = item.agents, !agents.isEmpty {
                                                Text(agents.map { viewModel.agentName($0) }.joined(separator: " · "))
                                                    .font(.caption2)
                                                    .foregroundStyle(MagpieTheme.textSecondary)
                                            }
                                        }
                                        Spacer()
                                        Image(systemName: selectedPaths.contains(item.path) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selectedPaths.contains(item.path) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.45))
                                    }
                                }
                                .disabled(!item.isPickable)
                            }
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "导入斜杠命令"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        guard let client = app.client else {
                            importError = String(localized: "未连接")
                            return
                        }
                        working = true
                        importError = nil
                        Task {
                            let ok = await viewModel.importCommands(
                                client: client,
                                paths: Array(selectedPaths).sorted()
                            )
                            working = false
                            if ok {
                                dismiss()
                            } else {
                                importError = viewModel.errorMessage ?? String(localized: "导入失败")
                            }
                        }
                    } label: {
                        if working { ProgressView().controlSize(.small) } else { Text(String(localized: "导入")).fontWeight(.semibold) }
                    }
                    .disabled(probing || selectedPaths.isEmpty || working)
                }
            }
            .task {
                await runProbe()
            }
        }
    }

    private func runProbe() async {
        guard let client = app.client else {
            probeError = String(localized: "未连接")
            probing = false
            return
        }
        probing = true
        probeError = nil
        importError = nil
        let found = await viewModel.probeCommands(client: client)
        if let err = viewModel.errorMessage, !err.isEmpty {
            candidates = []
            selectedPaths = []
            probeError = err
            probing = false
            return
        }
        candidates = found
        var seenNames: Set<String> = []
        var initial: Set<String> = []
        for c in found where c.isPickable && (c.state ?? "").isEmpty {
            if seenNames.insert(c.name).inserted {
                initial.insert(c.path)
            }
        }
        selectedPaths = initial
        probing = false
    }
}

// MARK: - 3. Library 自定义子代理 (`subagents` + front-matter 编辑 + 按 Agent 批量开关 + 仓库导入)

struct LibrarySubagentsSection: View {
    @Environment(AppModel.self) private var app
    var viewModel: LibraryViewModel
    let searchText: String

    @State private var editingTarget: SubagentEditTarget?
    @State private var showingImport = false

    private var subagents: [LibrarySubagentDTO] { viewModel.library?.subagents ?? [] }
    private var subagentAgents: [LibrarySubagentAgentDTO] { viewModel.library?.subagentAgents ?? [] }
    private var subagentModels: [LibrarySubagentModelDTO] { viewModel.library?.subagentModels ?? [] }

    private var filteredSubagents: [LibrarySubagentDTO] {
        guard !searchText.isEmpty else { return subagents }
        let q = searchText.lowercased()
        return subagents.filter {
            $0.name.lowercased().contains(q)
                || $0.description.lowercased().contains(q)
                || ($0.model?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                MagpieSectionLabel(title: String(localized: "子代理"), detail: "\(filteredSubagents.count)")
                Spacer()

                if !subagents.isEmpty && !subagentAgents.filter(\.isSupported).isEmpty {
                    Menu {
                        ForEach(subagentAgents.filter(\.isSupported)) { agent in
                            let allOn = subagents.allSatisfy { $0.agents.contains(agent.id) }
                            Button {
                                guard let client = app.client else { return }
                                Task {
                                    _ = await viewModel.setAllSubagentsForAgent(
                                        client: client,
                                        agentID: agent.id,
                                        on: !allOn
                                    )
                                }
                            } label: {
                                Label(
                                    allOn
                                        ? String(localized: "从 \(viewModel.agentName(agent.id)) 全部停用")
                                        : String(localized: "全部启用到 \(viewModel.agentName(agent.id))"),
                                    systemImage: allOn ? "checkmark.circle.fill" : "circle"
                                )
                            }
                        }
                    } label: {
                        Label(String(localized: "按 Agent"), systemImage: "person.crop.circle.badge.checkmark")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(MagpieTheme.textSecondary)
                }

                Button {
                    showingImport = true
                } label: {
                    Label(String(localized: "导入"), systemImage: "square.and.arrow.down")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(MagpieTheme.textSecondary)

                Button {
                    editingTarget = SubagentEditTarget(existing: nil)
                } label: {
                    Label(String(localized: "添加"), systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(MagpieTheme.accent)
            }

            if filteredSubagents.isEmpty {
                LibraryCompactEmptyCard(
                    icon: "person.2.wave.2",
                    title: searchText.isEmpty ? String(localized: "暂无自定义子代理") : String(localized: "无匹配子代理"),
                    actionTitle: searchText.isEmpty ? String(localized: "新建子代理") : nil
                ) {
                    editingTarget = SubagentEditTarget(existing: nil)
                }
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredSubagents) { item in
                        Button {
                            editingTarget = SubagentEditTarget(existing: item)
                        } label: {
                            subagentCard(item)
                        }
                        .buttonStyle(MagpiePressableStyle())
                    }
                }
            }
        }
        .sheet(item: $editingTarget) { target in
            LibrarySubagentEditorSheet(
                existing: target.existing,
                subagentAgents: subagentAgents,
                subagentModels: subagentModels,
                availableSkills: (viewModel.library?.skills ?? []).map(\.name),
                availableMCPs: (viewModel.library?.servers ?? []).map(\.name),
                displayName: { viewModel.agentName($0) },
                displayIcon: { viewModel.agentIcon($0) },
                onSave: { old, name, desc, prompt, model, effort, skills, mcp, agents, shape, frontText, file in
                    guard let client = app.client else { return (false, String(localized: "未连接")) }
                    let ok = await viewModel.saveSubagent(
                        client: client,
                        old: old,
                        name: name,
                        description: desc,
                        prompt: prompt,
                        model: model,
                        effort: effort,
                        skills: skills,
                        mcp: mcp,
                        agents: agents,
                        shape: shape,
                        frontText: frontText,
                        file: file
                    )
                    return (ok, viewModel.errorMessage)
                },
                onDelete: { name in
                    guard let client = app.client else { return false }
                    return await viewModel.removeSubagent(client: client, name: name)
                }
            )
        }
        .sheet(isPresented: $showingImport) {
            LibrarySubagentImportSheet(viewModel: viewModel)
        }
    }

    private func subagentCard(_ item: LibrarySubagentDTO) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "person.2.wave.2.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.cyan)
                    .frame(width: 32, height: 32)
                    .background(MagpieTheme.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.name)
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textPrimary)
                        if let effort = item.effort, !effort.isEmpty {
                            MagpieStatusChip(text: effort, color: MagpieTheme.purple)
                        }
                        if let front = item.front, !front.isEmpty {
                            MagpieStatusChip(text: item.shape ?? "front", color: MagpieTheme.accent)
                        }
                    }
                    Text(item.description)
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textMuted)
            }

            if let model = item.model, !model.isEmpty {
                Text(model)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(MagpieTheme.accent)
                    .lineLimit(1)
            }

            LibraryAssignedAgentsBar(agentIDs: item.agents, viewModel: viewModel)
        }
        .magpieLiquidCard(padding: 12, cornerRadius: 18)
    }
}

private struct SubagentEditTarget: Identifiable {
    let id = UUID()
    let existing: LibrarySubagentDTO?
}

struct LibrarySubagentEditorSheet: View {
    let existing: LibrarySubagentDTO?
    let subagentAgents: [LibrarySubagentAgentDTO]
    let subagentModels: [LibrarySubagentModelDTO]
    let availableSkills: [String]
    let availableMCPs: [String]
    let displayName: (String) -> String
    let displayIcon: (String) -> String?
    let onSave: (String, String, String, String, String, String, [String], [String], [String], String, String?, String) async -> (Bool, String?)
    let onDelete: (String) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var desc: String
    @State private var prompt: String
    @State private var model: String
    @State private var effort: String
    @State private var selectedSkills: Set<String>
    @State private var selectedMCPs: Set<String>
    @State private var selectedAgents: Set<String>
    @State private var isBindingsExpanded: Bool
    @State private var shape: String
    @State private var frontText: String
    @State private var frontEdited = false
    @State private var showingFrontMatter: Bool
    @State private var working = false
    @State private var errorMessage: String?

    init(
        existing: LibrarySubagentDTO?,
        subagentAgents: [LibrarySubagentAgentDTO],
        subagentModels: [LibrarySubagentModelDTO],
        availableSkills: [String],
        availableMCPs: [String],
        displayName: @escaping (String) -> String,
        displayIcon: @escaping (String) -> String?,
        onSave: @escaping (String, String, String, String, String, String, [String], [String], [String], String, String?, String) async -> (Bool, String?),
        onDelete: @escaping (String) async -> Bool
    ) {
        self.existing = existing
        self.subagentAgents = subagentAgents
        self.subagentModels = subagentModels
        self.availableSkills = availableSkills
        self.availableMCPs = availableMCPs
        self.displayName = displayName
        self.displayIcon = displayIcon
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: existing?.name ?? "")
        _desc = State(initialValue: existing?.description ?? "")
        _prompt = State(initialValue: existing?.prompt ?? "")
        _model = State(initialValue: existing?.model ?? "")
        _effort = State(initialValue: existing?.effort ?? "")
        let initialSkills = Set(existing?.skills ?? [])
        let initialMCPs = Set(existing?.mcp ?? [])
        _selectedSkills = State(initialValue: initialSkills)
        _selectedMCPs = State(initialValue: initialMCPs)
        _isBindingsExpanded = State(initialValue: !initialSkills.isEmpty || !initialMCPs.isEmpty)
        if let existing {
            _selectedAgents = State(initialValue: Set(existing.agents))
        } else {
            _selectedAgents = State(initialValue: Set(subagentAgents.filter(\.isSupported).map(\.id)))
        }
        let initialFront = existing?.frontText ?? ""
        _shape = State(initialValue: existing?.shape ?? "claude")
        _frontText = State(initialValue: initialFront)
        _showingFrontMatter = State(initialValue: !initialFront.isEmpty)
    }

    private var skillOptions: [String] {
        availableSkills + selectedSkills.subtracting(availableSkills).sorted()
    }

    private var mcpOptions: [String] {
        availableMCPs + selectedMCPs.subtracting(availableMCPs).sorted()
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "基本信息")) {
                    TextField(String(localized: "名称（2–50 位小写字母、数字、-）"), text: $name)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField(String(localized: "职责描述（供主 Agent 判断何时调用）"), text: $desc)
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $prompt)
                            .font(.system(size: 12.5, design: .monospaced))
                            .frame(minHeight: 150)
                        if prompt.isEmpty {
                            Text(String(localized: "输入子代理系统提示词（System Prompt）…"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(MagpieTheme.textMuted)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                }

                Section(String(localized: "模型与推理")) {
                    Picker(String(localized: "Codex 模型"), selection: $model) {
                        Text(String(localized: "跟随主 Agent")).tag("")
                        ForEach(subagentModels) { m in
                            Text(m.displayName).tag(m.id)
                        }
                        if !model.isEmpty && !subagentModels.contains(where: { $0.id == model }) {
                            Text(model).tag(model)
                        }
                    }

                    Picker(String(localized: "推理档位"), selection: $effort) {
                        Text(String(localized: "默认")).tag("")
                        ForEach(["low", "medium", "high", "xhigh", "max"], id: \.self) { lv in
                            Text(lv).tag(lv)
                        }
                    }
                }

                Section {
                    DisclosureGroup(String(localized: "绑定技能与 MCP"), isExpanded: $isBindingsExpanded) {
                        if skillOptions.isEmpty && mcpOptions.isEmpty {
                            Text(String(localized: "当前无可绑定的技能或 MCP 服务"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textMuted)
                        }
                        if !skillOptions.isEmpty {
                            ForEach(skillOptions, id: \.self) { sk in
                                Button {
                                    if selectedSkills.contains(sk) { selectedSkills.remove(sk) } else { selectedSkills.insert(sk) }
                                } label: {
                                    HStack {
                                        Label(sk, systemImage: "sparkles")
                                            .font(.system(size: 12.5, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.textPrimary)
                                        Spacer()
                                        Image(systemName: selectedSkills.contains(sk) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selectedSkills.contains(sk) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.45))
                                    }
                                }
                            }
                        }
                        if !mcpOptions.isEmpty {
                            ForEach(mcpOptions, id: \.self) { sv in
                                Button {
                                    if selectedMCPs.contains(sv) { selectedMCPs.remove(sv) } else { selectedMCPs.insert(sv) }
                                } label: {
                                    HStack {
                                        Label(sv, systemImage: "server.rack")
                                            .font(.system(size: 12.5, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.textPrimary)
                                        Spacer()
                                        Image(systemName: selectedMCPs.contains(sv) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selectedMCPs.contains(sv) ? MagpieTheme.cyan : MagpieTheme.textMuted.opacity(0.45))
                                    }
                                }
                            }
                        }
                    }

                    DisclosureGroup(String(localized: "Front-matter (YAML)"), isExpanded: $showingFrontMatter) {
                        Picker(String(localized: "目标格式"), selection: $shape) {
                            Text("Claude Code").tag("claude")
                            Text("OpenCode").tag("opencode")
                        }
                        .onChange(of: shape) { _, _ in frontEdited = true }

                        TextEditor(text: $frontText)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(minHeight: 100)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .onChange(of: frontText) { _, _ in frontEdited = true }

                        if let left = existing?.frontLeft, !left.isEmpty {
                            Text(String(localized: "已安全忽略字段：\(left.joined(separator: ", "))"))
                                .font(.caption2)
                                .foregroundStyle(MagpieTheme.amber)
                        }
                    }
                }

                Section(String(localized: "生效 Agent")) {
                    ForEach(subagentAgents.filter { $0.isSupported || selectedAgents.contains($0.id) }) { agent in
                        Button {
                            guard agent.isSupported else { return }
                            if selectedAgents.contains(agent.id) {
                                selectedAgents.remove(agent.id)
                            } else {
                                selectedAgents.insert(agent.id)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                MagpieIconView(icon: displayIcon(agent.id), name: displayName(agent.id), size: 24, cornerRadius: 6)
                                Text(displayName(agent.id))
                                    .foregroundStyle(agent.isSupported ? MagpieTheme.textPrimary : MagpieTheme.textMuted)
                                Spacer()
                                Image(systemName: selectedAgents.contains(agent.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedAgents.contains(agent.id) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.45))
                            }
                        }
                        .disabled(!agent.isSupported)
                    }
                }

                if let errorMessage, !errorMessage.isEmpty {
                    Section { Text(errorMessage).font(.caption).foregroundStyle(MagpieTheme.red) }
                }

                if let existing {
                    Section {
                        Button(role: .destructive) {
                            working = true
                            Task {
                                let ok = await onDelete(existing.name)
                                working = false
                                if ok { dismiss() }
                            }
                        } label: {
                            HStack { Spacer(); Label(String(localized: "删除子代理"), systemImage: "trash"); Spacer() }
                        }
                        .disabled(working)
                    }
                }
            }
            .navigationTitle(existing == nil ? String(localized: "新建子代理") : existing!.name)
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
                            let trimmedFront = frontText.trimmingCharacters(in: .whitespacesAndNewlines)
                            let sendFront: String? = (frontEdited || !trimmedFront.isEmpty) ? frontText : nil
                            let effectiveShape = (sendFront != nil && !trimmedFront.isEmpty) ? (shape.isEmpty ? "claude" : shape) : (existing?.shape ?? "")
                            let (ok, err) = await onSave(
                                existing?.name ?? "",
                                name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                                desc,
                                prompt,
                                model,
                                effort,
                                Array(selectedSkills).sorted(),
                                Array(selectedMCPs).sorted(),
                                Array(selectedAgents).sorted(),
                                effectiveShape,
                                sendFront,
                                existing?.file ?? ""
                            )
                            working = false
                            if ok { dismiss() } else { errorMessage = err }
                        }
                    } label: {
                        if working { ProgressView().controlSize(.small) } else { Text(String(localized: "保存")).fontWeight(.semibold) }
                    }
                    .disabled(!canSave || working)
                }
            }
        }
    }
}

private struct LibrarySubagentImportSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var viewModel: LibraryViewModel

    @State private var source = ""
    @State private var probedSource = ""
    @State private var probeGeneration = 0
    @State private var candidates: [LibrarySubagentCandidateDTO] = []
    @State private var selectedPaths: Set<String> = []
    @State private var selectedAgents: Set<String> = []
    @State private var probing = false
    @State private var working = false

    private var supportedAgents: [LibrarySubagentAgentDTO] {
        (viewModel.library?.subagentAgents ?? []).filter(\.isSupported)
    }

    private var trimmedSource: String {
        source.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canImport: Bool {
        !probing
            && !working
            && !probedSource.isEmpty
            && trimmedSource == probedSource
            && !selectedPaths.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "来源仓库或目录")) {
                    HStack {
                        TextField("owner/repo 或路径", text: $source)
                            .font(.system(.body, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Button(String(localized: "扫描")) {
                            probe()
                        }
                        .disabled(trimmedSource.isEmpty || probing || working)
                    }
                }

                if probing {
                    Section {
                        HStack { Spacer(); ProgressView(); Spacer() }
                    }
                } else if !candidates.isEmpty {
                    Section(String(localized: "发现的子代理 (\(candidates.count))")) {
                        ForEach(candidates) { c in
                            Button {
                                guard c.isPickable else { return }
                                if selectedPaths.contains(c.path) {
                                    selectedPaths.remove(c.path)
                                } else {
                                    selectedPaths.insert(c.path)
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(c.name)
                                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.textPrimary)
                                        if let desc = c.description, !desc.isEmpty {
                                            Text(desc).font(.caption2).foregroundStyle(MagpieTheme.textSecondary).lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: selectedPaths.contains(c.path) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selectedPaths.contains(c.path) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.45))
                                }
                            }
                            .disabled(!c.isPickable)
                        }
                    }

                    Section(String(localized: "生效 Agent")) {
                        ForEach(supportedAgents) { agent in
                            Button {
                                if selectedAgents.contains(agent.id) {
                                    selectedAgents.remove(agent.id)
                                } else {
                                    selectedAgents.insert(agent.id)
                                }
                            } label: {
                                HStack {
                                    MagpieIconView(icon: viewModel.agentIcon(agent.id), name: viewModel.agentName(agent.id), size: 22, cornerRadius: 5)
                                    Text(viewModel.agentName(agent.id)).foregroundStyle(MagpieTheme.textPrimary)
                                    Spacer()
                                    Image(systemName: selectedAgents.contains(agent.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selectedAgents.contains(agent.id) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.45))
                                }
                            }
                        }
                    }
                }

                if let err = viewModel.errorMessage, !err.isEmpty {
                    Section { Text(err).font(.caption).foregroundStyle(MagpieTheme.red) }
                }
            }
            .navigationTitle(String(localized: "导入子代理"))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if selectedAgents.isEmpty {
                    selectedAgents = Set(supportedAgents.map(\.id))
                }
            }
            .onChange(of: source) { _, _ in
                if trimmedSource != probedSource {
                    probeGeneration += 1
                    probing = false
                    probedSource = ""
                    candidates = []
                    selectedPaths = []
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        guard let client = app.client, canImport else { return }
                        let importSource = probedSource
                        working = true
                        Task {
                            let ok = await viewModel.importSubagents(
                                client: client,
                                source: importSource,
                                paths: Array(selectedPaths),
                                agents: Array(selectedAgents)
                            )
                            working = false
                            if ok { dismiss() }
                        }
                    } label: {
                        if working { ProgressView().controlSize(.small) } else { Text(String(localized: "导入")).fontWeight(.semibold) }
                    }
                    .disabled(!canImport)
                }
            }
        }
    }

    private func probe() {
        guard let client = app.client else { return }
        let target = trimmedSource
        guard !target.isEmpty else { return }
        probeGeneration += 1
        let generation = probeGeneration
        probing = true
        probedSource = ""
        candidates = []
        selectedPaths = []
        Task {
            let found = await viewModel.probeSubagents(
                client: client,
                source: target
            )
            guard generation == probeGeneration, trimmedSource == target else { return }
            probedSource = target
            candidates = found
            let pickable = found.filter(\.isPickable)
            selectedPaths = pickable.count <= 5 ? Set(pickable.map(\.path)) : []
            probing = false
        }
    }
}

// MARK: - 4. Library Hooks (`hooks` / `hookAgents` / `foundHooks`)

struct LibraryHooksSection: View {
    @Environment(AppModel.self) private var app
    var viewModel: LibraryViewModel
    let searchText: String

    @State private var editingTarget: HookEditTarget?

    private var hooks: [LibraryHookDTO] { viewModel.library?.hooks ?? [] }
    private var hookAgents: [LibraryHookAgentDTO] { viewModel.library?.hookAgents ?? [] }
    private var foundHooks: [LibraryFoundHookDTO] {
        (viewModel.library?.foundHooks ?? []).filter { !$0.isOwnedByTool }
    }

    private var filteredHooks: [LibraryHookDTO] {
        guard !searchText.isEmpty else { return hooks }
        let q = searchText.lowercased()
        return hooks.filter {
            $0.name.lowercased().contains(q)
                || $0.command.lowercased().contains(q)
                || $0.event.lowercased().contains(q)
        }
    }

    private var filteredFoundHooks: [LibraryFoundHookDTO] {
        guard !searchText.isEmpty else { return foundHooks }
        let q = searchText.lowercased()
        return foundHooks.filter {
            $0.event.lowercased().contains(q)
                || $0.agent.lowercased().contains(q)
                || ($0.matcher?.lowercased().contains(q) ?? false)
                || $0.commands.contains(where: { $0.lowercased().contains(q) })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                MagpieSectionLabel(title: "Hooks", detail: "\(filteredHooks.count)")
                Spacer()
                Button {
                    editingTarget = HookEditTarget(existing: nil)
                } label: {
                    Label(String(localized: "添加"), systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(MagpieTheme.accent)
            }

            if filteredHooks.isEmpty {
                LibraryCompactEmptyCard(
                    icon: "bolt.horizontal",
                    title: searchText.isEmpty ? String(localized: "暂无共享 Hook") : String(localized: "无匹配 Hook"),
                    actionTitle: searchText.isEmpty ? String(localized: "新建 Hook") : nil
                ) {
                    editingTarget = HookEditTarget(existing: nil)
                }
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredHooks) { hook in
                        Button {
                            editingTarget = HookEditTarget(existing: hook)
                        } label: {
                            hookCard(hook)
                        }
                        .buttonStyle(MagpiePressableStyle())
                    }
                }
            }

            if !filteredFoundHooks.isEmpty {
                MagpieSectionLabel(
                    title: String(localized: "Agent 现有 Hook"),
                    detail: "\(filteredFoundHooks.count)"
                )
                LazyVStack(spacing: 0) {
                    ForEach(Array(filteredFoundHooks.enumerated()), id: \.element.id) { index, item in
                        HStack(spacing: 10) {
                            MagpieIconView(
                                icon: viewModel.agentIcon(item.agent),
                                name: viewModel.agentName(item.agent),
                                size: 24,
                                cornerRadius: 6
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.event)
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(MagpieTheme.textPrimary)
                                    if let matcher = item.matcher, !matcher.isEmpty {
                                        MagpieStatusChip(text: matcher, color: MagpieTheme.cyan)
                                    }
                                }
                                Text(item.commands.joined(separator: " && "))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if item.canImport {
                                Button(String(localized: "纳管")) {
                                    guard let client = app.client else { return }
                                    Task { _ = await viewModel.importFoundHooks(client: client, keys: [item.key]) }
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.plain)
                                .foregroundStyle(MagpieTheme.accent)
                            }
                            Button(role: .destructive) {
                                guard let client = app.client else { return }
                                Task { _ = await viewModel.removeFoundHooks(client: client, keys: [item.key]) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(MagpieTheme.red.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        if index < filteredFoundHooks.count - 1 {
                            Divider().background(MagpieTheme.borderSubtle).padding(.leading, 48)
                        }
                    }
                }
                .magpieCard(padding: 0)
            }
        }
        .sheet(item: $editingTarget) { target in
            LibraryHookEditorSheet(
                existing: target.existing,
                hookAgents: hookAgents,
                displayName: { viewModel.agentName($0) },
                displayIcon: { viewModel.agentIcon($0) },
                onSave: { old, name, desc, event, matcher, command, timeout, agents in
                    guard let client = app.client else { return (false, String(localized: "未连接")) }
                    let ok = await viewModel.saveHook(
                        client: client,
                        old: old,
                        name: name,
                        description: desc,
                        event: event,
                        matcher: matcher,
                        command: command,
                        timeout: timeout,
                        agents: agents
                    )
                    return (ok, viewModel.errorMessage)
                },
                onDelete: { name in
                    guard let client = app.client else { return false }
                    return await viewModel.removeHook(client: client, name: name)
                }
            )
        }
    }

    private func hookCard(_ hook: LibraryHookDTO) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "bolt.horizontal.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.amber)
                    .frame(width: 32, height: 32)
                    .background(MagpieTheme.amberSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(hook.name)
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textPrimary)
                        MagpieStatusChip(text: hook.event, color: MagpieTheme.accent)
                        if let matcher = hook.matcher, !matcher.isEmpty {
                            MagpieStatusChip(text: matcher, color: MagpieTheme.cyan)
                        }
                    }
                    Text(hook.command)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textMuted)
            }

            LibraryAssignedAgentsBar(agentIDs: hook.agents, viewModel: viewModel)
        }
        .magpieLiquidCard(padding: 12, cornerRadius: 18)
    }
}

private struct HookEditTarget: Identifiable {
    let id = UUID()
    let existing: LibraryHookDTO?
}

private struct LibraryHookEditorSheet: View {
    let existing: LibraryHookDTO?
    let hookAgents: [LibraryHookAgentDTO]
    let displayName: (String) -> String
    let displayIcon: (String) -> String?
    let onSave: (String, String, String, String, String, String, Int, [String]) async -> (Bool, String?)
    let onDelete: (String) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var desc: String
    @State private var event: String
    @State private var matcher: String
    @State private var command: String
    @State private var timeoutText: String
    @State private var selectedAgents: Set<String>
    @State private var working = false
    @State private var errorMessage: String?

    init(
        existing: LibraryHookDTO?,
        hookAgents: [LibraryHookAgentDTO],
        displayName: @escaping (String) -> String,
        displayIcon: @escaping (String) -> String?,
        onSave: @escaping (String, String, String, String, String, String, Int, [String]) async -> (Bool, String?),
        onDelete: @escaping (String) async -> Bool
    ) {
        self.existing = existing
        self.hookAgents = hookAgents
        self.displayName = displayName
        self.displayIcon = displayIcon
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: existing?.name ?? "")
        _desc = State(initialValue: existing?.description ?? "")
        _event = State(initialValue: existing?.event ?? "turn-end")
        _matcher = State(initialValue: existing?.matcher ?? "")
        _command = State(initialValue: existing?.command ?? "")
        _timeoutText = State(initialValue: (existing?.timeout ?? 0) > 0 ? "\(existing!.timeout!)" : "")
        if let existing {
            _selectedAgents = State(initialValue: Set(existing.agents))
        } else {
            _selectedAgents = State(initialValue: Set(hookAgents.filter(\.isSupported).map(\.id)))
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Hook") {
                    TextField(String(localized: "名称（字母、数字、-、_）"), text: $name)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField(String(localized: "备注说明（选填）"), text: $desc)

                    Picker(String(localized: "触发事件"), selection: $event) {
                        ForEach(LibraryHookDTO.portableEvents, id: \.id) { ev in
                            Text(ev.title).tag(ev.id)
                        }
                        if !LibraryHookDTO.portableEvents.contains(where: { $0.id == event }) {
                            Text(event).tag(event)
                        }
                    }

                    if event == "after-tool" || event == "before-tool" {
                        Picker(String(localized: "工具范围"), selection: $matcher) {
                            Text(String(localized: "全部工具")).tag("")
                            Text("Shell").tag("shell")
                            Text(String(localized: "文件编辑 (edit)")).tag("edit")
                        }
                    } else if event == "session-start" {
                        Picker(String(localized: "启动来源"), selection: $matcher) {
                            Text(String(localized: "全部启动")).tag("")
                            Text("startup").tag("startup")
                            Text("resume").tag("resume")
                            Text("clear").tag("clear")
                            Text("compact").tag("compact")
                            Text("fork").tag("fork")
                        }
                    } else if event.contains(":") {
                        TextField(String(localized: "Matcher（选填）"), text: $matcher)
                            .font(.system(.body, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }

                    TextField(String(localized: "执行命令"), text: $command, axis: .vertical)
                        .font(.system(size: 12.5, design: .monospaced))
                        .lineLimit(1...4)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    TextField(String(localized: "超时秒数（选填，0 为默认）"), text: $timeoutText)
                        .keyboardType(.numberPad)
                }

                Section(String(localized: "生效 Agent")) {
                    ForEach(hookAgents.filter { $0.isSupported || selectedAgents.contains($0.id) }) { agent in
                        Button {
                            guard agent.isSupported else { return }
                            if selectedAgents.contains(agent.id) {
                                selectedAgents.remove(agent.id)
                            } else {
                                selectedAgents.insert(agent.id)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                MagpieIconView(icon: displayIcon(agent.id), name: displayName(agent.id), size: 24, cornerRadius: 6)
                                Text(displayName(agent.id))
                                    .foregroundStyle(agent.isSupported ? MagpieTheme.textPrimary : MagpieTheme.textMuted)
                                Spacer()
                                Image(systemName: selectedAgents.contains(agent.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedAgents.contains(agent.id) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.45))
                            }
                        }
                        .disabled(!agent.isSupported)
                    }
                }

                if let errorMessage, !errorMessage.isEmpty {
                    Section { Text(errorMessage).font(.caption).foregroundStyle(MagpieTheme.red) }
                }

                if let existing {
                    Section {
                        Button(role: .destructive) {
                            working = true
                            Task {
                                let ok = await onDelete(existing.name)
                                working = false
                                if ok { dismiss() }
                            }
                        } label: {
                            HStack { Spacer(); Label(String(localized: "删除 Hook"), systemImage: "trash"); Spacer() }
                        }
                        .disabled(working)
                    }
                }
            }
            .navigationTitle(existing == nil ? String(localized: "新建 Hook") : existing!.name)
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
                            let valid = selectedAgents.filter { id in
                                hookAgents.first(where: { $0.id == id })?.isSupported ?? true
                            }
                            let effectiveMatcher = (event == "turn-end" || event == "prompt") ? "" : matcher
                            let (ok, err) = await onSave(
                                existing?.name ?? "",
                                name,
                                desc,
                                event,
                                effectiveMatcher,
                                command,
                                Int(timeoutText) ?? 0,
                                Array(valid).sorted()
                            )
                            working = false
                            if ok { dismiss() } else { errorMessage = err }
                        }
                    } label: {
                        if working { ProgressView().controlSize(.small) } else { Text(String(localized: "保存")).fontWeight(.semibold) }
                    }
                    .disabled(!canSave || working)
                }
            }
        }
    }
}

// MARK: - 共用小组件（保持各子视图超轻量栈体积）

struct LibraryAssignedAgentsBar: View {
    let agentIDs: [String]
    var viewModel: LibraryViewModel

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: -4) {
                ForEach(Array(agentIDs.prefix(5)), id: \.self) { id in
                    MagpieIconView(
                        icon: viewModel.agentIcon(id),
                        name: viewModel.agentName(id),
                        size: 18,
                        cornerRadius: 5
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(MagpieTheme.card, lineWidth: 1.5)
                    )
                }
            }
            Spacer()
            Text(String(localized: "\(agentIDs.count) 个 Agent"))
                .font(.caption2)
                .foregroundStyle(MagpieTheme.textSecondary)
        }
    }
}

struct LibraryCompactEmptyCard: View {
    let icon: String
    let title: String
    var actionTitle: String? = nil
    var onAction: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 30))
                .foregroundStyle(MagpieTheme.textMuted.opacity(0.65))
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MagpieTheme.textPrimary)
            if let actionTitle, let onAction {
                Button(action: onAction) {
                    Label(actionTitle, systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
                .buttonStyle(MagpiePrimaryButtonStyle(tint: MagpieTheme.accent))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .magpieCard()
    }
}
