import SwiftUI

/// Stores indices only. ArraySlice shares the caller's storage and preserves element IDs.
struct WindowedHistorySlice {
    let pageSize: Int
    private(set) var limit: Int
    init(pageSize: Int = 40) { self.pageSize = max(1, pageSize); limit = max(1, pageSize) }
    func visible<T>(_ rows: [T]) -> ArraySlice<T> { rows.suffix(limit) }
    mutating func earlier(count: Int) { limit = min(count, limit + pageSize) }
    mutating func latest() { limit = pageSize }
    /// 窗口是否已经翻过默认页（决定是否显示「跳至最新 / 收起」）。
    var isExpanded: Bool { limit > pageSize }
}

/// 历史窗口控制条：44pt 胶囊按钮 + 「最近 X / 共 Y」计数。
/// 「跳至最新」只触发滚动，不重置窗口——用户翻看旧记录时来回滚动不应丢掉已展开的上下文；
/// 需要回到默认窗口时使用单独的「收起」。
struct HistoryWindowControls: View {
    @Binding var window: WindowedHistorySlice
    let count: Int
    let jump: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(String(localized: "最近 \(min(window.limit, count)) / 共 \(count)"))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if count > window.limit {
                capsule(String(localized: "查看更早记录"), systemImage: "clock.arrow.circlepath") {
                    withAnimation(.snappy(duration: 0.28)) { window.earlier(count: count) }
                }
            }
            if window.isExpanded {
                capsule(String(localized: "跳至最新"), systemImage: "arrow.down.to.line") { jump() }
                capsule(String(localized: "收起"), systemImage: "arrow.up.to.line") {
                    withAnimation(.snappy(duration: 0.28)) { window.latest() }
                }
            }
        }
    }

    private func capsule(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(MagpieTheme.textPrimary)
                .padding(.horizontal, 14)
                .frame(minHeight: MagpieCardMetrics.minimumHit)
                .magpieLiquidCapsule(interactive: true)
        }
        .buttonStyle(.plain)
    }
}
