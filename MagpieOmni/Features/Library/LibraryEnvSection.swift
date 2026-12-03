import SwiftUI
import UIKit

// MARK: - Library 环境变量主分区

struct LibraryEnvSection: View {
    @Environment(AppModel.self) private var app
    var viewModel: LibraryViewModel
    let searchText: String

    @State private var editingTarget: EnvEditTarget?
    @State private var showingBulkImport = false
    @State private var pendingDelete: LibraryEnvVarDTO?

    private var envVars: [LibraryEnvVarDTO] {
        viewModel.library?.env ?? []
    }

    private var filteredVars: [LibraryEnvVarDTO] {
        guard !searchText.isEmpty else { return envVars }
        let q = searchText.lowercased()
        return envVars.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LibraryEnvHeaderBar(
                count: filteredVars.count,
                onBulkImport: { showingBulkImport = true },
                onAdd: { editingTarget = EnvEditTarget(existing: nil) }
            )

            if filteredVars.isEmpty {
                LibraryEnvEmptyCard(isSearching: !searchText.isEmpty) {
                    editingTarget = EnvEditTarget(existing: nil)
                }
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredVars) { item in
                        LibraryEnvVarRowCard(
                            item: item,
                            viewModel: viewModel,
                            onEdit: { editingTarget = EnvEditTarget(existing: item) },
                            onDelete: { pendingDelete = item }
                        )
                    }
                }
            }
        }
        .modifier(
            LibraryEnvPresentationsModifier(
                viewModel: viewModel,
                editingTarget: $editingTarget,
                showingBulkImport: $showingBulkImport,
                pendingDelete: $pendingDelete
            )
        )
    }
}

private struct LibraryEnvHeaderBar: View {
    let count: Int
    let onBulkImport: () -> Void
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            MagpieSectionLabel(
                title: String(localized: "环境变量"),
                detail: "\(count)"
            )
            Spacer()
            Button(action: onBulkImport) {
                Label(String(localized: "导入 .env"), systemImage: "doc.badge.plus")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(MagpieTheme.textSecondary)

            Button(action: onAdd) {
                Label(String(localized: "添加"), systemImage: "plus")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(MagpieTheme.accent)
        }
    }
}

