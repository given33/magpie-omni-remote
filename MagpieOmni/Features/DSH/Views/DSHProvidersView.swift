import SwiftUI
import DSHCore

struct DSHProvidersView: View {
    @Environment(DSHDomainStore.self) private var model
    @State private var rows: [JSON] = []
    @State private var settings: JSON?
    @State private var problem: String?

    var body: some View {
        List {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(MagpieTheme.red)
                    .accessibilityElement(children: .combine)
            }
            if settings == nil && problem == nil { ProgressView(String(localized: "正在读取供应商")) }
            Section(String(localized: "供应商")) {
                ForEach(rows, id: \.self) { row in
                    NavigationLink {
                        ProviderDetail(row: row, settings: settings ?? .null)
                    } label: {
                        LabeledContent(row["displayName"].string, value: row["provider"].string)
                    }
                }
                if settings != nil && rows.isEmpty {
                    ContentUnavailableView {
                        Label(String(localized: "没有可配置的供应商"), systemImage: "shippingbox")
                    } description: {
                        Text(String(localized: "电脑没有发布可配置的供应商。"))
                    }
                }
            }
            Section(String(localized: "配置")) {
                NavigationLink(String(localized: "按引用管理凭据")) { CredentialEditor(initialRef: "") }
                NavigationLink(String(localized: "编辑供应商配置与自定义路由")) { HostSettingsList(filter: .providers) }
            }
        }
        .navigationTitle(String(localized: "模型供应商")).navigationBarTitleDisplayMode(.inline)
        .task { await load() }.refreshable { await load() }
    }

    private func load() async {
        do {
            async let entries = model.read("llm/listConfigurableProviders", args: .object([:]))
            async let configuration = model.read("settings/describe", args: .object([:]))
            let (providers, document) = try await (entries, configuration)
            rows = providers.array; settings = document; problem = nil
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}

private struct ProviderDetail: View {
    let row: JSON
    let settings: JSON
    private var ns: String { row["settingsNs"].string }
    private var path: [String] { row["settingsPath"].array.map(\.string) }
    private var section: JSON? { settings["namespaces"].array.first { $0["ns"].string == ns } }
    private var profile: JSON { path.reduce(section?["value"] ?? .null) { $0[$1] } }
    private var endpoint: String {
        let configured = profile["baseURL"].string
        return configured.isEmpty ? row["defaultBaseURL"].string : configured
    }

    var body: some View {
        List {
            Section(String(localized: "供应商")) {
                LabeledContent(String(localized: "路由"), value: row["provider"].string)
                if !endpoint.isEmpty { LabeledContent(String(localized: "端点"), value: endpoint).textSelection(.enabled) }
                if !row["error"].string.isEmpty {
                    Label(row["error"].string, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(MagpieTheme.red)
                }
            }
            Section(String(localized: "操作")) {
                if let section {
                    NavigationLink(String(localized: "编辑配置")) {
                        HostNamespaceEditor(original: section, writable: settings["writable"].bool, basePath: path)
                    }
                }
                NavigationLink(String(localized: "管理 API 凭据")) { CredentialEditor(initialRef: profile["credentialRef"].string) }
                NavigationLink(String(localized: "查找端点模型")) {
                    ProviderDiscovery(row: row, endpoint: endpoint, api: profile["api"].string)
                }
            }
        }
        .navigationTitle(row["displayName"].string).navigationBarTitleDisplayMode(.inline)
    }
}

private struct CredentialEditor: View {
    @Environment(DSHDomainStore.self) private var model
    @State private var ref: String
    @State private var value = ""
    @State private var info: JSON?
    @State private var busy = false
    @State private var confirm = false
    @State private var problem: String?

    init(initialRef: String) { _ref = State(initialValue: initialRef) }
    private var key: String { ref.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var writable: Bool { model.canWrite && info?["writable"].bool == true && !busy }

    var body: some View {
        Form {
            Section(String(localized: "凭据引用")) {
                TextField(String(localized: "输入电脑配置中的引用"), text: $ref)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: ref) { _, _ in info = nil; value = ""; problem = nil }
                    .disabled(busy)
                Button(String(localized: "检查凭据状态")) { Task { await run() } }
                    .frame(minHeight: MagpieCardMetrics.minimumHit)
                    .disabled(key.isEmpty || busy)
                if let info {
                    LabeledContent(String(localized: "状态"), value: info["configured"].bool ? String(localized: "已设置") : String(localized: "未设置"))
                    if !info["source"].string.isEmpty { LabeledContent(String(localized: "来源"), value: info["source"].string) }
                }
            }
            if writable {
                Section(String(localized: "保存在电脑")) {
                    SecureField(String(localized: "新值"), text: $value).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(String(localized: "保存凭据")) { Task { await run("credentials/set") } }
                        .frame(minHeight: MagpieCardMetrics.minimumHit)
                        .disabled(value.isEmpty)
                    if info?["configured"].bool == true {
                        Button(String(localized: "移除凭据"), role: .destructive) { confirm = true }
                            .frame(minHeight: MagpieCardMetrics.minimumHit)
                    }
                }
            }
            if busy { ProgressView(String(localized: "正在处理凭据")) }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(MagpieTheme.red)
                    .accessibilityElement(children: .combine)
            }
        }
        .navigationTitle(String(localized: "API 凭据")).navigationBarTitleDisplayMode(.inline)
        .task { if !key.isEmpty { await run() } }
        .confirmationDialog(String(localized: "移除电脑上的凭据？"), isPresented: $confirm, titleVisibility: .visible) {
            Button(String(localized: "移除"), role: .destructive) { Task { await run("credentials/unset") } }
            Button(String(localized: "取消"), role: .cancel) {}
        } message: { Text(key) }
    }

    private func run(_ mutation: String? = nil) async {
        guard !busy, !key.isEmpty else { return }
        let reference = key
        busy = true; problem = nil; defer { busy = false }
        do {
            if let mutation {
                var args: [String: JSON] = ["ref": .string(reference)]
                if mutation == "credentials/set" { args["value"] = .string(value) }
                try await model.action(mutation, args: .object(args))
                value = ""
            }
            info = try await model.read("credentials/describe", args: .object(["refs": .array([.string(reference)])]))[reference]
        } catch {
            if !Task.isCancelled {
                problem = mutation == "credentials/set" ? String(localized: "电脑未能确认保存，请重新检查凭据状态。") : error.localizedDescription
            }
        }
    }
}

private struct ProviderDiscovery: View {
    let row: JSON
    @Environment(DSHDomainStore.self) private var model
    @State private var endpoint: String
    @State private var api: String
    @State private var key = ""
    @State private var found: [JSON]?
    @State private var busy = false
    @State private var problem: String?

    init(row: JSON, endpoint: String, api: String) {
        self.row = row
        _endpoint = State(initialValue: endpoint)
        _api = State(initialValue: api)
    }

    var body: some View {
        Form {
            Section(String(localized: "由电脑查询供应商")) {
                TextField(String(localized: "端点 URL（可选）"), text: $endpoint)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField(String(localized: "API 协议（可选）"), text: $api).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField(String(localized: "仅用于本次查询的密钥（可选）"), text: $key)
                Button(String(localized: "查询模型")) { Task { await discover() } }
                    .frame(minHeight: MagpieCardMetrics.minimumHit)
                    .disabled(!model.canWrite || busy)
            }
            if busy { ProgressView(String(localized: "正在查询模型")) }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(MagpieTheme.red)
                    .accessibilityElement(children: .combine)
            }
            if let found {
                Section(String(localized: "发现的模型")) {
                    if found.isEmpty {
                        ContentUnavailableView {
                            Label(String(localized: "没有返回模型"), systemImage: "magnifyingglass")
                        } description: {
                            Text(String(localized: "供应商没有返回模型。"))
                        }
                    }
                    ForEach(found, id: \.self) { item in
                        LabeledContent(item["name"].string, value: item["id"].string).textSelection(.enabled)
                    }
                }
            }
        }
        .navigationTitle(String(localized: "查找端点模型")).navigationBarTitleDisplayMode(.inline)
    }

    private func discover() async {
        guard !busy else { return }
        busy = true; problem = nil; defer { key = ""; busy = false }
        var draft: [String: JSON] = ["provider": row["provider"]]
        for (name, value) in [("baseURL", endpoint), ("api", api), ("apiKey", key)] where !value.isEmpty {
            draft[name] = .string(value)
        }
        do {
            found = try await model.action("llm/discoverModels", args: .object([
                "settingsNs": row["settingsNs"], "request": .object(draft)
            ])).array
        } catch { problem = key.isEmpty ? error.localizedDescription : String(localized: "查询失败，请检查端点、协议和临时密钥。") }
    }
}
