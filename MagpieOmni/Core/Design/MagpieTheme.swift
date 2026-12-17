import SwiftUI

enum DeviceAppearance {
    static let modeKey = "magpie.appearance.mode"
    static let accentKey = "magpie.appearance.accent"
    static let original = "indigo"

    static func scheme(_ mode: String) -> ColorScheme? {
        switch mode {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    static func hex(_ color: Color) -> String? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: nil) else { return nil }
        return [red, green, blue].map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
    }

    static func rgb(_ value: String) -> UInt32? {
        guard value.count == 6, value.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(value, radix: 16)
    }

    static func swatch(_ value: String, adjusted: Bool = true) -> Color {
        guard let rgb = rgb(value) else { return Color(uiColor: .systemIndigo) }
        let components = [16, 8, 0].map { CGFloat((rgb >> $0) & 255) / 255 }
        func variant(dark: Bool) -> UIColor {
            var channels = components
            if adjusted {
                for _ in 0..<32 {
                    let linear = channels.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
                    let luminance = linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
                    if dark ? luminance >= 0.29 : luminance <= 0.155 { break }
                    channels = channels.map { $0 * 0.94 + (dark ? 0.06 : 0) }
                }
            }
            return UIColor(red: channels[0], green: channels[1], blue: channels[2], alpha: 1)
        }
        let light = variant(dark: false), dark = variant(dark: true)
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}

@Observable final class DeviceAccent: @unchecked Sendable {
    static let shared = DeviceAccent()
    private let lock = NSLock()
    @ObservationIgnored private var resolved = DeviceAppearance.swatch(UserDefaults.standard.string(forKey: DeviceAppearance.accentKey) ?? DeviceAppearance.original)

    var color: Color {
        access(keyPath: \.color)
        return lock.withLock { resolved }
    }

    @MainActor func apply(_ value: String) {
        let next = DeviceAppearance.swatch(value)
        withMutation(keyPath: \.color) { lock.withLock { resolved = next } }
    }
}

enum MagpieTone {
    private static func adaptive(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1, darkAlpha: CGFloat? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let rgb = isDark ? dark : light
            return UIColor(
                red: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: isDark ? (darkAlpha ?? alpha) : alpha
            )
        })
    }

    static let bg = adaptive(0xF7F7F5, 0x111110)
    static let stage = adaptive(0xEEEEEA, 0x161615)
    static let subtle = adaptive(0xF2F2EF, 0x161615)
    static let surface = adaptive(0xFFFFFF, 0x191918)
    static let popover = adaptive(0xFFFFFF, 0x1E1E1C)
    static let border = adaptive(0xE6E6E1, 0x252522)
    static let borderStrong = adaptive(0xD2D1CB, 0x3D3C37)
    static let ink = adaptive(0x1A1A17, 0xF0F0EC)
    static let inkSecondary = adaptive(0x383733, 0xD2D0C9)
    static let inkMuted = adaptive(0x504F4A, 0xA6A49C)
    static let inkFaint = adaptive(0x706F6C, 0x7D7B73)
    static let primary = ink
    static let onPrimary = adaptive(0xFDFDFC, 0x111110)
    static let glassFloatingFill = adaptive(0xFFFFFF, 0x1C1C1A, alpha: 0.88)
    static let glassRim = adaptive(0x1A1A17, 0xF0F0EC, alpha: 0.10, darkAlpha: 0.14)
    static let specularTop = adaptive(0xFFFFFF, 0xFFFFFF, alpha: 0.85, darkAlpha: 0.11)
    static let scrim = adaptive(0x1A1A17, 0x000000, alpha: 0.28, darkAlpha: 0.52)
    static let warning = adaptive(0xB45309, 0xF59E0B)
    static let danger = adaptive(0xCC3A1D, 0xEF5A42)
    static let dangerBorder = adaptive(0xCC3A1D, 0xEF5A42, alpha: 0.28, darkAlpha: 0.34)
    static let success = adaptive(0x1F7A4C, 0x34D399)

    static func concentricRadius(outer: CGFloat, padding: CGFloat) -> CGFloat {
        max(outer - padding, 2)
    }
}

