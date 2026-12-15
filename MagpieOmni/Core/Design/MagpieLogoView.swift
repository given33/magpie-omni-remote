import SwiftUI

// MagpieLogoView、MagpieBirdClipShape 与热态时间线的原版定义已迁至
// SharedTaskUI/MagpieLogoAnimation.swift；App 与 TaskIsland 编译同一份动画源码。
extension MagpieAnimationPalette {
    /// App 显式注入现有主题；扩展默认色板使用完全相同的系统语义色。
    static var magpieTheme: Self {
        Self(feather: MagpieTheme.textPrimary, card: MagpieTheme.card, border: MagpieTheme.border)
    }
}