private struct LibraryEnvEmptyCard: View {
    let isSearching: Bool
    let onAdd: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "key.horizontal")
                .font(.system(size: 30))
                .foregroundStyle(MagpieTheme.textMuted.opacity(0.65))
            Text(isSearching ? String(localized: "无匹配变量") : String(localized: "暂无环境变量"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MagpieTheme.textPrimary)
            if !isSearching {
                Button(action: onAdd) {
                    Label(String(localized: "添加环境变量"), systemImage: "plus")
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

private struct LibraryEnvPresentationsModifier: ViewModifier {
    @Environment(AppModel.self) private var app
    var viewModel: LibraryViewModel
    @Binding var editingTarget: EnvEditTarget?
    @Binding var showingBulkImport: Bool
    @Binding var pendingDelete: LibraryEnvVarDTO?

    private var envVars: [LibraryEnvVarDTO] { viewModel.library?.env ?? [] }
    private var supportedAgents: [LibraryEnvAgentDTO] { viewModel.resolvedEnvAgents.filter(\.isSupported) }

    func body(content: Content) -> some View {
        content
            .sheet(item: $editingTarget) { target in
                LibraryEnvEditorSheet(
                    existing: target.existing,
                    envAgents: viewModel.resolvedEnvAgents,
                    displayName: { viewModel.agentName($0) },
                    displayIcon: { viewModel.agentIcon($0) },
                    shortPath: shortPath,
                    onSave: { old, name, value, agents in
                        guard let client = app.client else { return (false, String(localized: "未连接服务器")) }
                        let ok = await viewModel.saveEnv(
                            client: client,
                            old: old,
                            name: name,
                            value: value,
                            agents: agents
                        )
                        return (ok, viewModel.errorMessage)
                    },
                    onDelete: { name in
                        guard let client = app.client else { return false }
                        return await viewModel.removeEnv(client: client, name: name)
                    }
                )
            }
            .sheet(isPresented: $showingBulkImport) {
                LibraryEnvBulkImportSheet(
                    envAgents: supportedAgents,
                    displayName: { viewModel.agentName($0) },
                    displayIcon: { viewModel.agentIcon($0) }
                ) { pairs, agents in
                    guard let client = app.client else {
                        return (false, String(localized: "未连接"), pairs)
                    }
                    var failures: [String] = []
                    var failedPairs: [(key: String, value: String)] = []
                    for pair in pairs {
                        let currentVars = viewModel.library?.env ?? []
                        let existingOld = currentVars.contains(where: { $0.name == pair.key }) ? pair.key : ""
                        let ok = await viewModel.saveEnv(
                            client: client,
                            old: existingOld,
                            name: pair.key,
                            value: pair.value,
                            agents: agents
                        )
                        if !ok {
                            let reason = viewModel.errorMessage ?? String(localized: "保存失败")
                            failures.append("\(pair.key): \(reason)")
                            failedPairs.append(pair)
                        }
                    }
                    if !failures.isEmpty {
                        let summary = failures.joined(separator: "\n")
                        viewModel.errorMessage = summary
                        return (false, summary, failedPairs)
                    }
                    return (true, nil, [])
                }
            }
            .alert(
                String(localized: "删除变量 \(pendingDelete?.name ?? "")？"),
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                )
            ) {
                Button(String(localized: "删除"), role: .destructive) {
                    if let item = pendingDelete, let client = app.client {
                        Task { _ = await viewModel.removeEnv(client: client, name: item.name) }
                    }
                    pendingDelete = nil
                }
                Button(String(localized: "取消"), role: .cancel) {
                    pendingDelete = nil
                }
            }
    }

    private func shortPath(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        if let home = viewModel.library?.home, !home.isEmpty, path.hasPrefix(home) {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }
}

struct EnvEditTarget: Identifiable {
    let id = UUID()
    let existing: LibraryEnvVarDTO?
}

// MARK: - 单条环境变量行卡片（默认密文遮罩、单行点眼睛显隐、一键复制、生效 Agent 勾选、增删改）

struct LibraryEnvVarRowCard: View {
    @Environment(AppModel.self) private var app
    let item: LibraryEnvVarDTO
    var viewModel: LibraryViewModel
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isRevealed = false
    @State private var isCopied = false

    private var supportedAgents: [LibraryEnvAgentDTO] {
        viewModel.resolvedEnvAgents.filter(\.isSupported)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: onEdit) {
                    HStack(spacing: 8) {
                        Image(systemName: "key.horizontal.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MagpieTheme.accent)
                            .frame(width: 28, height: 28)
                            .background(MagpieTheme.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        Text(item.name)
                            .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textPrimary)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                Button {
                    isRevealed.toggle()
                    MagpieHaptics.selection()
                } label: {
                    Image(systemName: isRevealed ? "eye.slash.fill" : "eye")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isRevealed ? MagpieTheme.accent : MagpieTheme.textMuted)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isRevealed ? String(localized: "隐藏值") : String(localized: "显示值"))

                Button {
                    copyValue()
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(isCopied ? MagpieTheme.green : MagpieTheme.textMuted)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "复制值"))

                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(MagpieTheme.textMuted)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "编辑变量"))

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(MagpieTheme.red.opacity(0.82))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "删除变量"))
            }

            EnvMaskedValueBox(value: item.value, isRevealed: isRevealed)

            if !supportedAgents.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(supportedAgents) { agent in
                            let active = item.agents.contains(agent.id)
                            Button {
                                toggleAgent(agent.id)
                            } label: {
                                HStack(spacing: 5) {
                                    MagpieIconView(
                                        icon: viewModel.agentIcon(agent.id),
                                        name: viewModel.agentName(agent.id),
                                        size: 15,
                                        cornerRadius: 4
                                    )
                                    Text(viewModel.agentName(agent.id))
                                        .font(.system(size: 11, weight: active ? .semibold : .regular))
                                    Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    active ? MagpieTheme.accentSoft : MagpieTheme.pill,
                                    in: Capsule()
                                )
                                .foregroundStyle(active ? MagpieTheme.accent : MagpieTheme.textSecondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.isWorking)
                        }
                    }
                }
                .scrollClipDisabled()
            }

            if let problems = item.problems, !problems.isEmpty {
                ForEach(problems.keys.sorted(), id: \.self) { agentID in
                    if let msg = problems[agentID], !msg.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10))
                            Text("\(viewModel.agentName(agentID)): \(msg)")
                                .font(.caption2)
                                .lineLimit(2)
                        }
                        .foregroundStyle(MagpieTheme.amber)
                    }
                }
            }
        }
        .magpieLiquidCard(padding: 12, cornerRadius: 18)
        .contextMenu {
            Button(action: copyValue) {
                Label(String(localized: "复制变量值"), systemImage: "doc.on.doc")
            }
            Button {
                UIPasteboard.general.string = "\(item.name)=\(item.value)"
                MagpieHaptics.success()
            } label: {
                Label(String(localized: "复制 KEY=VALUE"), systemImage: "terminal")
            }
            Button {
                isRevealed.toggle()
            } label: {
                Label(
                    isRevealed ? String(localized: "遮罩隐藏") : String(localized: "显示明文"),
                    systemImage: isRevealed ? "eye.slash" : "eye"
                )
            }
            Button(action: onEdit) {
                Label(String(localized: "编辑"), systemImage: "pencil")
            }
            Divider()
            Button(role: .destructive, action: onDelete) {
                Label(String(localized: "删除"), systemImage: "trash")
            }
        }
    }

    private func copyValue() {
        UIPasteboard.general.string = item.value
        withAnimation(.snappy(duration: 0.2)) { isCopied = true }
        MagpieHaptics.success()
        Task {
            try? await Task.sleep(for: .milliseconds(1500))
            withAnimation(.snappy(duration: 0.2)) { isCopied = false }
        }
    }

    private func toggleAgent(_ agentID: String) {
        guard let client = app.client else { return }
        var next = Set(item.agents)
        if next.contains(agentID) {
            next.remove(agentID)
        } else {
            next.insert(agentID)
        }
        MagpieHaptics.light()
        Task {
            _ = await viewModel.setEnvAgents(client: client, name: item.name, agents: Array(next).sorted())
        }
    }
}

