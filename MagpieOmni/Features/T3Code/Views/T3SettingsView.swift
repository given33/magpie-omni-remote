import SwiftUI
import T3MobileCore

struct T3SettingsView: View {
    @Environment(T3DomainStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var handoff = false
    @State private var revoke = false
    @State private var probing = false
    @State private var probeOK: Bool?
    @State private var probeResult: String?
    @State private var problem: String?
    var body: some View {
        @Bindable var store = store
        NavigationStack { Form {
            Section("宿主") {
                Text(store.active?.host.name ?? "未连接")
                if let pin = store.active.flatMap({ Fingerprint.safetyCode($0.fingerprint) }) { Text(pin).font(.body.monospaced()).textSelection(.enabled) }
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
            Section("T3 节点") { Toggle("断线后自动切换", isOn: $store.automatic); Button("切换节点与查看租约") { handoff = true } }
            Button("撤销配对", role: .destructive) { revoke = true }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(MagpieTheme.red)
            }
        }.scrollContentBackground(.hidden).magpiePageBackground().navigationTitle("T3 设置").toolbar { Button("完成") { dismiss() } }
        .sheet(isPresented: $handoff) { T3HandoffSheet() }
        .confirmationDialog("撤销本设备的配对授权？", isPresented: $revoke) {
            Button("撤销配对", role: .destructive) { Task {
                do { try await store.unpair(); MagpieHaptics.success(); dismiss() }
                catch { if !Task.isCancelled { problem = error.localizedDescription } }
            } }
        } }
    }
}
