import SwiftUI

struct LoopEndpointSheet: View {
    let store: LoopStore
    @Environment(\.dismiss) private var dismiss
    @State private var role: LoopNodeRole
    @State private var name = ""
    @State private var address = ""
    @State private var secret = ""
    @State private var writer = ""
    @State private var removeWriter = false
    @State private var nodeID = UUID()
    @State private var result: String?
    @State private var testing = false
    @State private var confirmDelete = false

    init(store: LoopStore, initialRole: LoopNodeRole) {
        self.store = store
        _role = State(initialValue: initialRole)
    }
    private var existing: LoopEndpointConfig? { store.endpoints.first { $0.role == role } }
    private var node: LoopEndpointConfig? {
        guard let url = try? LoopAPIClient.validate(address), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return LoopEndpointConfig(id: nodeID, name: name, role: role, url: url)
    }
    private var canSubmit: Bool { node != nil && (!secret.isEmpty || (existing != nil && existing?.url == node?.url)) && !testing }
    var body: some View {
        NavigationStack {
            Form {
                Section("状态节点") {
                    Picker("角色", selection: $role) { ForEach(LoopNodeRole.allCases) { Text($0.title).tag($0) } }
                    TextField("名称", text: $name)
                    TextField("节点地址", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !address.isEmpty && (try? LoopAPIClient.validate(address)) == nil {
                        Text(LoopAPIError.invalidURL.localizedDescription).font(.caption).foregroundStyle(MagpieTheme.amber)
                    }
                }
                Section {
                    SecureField("Bearer Token", text: $secret).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if role == .primary {
                        SecureField("任务提交写凭据（可选）", text: $writer).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .disabled(removeWriter)
                        if existing != nil { Toggle("移除写凭据", isOn: $removeWriter) }
                    }
                } footer: {
                    Text("凭据保存在本机钥匙串。编辑同一地址时可留空以沿用凭据，更换地址时请重新输入。")
                }
                Section {
                    Button(testing ? "测试中…" : "测试连接") { testConnection() }.disabled(!canSubmit)
                    if let result { Text(result).font(.callout) }
                }
                if existing != nil { Section { Button("删除节点", role: .destructive) { confirmDelete = true } } }
            }.formStyle(.grouped).listStyle(.insetGrouped).navigationTitle("Loop 节点设置")
            .disabled(testing)
            .onChange(of: role, initial: true) { _, _ in load() }
            .onChange(of: address) { _, _ in result = nil }
            .onChange(of: secret) { _, _ in result = nil }
            .confirmationDialog("删除此节点和设备凭据？", isPresented: $confirmDelete) {
                Button("删除", role: .destructive) {
                    do { try store.delete(role); dismiss() } catch { result = error.localizedDescription }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard let node else { return }
                        do { try store.save(node, input: secret, writer: writer, removeWriter: removeWriter); secret = ""; writer = ""; dismiss() } catch { result = error.localizedDescription }
                    }.disabled(!canSubmit)
                }
            }
        }
    }
    private func load() {
        nodeID = existing?.id ?? UUID()
        name = existing?.name ?? role.title
        address = existing?.url.absoluteString ?? ""
        secret = ""
        writer = ""
        removeWriter = false
        result = nil
    }
    private func testConnection() {
        guard let node else { return }
        testing = true
        Task {
            defer { testing = false }
            do { let cursor = try await store.test(node, input: secret); result = "连接成功 · 事件 #\(cursor)" }
            catch { result = (error as? LoopAPIError)?.localizedDescription ?? "连接测试失败，请检查节点和网络。" }
        }
    }
}
