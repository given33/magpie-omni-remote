import SwiftUI

/// 与 MagpieTheme 相同的动态系统色；共享层不依赖 App、UIKit 单例或 RN。
/// 可注入颜色，但不改变原版羽毛、白腹、能量球和飞行曲线的绘制。
struct MagpieAnimationPalette {
    var feather: Color = .primary
    var card: Color = Color(uiColor: .secondarySystemGroupedBackground)
    var border: Color = Color(uiColor: .separator).opacity(0.45)

    static var standard: Self { Self() }
}

enum MagpieRouteMath {
    /// ActivityKit 解码值与动画入参统一保护；NaN/Infinity 不进入 Canvas。
    static func unit(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }
}

/// 原 RoutingStagePalette 的品牌色表与 hash 选择；App/实况活动共用，明暗增益不变。
enum MagpieRouteBrand {
    private static let palette = [
        "d97757", "bd8638", "a59234", "849e4a", "5aa66c", "25a98f",
        "00a6b0", "2e9fc9", "5e95d7", "858ad7", "a47fca", "bb77b1"
    ]
    private static let known: [String: Int] = [
        "claude": 0, "codex": 9, "gemini": 7, "copilot": 10, "cursor": 5,
        "opencode": 2, "crush": 11, "goose": 3, "pi": 4, "omp": 11,
        "omo": 10, "dsh": 6, "commandcode": 1, "mimocode": 8, "deveco": 7
    ]

    static func hex(for id: String) -> String {
        let key = id.lowercased()
        var hash: UInt32 = 0
        for scalar in key.unicodeScalars { hash = hash &* 31 &+ scalar.value }
        return palette[(known[key] ?? Int(hash % UInt32(palette.count))) % palette.count]
    }

    static func color(for id: String) -> Color { color(hex: hex(for: id)) }

    static func color(hex: String?, fallback: Color = Color(uiColor: .systemIndigo)) -> Color {
        guard let hex else { return fallback }
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return fallback }
        let r = Double(value >> 16) / 255, g = Double(value >> 8 & 255) / 255, b = Double(value & 255) / 255
        return Color(uiColor: UIColor { traits in
            let gain = traits.userInterfaceStyle == .dark ? 1.16 : 0.86
            return UIColor(red: min(r * gain, 1), green: min(g * gain, 1), blue: min(b * gain, 1), alpha: 1)
        })
    }
}
