import SwiftUI
import T3MobileCore

struct T3RootView: View {
    @Environment(T3DomainStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase

    struct Recovery {
        enum Phase { case offline, timedOut, revoked, retrying, switching }
        enum Presentation { case hidden, dialog, capsule }
        let phase: Phase
        let presentation: Presentation
        let target: PairedHost?
        let canDismiss: Bool
        let canPair: Bool
        let busy: Bool
        let awaitingFirstPaint: Bool

        @MainActor init(_ store: T3DomainStore) {
            let revoked = store.sample?.revoked == true
            let timeout = store.paintTimedOut && !store.painted
            let failed = store.sample?.lost == true || revoked || timeout ||
                (store.problem != nil && (!store.ready || store.sample?.probe == nil))
            if store.switchingTarget != nil { phase = .switching }
            else if store.retrying { phase = .retrying }
            else if revoked { phase = .revoked }
            else if timeout && store.sample?.probe?.upstreamOk == true { phase = .timedOut }
            else { phase = .offline }
            busy = store.switching || store.retrying
            canDismiss = store.painted && !busy
            canPair = (!store.painted || revoked) && !busy
            if store.retrying || store.switchingTarget != nil { presentation = .dialog }
            else if store.active == nil || !failed { presentation = .hidden }
            else if !revoked, !store.onlinePeers.isEmpty, store.painted, !store.recoveryExpanded { presentation = .capsule }
            else { presentation = store.recoveryDismissed && store.painted ? .capsule : .dialog }
            target = presentation == .dialog ? store.switchingTarget ?? store.manualStandby : nil
            if !store.painted && store.active != nil {
                awaitingFirstPaint = presentation == .hidden
            } else {
                awaitingFirstPaint = false
            }
        }

        var title: LocalizedStringKey {
            switch phase {
            case .offline: "宿主暂不可达"
            case .timedOut: "会话加载超时"
            case .revoked: "授权已失效"
            case .retrying: "正在重连"
            case .switching: "正在切换宿主"
            }
        }
    }

    var body: some View {
        @Bindable var store = store
        let recovery = Recovery(store)
        let showRecovery = recovery.presentation == .dialog
        MagpieNavigationContainer {
            ZStack {
                if let initialProps = store.rnInitialProps {
                    T3ReactNativeTabView(initialProps: initialProps)
                        .ignoresSafeArea(.container, edges: [.top, .bottom])
                        .ignoresSafeArea(.keyboard, edges: .bottom)
                        .allowsHitTesting(!showRecovery && !recovery.awaitingFirstPaint)
                        .accessibilityHidden(showRecovery || recovery.awaitingFirstPaint)
                        .task(id: "\(initialProps.hostId):\(initialProps.generation):\(scenePhase == .active)") {
                            guard scenePhase == .active else { return }
                            await store.waitForFirstPaint(.init(hostId: initialProps.hostId, generation: initialProps.generation))
                        }
                } else if store.active == nil {
                    MagpieTone.bg.ignoresSafeArea()
                    ViewThatFits(in: .vertical) {
                        pairingCard
                        ScrollView { pairingCard }.scrollBounceBehavior(.basedOnSize)
                    }
                } else {
                    MagpieTone.bg.ignoresSafeArea()
                }
                if recovery.awaitingFirstPaint {
                    ZStack {
                        MagpieTone.bg.ignoresSafeArea()
                        ProgressView().tint(MagpieTone.inkMuted).accessibilityLabel("正在连接 T3 Code")
                    }
                    .transition(.identity)
                }
                if showRecovery {
                    MagpieTone.scrim.opacity(0.62).ignoresSafeArea().accessibilityHidden(true)
                    GeometryReader { geometry in
                        ViewThatFits(in: .vertical) {
                            recoveryContent(recovery).fixedSize(horizontal: false, vertical: true)
                            ScrollView { recoveryContent(recovery) }.scrollBounceBehavior(.basedOnSize)
                        }
                        .frame(maxWidth: typeSize.isAccessibilitySize ? 320 : 288)
                        .magpieToneFloatingDialog(cornerRadius: 21)
                        .frame(maxHeight: geometry.size.height * 0.46)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityAddTraits(.isModal)
                        .accessibilityAction(.escape) {
                            if recovery.canDismiss { store.recoveryDismissed = true; store.recoveryExpanded = false }
                        }
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
                } else if recovery.presentation == .capsule {
                    Button { store.recoveryDismissed = false; store.recoveryExpanded = true } label: {
                        HStack(spacing: 6) {
                            Circle().fill(MagpieTone.warning).frame(width: 6, height: 6)
                            if let active = store.active {
                                Text("\(store.displayName(active)) 离线").lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth: 172)
                            } else { Text("离线") }
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(MagpieTone.ink)
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .magpieLiquidCapsule(interactive: true)
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("离线，重新打开连接选项")
                    .padding(.top, 60).padding(.trailing, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .disabled(store.switching || store.retrying)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showRecovery)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: store.active == nil)
            .navigationTitle("T3 Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(store.active == nil ? .visible : .hidden, for: .navigationBar)
        }
        .ignoresSafeArea(.container, edges: store.active == nil ? [] : [.top, .bottom])
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(isPresented: $store.pairing) { T3PairingView() }
        .sheet(isPresented: $store.hostSettings) { T3SettingsView() }
    }

    private var pairingCard: some View {
        VStack(spacing: 12) {
            iconTile {
                Image(systemName: "bubble.left.and.bubble.right").foregroundStyle(MagpieTone.ink)
            }
            Text("T3 Code")
                .font(.title3.weight(.semibold))
                .foregroundStyle(MagpieTone.ink)
                .accessibilityAddTraits(.isHeader)
            Text("配对桌面或云端宿主，打开完整的 T3 Code 会话与工作流。")
                .font(.subheadline)
                .foregroundStyle(MagpieTone.inkMuted)
                .lineSpacing(3)
                .multilineTextAlignment(.center)
            Button { store.presentPairing() } label: {
                Label("扫码或粘贴配对链接", systemImage: "qrcode").frame(maxWidth: .infinity)
            }
            .buttonStyle(MagpieToneButtonStyle(variant: .primary))
            .padding(.top, 6)
        }
        .magpieLiquidCard(padding: 22, cornerRadius: 24)
        .frame(maxWidth: 352)
        .padding(24)
    }

    private func iconTile<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return content()
            .font(.system(size: 16, weight: .medium))
            .frame(width: 36, height: 36)
            .background(MagpieTone.subtle, in: shape)
            .overlay(shape.strokeBorder(MagpieTone.borderStrong, lineWidth: 0.75))
            .accessibilityHidden(true)
    }

    private func recoverySymbol(_ recovery: Recovery) -> some View {
        let tint = recovery.busy ? MagpieTheme.accent : recovery.phase == .revoked ? MagpieTone.danger : MagpieTone.warning
        return ZStack {
            Circle().fill(tint.opacity(0.11))
            switch recovery.phase {
            case .offline: Image(systemName: "wifi.exclamationmark")
            case .timedOut: Image(systemName: "clock.arrow.circlepath")
            case .revoked: Image(systemName: "key.slash")
            case .retrying, .switching:
                if reduceMotion { Image(systemName: "arrow.triangle.2.circlepath") }
                else { ProgressView().controlSize(.small).tint(tint) }
            }
        }
        .font(.system(size: 16, weight: .medium)).foregroundStyle(tint)
        .frame(width: 36, height: 36).accessibilityHidden(true)
    }

    private func recoveryContent(_ recovery: Recovery) -> some View {
        let host = store.switchingTarget ?? store.active
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                if !typeSize.isAccessibilitySize { recoverySymbol(recovery) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(recovery.title).font(.subheadline.weight(.semibold))
                        .foregroundStyle(MagpieTone.ink).accessibilityAddTraits(.isHeader)
                    if let host {
                        Text(store.displayName(host)).font(.caption).foregroundStyle(MagpieTone.inkMuted)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if recovery.canPair {
                    Button { store.presentPairing() } label: {
                        Label("配对", systemImage: "qrcode").font(.caption.weight(.medium))
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("重新配对")
                }
                if recovery.canDismiss {
                    Button { store.recoveryDismissed = true; store.recoveryExpanded = false } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                            .frame(width: 25, height: 25).background(MagpieTone.ink.opacity(0.06), in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("收起连接选项").keyboardShortcut(.cancelAction)
                }
            }
            .foregroundStyle(MagpieTone.inkMuted)
            .frame(minHeight: 44)
            if !recovery.busy, recovery.phase != .revoked, let problem = store.problem,
               problem != T3LinkError.noEndpoint.localizedDescription {
                Text(problem).font(.caption).foregroundStyle(MagpieTone.inkMuted).lineLimit(2)
            }
            layout {
                Button { Task { await store.retryConnection() } } label: {
                    actionLabel("重试", icon: "arrow.clockwise", primary: Self.retryButtonVariant(for: recovery.target) == .primary)
                }
                .accessibilityLabel("重试连接")
                if let target = recovery.target {
                    Button { Task { _ = await store.activate(target, automatic: false) } } label: {
                        actionLabel("切换到 \(store.displayName(target))", icon: "arrow.left.arrow.right", primary: true)
                    }
                    .accessibilityLabel("切换到备机 \(store.displayName(target))")
                }
            }
            .opacity(recovery.busy ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .disabled(store.switching || store.retrying)
        .padding(12)
    }

    static func retryButtonVariant(for target: PairedHost?) -> MagpieToneButtonVariant {
        target == nil ? .primary : .secondary
    }

    private func actionLabel(_ title: LocalizedStringKey, icon: String, primary: Bool) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.medium))
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).truncationMode(.middle)
            .foregroundStyle(primary ? MagpieTheme.accent : MagpieTone.inkSecondary)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, maxWidth: primary || typeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44)
            .background((primary ? MagpieTheme.accent : MagpieTone.ink).opacity(primary ? 0.11 : 0.05),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
    }
}
