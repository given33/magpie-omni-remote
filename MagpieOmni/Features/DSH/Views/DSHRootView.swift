import SwiftUI
import DSHCore

struct DSHRootView: View {
    @Environment(DSHDomainStore.self) private var model
    var body: some View {
        @Bindable var model = model
        NavigationStack(path: Binding(get: { model.selection.map { [$0] } ?? [] }, set: { model.selection = $0.last })) {
            Group {
                if model.desktop == nil {
                    ContentUnavailableView {
                        Label("DSH 工作区", systemImage: "laptopcomputer")
                    } description: { Text("扫描电脑上的配对码，打开会话与任务。") } actions: {
                        Button("连接设备") { model.presentPairing() }
                            .buttonStyle(MagpiePrimaryButtonStyle())
                            .accessibilityIdentifier("connect-device")
                    }
                } else { SessionListView() }
            }
            .navigationDestination(for: String.self) { id in ConversationView(sessionID: id).id(id) }
        }
        .sheet(isPresented: $model.showPairing, onDismiss: { model.incomingLink = nil }) {
            PairingView(initialLink: model.incomingLink) { model.showPairing = false }
        }
        .alert("连接未完成", isPresented: Binding(get: { model.problem != nil && !model.showPairing }, set: { if !$0 { model.problem = nil } })) {
            Button("好") { model.problem = nil }
        } message: { Text(model.problem ?? "") }
        .task { model.resume() }
    }
}

struct UnreachableView: View {
    @Environment(DSHDomainStore.self) private var model
    var body: some View {
        ContentUnavailableView {
            Label("设备暂时离线", systemImage: "wifi.slash")
        } description: { Text(model.notice ?? "等待重新连接。") } actions: {
            Button("重新连接") { model.retryNow() }
                .buttonStyle(MagpiePrimaryButtonStyle())
                .accessibilityIdentifier("reconnect-device")
        }
    }
}

/// A one-line reconnect banner: icon, message and a retry pill. It used to be a full card with a
/// permanently breathing dot, which both overstated the state and kept the display awake.
struct ConnectionNotice: View {
    let notice: String
    let retry: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            DSHIcon("warning-outline", size: 14)
                .foregroundStyle(MagpieTheme.amber)
            Text(notice)
                .font(DSHFont.meta)
                .foregroundStyle(Theme.labelSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(action: retry) {
                Text("重试")
                    .font(DSHFont.meta.weight(.semibold))
                    .foregroundStyle(MagpieTheme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(MagpieTheme.accentSoft, in: Capsule())
                    // The pill stays compact; the touch target is a full 44 pt.
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(MagpiePressableStyle())
            .accessibilityIdentifier("connection-retry")
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
        .background(MagpieTheme.amberSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MagpieTheme.borderSubtle, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }
}
