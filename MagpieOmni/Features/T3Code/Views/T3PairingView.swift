import SwiftUI
import T3MobileCore

struct T3PairingView: View {
    @Environment(T3DomainStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = QRCapture()
    @State private var scanning = false
    @State private var working = false
    @State private var torch = false
    @State private var problem: String?
    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section("配对链接") {
                    // A visible field: the pasted link has to be checkable before pairing.
                    TextField("t3mobile://pair", text: $store.pairText)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    PasteButton(payloadType: String.self) { values in if let first = values.first { store.pairText = first } }
                    Button { startScan() } label: { Label("扫描二维码", systemImage: "qrcode.viewfinder") }
                        .disabled(working || scanning)
                    if scanning { scanner }
                }
                if let link = try? PairLink(store.pairText) {
                    Section("与宿主面板核对安全码") {
                        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                        VStack(spacing: 12) {
                            VStack(spacing: 6) {
                                Text(link.host.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(MagpieTone.inkMuted)
                                Text(link.safetyCode)
                                    .font(.title2.monospaced().weight(.semibold))
                                    .foregroundStyle(MagpieTone.ink)
                                    .multilineTextAlignment(.center)
                                    .textSelection(.enabled)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity)
                            .background(MagpieTone.subtle, in: shape)
                            .overlay(shape.strokeBorder(MagpieTone.border, lineWidth: 0.75))
                            Button {
                                Task {
                                    working = true; defer { working = false }
                                    do { try await store.pair(link); MagpieHaptics.success(); dismiss() }
                                    catch { problem = error.localizedDescription }
                                }
                            } label: {
                                Text("安全码一致，配对").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(MagpieToneButtonStyle(variant: .primary))
                            .disabled(working)
                        }
                        if working { ProgressView("正在配对…").font(.footnote) }
                    }
                } else if !store.pairText.isEmpty {
                    MagpieProblemBanner(kind: .error, message: String(localized: "配对链接格式无效"))
                }
                if let problem {
                    MagpieProblemBanner(kind: .error, message: problem)
                }
            }.scrollContentBackground(.hidden).magpiePageBackground().navigationTitle("配对 T3 Code")
            .toolbar { Button("关闭") { dismiss() }.disabled(working) }
        }.interactiveDismissDisabled(working).onDisappear { stopCamera() }
    }

    /// Native scanner: rounded viewfinder, torch and an explicit cancel.
    private var scanner: some View {
        VStack(spacing: 12) {
            ZStack {
                QRPreview(capture: camera)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(0.9), lineWidth: 2)
                    .frame(height: 220)
                    .accessibilityHidden(true)
            }
            .accessibilityLabel("二维码取景框")
            HStack(spacing: 12) {
                if QRCapture.hasTorch {
                    Button { torch.toggle(); camera.setTorch(torch) } label: {
                        capsuleLabel(torch ? "关闭手电筒" : "打开手电筒", torch ? "flashlight.on.fill" : "flashlight.off.fill")
                    }
                    .buttonStyle(MagpiePressableStyle())
                    .magpieLiquidCapsule(tint: MagpieTheme.accent, interactive: true)
                }
                Button { scanning = false; stopCamera() } label: { capsuleLabel("取消扫码", "xmark") }
                    .buttonStyle(MagpiePressableStyle())
                    .magpieLiquidCapsule(tint: MagpieTheme.red, interactive: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }

    private func capsuleLabel(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
    }

    private func startScan() {
        Task {
            guard await QRCapture.requestAvailability() == .ready else { problem = "相机不可用，请粘贴链接。"; return }
            camera.onCode = { code in store.pairText = code; scanning = false; stopCamera() }
            scanning = true; camera.start()
        }
    }

    private func stopCamera() {
        camera.onCode = nil
        if torch { camera.setTorch(false); torch = false }
        camera.stop()
    }
}
