import ActivityKit
import Foundation
import SwiftUI

/// 灵动岛与锁屏实时活动的语义色板。
/// App 与 TaskIsland 扩展是两个 target，扩展里没有 MagpieTheme，
/// 所以在两边共用的 SharedTaskUI 里独立声明同一组系统语义色，语义与明暗表现保持一致。
public enum OmniIslandPalette {
    /// 主强调色：进行中的编排与默认 keyline
    public static let accent = Color(uiColor: .systemIndigo)
    /// 成功 / 完成态
    public static let green = Color(uiColor: .systemGreen)
    /// 需要留意：等待批准、提问、暂停
    public static let amber = Color(uiColor: .systemOrange)
    /// 失败 / 拦截 / 熔断
    public static let red = Color(uiColor: .systemRed)
    /// 活跃进行中
    public static let cyan = Color(uiColor: .systemTeal)
    /// 胶囊与卡片底色
    public static let card = Color(uiColor: .secondarySystemGroupedBackground)
    /// 次级文字
    public static let textSecondary = Color.secondary
}

struct DSHTaskAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let turn: Int
        let step: Int
        let phase: String
        let label: String
        let detail: String
        let terminal: Bool
        let updatedAt: Int64 // epoch milliseconds; matches the relay JSON
    }
    let desktopId: String
    let sessionId: String
    let turn: Int
    var link: URL? { URL(string: "dshmobile://task/\(desktopId)/\(sessionId)") }
}