struct EnvMaskedValueBox: View {
    let value: String
    let isRevealed: Bool

    var body: some View {
        HStack(spacing: 8) {
            if value.isEmpty {
                Text(String(localized: "空值"))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(MagpieTheme.textSecondary)
            } else if isRevealed {
                Text(value)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(MagpieTheme.textPrimary)
                    .textSelection(.enabled)
                    .lineLimit(4)
            } else {
                Text("••••••••••••••••")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(MagpieTheme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

// MARK: - 环境变量新增 / 编辑 Sheet

struct LibraryEnvEditorSheet: View {
    let existing: LibraryEnvVarDTO?
    let envAgents: [LibraryEnvAgentDTO]
    let displayName: (String) -> String
    let displayIcon: (String) -> String?
    let shortPath: (String?) -> String?
    let onSave: (String, String, String, [String]) async -> (Bool, String?)
    let onDelete: (String) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var value: String
    @State private var isValueRevealed = false
    @State private var selectedAgents: Set<String>
    @State private var working = false
    @State private var errorMessage: String?
    @State private var showingDeleteConfirm = false

    init(
        existing: LibraryEnvVarDTO?,
        envAgents: [LibraryEnvAgentDTO],
        defaultSelectedAgentID: String? = nil,
        displayName: @escaping (String) -> String,
        displayIcon: @escaping (String) -> String?,
        shortPath: @escaping (String?) -> String?,
        onSave: @escaping (String, String, String, [String]) async -> (Bool, String?),
        onDelete: @escaping (String) async -> Bool
    ) {
        self.existing = existing
        self.envAgents = envAgents
        self.displayName = displayName
        self.displayIcon = displayIcon
        self.shortPath = shortPath
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: existing?.name ?? "")
        _value = State(initialValue: existing?.value ?? "")
        if let existing {
            _selectedAgents = State(initialValue: Set(existing.agents))
        } else if let defaultSelectedAgentID {
            _selectedAgents = State(initialValue: [defaultSelectedAgentID])
        } else {
            _selectedAgents = State(initialValue: Set(envAgents.filter(\.isSupported).map(\.id)))
        }
    }

    private var supportedAgents: [LibraryEnvAgentDTO] {
        envAgents.filter { $0.isSupported || selectedAgents.contains($0.id) }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        LibraryEnvValidator.isValidName(trimmedName) && LibraryEnvValidator.isValidValue(value)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("OPENAI_ORG_ID", text: $name)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                        .onChange(of: name) { _, newValue in
                            if existing == nil && value.isEmpty && newValue.contains("=") {
                                let parsed = LibraryEnvValidator.parseEnvLines(newValue)
                                if let first = parsed.first {
                                    name = first.key
                                    value = first.value
                                }
                            }
                        }

                    HStack(spacing: 8) {
                        Group {
                            if isValueRevealed {
                                TextField(String(localized: "变量值"), text: $value, axis: .vertical)
                                    .lineLimit(1...5)
                            } else {
                                SecureField(String(localized: "变量值"), text: $value)
                            }
                        }
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                        Button {
                            isValueRevealed.toggle()
                        } label: {
                            Image(systemName: isValueRevealed ? "eye.slash.fill" : "eye")
                                .foregroundStyle(MagpieTheme.textMuted)
                        }
                        .buttonStyle(.plain)

                        if !value.isEmpty {
                            Button {
                                UIPasteboard.general.string = value
                                MagpieHaptics.success()
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text(String(localized: "键值"))
                } footer: {
                    if !trimmedName.isEmpty && !LibraryEnvValidator.isValidName(trimmedName) {
                        Text(String(localized: "仅支持字母、数字与下划线，且不能以数字开头"))
                            .foregroundStyle(MagpieTheme.red)
                    }
                }

                Section(String(localized: "生效 Agent")) {
                    ForEach(supportedAgents) { agent in
                        Button {
                            guard agent.isSupported else { return }
                            if selectedAgents.contains(agent.id) {
                                selectedAgents.remove(agent.id)
                            } else {
                                selectedAgents.insert(agent.id)
                            }
                            MagpieHaptics.selection()
                        } label: {
                            HStack(spacing: 10) {
                                MagpieIconView(
                                    icon: displayIcon(agent.id),
                                    name: displayName(agent.id),
                                    size: 26,
                                    cornerRadius: 6
                                )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(displayName(agent.id))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(agent.isSupported ? MagpieTheme.textPrimary : MagpieTheme.textMuted)
                                    if let path = shortPath(agent.file) {
                                        Text(path)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.textSecondary)
                                            .lineLimit(1)
                                    } else if let no = agent.no, !no.isEmpty {
                                        Text(no)
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.amber)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()
                                Image(systemName: selectedAgents.contains(agent.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 18))
                                    .foregroundStyle(
                                        selectedAgents.contains(agent.id)
                                            ? MagpieTheme.accent
                                            : MagpieTheme.textMuted.opacity(0.45)
                                    )
                            }
                        }
                        .disabled(!agent.isSupported && !selectedAgents.contains(agent.id))
                    }
                }

                if let errorMessage, !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }

                if existing != nil {
                    Section {
                        Button(role: .destructive) {
                            showingDeleteConfirm = true
                        } label: {
                            HStack {
                                Spacer()
                                Label(String(localized: "删除变量"), systemImage: "trash")
                                Spacer()
                            }
                        }
                        .disabled(working)
                    }
                }
            }
            .navigationTitle(existing == nil ? String(localized: "添加环境变量") : existing!.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        if working {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "保存")).fontWeight(.semibold)
                        }
                    }
                    .disabled(!canSave || working)
                }
            }
            .alert(String(localized: "删除这个环境变量？"), isPresented: $showingDeleteConfirm) {
                Button(String(localized: "删除"), role: .destructive) {
                    guard let existing else { return }
                    working = true
                    Task {
                        let ok = await onDelete(existing.name)
                        working = false
                        if ok { dismiss() }
                    }
                }
                Button(String(localized: "取消"), role: .cancel) {}
            }
        }
    }

    private func save() {
        working = true
        errorMessage = nil
        Task {
            let validAgentIDs = selectedAgents.filter { id in
                envAgents.first(where: { $0.id == id })?.isSupported ?? true
            }
            let (ok, err) = await onSave(
                existing?.name ?? "",
                trimmedName,
                value,
                Array(validAgentIDs).sorted()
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

// MARK: - 批量导入 `.env` Sheet

struct LibraryEnvBulkImportSheet: View {
    let envAgents: [LibraryEnvAgentDTO]
    let displayName: (String) -> String
    let displayIcon: (String) -> String?
    let onImport: ([(key: String, value: String)], [String]) async -> (Bool, String?, [(key: String, value: String)])

    @Environment(\.dismiss) private var dismiss
    @State private var rawText = ""
    @State private var selectedAgents: Set<String>
    @State private var working = false
    @State private var errorMessage: String?

    init(
        envAgents: [LibraryEnvAgentDTO],
        displayName: @escaping (String) -> String,
        displayIcon: @escaping (String) -> String?,
        onImport: @escaping ([(key: String, value: String)], [String]) async -> (Bool, String?, [(key: String, value: String)])
    ) {
        self.envAgents = envAgents
        self.displayName = displayName
        self.displayIcon = displayIcon
        self.onImport = onImport
        _selectedAgents = State(initialValue: Set(envAgents.map(\.id)))
    }

    private var parsedPairs: [(key: String, value: String)] {
        LibraryEnvValidator.parseEnvLines(rawText)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $rawText)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 150)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text(String(localized: ".env 内容"))
                } footer: {
                    if !parsedPairs.isEmpty {
                        Text(String(localized: "已识别 \(parsedPairs.count) 项"))
                    }
                }

                if !parsedPairs.isEmpty {
                    Section(String(localized: "预览")) {
                        ForEach(parsedPairs, id: \.key) { pair in
                            HStack {
                                Text(pair.key)
                                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                Spacer()
                                Text("••••••••••••")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }
                        }
                    }
                }

                Section(String(localized: "生效 Agent")) {
                    ForEach(envAgents) { agent in
                        Button {
                            if selectedAgents.contains(agent.id) {
                                selectedAgents.remove(agent.id)
                            } else {
                                selectedAgents.insert(agent.id)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                MagpieIconView(icon: displayIcon(agent.id), name: displayName(agent.id), size: 24, cornerRadius: 6)
                                Text(displayName(agent.id))
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                Spacer()
                                Image(systemName: selectedAgents.contains(agent.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedAgents.contains(agent.id) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.45))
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
            .navigationTitle(String(localized: "导入 .env"))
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
                            let (ok, err, remaining) = await onImport(parsedPairs, Array(selectedAgents).sorted())
                            working = false
                            if ok {
                                dismiss()
                            } else {
                                errorMessage = err ?? String(localized: "部分变量导入失败")
                                if !remaining.isEmpty && remaining.count < parsedPairs.count {
                                    rawText = remaining.map { Self.formatEnvLine(key: $0.key, value: $0.value) }.joined(separator: "\n")
                                }
                            }
                        }
                    } label: {
                        if working {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "导入")).fontWeight(.semibold)
                        }
                    }
                    .disabled(parsedPairs.isEmpty || working)
                }
            }
        }
    }

    private static func formatEnvLine(key: String, value: String) -> String {
        var escaped = "\""
        for ch in value {
            switch ch {
            case "\\": escaped.append("\\\\")
            case "\"": escaped.append("\\\"")
            case "\n": escaped.append("\\n")
            case "\r": escaped.append("\\r")
            case "\t": escaped.append("\\t")
            default: escaped.append(ch)
            }
        }
        escaped.append("\"")
        return "\(key)=\(escaped)"
    }
}

