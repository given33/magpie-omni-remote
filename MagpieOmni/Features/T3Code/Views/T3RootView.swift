import SwiftUI

struct T3RootView: View {
    @Environment(T3DomainStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var needsRecovery: Bool {
        store.active != nil && (store.sample?.lost == true || store.sample?.revoked == true ||
            (store.paintTimedOut && !store.painted) || (store.problem != nil && (!store.ready || store.sample?.probe == nil)))
    }

    private var showRecovery: Bool {
        (needsRecovery && (!store.recoveryDismissed || !store.painted)) || store.retrying || store.switchingTarget != nil
    }

    var body: some View {
        @Bindable var store = store
        MagpieNavigationContainer {
            ZStack {
                if let initialProps = store.rnInitialProps {
                    T3ReactNativeTabView(initialProps: initialProps)
                        .ignoresSafeArea(.container, edges: [.top, .bottom])
                        .ignoresSafeArea(.keyboard, edges: .bottom)
                        .allowsHitTesting(!showRecovery)
                        .accessibilityHidden(showRecovery)
                        .task(id: "\(initialProps.hostId):\(initialProps.generation):\(scenePhase == .active)") {
                            guard scenePhase == .active else { return }
                            await store.waitForFirstPaint(.init(hostId: initialProps.hostId, generation: initialProps.generation))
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
                    MagpieTheme.accent.opacity(0.04).ignoresSafeArea()
                }
                if !store.painted && !store.hasPaintedSession && !store.directOnly && store.active != nil && !showRecovery {
                    ProgressView("正在连接 T3 Code…")
                        .controlSize(.small)
                        .padding(18)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                        .allowsHitTesting(false)
                }
                if showRecovery {
                    Color.black.opacity(0.22).ignoresSafeArea().accessibilityHidden(true)
                    ViewThatFits(in: .vertical) {
                        recoveryCard
                        ScrollView { recoveryCard }.scrollBounceBehavior(.basedOnSize)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 64)
                    .transition(.opacity)
                } else if needsRecovery {
                    Button { store.recoveryDismissed = false } label: {
                        Label("离线", systemImage: "wifi.exclamationmark")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .magpieLiquidCapsule(interactive: true)
                    }
                    .accessibilityLabel("重新打开连接选项")
                    .padding(.top, 60).padding(.trailing, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .disabled(store.switching)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: showRecovery)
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

    private var timedOut: Bool {
        store.paintTimedOut && !store.painted && store.sample?.probe?.upstreamOk == true
    }

    private var recoveryTitle: LocalizedStringKey {
        if store.switchingTarget != nil { return "正在切换宿主" }
        if store.retrying { return "正在重新连接" }
        if store.sample?.revoked == true { return "需要重新配对" }
        return timedOut ? "会话加载超时" : "宿主机暂不可达"
    }

    private var recoveryMessage: String {
        if let problem = store.problem { return problem }
        if let target = store.switchingTarget { return store.displayName(target) }
        let name = store.active.map { store.displayName($0) } ?? "T3 Code"
        if store.retrying { return name }
        if timedOut { return String(localized: "\(name) 已连接，但会话尚未显示。请重试或切换宿主。") }
        return String(localized: "暂时无法连接到 \(name)。请检查网络和宿主服务。")
    }

    private var recoveryCard: some View {
        VStack(spacing: 16) {
            Image(systemName: store.switching || store.retrying ? "arrow.triangle.2.circlepath.circle" : timedOut ? "clock.arrow.circlepath" : "wifi.exclamationmark")
                .font(.largeTitle.weight(.medium)).foregroundStyle(MagpieTheme.accent)
                .frame(width: 66, height: 66)
                .background(MagpieTheme.accentSoft, in: Circle())
                .accessibilityHidden(true)
            Text(recoveryTitle)
                .font(.title3.bold()).accessibilityAddTraits(.isHeader)
            Text(recoveryMessage)
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) {
                if let target = store.switchingTarget ?? store.manualStandby {
                    Button {
                        Task { _ = await store.activate(target, automatic: false) }
                    } label: {
                        HStack {
                            if store.switching { ProgressView().controlSize(.small).tint(.white) }
                            Text("切换到 \(store.displayName(target))").fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button { Task { await store.retryConnection() } } label: {
                    HStack {
                        if store.retrying { ProgressView().controlSize(.small) }
                        Text("重试连接")
                    }.frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.bordered)
                if store.painted {
                    Button("稍后重试") { store.recoveryDismissed = true }
                        .foregroundStyle(.secondary).frame(minHeight: 44)
                } else {
                    Button("重新配对") { store.presentPairing() }.frame(minHeight: 44)
                }
            }
            .disabled(store.switching || store.retrying)
            .buttonBorderShape(.roundedRectangle(radius: 14))
            .tint(MagpieTheme.accent)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 24, y: 10)
        .accessibilityAddTraits(.isModal)
    }
}
