import SwiftUI

/// Keep the quick form's state and view footprint separate from the manual provider editor.
struct QuickProviderSetupCard: View {
    @Environment(AppModel.self) private var app
    @Environment(ProvidersViewModel.self) private var providers
    @Environment(\.dismiss) private var dismiss
    @Binding var isBusy: Bool
    let manual: (String, String, String) -> Void
    @State private var base = ""
    @State private var key = ""
    @State private var name = ""
    @State private var visibleKey = false
    @State private var advanced = false
    @State private var groups: [GroupDTO] = []
    @State private var groupID = ""
    @State private var groupsUnavailable = false
    @State private var error: String?
    @State private var result: QuickProviderSetupResult?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(String(localized: "一键快速接入"), systemImage: "bolt.fill")
                .font(.headline).foregroundStyle(MagpieTheme.accent)
            Text(String(localized: "填好 BaseURL 与 Key 即可接入，自动探测协议并刷新模型，由 Magpie 智能路由自动调度。"))
                .font(.caption).foregroundStyle(MagpieTheme.textSecondary)
            if let result {
                resultView(result)
            } else {
                form
                if let error {
                    Text(error).font(.caption).foregroundStyle(MagpieTheme.red)
                        .accessibilityIdentifier("quick-provider-error")
                    Button(String(localized: "切换到手动配置")) {
                        manual(base, key, name)
                        key = ""
                    }
                }
                Button(action: configure) {
                    HStack {
                        if isBusy { ProgressView() }
                        Text(isBusy ? String(localized: "正在探测并配置…") : String(localized: "自动探测并配置到 Magpie"))
                    }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isBusy || base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || key.isEmpty)
                .accessibilityIdentifier("quick-provider-configure")
            }
        }
        .magpieCard()
        .task(id: advanced) {
            // 普通接入只需要 BaseURL + Key；打开高级项才读取可选的手动路由组。
            guard advanced, let client = app.client else { return }
            do {
                let response = try await client.send(.get("/api/groups"), as: GroupsResponseDTO.self)
                groups = response.groups.filter { !$0.isAuto && $0.hidden != true && $0.disabled != true }
                groupsUnavailable = false
            } catch { groupsUnavailable = true }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Base URL", text: $base)
                .keyboardType(.URL).textContentType(.URL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("quick-provider-base")
            HStack {
                Group {
                    if visibleKey { TextField("API Key", text: $key) }
                    else { SecureField("API Key", text: $key) }
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .privacySensitive()
                .accessibilityIdentifier("quick-provider-key")
                Button { visibleKey.toggle() } label: {
                    Image(systemName: visibleKey ? "eye.slash" : "eye")
                }.accessibilityLabel(visibleKey ? String(localized: "隐藏 API Key") : String(localized: "显示 API Key"))
            }
            DisclosureGroup(String(localized: "高级选项（可选）"), isExpanded: $advanced) {
                VStack(alignment: .leading, spacing: 10) {
                    TextField(String(localized: "名称（默认使用域名）"), text: $name)
                    Text(String(localized: "默认无需选择路由组；由 Magpie 智能路由按模型自动调度。"))
                        .font(.caption).foregroundStyle(MagpieTheme.textSecondary)
                    if !groups.isEmpty {
                        Picker(String(localized: "额外加入手动路由组（可选）"), selection: $groupID) {
                            Text(String(localized: "Magpie 智能路由（默认）")).tag("")
                            ForEach(groups) { group in Text(group.name).tag(group.id) }
                        }
                    } else if groupsUnavailable {
                        Text(String(localized: "手动路由组暂时无法加载，不影响接入 Magpie 智能路由。"))
                            .font(.caption).foregroundStyle(MagpieTheme.textSecondary)
                    }
                }.padding(.top, 8)
            }
        }
        .textFieldStyle(.roundedBorder)
        .disabled(isBusy)
    }

    private func resultView(_ result: QuickProviderSetupResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(String(localized: "已接入 \(result.name)"), systemImage: "checkmark.circle.fill")
                .foregroundStyle(MagpieTheme.green)
            Text(String(localized: "支持 \(result.protocols.joined(separator: " / "))，发现 \(result.modelCount) 个模型。"))
                .font(.subheadline)
            if result.modelsConfigured && result.modelCount > 0 {
                Text(String(localized: "模型已刷新，由 Magpie 智能路由自动调度，无需手动绑定路由组。"))
                    .font(.caption).foregroundStyle(MagpieTheme.green)
            }
            if result.groupAdded { Text(String(localized: "已加入所选路由组。")).font(.caption) }
            if let warning = result.warning {
                Text(warning).font(.caption).foregroundStyle(MagpieTheme.amber)
            }
            Button(String(localized: "完成")) { dismiss() }.buttonStyle(.borderedProminent)
        }.accessibilityIdentifier("quick-provider-result")
    }

    private func configure() {
        guard !isBusy, let client = app.client else { return }
        isBusy = true
        error = nil
        Task {
            defer { isBusy = false }
            do {
                result = try await QuickProviderSetupService.run(base: base, key: key, name: name,
                    groupID: groupID.isEmpty ? nil : groupID,
                    send: { try await client.sendData($0, timeout: 180) })
                key = ""
                await providers.load(client: client)
                // The view model's ordinary error text can contain remote data. Do not surface it here.
                providers.errorMessage = nil
                if app.client === client { await app.refresh() }
            } catch {
                // Only locally defined messages; never display remote bodies / localizedDescription.
                self.error = (error as? QuickProviderSetupLogic.Failure)?.errorDescription
                    ?? String(localized: "接入未完成，请检查连接后重试。")
            }
        }
    }
}