// MARK: - 通用密文键值对展示与编辑器（复用给 MCP Server env / headers 与 Provider headers）

struct MagpieMaskedKeyValueCard: View {
    let title: String
    let items: [String: String]

    @State private var revealedKeys: Set<String> = []
    @State private var copiedKey: String?

    private var sortedKeys: [String] {
        items.keys.sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MagpieSectionLabel(title: title, detail: "\(sortedKeys.count)")
            VStack(spacing: 0) {
                ForEach(Array(sortedKeys.enumerated()), id: \.element) { index, key in
                    let val = items[key] ?? ""
                    let isShown = revealedKeys.contains(key)
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(key)
                                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textPrimary)
                            Text(isShown ? val : "••••••••••••")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(isShown ? MagpieTheme.textSecondary : MagpieTheme.textMuted)
                                .lineLimit(isShown ? 3 : 1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            if isShown { revealedKeys.remove(key) } else { revealedKeys.insert(key) }
                            MagpieHaptics.selection()
                        } label: {
                            Image(systemName: isShown ? "eye.slash.fill" : "eye")
                                .font(.system(size: 12.5))
                                .foregroundStyle(isShown ? MagpieTheme.accent : MagpieTheme.textMuted)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)

                        Button {
                            UIPasteboard.general.string = val
                            copiedKey = key
                            MagpieHaptics.success()
                            Task {
                                try? await Task.sleep(for: .milliseconds(1400))
                                if copiedKey == key { copiedKey = nil }
                            }
                        } label: {
                            Image(systemName: copiedKey == key ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 12))
                                .foregroundStyle(copiedKey == key ? MagpieTheme.green : MagpieTheme.textMuted)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if index < sortedKeys.count - 1 {
                        Divider().background(MagpieTheme.borderSubtle).padding(.leading, 14)
                    }
                }
            }
            .magpieCard(padding: 0)
        }
    }
}

