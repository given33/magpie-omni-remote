import SwiftUI
import UIKit

/// Apple 原生三段式 "What's New" 更新介绍弹窗：
/// 顶部居中 Header + 中部可滚动特性列表 + 底部固定毛玻璃操作栏。
struct WhatsNewView: View {
    let release: WhatsNewRelease
    let showsCloseButton: Bool
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasAppeared = false

    private var isVisible: Bool {
        reduceMotion || hasAppeared
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                headerSection
                featureListSection
            }
            .padding(.top, showsCloseButton ? 30 : 28)
            .padding(.bottom, 36)
            .padding(.horizontal, 24)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomActionBar
        }
        .overlay(alignment: .topTrailing) {
            if showsCloseButton {
                closeButton
            }
        }
        .task {
            if reduceMotion {
                hasAppeared = true
                return
            }
            // 等待 Sheet 过渡帧就绪再触发错峰弹簧入场，避免首帧被吞。
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            hasAppeared = true
        }
    }

    // MARK: - 顶部 Header

    private var headerSection: some View {
        VStack(spacing: 16) {
            WhatsNewAppIconView()
                .accessibilityHidden(true)

            Text(String(localized: "Magpie Remote 更新亮点"))
                .font(.largeTitle.bold())
                .foregroundStyle(MagpieTheme.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Text(String(localized: "版本 \(release.displayVersion)"))
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(MagpieTheme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(MagpieTheme.accentSoft, in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .opacity(isVisible ? 1 : 0)
        .offset(y: isVisible ? 0 : 8)
        .animation(
            reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86),
            value: hasAppeared
        )
    }

    // MARK: - 中部特性列表

    private var featureListSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(release.features.enumerated()), id: \.element.id) { index, feature in
                WhatsNewFeatureRow(feature: feature)
                    .opacity(isVisible ? 1 : 0)
                    .offset(y: isVisible ? 0 : 12)
                    .animation(
                        reduceMotion
                            ? nil
                            : .spring(response: 0.45, dampingFraction: 0.86)
                                .delay(Double(index + 1) * 0.05),
                        value: hasAppeared
                    )
            }
        }
        .frame(maxWidth: 440, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    // MARK: - 底部固定操作栏

    private var bottomActionBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(MagpieTheme.border)
                .frame(height: 0.5)

            VStack(spacing: 14) {
                Link(destination: release.releaseNotesURL) {
                    HStack(spacing: 4) {
                        Text(String(localized: "查看完整更新日志"))
                        Image(systemName: "arrow.up.forward")
                            .font(.footnote.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(MagpieTheme.accent)
                }

                Button {
                    MagpieHaptics.light()
                    onDismiss()
                } label: {
                    Text(String(localized: "继续"))
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(MagpieTheme.accent)
                        )
                }
                .buttonStyle(MagpieInteractiveCardButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 16)
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - 手动回看关闭按钮

    private var closeButton: some View {
        Button {
            MagpieHaptics.light()
            onDismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(MagpieTheme.textSecondary)
                .frame(width: 32, height: 32)
                .magpieLiquidCapsule(interactive: true)
                .frame(width: DS.minTapTarget, height: DS.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "关闭"))
        .keyboardShortcut(.cancelAction)
        .padding(.top, 10)
        .padding(.trailing, 10)
    }
}

// MARK: - 单条特性行

private struct WhatsNewFeatureRow: View {
    let feature: WhatsNewFeature

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: feature.symbolName)
                .font(.system(size: 26, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(feature.accentColor.color)
                .frame(width: 32, alignment: .center)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(feature.title)
                    .font(.headline)
                    .foregroundStyle(MagpieTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(feature.summary)
                    .font(.subheadline)
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - App 图标（64×64，连续圆角 22.37%，0.5px 描边 + 柔和主色投影）

private struct WhatsNewAppIconView: View {
    private static let iconSize: CGFloat = 64
    private static let cornerRadius: CGFloat = 64 * 0.2237

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
    }

    var body: some View {
        Group {
            if let image = Self.primaryAppIcon() {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                ZStack {
                    Color.white
                    MagpieLogoView(size: 46, showText: false, isAnimated: false)
                }
            }
        }
        .frame(width: Self.iconSize, height: Self.iconSize)
        .clipShape(shape)
        .overlay(
            shape.stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
        .shadow(color: MagpieTheme.accent.opacity(0.22), radius: 14, x: 0, y: 6)
    }

    private static func primaryAppIcon() -> UIImage? {
        guard let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any],
              let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
              let files = primary["CFBundleIconFiles"] as? [String],
              let last = files.last else {
            return nil
        }
        return UIImage(named: last)
    }
}

#Preview("自动弹出") {
    if let release = WhatsNewCatalog.resolve(version: "0.2.7", platform: .mobile) {
        WhatsNewView(release: release, showsCloseButton: false, onDismiss: {})
    }
}

#Preview("手动回看") {
    if let release = WhatsNewCatalog.resolve(version: "0.2.7", platform: .mobile) {
        WhatsNewView(release: release, showsCloseButton: true, onDismiss: {})
    }
}
