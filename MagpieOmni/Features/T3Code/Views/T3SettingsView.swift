import SwiftUI
import T3MobileCore

struct T3SettingsView: View {
    @Environment(T3DomainStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var handoff = false
    @State private var addHost = false
    @State private var revoke = false
    @State private var probing = false
    @State private var probeOK: Bool?
    @State private var probeResult: String?
    @State private var problem: String?
    var body: some View {
        NavigationStack { Form {
            Section {
                ForEach(store.nodes, id: \.host.id) { node in
                    let current = store.activeHostID == node.host.id
                    let health = store.health[node.host.id]
                    Button {
                        Task { _ = await store.activate(node, automatic: false) }
                    } label: {
                        HStack {
                            Image(systemName: node.host.role == .local ? "desktopcomputer" : "cloud")
                            VStack(alignment: .leading) {
                                Text(store.displayName(node)).font(.headline)
                                Text([node.host.role == .local ? "本地电脑" : "云端", health?.result.health.label ?? "探测中"].joined(separator: " · "))
                                    .font(.footnote).foregroundStyle(MagpieTheme.textSecondary)
                            }
                            Spacer()
                            if current { Image(systemName: "checkmark").foregroundStyle(MagpieTheme.green).accessibilityLabel("当前宿主") }
                            else { Text("切换") }
                        }
                    }
                    .disabled(current || store.switching)
                    .task(id: node.host.id) { _ = await store.refresh(node) }
                }
                Button("添加本地或云端宿主") { store.pairText = ""; addHost = true }.disabled(store.switching)
                if store.switching { ProgressView("正在等待目标确认") }
                if let problem = store.problem { Text(problem).foregroundStyle(MagpieTheme.red) }
            } header: { Text("本地与云端宿主") } footer: {
                Text("已配对的宿主会独立连接。可在会话侧栏按设备筛选。切换会打开目标宿主的工作区。跨机器接力还需在 T3 中关联两台机器。")
            }
            Section("当前宿主") {
                Text(store.active.map { store.displayName($0) } ?? "未连接")
                if let pin = store.active.flatMap({ Fingerprint.safetyCode($0.fingerprint) }) { Text(pin).font(.body.monospaced()).textSelection(.enabled) }
                if store.active == nil {
                    Text("请先添加或选择宿主，再探测服务、查看租约或撤销配对。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button("探测 T3 服务") { Task {
                    probing = true; probeResult = nil; probeOK = nil
                    defer { probing = false }
                    await store.retryConnection()
                    probeOK = store.sample?.probe?.upstreamOk == true
                    probeResult = probeOK == true ? String(localized: "服务已响应") :
                        (store.problem ?? String(localized: "宿主或 T3 服务暂不可用"))
                } }.disabled(store.active == nil || probing)
                if probing { ProgressView("正在探测…").font(.footnote) }
                if let probeResult {
                    Label(probeResult, systemImage: probeOK == true ? "checkmark.circle.fill" : "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(probeOK == true ? MagpieTheme.green : MagpieTheme.red)
                }
            }
            if let host = store.activeHostID { T3BarkSection().id(host) }
            if store.active != nil {
                Section("T3 节点") { Button("切换节点与查看租约") { handoff = true } }
                Button("撤销配对", role: .destructive) { revoke = true }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(MagpieTheme.red)
            }
        }.scrollContentBackground(.hidden).magpiePageBackground().navigationTitle("T3 设置").toolbar { Button("完成") { dismiss() } }
        .sheet(isPresented: $handoff) { T3HandoffSheet() }
        .sheet(isPresented: $addHost) { T3PairingView() }
        .confirmationDialog("撤销本设备的配对授权？", isPresented: $revoke) {
            Button("撤销配对", role: .destructive) { Task {
                do { try await store.unpair(); MagpieHaptics.success(); dismiss() }
                catch { if !Task.isCancelled { problem = error.localizedDescription } }
            } }
        } }
    }
}

private struct T3BarkSection: View {
    @Environment(T3DomainStore.self) private var store
    @State private var server = ""
    @State private var deviceKey = ""
    @State private var status: T3NotificationStatus?
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Section {
            TextField("Bark 服务器（留空使用官方服务）", text: $server)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Device Key", text: $deviceKey)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("保存并启用") { Task { await update("save") } }
            Button("发送测试通知") { Task { await update("test") } }.disabled(status?.enabled != true)
            Button("停用", role: .destructive) { Task { await update("disable") } }.disabled(status?.enabled != true)
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("任务完成 Bark 通知") } footer: {
            Text("仅发送任务状态，不发送会话内容。更换服务器时需重新输入 Device Key。")
        }
        .disabled(busy || store.switching)
        .task { await update(nil) }
    }

    private func update(_ operation: String?) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await store.taskNotifications(operation: operation,
                server: operation == "save" ? server.trimmingCharacters(in: .whitespacesAndNewlines) : "",
                deviceKey: operation == "save" ? deviceKey.trimmingCharacters(in: .whitespacesAndNewlines) : "")
            status = result; server = result.barkServer; deviceKey = ""
            if operation == "test" { message = "测试通知已发送" }
            else if result.enabled {
                message = result.deliveryFailed ? "上次发送失败，请检查配置" : result.listening ? "已启用" : "已启用，正在连接任务服务"
            } else { message = result.legacyAvailable ? "可留空保存以沿用此宿主已有的通知配置" : "未启用" }
        } catch is CancellationError { return }
        catch { message = "操作失败，请检查宿主插件、权限和 Bark 配置" }
    }
}
