import SwiftUI

// MARK: - 嵌入导航
/// 让同一个页面既能作为 Tab 根（自带 NavigationStack），
/// 也能被「更多」的导航栈推入（复用外层栈，避免嵌套导航栏）。
private struct MagpieEmbeddedNavigationKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var magpieEmbeddedNavigation: Bool {
        get { self[MagpieEmbeddedNavigationKey.self] }
        set { self[MagpieEmbeddedNavigationKey.self] = newValue }
    }
}

struct MagpieNavigationContainer<Content: View>: View {
    @Environment(\.magpieEmbeddedNavigation) private var embedded
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        if embedded {
            content()
        } else {
            NavigationStack {
                content()
            }
        }
    }
}

// MARK: - 原生系统页面背景（纯净 Apple 设计风格）
/// 遵循 iOS 26 / iOS 27 原生规范，采用系统 Grouped 语义底色，
/// 提供零 GPU 滤镜重绘开销与 120Hz 极致流畅度。
struct MagpieAuroraBackground: View {
    var body: some View {
        MagpieTheme.background
            .ignoresSafeArea()
    }

    /// 统一纯色背景
    static func safeBackground() -> some View {
        MagpieTheme.background
    }
}

// MARK: - 页面背景
extension View {
    /// 纯净 Apple 系统页面底色，保证背景无色偏且性能极致。
    func magpiePageBackground() -> some View {
        background(MagpieAuroraBackground())
    }

    func magpieToneFloatingDialog(cornerRadius: CGFloat = 24) -> some View {
        modifier(MagpieToneFloatingDialog(cornerRadius: cornerRadius))
    }
}

private struct MagpieToneFloatingDialog: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let dark = colorScheme == .dark
        content
            .background {
                Group {
                    if reduceTransparency {
                        shape.fill(MagpieTone.popover)
                    } else {
                        shape.fill(.ultraThinMaterial)
                            .overlay(shape.fill(MagpieTone.glassFloatingFill))
                    }
                }
                .shadow(color: .black.opacity(dark ? 0.36 : 0.12), radius: 24, y: 12)
                .shadow(color: .black.opacity(dark ? 0.26 : 0.07), radius: 4, y: 2)
            }
            .overlay(shape.stroke(MagpieTone.glassRim, lineWidth: 0.85).allowsHitTesting(false))
            .overlay(shape.strokeBorder(
                LinearGradient(colors: [MagpieTone.specularTop, .clear], startPoint: .top, endPoint: .center),
                lineWidth: 1
            ).allowsHitTesting(false))
    }
}

// MARK: - 标题区
/// 统一的页面头：精美 Apple 规范图标徽章 + 标题 + 一句说明。
struct MagpiePageHeader: View {
    let title: String
    var subtitle: String? = nil
    var icon: String
    var tint: Color = MagpieTheme.accent

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(MagpieTone.subtle, in: shape)
                .overlay(shape.strokeBorder(MagpieTone.border, lineWidth: 0.75))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .tracking(-0.25)
                    .foregroundStyle(MagpieTone.ink)

                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(MagpieTone.inkMuted)
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 分组标题
struct MagpieSectionLabel: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.uppercased())
                .font(MagpieFont.sectionLabel)
                .tracking(0.6)
                .foregroundStyle(MagpieTheme.textMuted)

            if let detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textMuted.opacity(0.85))
            }

            Spacer()
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - 渐变数值
/// 大号数字使用圆角等宽字形与渐变填充，作为仪表盘的视觉焦点。
struct MagpieGradientNumber: View {
    let text: String
    var tint: Color = MagpieTheme.accent
    var size: CGFloat = 24

    var body: some View {
        Text(text)
            .font(MagpieFont.rounded(size, .bold))
            .monospacedDigit()
            .contentTransition(.numericText())
            .animation(.snappy(duration: 0.35), value: text)
            .foregroundStyle(tint.gradient)
            .minimumScaleFactor(0.6)
            .lineLimit(1)
    }
}

// MARK: - 状态胶囊
struct MagpieStatusChip: View {
    let text: String
    var color: Color
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 5.5, height: 5.5)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.caption2.weight(.medium))
                .foregroundStyle(MagpieTone.inkSecondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(MagpieTone.subtle, in: Capsule())
        .overlay(Capsule().strokeBorder(MagpieTone.border, lineWidth: 0.75))
    }
}

enum MagpieToneButtonVariant: Equatable {
    case primary, secondary, ghost, destructive
}

struct MagpieToneButtonStyle: ButtonStyle {
    let variant: MagpieToneButtonVariant

    func makeBody(configuration: Configuration) -> some View {
        MagpieToneButton(configuration: configuration, variant: variant)
    }
}

struct MagpiePrimaryButtonStyle: ButtonStyle {
    var tint: Color = MagpieTone.primary

    func makeBody(configuration: Configuration) -> some View {
        MagpieToneButton(configuration: configuration, variant: .primary, tint: tint)
    }
}

private struct MagpieToneButton: View {
    let configuration: ButtonStyleConfiguration
    let variant: MagpieToneButtonVariant
    var tint: Color = MagpieTone.primary
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fill: Color {
        switch variant {
        case .primary: tint
        case .secondary: MagpieTone.surface
        case .ghost: configuration.isPressed ? MagpieTone.subtle : .clear
        case .destructive: MagpieTone.danger
        }
    }

    private var foreground: Color {
        switch variant {
        case .primary: tint == MagpieTone.primary ? MagpieTone.onPrimary : .white
        case .secondary: MagpieTone.ink
        case .ghost: MagpieTone.inkMuted
        case .destructive: .white
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        configuration.label
            .font(.subheadline.weight(variant == .ghost ? .medium : .semibold))
            .foregroundStyle(foreground)
            .tint(foreground)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(minHeight: MagpieCardMetrics.minimumHit)
            .background {
                shape.fill(fill)
                    .shadow(color: .black.opacity(variant == .secondary ? 0.05 : 0), radius: 2, y: 1)
            }
            .overlay {
                if variant == .secondary {
                    shape.strokeBorder(MagpieTone.borderStrong, lineWidth: 0.85)
                } else if variant == .primary || variant == .destructive {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.24), .clear],
                        startPoint: .top, endPoint: .center), lineWidth: 0.5)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.88 : 1) : 0.46)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.982 : 1)
            .animation(MagpieMotion.press(reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

// MARK: - 卡片按压反馈（统一锚点，避免偏移）
struct MagpiePressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MagpiePressable(configuration: configuration)
    }

    private struct MagpiePressable: View {
        let configuration: Configuration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1, anchor: .center)
                .opacity(configuration.isPressed ? 0.93 : 1)
                .animation(MagpieMotion.press(reduceMotion: reduceMotion), value: configuration.isPressed)
        }
    }
}
