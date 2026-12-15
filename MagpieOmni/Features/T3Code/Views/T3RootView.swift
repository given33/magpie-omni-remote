import SwiftUI
import T3MobileCore

struct T3RootView: View {
    @Environment(T3DomainStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .body) private var typeScale: CGFloat = 1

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
                    MagpieTone.bg.ignoresSafeArea()
                    ViewThatFits(in: .vertical) {
                        pairingCard
                        ScrollView { pairingCard }.scrollBounceBehavior(.basedOnSize)
                    }
                } else {
                    MagpieTone.bg.ignoresSafeArea()
                }
                if !store.painted && !store.hasPaintedSession && !store.directOnly && store.active != nil && !showRecovery {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(MagpieTone.ink)
                        Text("正在连接 T3 Code…")
                            .font(.system(size: 13 * typeScale, weight: .medium))
                            .foregroundStyle(MagpieTone.ink)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .magpieToneFloatingDialog(cornerRadius: 16)
                    .accessibilityElement(children: .combine)
                    .allowsHitTesting(false)
                }
                if showRecovery {
                    MagpieTone.scrim.ignoresSafeArea().accessibilityHidden(true)
                    ViewThatFits(in: .vertical) {
                        recoveryCard
                        ScrollView { recoveryCard.padding(.vertical, 12) }
                            .scrollBounceBehavior(.basedOnSize)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 64)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.965)).combined(with: .offset(y: 6)))
                } else if needsRecovery {
                    Button { store.recoveryDismissed = false } label: {
                        HStack(spacing: 6) {
                            Circle().fill(MagpieTone.warning).frame(width: 6, height: 6)
                            Text("离线")
                            Image(systemName: "wifi.exclamationmark").font(.caption2)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(MagpieTone.ink)
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .magpieLiquidCapsule(interactive: true)
                    }
                    .buttonStyle(.plain)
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

    private var recoveryStatus: (text: String, icon: String?, color: Color) {
        if store.switching { return (String(localized: "切换中"), nil, MagpieTone.inkSecondary) }
        if store.retrying { return (String(localized: "正在重连"), nil, MagpieTone.inkSecondary) }
        if store.sample?.revoked == true { return (String(localized: "授权失效"), "key.slash", MagpieTone.danger) }
        if timedOut { return (String(localized: "响应超时"), "clock.arrow.circlepath", MagpieTone.warning) }
        return (String(localized: "离线"), "wifi.exclamationmark", MagpieTone.warning)
    }

    private var recoveryHeader: some View {
        let status = recoveryStatus
        return HStack(spacing: 10) {
            iconTile {
                if let icon = status.icon {
                    Image(systemName: icon).foregroundStyle(status.color)
                } else {
                    ProgressView().controlSize(.small).tint(MagpieTone.ink)
                }
            }
            HStack(spacing: 6) {
                Circle().fill(status.color).frame(width: 6, height: 6).accessibilityHidden(true)
                Text(status.text)
                    .font(.system(size: 11.5 * typeScale, weight: .medium))
                    .foregroundStyle(MagpieTone.inkSecondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(MagpieTone.subtle, in: Capsule())
            .overlay(Capsule().strokeBorder(MagpieTone.border, lineWidth: 0.75))
            Spacer(minLength: 0)
            if store.painted && !store.switching && !store.retrying {
                Button { store.recoveryDismissed = true } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(MagpieTone.inkMuted)
                        .frame(width: 32, height: 32)
                        .background(MagpieTone.subtle, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
        }
    }

    private func hostStatusWell(target: PairedHost?) -> some View {
        let shape = RoundedRectangle(cornerRadius: MagpieTone.concentricRadius(outer: 24, padding: 12), style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            if let active = store.active {
                let local = active.host.role == .local
                let role = local ? String(localized: "本地电脑") : String(localized: "云端宿主")
                let status = store.sample?.revoked == true ? String(localized: "授权失效") : store.sample?.result.health.label ?? recoveryStatus.text
                HStack(spacing: 10) {
                    Image(systemName: local ? "desktopcomputer" : "cloud")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(MagpieTone.inkSecondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.displayName(active))
                            .font(.system(size: 14 * typeScale, weight: .medium))
                            .foregroundStyle(MagpieTone.ink)
                            .lineLimit(2)
                        Text("\(role) · \(status)")
                            .font(.system(size: 12 * typeScale))
                            .monospacedDigit()
                            .foregroundStyle(MagpieTone.inkMuted)
                    }
                    Spacer(minLength: 0)
                    MagpieStatusChip(text: String(localized: "当前"), color: recoveryStatus.color)
                }
                .accessibilityElement(children: .combine)
            }
            if let target {
                let health = store.health[target.host.id]
                let ready = health?.probe?.upstreamOk == true && health?.lost == false && health?.revoked == false
                Rectangle().fill(MagpieTone.border).frame(height: 0.5)
                HStack(spacing: 6) {
                    Circle().fill(ready ? MagpieTone.success : MagpieTone.inkFaint)
                        .frame(width: 6, height: 6).accessibilityHidden(true)
                    Text(ready ? "备用宿主就绪" : health?.lost == true ? "备用宿主离线" : "备用宿主待确认")
                        .foregroundStyle(MagpieTone.inkMuted)
                    Spacer(minLength: 0)
                    Text(store.displayName(target))
                        .fontWeight(.medium)
                        .foregroundStyle(MagpieTone.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.caption)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(12)
        .background(MagpieTone.subtle, in: shape)
        .overlay(shape.strokeBorder(MagpieTone.border, lineWidth: 0.75))
    }

    static func retryButtonVariant(for target: PairedHost?) -> MagpieToneButtonVariant {
        target == nil ? .primary : .secondary
    }

    private func recoveryActions(target: PairedHost?) -> some View {
        VStack(spacing: 8) {
            if let target {
                Button {
                    Task { _ = await store.activate(target, automatic: false) }
                } label: {
                    HStack(spacing: 8) {
                        if store.switching {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.left.arrow.right").font(.footnote.weight(.medium))
                        }
                        Text("切换到 \(store.displayName(target))").fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(MagpieToneButtonStyle(variant: .primary))
            }
            Button { Task { await store.retryConnection() } } label: {
                HStack(spacing: 8) {
                    if store.retrying {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise").font(.footnote.weight(.medium))
                    }
                    Text("重试连接")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(MagpieToneButtonStyle(variant: Self.retryButtonVariant(for: target)))
            Group {
                if store.painted {
                    Button { store.recoveryDismissed = true } label: {
                        Text("稍后重试").frame(maxWidth: .infinity)
                    }
                } else {
                    Button { store.presentPairing() } label: {
                        Label("重新配对", systemImage: "qrcode").frame(maxWidth: .infinity)
                    }
                }
            }
            .buttonStyle(MagpieToneButtonStyle(variant: .ghost))
        }
        .disabled(store.switching || store.retrying)
    }

    private var recoveryCard: some View {
        let target = store.switchingTarget ?? store.manualStandby
        return VStack(alignment: .leading, spacing: 16) {
            recoveryHeader
            VStack(alignment: .leading, spacing: 6) {
                Text(recoveryTitle)
                    .font(.system(size: 18 * typeScale, weight: .semibold))
                    .tracking(-0.2)
                    .foregroundStyle(MagpieTone.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(recoveryMessage)
                    .font(.system(size: 13.5 * typeScale, weight: .regular))
                    .foregroundStyle(MagpieTone.inkMuted)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            hostStatusWell(target: target)
            recoveryActions(target: target)
        }
        .padding(18)
        .frame(maxWidth: 352, alignment: .leading)
        .magpieToneFloatingDialog(cornerRadius: 24)
        .accessibilityAddTraits(.isModal)
    }
}
