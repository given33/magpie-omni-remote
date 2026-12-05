import SwiftUI

struct T3RootView: View {
    @Environment(T3DomainStore.self) private var store

    var body: some View {
        @Bindable var store = store
        MagpieNavigationContainer {
            Group {
                if let session = store.session {
                    OfficialWebView(model: store, session: session)
                        .id(store.browserIdentity)
                        .overlay {
                            if !store.painted {
                                ZStack {
                                    Color(uiColor: OfficialWebView.background(store)).ignoresSafeArea()
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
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

        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(isPresented: $store.pairing) { T3PairingView() }
    }
}