/// magpie 官方 iOS 原生视觉规范与主题色板。
/// 全面遵循 iOS 26 / iOS 27 Apple Human Interface Guidelines 规范，
/// 采用原生语义色彩、系统分组层次与 Liquid Glass 质感，保证 120Hz 零掉帧流畅性。
enum MagpieTheme {
    // MARK: - 背景与卡片（Apple 系统分组层次）
    /// 系统分组背景：浅色 SystemGroupedBackground，深色 SecondarySystemBackground
    static let background = Color(uiColor: .systemGroupedBackground)

    /// 系统卡片背景：浅色 SecondarySystemGroupedBackground（纯白），深色 SecondarySystemGroupedBackground（深灰）
    static let card = Color(uiColor: .secondarySystemGroupedBackground)

    /// 嵌套卡片 / 展开面板：TertiarySystemGroupedBackground
    static let cardSecondary = Color(uiColor: .tertiarySystemGroupedBackground)

    /// 胶囊 / 搜索框底色：TertiarySystemFill
    static let pill = Color(uiColor: .tertiarySystemFill)

    /// 边框分隔线：Separator 微透明
    static let border = Color(uiColor: .separator).opacity(0.45)

    /// 次级细微边框线
    static let borderSubtle = Color(uiColor: .separator).opacity(0.28)

    // MARK: - 文字（系统语义层级）
    /// 主文字：Label / Primary
    static let textPrimary = Color.primary

    /// 次级文字：SecondaryLabel / Secondary
    static let textSecondary = Color.secondary

    /// 提示/弱化文字：TertiaryLabel
    static let textMuted = Color(uiColor: .tertiaryLabel)

    // MARK: - 强调色与状态色（Apple 原生动态系统色彩）
    static var accent: Color { DeviceAccent.shared.color }

    /// 强调色淡雅底色
    static var accentSoft: Color { accent.opacity(0.12) }

    /// 成功 / 活跃状态：SystemGreen
    static let green = Color(uiColor: .systemGreen)
    static let greenSoft = Color(uiColor: .systemGreen).opacity(0.12)

    /// 警告 / 漂移状态：SystemOrange（`drift` 的唯一事实源）
    static let amber = Color(uiColor: .systemOrange)
    static let amberSoft = Color(uiColor: .systemOrange).opacity(0.12)

    /// 兼容别名：旧代码里的 `drift` / `driftSoft` 与 `amber` / `amberSoft` 是同一个语义色，
    /// 保留仅为不破坏既有调用点，新代码请统一使用 `amber`。
    static var drift: Color { amber }
    static var driftSoft: Color { amberSoft }

    /// 危险 / 离线：SystemRed
    static let red = Color(uiColor: .systemRed)
    static let redSoft = Color(uiColor: .systemRed).opacity(0.12)

    /// 紫色 (Token 输出 / Rotate 策略)：SystemPurple
    static let purple = Color(uiColor: .systemPurple)
    /// 青色 (Token 缓存 / Smart 策略)：SystemTeal
    static let cyan = Color(uiColor: .systemTeal)
    /// 粉色 (Pace 策略)：SystemPink
    static let pink = Color(uiColor: .systemPink)
}

// MARK: - 统一字体
/// 字号与字形的单一事实源：圆角标题、等宽标识符与正文都从这里取，避免各页面各自硬编码。
enum MagpieFont {
    /// 圆角字形（标题、数字、胶囊）
    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    /// 等宽字形（SHA、路径、标识符）
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static let pageTitle = rounded(20, .bold)
    static let sectionLabel = Font.system(size: 11, weight: .semibold)
    static let chip = rounded(11, .semibold)
    static let badgeIcon = Font.system(size: 9, weight: .bold)
    static let button = Font.system(size: 14, weight: .semibold)
    static let metric = rounded(24, .bold)
}

// MARK: - 统一动效
/// 所有按压 / 切换动画的单一事实源；开启「减弱动态效果」时返回 nil，状态变化立即生效且不做缩放。
enum MagpieMotion {
    /// 按压回弹
    static func press(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)
    }

    /// 分段 / 筛选切换
    static func snappy(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .snappy(duration: 0.28)
    }

    /// 内容出现 / 消失
    static func settle(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.88)
    }
}

