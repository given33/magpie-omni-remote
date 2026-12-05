import SwiftUI

struct T3RootView: View {
    @Environment(T3DomainStore.self) private var store
    @Environment(\.scenePhase) private var scene
    @StateObject private var speech = LocalDictation()
    @AppStorage("dsh.voice.locale") private var voiceLocale = ""
    @State private var voiceLevel: Double = 0
    @State private var showVoiceHUD = false

    var body: some View {
        @Bindable var store = store
        MagpieNavigationContainer {
            ZStack(alignment: .bottom) {
                Group {
                    if let session = store.session {
                        OfficialWebView(model: store, session: session)
                            .id(session.id)
                    } else if store.active == nil {
                        ContentUnavailableView {
                            Label("T3 Code", systemImage: "bubble.left.and.bubble.right")
                        } description: {
                            Text("配对桌面或云端宿主，打开完整的 T3 Code 会话与工作流。")
                        } actions: {
                            Button("扫码或粘贴配对链接") { store.presentPairing() }
                                .buttonStyle(.borderedProminent)
                        }
                    } else {
                        VStack(spacing: 16) {
                            ProgressView("正在连接 T3 Code…")
                            if let problem = store.problem { Text(problem).foregroundStyle(.secondary) }
                            Button("重新连接") { Task { await store.retryConnection() } }
                            Button("重新配对") { store.presentPairing() }
                        }.padding()
                    }
                }

                if showVoiceHUD || speech.active || speech.requesting {
                    voiceHUD
                        .padding(.horizontal, 16)
                        .padding(.bottom, 76)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .navigationTitle("T3 Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(store.session != nil ? .hidden : .visible, for: .navigationBar)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(isPresented: $store.pairing) { T3PairingView() }
        .onAppear {
            speech.event = { kind, _, amount in
                switch kind {
                case "level":
                    voiceLevel = amount ?? 0
                case "recording":
                    voiceLevel = 0
                    MagpieHaptics.light()
                    store.browser?.voiceEvent(["state": "recording"])
                case "stopped", "cancelled", "error":
                    store.browser?.voiceEvent(["state": "idle"])
                default:
                    break
                }
            }
        }
        .onDisappear {
            speech.cancel()
            showVoiceHUD = false
            store.browser?.voiceEvent(["state": "idle"])
        }
        .onChange(of: store.voiceActionEvent?.id) { _, _ in
            guard let action = store.voiceActionEvent?.action else { return }
            handleVoiceAction(action)
        }
        .onChange(of: scene) { _, phase in
            if phase != .active && speech.active {
                speech.cancel()
                showVoiceHUD = false
                store.browser?.voiceEvent(["state": "idle"])
            }
        }
        .task(id: BrowserTaskKey(binding: store.bindingKey, foreground: scene == .active)) {
            guard scene == .active else { return }
            await store.observeBrowser()
        }
    }

    private var voiceHUD: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Circle()
                    .fill(speech.active ? Color(red: 0.03, green: 0.76, blue: 0.38) : MagpieTheme.accent)
                    .frame(width: 9, height: 9)
                Text(speech.requesting ? "正在请求语音权限…" : (speech.active ? "iOS 本机语音识别中" : "识别完成"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textPrimary)
                Spacer(minLength: 8)
                if speech.active {
                    OmniVoiceLevelMeter(level: voiceLevel)
                }
            }

            if !speech.text.isEmpty {
                Text(speech.text)
                    .font(.subheadline)
                    .foregroundStyle(MagpieTheme.textPrimary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if let problem = speech.problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.amber)
            } else {
                Text("请开始说话，识别结果将直接填入输入框…")
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.textSecondary)
            }

            HStack(spacing: 10) {
                Button("取消") {
                    speech.cancel()
                    showVoiceHUD = false
                    store.browser?.voiceEvent(["state": "idle"])
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(MagpieTheme.textSecondary)

                Spacer()

                if speech.active {
                    Button {
                        finishAndInsertVoice()
                    } label: {
                        Label("完成并填入", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.03, green: 0.76, blue: 0.38))
                } else {
                    Button("重录") {
                        speech.text = ""
                        Task { await speech.start(locale: voiceLocale) }
                    }
                    .font(.subheadline.weight(.medium))

                    Button("填入") {
                        commitVoiceText()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(speech.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(MagpieTheme.borderSubtle, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
    }

    private func handleVoiceAction(_ action: String) {
        switch action {
        case "toggle":
            if speech.active {
                finishAndInsertVoice()
            } else {
                speech.text = ""
                showVoiceHUD = true
                Task { await speech.start(locale: voiceLocale) }
            }
        case "start":
            if !speech.active {
                speech.text = ""
                showVoiceHUD = true
                Task { await speech.start(locale: voiceLocale) }
            }
        case "stop":
            if speech.active { finishAndInsertVoice() }
        case "cancel":
            speech.cancel()
            showVoiceHUD = false
            store.browser?.voiceEvent(["state": "idle"])
        default:
            break
        }
    }

    private func finishAndInsertVoice() {
        speech.stop()
        store.browser?.voiceEvent(["state": "idle"])
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            commitVoiceText()
        }
    }

    private func commitVoiceText() {
        let text = speech.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            showVoiceHUD = false
            return
        }
        store.browser?.insertDraft(text) { inserted in
            if inserted {
                speech.text = ""
                showVoiceHUD = false
            }
        }
    }

    private struct BrowserTaskKey: Equatable {
        let binding: String
        let foreground: Bool
    }
}
