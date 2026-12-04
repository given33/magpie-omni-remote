import SwiftUI

struct T3RootView: View {
    @Environment(T3DomainStore.self) private var store
    @Environment(\.scenePhase) private var scene
    @Environment(\.openLoopCenter) private var openLoopCenter
    @State private var dictationSession: BrowserSession?

    var body: some View {
        @Bindable var store = store
        MagpieNavigationContainer {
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
            .navigationTitle("T3 Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { store.browser?.toggleSidebar() } label: {
                        Image(systemName: "sidebar.left")
                    }
                    .accessibilityLabel(store.drawerOpen ? "收起会话侧栏" : "打开会话侧栏")
                    .accessibilityValue(store.drawerOpen ? "展开" : "收起")
                    .disabled(!store.ready)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(action: openLoopCenter) { Image(systemName: "arrow.triangle.2.circlepath") }
                        .accessibilityLabel("打开 Loop 中心")
                    Button { dictationSession = store.session } label: { Image(systemName: "mic") }
                        .accessibilityLabel("设备语音听写")
                        .disabled(!store.ready || store.session?.actions != true)
                    FleetToolbarButton()
                }
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(isPresented: $store.pairing) { T3PairingView() }
        .sheet(item: $dictationSession) { session in T3DictationSheet(store: store, sessionID: session.id) }
        .task(id: BrowserTaskKey(binding: store.bindingKey, foreground: scene == .active)) {
            guard scene == .active else { return }
            await store.observeBrowser()
        }
    }

    private struct BrowserTaskKey: Equatable {
        let binding: String
        let foreground: Bool
    }
}
