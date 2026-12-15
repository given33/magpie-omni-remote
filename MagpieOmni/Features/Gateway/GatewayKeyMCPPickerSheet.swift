import SwiftUI

/// 网关密钥的 MCP 服务与工具白名单编辑器（`GET /api/caller-keys/mcp` + `POST /api/caller-keys/mcp-key`）。
struct GatewayKeyMCPPickerSheet: View {
    let keyID: String
    var viewModel: GatewayViewModel

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private enum Mode: String, CaseIterable, Identifiable {
        case all
        case none
        case custom

        var id: String { rawValue }
    }

    @State private var mode: Mode = .all
    @State private var selectedEntries: Set<String> = []
    @State private var searchText = ""
    @State private var didLoad = false
    @State private var isSaving = false

    private var key: GatewayKeyDTO? {
        viewModel.keys.first { $0.id == keyID }
    }

    private var filteredServers: [GatewayMCPServerDTO] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return viewModel.mcpServers }
        return viewModel.mcpServers.filter { srv in
            srv.name.lowercased().contains(q)
                || srv.displayName.lowercased().contains(q)
                || srv.tools.contains { $0.lowercased().contains(q) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker(String(localized: "访问策略"), selection: $mode) {
                        Text(String(localized: "允许全部 MCP")).tag(Mode.all)
                        Text(String(localized: "禁止所有 MCP")).tag(Mode.none)
                        Text(String(localized: "仅允许指定项")).tag(Mode.custom)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(String(localized: "MCP 权限"))
                } footer: {
                    Text(String(localized: "选择「仅允许指定项」后，可按整台 MCP 服务器或精确到单个工具（server/tool）放行。"))
                }

                if mode == .custom {
                    if viewModel.mcpServers.isEmpty {
                        Section {
                            Text(String(localized: "当前网关未暴露可配置的 MCP 服务。"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textMuted)
                        }
                    } else {
                        ForEach(filteredServers) { server in
                            Section {
                                Button {
                                    toggleServer(server.name)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: server.own == true ? "sparkles" : "server.rack")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(server.own == true ? MagpieTheme.purple : MagpieTheme.cyan)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(server.displayName)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(MagpieTheme.textPrimary)
                                            Text(String(localized: "整台服务全部工具（\(server.name)）"))
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(MagpieTheme.textMuted)
                                        }
                                        Spacer()
                                        Image(systemName: selectedEntries.contains(server.name) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selectedEntries.contains(server.name) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.45))
                                    }
                                }
                                .buttonStyle(.plain)

                                if !selectedEntries.contains(server.name) {
                                    ForEach(server.tools, id: \.self) { tool in
                                        let ref = "\(server.name)/\(tool)"
                                        Button {
                                            toggleTool(ref)
                                        } label: {
                                            HStack(spacing: 8) {
                                                Text(tool)
                                                    .font(.system(size: 12, design: .monospaced))
                                                    .foregroundStyle(MagpieTheme.textPrimary)
                                                Spacer()
                                                Image(systemName: selectedEntries.contains(ref) ? "checkmark.circle.fill" : "circle")
                                                    .foregroundStyle(selectedEntries.contains(ref) ? MagpieTheme.accent : MagpieTheme.textMuted.opacity(0.45))
                                            }
                                            .padding(.leading, 12)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: String(localized: "搜索 MCP 服务或工具…"))
            .navigationTitle(key?.displayName ?? String(localized: "MCP 权限"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        if isSaving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "保存")).fontWeight(.semibold)
                        }
                    }
                    .disabled(isSaving || (mode == .custom && selectedEntries.isEmpty))
                }
            }
            .task {
                if !didLoad {
                    didLoad = true
                    primeFromKey()
                }
                if viewModel.mcpServers.isEmpty, let client = app.client {
                    await viewModel.loadMCPServers(client: client)
                }
            }
        }
    }

    private func primeFromKey() {
        let current = key?.mcp ?? []
        if current.isEmpty {
            mode = .all
            selectedEntries = []
        } else if current == ["-"] {
            mode = .none
            selectedEntries = []
        } else {
            mode = .custom
            selectedEntries = Set(current)
        }
    }

    private func toggleServer(_ name: String) {
        if selectedEntries.contains(name) {
            selectedEntries.remove(name)
        } else {
            // 勾选整台服务时清理该服务下零散工具条目
            selectedEntries = selectedEntries.filter { !$0.hasPrefix("\(name)/") }
            selectedEntries.insert(name)
        }
    }

    private func toggleTool(_ ref: String) {
        if selectedEntries.contains(ref) {
            selectedEntries.remove(ref)
        } else {
            selectedEntries.insert(ref)
        }
    }

    private func save() {
        guard let client = app.client else { return }
        let payload: [String]
        switch mode {
        case .all: payload = []
        case .none: payload = ["-"]
        case .custom: payload = selectedEntries.sorted()
        }
        isSaving = true
        Task {
            defer { isSaving = false }
            if await viewModel.setMCP(client: client, keyID: keyID, mcp: payload) {
                dismiss()
            }
        }
    }
}