// MARK: - 统一版式度量
/// 所有卡片、胶囊与触控热区的单一事实源，避免各页面各自硬编码尺寸。
enum MagpieCardMetrics {
    /// 标准卡片圆角与内边距
    static let cornerRadius: CGFloat = 20
    static let padding: CGFloat = 16
    /// Apple HIG 最小触控热区
    static let minimumHit: CGFloat = 44
    /// 可读内容列宽（iPad 横屏上限）
    static let readableWidth: CGFloat = 720
    /// DSH 用户气泡上限：720pt 列宽的 82%，替代会溢出的 containerRelativeFrame。
    static let bubbleMaxWidth: CGFloat = 590
    static let inlineSpacing: CGFloat = 12
}

// MARK: - 分级问题横幅
/// 错误 / 警告 / 提示三级语义横幅：统一图标、语义色、可选重试与关闭。
enum MagpieProblemKind {
    case error, warning, info

    var color: Color {
        switch self {
        case .error: MagpieTone.danger
        case .warning: MagpieTone.warning
        case .info: MagpieTone.inkSecondary
        }
    }

    var icon: String {
        switch self {
        case .error: "exclamationmark.triangle"
        case .warning: "exclamationmark.circle"
        case .info: "info.circle"
        }
    }

    var title: String {
        switch self {
        case .error: String(localized: "出错了")
        case .warning: String(localized: "需要注意")
        case .info: String(localized: "提示")
        }
    }
}

struct MagpieProblemBanner: View {
    let kind: MagpieProblemKind
    let message: String
    var retry: (() -> Void)?
    var dismiss: (() -> Void)?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: kind.icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(kind.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(kind == .error ? MagpieTone.danger : MagpieTone.ink)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(MagpieTone.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let retry {
                Button(action: retry) {
                    Text("重试")
                        .font(.footnote.weight(.semibold))
                        .frame(minWidth: MagpieCardMetrics.minimumHit, minHeight: MagpieCardMetrics.minimumHit)
                        .contentShape(Rectangle())
                }
            }
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: MagpieCardMetrics.minimumHit, height: MagpieCardMetrics.minimumHit)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(String(localized: "关闭"))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(MagpieTone.inkSecondary)
        .padding(12)
        .background(MagpieTone.subtle, in: shape)
        .overlay(shape.strokeBorder(kind == .error ? MagpieTone.dangerBorder : MagpieTone.borderStrong, lineWidth: 0.75))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 统一语义胶囊
struct MagpieChip: View {
    let text: String
    var icon: String? = nil
    var color: Color = MagpieTheme.accent
    var selected = false

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.caption2.weight(.medium))
            }
            Text(text).font(.caption2.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(selected ? color : MagpieTone.inkSecondary)
        .background(selected ? color.opacity(0.11) : MagpieTone.subtle, in: Capsule())
        .overlay(Capsule().strokeBorder(selected ? color.opacity(0.32) : MagpieTone.border, lineWidth: 0.75))
    }
}

// MARK: - View 扩展辅助
extension View {
    /// 现代玻璃卡片：iOS 26/27 原生 Liquid Glass；旧系统回退材质。
    func magpieCard(padding: CGFloat = 16, cornerRadius: CGFloat = 20) -> some View {
        self
            .padding(padding)
            .magpieLiquidSurface(cornerRadius: cornerRadius)
    }

    /// 原版小芯片（Chip）胶囊背景（iOS 26/27 触觉与微质感）。
    func magpieChip(isSelected: Bool = false) -> some View {
        self
            .font(.subheadline.weight(isSelected ? .semibold : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? MagpieTheme.accent.opacity(0.18) : MagpieTheme.pill)
            .foregroundStyle(isSelected ? MagpieTheme.accent : MagpieTheme.textPrimary)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(isSelected ? MagpieTheme.accent.opacity(0.4) : MagpieTheme.borderSubtle, lineWidth: 0.8)
            )
    }