struct MagpieKeyValueFormSection: View {
    let header: String
    let keyPlaceholder: String
    let valuePlaceholder: String
    var availableEnvNames: [String] = []
    @Binding var pairs: [EditableKeyValuePair]

    var body: some View {
        Section {
            ForEach($pairs) { $pair in
                MagpieKeyValueFormRow(
                    keyPlaceholder: keyPlaceholder,
                    valuePlaceholder: valuePlaceholder,
                    availableEnvNames: availableEnvNames,
                    pair: $pair,
                    onDelete: {
                        let targetID = pair.id
                        pairs.removeAll { $0.id == targetID }
                    }
                )
            }

            Button {
                pairs.append(EditableKeyValuePair(key: "", value: "", isRevealed: false))
            } label: {
                Label(String(localized: "添加条目"), systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.medium))
            }
        } header: {
            Text(header)
        }
    }
}

private struct MagpieKeyValueFormRow: View {
    let keyPlaceholder: String
    let valuePlaceholder: String
    let availableEnvNames: [String]
    @Binding var pair: EditableKeyValuePair
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField(keyPlaceholder, text: $pair.key)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Spacer(minLength: 4)

                if !availableEnvNames.isEmpty {
                    Menu {
                        ForEach(availableEnvNames, id: \.self) { envName in
                            Button("${\(envName)}") {
                                pair.value += "${\(envName)}"
                            }
                        }
                    } label: {
                        Text("${…}")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(MagpieTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(MagpieTheme.accentSoft, in: Capsule())
                    }
                }

                Button {
                    pair.isRevealed.toggle()
                } label: {
                    Image(systemName: pair.isRevealed ? "eye.slash.fill" : "eye")
                        .font(.caption)
                        .foregroundStyle(pair.isRevealed ? MagpieTheme.accent : MagpieTheme.textMuted)
                }
                .buttonStyle(.plain)

                if !pair.value.isEmpty {
                    Button {
                        UIPasteboard.general.string = pair.value
                        MagpieHaptics.success()
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(MagpieTheme.red)
                }
                .buttonStyle(.plain)
            }

            Group {
                if pair.isRevealed {
                    TextField(valuePlaceholder, text: $pair.value)
                } else {
                    SecureField(valuePlaceholder, text: $pair.value)
                }
            }
            .font(.system(size: 12.5, design: .monospaced))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        }
        .padding(.vertical, 2)
    }
}

