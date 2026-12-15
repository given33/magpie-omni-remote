import SwiftUI

// MARK: - iOS 26/27 Liquid Glass 设计系统
// 使用系统原生 Glass API（iOS 26.0+），保证极致性能与物理级折射反射。
// 低于 iOS 26 时回退到 ultraThinMaterial，保证系统向下兼容。

/// 一组相邻玻璃元素共享同一容器：系统会把它们融合成连续液面。
/// 专用于工具栏、底部栏、胶囊按钮组这类连续小控件；列表卡片保持各自边界。
struct MagpieGlassGroup<Content: View>: View {
    var spacing: CGFloat?
    var merges: Bool
    var content: Content

    init(spacing: CGFloat? = nil, merges: Bool = false, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.merges = merges
        self.content = content()
    }

    var body: some View {
        if #available(iOS 26.0, *), merges {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

extension View {
    /// 原生 Liquid Glass 卡片（iOS 26+），带玻璃高光与可选品牌着色。
    func magpieLiquidCard(
        padding: CGFloat = 16,
        cornerRadius: CGFloat = 20,
        tint: Color? = nil
    ) -> some View {
        self
            .padding(padding)
            .magpieLiquidSurface(cornerRadius: cornerRadius, tint: tint)
    }

    /// 只加玻璃表面，不改内边距。
    func magpieLiquidSurface(
        cornerRadius: CGFloat = 20,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(MagpieLiquidSurfaceModifier(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }

    /// 原生玻璃胶囊按钮外观：按下时系统玻璃会做亮度/形变反馈。
    func magpieLiquidButton(tint: Color? = nil, cornerRadius: CGFloat = 999) -> some View {
        modifier(MagpieLiquidSurfaceModifier(cornerRadius: cornerRadius, tint: tint, interactive: true))
    }

    /// 原生玻璃胶囊外观（用于标签、小按钮、气泡芯片）。
    func magpieLiquidCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(MagpieLiquidCapsuleModifier(tint: tint, interactive: interactive))
    }
}

private struct MagpieLiquidSurfaceModifier: ViewModifier {
    var cornerRadius: CGFloat
    var tint: Color?
    var interactive: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), interactive {
            // 交互式浮动表面（如浮动栏、凸起胶囊按钮）：纯原生 Liquid Glass。
            // 不再垫一层实色卡片底——那会让玻璃失去折射并把材质压成不透明色块。
            content
                .glassEffect(glass, in: shape)
                .overlay(
                    shape.stroke(MagpieTheme.borderSubtle, lineWidth: 0.6)
                )
        } else if interactive {
            // iOS 17–25 交互回退：真实材质 + 语义着色，主按钮不再退回纯色卡片。
            if let tint {
                content
                    .background(.regularMaterial, in: shape)
                    .background(shape.fill(tint.opacity(0.16)))
                    .overlay(shape.stroke(tint.opacity(0.40), lineWidth: 0.6))
            } else {
                content
                    .background(.regularMaterial, in: shape)
                    .overlay(shape.stroke(MagpieTheme.borderSubtle, lineWidth: 0.6))
            }
        } else {
            content
                .background {
                    shape.fill(MagpieTone.surface)
                    if let tint { shape.fill(tint.opacity(0.05)) }
                }
                .overlay(shape.strokeBorder(tint?.opacity(0.28) ?? MagpieTone.border, lineWidth: 0.65))
                .overlay {
                    if colorScheme == .dark {
                        shape.strokeBorder(LinearGradient(colors: [MagpieTone.specularTop, .clear],
                            startPoint: .top, endPoint: .center), lineWidth: 0.5)
                    }
                }
        }
    }

    @available(iOS 26.0, *)
    private var glass: Glass {
        var value = Glass.regular
        if let tint {
            value = value.tint(tint)
        }
        if interactive {
            value = value.interactive()
        }
        return value
    }
}

private struct MagpieLiquidCapsuleModifier: ViewModifier {
    var tint: Color?
    var interactive: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), interactive {
            // 原生交互玻璃胶囊：同样不垫实色底，保持材质通透与高光。
            content
                .glassEffect(glass, in: .capsule)
                .overlay(
                    Capsule().stroke(MagpieTheme.borderSubtle, lineWidth: 0.6)
                )
        } else if interactive {
            if let tint {
                content
                    .background(.regularMaterial, in: Capsule())
                    .background(Capsule().fill(tint.opacity(0.16)))
                    .overlay(Capsule().stroke(tint.opacity(0.40), lineWidth: 0.6))
            } else {
                content
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().stroke(MagpieTheme.borderSubtle, lineWidth: 0.6))
            }
        } else {
            // 选中分段、筛选胶囊、失败徽章等语义胶囊必须保留 tint，否则在 iOS 17–25 上语义色完全丢失。
            if let tint {
                content
                    .background(Capsule().fill(MagpieTheme.pill))
                    .background(Capsule().fill(tint.opacity(0.14)))
                    .overlay(Capsule().stroke(tint.opacity(0.40), lineWidth: 0.6))
            } else {
                content
                    .background(Capsule().fill(MagpieTheme.pill))
                    .overlay(
                        Capsule().stroke(MagpieTheme.borderSubtle, lineWidth: 0.6)
                    )
            }
        }
    }

    @available(iOS 26.0, *)
    private var glass: Glass {
        var value = Glass.regular
        if let tint { value = value.tint(tint) }
        if interactive { value = value.interactive() }
        return value
    }
}

/// 交互式卡片按钮样式：原生回弹缩放；开启「减弱动态效果」时只保留透明度反馈。
struct MagpieInteractiveCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MagpieInteractiveCardButton(configuration: configuration)
    }

    private struct MagpieInteractiveCardButton: View {
        let configuration: Configuration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.982 : 1.0)
                .opacity(configuration.isPressed ? 0.92 : 1.0)
                .animation(MagpieMotion.press(reduceMotion: reduceMotion), value: configuration.isPressed)
        }
    }
}

/// 内容插入/移除的标准过渡（原点缩放 + 淡入，避免位移动画偏移）。
extension AnyTransition {
    static var magpieContent: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.985, anchor: .center)),
            removal: .opacity
        )
    }
}

extension View {
    @ViewBuilder
    func magpieZoomSource<ID: Hashable>(id: ID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) { matchedTransitionSource(id: id, in: namespace) }
        else { self }
    }

    @ViewBuilder
    func magpieZoomDestination<ID: Hashable>(id: ID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) { navigationTransition(.zoom(sourceID: id, in: namespace)) }
        else { self }
    }
}