    /// 让 List 透出背景（毛玻璃观感 + 性能）。
    func magpieListStyle() -> some View {
        self
            .scrollContentBackground(.hidden)
            .listStyle(.insetGrouped)
    }
}

// MARK: - 触觉反馈安全封装
@MainActor
enum MagpieHaptics {
    static func light() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    static func selection() {
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }

    static func medium() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }

    static func success() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    static func error() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        #endif
    }

    static func warning() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
    }
}

// MARK: - 呼吸光点指示器 (固定 14×14 布局边界，仅光环参与动画)
struct MagpiePulseDot: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false

    var body: some View {
        ZStack {
            // 中心固定实心小圆
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)

            // 呼吸扩散光环：固定 frame，只通过 scaleEffect（GPU 渲染层变换，完全不触发布局重排）
            if !reduceMotion {
                Circle()
                    .stroke(color.opacity(0.55), lineWidth: 1.2)
                    .frame(width: 7, height: 7)
                    .scaleEffect(isPulsing ? 2.1 : 1.0)
                    .opacity(isPulsing ? 0 : 0.85)
                    .animation(
                        isPulsing ? .easeOut(duration: 1.4).repeatForever(autoreverses: false) : nil,
                        value: isPulsing
                    )
            }
        }
        .frame(width: 14, height: 14)
        .task(id: reduceMotion) {
            guard !reduceMotion,
                  ProcessInfo.processInfo.environment["MAGPIE_DISABLE_PULSE"] != "1"
            else {
                isPulsing = false
                return
            }
            await Task.yield()
            guard !Task.isCancelled else { return }
            isPulsing = true
        }
        .onDisappear {
            isPulsing = false
        }
    }
}

// MARK: - Color Hex 支持
/// 解析 `#RGB` / `#RRGGBB` / `#AARRGGBB` 十六进制色值。
/// 非法输入（非十六进制字符或长度不是 3/6/8）回退到 `MagpieTheme.pill`，
/// 并在 DEBUG 下触发断言，便于开发期立刻发现写错的色值，而不是渲染成意外的纯色。
enum MagpieHex {
    static func components(_ raw: String) -> (r: Double, g: Double, b: Double, a: Double)? {
        let digits = raw.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard [3, 6, 8].contains(digits.count), digits.allSatisfy(\.isHexDigit) else { return nil }
        var value: UInt64 = 0
        guard Scanner(string: digits).scanHexInt64(&value) else { return nil }
        let a, r, g, b: UInt64
        switch digits.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (value >> 8) * 17, (value >> 4 & 0xF) * 17, (value & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, value >> 16, value >> 8 & 0xFF, value & 0xFF)
        default: // ARGB (32-bit)
            (a, r, g, b) = (value >> 24, value >> 16 & 0xFF, value >> 8 & 0xFF, value & 0xFF)
        }
        return (Double(r) / 255, Double(g) / 255, Double(b) / 255, Double(a) / 255)
    }
}

extension Color {
    init(hex: String) {
        guard let parts = MagpieHex.components(hex) else {
            #if DEBUG
            assertionFailure("非法十六进制色值：\(hex)")
            #endif
            self = MagpieTheme.pill
            return
        }
        self.init(.sRGB, red: parts.r, green: parts.g, blue: parts.b, opacity: parts.a)
    }

    /// 固定品牌色值（如 Tailwind 调色板）的深浅色适配版本：
    /// 浅色下整体压暗以保证白底对比度，深色下整体提亮以保证黑底可读性，色相保持不变。
    static func magpieBrand(_ hex: String) -> Color {
        guard let parts = MagpieHex.components(hex) else {
            #if DEBUG
            assertionFailure("非法十六进制色值：\(hex)")
            #endif
            return MagpieTheme.pill
        }
        return Color(uiColor: UIColor { traits in
            let gain = traits.userInterfaceStyle == .dark ? 1.16 : 0.86
            return UIColor(
                red: min(parts.r * gain, 1),
                green: min(parts.g * gain, 1),
                blue: min(parts.b * gain, 1),
                alpha: parts.a
            )
        })
    }
}