/// Provider 自定义请求头密文键值编辑器（与 `Key: Value` 文本草稿双向同步，默认密文遮罩）。
struct ProviderMaskedHeadersEditor: View {
    @Binding var headersText: String
    @State private var pairs: [EditableKeyValuePair] = []
    @State private var syncedText: String = "\0"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "请求头"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textSecondary)
                Spacer()
                Button {
                    pairs.append(EditableKeyValuePair(key: "", value: "", isRevealed: false))
                } label: {
                    Label(String(localized: "添加"), systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MagpieTheme.accent)
                }
                .buttonStyle(.plain)
            }

            if pairs.isEmpty {
                Text(String(localized: "未配置自定义请求头"))
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                VStack(spacing: 8) {
                    ForEach($pairs) { $pair in
                        HStack(spacing: 6) {
                            TextField("Header-Name", text: $pair.key)
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .frame(maxWidth: 135)

                            Text(":")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textMuted)

                            Group {
                                if pair.isRevealed {
                                    TextField("value", text: $pair.value)
                                } else {
                                    SecureField("value", text: $pair.value)
                                }
                            }
                            .font(.system(size: 12, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)

                            Button {
                                pair.isRevealed.toggle()
                            } label: {
                                Image(systemName: pair.isRevealed ? "eye.slash.fill" : "eye")
                                    .font(.caption)
                                    .foregroundStyle(pair.isRevealed ? MagpieTheme.accent : MagpieTheme.textMuted)
                            }
                            .buttonStyle(.plain)

                            if !pair.value.isEmpty {
                                Button {
                                    UIPasteboard.general.string = pair.value
                                    MagpieHaptics.success()
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.caption)
                                        .foregroundStyle(MagpieTheme.textMuted)
                                }
                                .buttonStyle(.plain)
                            }

                            Button(role: .destructive) {
                                let id = pair.id
                                pairs.removeAll { $0.id == id }
                                pushToText()
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(MagpieTheme.red)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
            }
        }
        .onAppear { syncFromTextIfNeeded() }
        .onChange(of: headersText) { _, _ in syncFromTextIfNeeded() }
        .onChange(of: pairs) { _, _ in pushToText() }
    }

    private func syncFromTextIfNeeded() {
        guard headersText != syncedText else { return }
        syncedText = headersText
        var parsed: [EditableKeyValuePair] = []
        for line in headersText.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let k = line[..<colon].trimmingCharacters(in: .whitespaces)
            let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !k.isEmpty else { continue }
            parsed.append(EditableKeyValuePair(key: k, value: v, isRevealed: false))
        }
        pairs = parsed
    }

    private func pushToText() {
        let serialized = pairs
            .compactMap { item -> String? in
                let k = item.key.trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { return nil }
                return "\(k): \(item.value)"
            }
            .joined(separator: "\n")
        if serialized != headersText {
            syncedText = serialized
            headersText = serialized
        }
    }
}
