import SwiftUI

struct T3RootView: View {
    @Environment(T3DomainStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var store = store
        MagpieNavigationContainer {
            Group {
                if let initialProps = store.rnInitialProps {
                    ZStack(alignment: .top) {
                        T3ReactNativeTabView(initialProps: initialProps)
                            .ignoresSafeArea(.container, edges: [.top, .bottom])
                            .ignoresSafeArea(.keyboard, edges: .bottom)
                            .overlay {
                                if !store.painted && !store.paintTimedOut && !store.directOnly {
                                    ZStack {
                                        Color(uiColor: .systemBackground)
                                        ProgressView().controlSize(.small)
                                    }
                                    .transition(.opacity)
                                }
                            }
                            .animation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0), value: store.painted)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: store.paintTimedOut)
                            .task(id: "\(initialProps.hostId):\(initialProps.generation)") {
                                await store.waitForFirstPaint(.init(hostId: initialProps.hostId, generation: initialProps.generation))
                            }
                        if store.sample?.lost == true || (store.paintTimedOut && !store.painted) {
                            HStack {
                                if !store.painted && store.paintTimedOut {
                                    Button("重试连接") { Task { await store.retryConnection() } }.buttonStyle(.bordered)
                                }
                                standbyButton
                            }.padding(.top, 46)
                        }
                    }
                    .ignoresSafeArea(.keyboard, edges: .bottom)
                    .transition(.opacity)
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
                        standbyButton
                        Button("重新连接") { Task { await store.retryConnection() } }
                        Button("重新配对") { store.presentPairing() }
                    }.padding()
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: store.rnInitialProps != nil)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: store.active == nil)
            .navigationTitle("T3 Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(store.rnInitialProps == nil ? .visible : .hidden, for: .navigationBar)

        }
        .ignoresSafeArea(.container, edges: store.rnInitialProps == nil ? [] : [.top, .bottom])
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(isPresented: $store.pairing) { T3PairingView() }
        .sheet(isPresented: $store.hostSettings) { T3SettingsView() }
    }

    @ViewBuilder private var standbyButton: some View {
        if let target = store.manualStandby {
            Button("切换到 \(store.displayName(target))") {
                Task { _ = await store.activate(target, automatic: false) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.switching)
        }
    }
}
