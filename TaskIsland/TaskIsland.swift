import ActivityKit
import SwiftUI
import WidgetKit

@main struct OmniTaskIslandBundle: WidgetBundle {
    var body: some Widget { DSHTaskIsland(); OmniLoopIsland() }
}

// MARK: - DSH 任务实时活动

struct DSHTaskIsland: Widget {
    static func icon(_ s: DSHTaskAttributes.ContentState) -> String {
        switch s.phase {
        case "completed": return "checkmark.circle.fill"
        case "question": return "questionmark.bubble.fill"
        case "approval": return "hand.raised.fill"
        case "retry": return "arrow.clockwise.circle"
        default: return s.terminal ? "exclamationmark.circle.fill" : "waveform.path.ecg"
        }
    }

    static func tint(_ s: DSHTaskAttributes.ContentState) -> Color {
        if s.phase == "completed" { return OmniIslandPalette.green }
        if s.terminal || ["approval", "question"].contains(s.phase) { return OmniIslandPalette.amber }
        return OmniIslandPalette.cyan
    }

    /// 步骤总数未知：完成态直接满格，其余按「已推进 / 已推进 + 1」渐进，
    /// 分母恒 ≥ 1、比例恒在 0…1，不会出现 NaN 或越界。
    static func progress(_ s: DSHTaskAttributes.ContentState) -> (value: Double, total: Double) {
        if s.phase == "completed" { return (1, 1) }
        let done = Double(max(s.step, 0))
        return (done, done + 1)
    }

    /// 轮步描述：轮次与步号始终保留，detail 为空时不留悬空分隔符。
    static func roundLine(_ s: DSHTaskAttributes.ContentState) -> String {
        let base = String(localized: "第 \(s.turn) 轮 · 第 \(s.step) 步")
        return s.detail.isEmpty ? base : base + " · " + s.detail
    }

    static func subtitle(_ s: DSHTaskAttributes.ContentState, isStale: Bool) -> String {
        if isStale { return String(localized: "等待电脑同步") }
        return s.detail.isEmpty ? String(localized: "第 \(s.turn) 轮 · 点按查看会话") : s.detail
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DSHTaskAttributes.self) { ctx in
            DSHTaskBanner(state: ctx.state, isStale: ctx.isStale).widgetURL(ctx.attributes.link)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("DSH", systemImage: Self.icon(ctx.state))
                        .foregroundStyle(Self.tint(ctx.state))
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("第 \(ctx.state.step) 步")
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                }
                DynamicIslandExpandedRegion(.bottom) { Self.bottomRegion(ctx) }
            } compactLeading: {
                Image(systemName: Self.icon(ctx.state)).foregroundStyle(Self.tint(ctx.state))
            } compactTrailing: {
                Text(ctx.isStale ? "…" : "\(ctx.state.step)")
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            } minimal: {
                Image(systemName: Self.icon(ctx.state)).foregroundStyle(Self.tint(ctx.state))
            }
            .widgetURL(ctx.attributes.link).keylineTint(Self.tint(ctx.state))
        }
    }

    private static func bottomRegion(_ ctx: ActivityViewContext<DSHTaskAttributes>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(ctx.state.label).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
            Text(Self.subtitle(ctx.state, isStale: ctx.isStale)).font(.caption).lineLimit(2)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DSHTaskBanner: View {
    let state: DSHTaskAttributes.ContentState
    let isStale: Bool

    private var tint: Color { DSHTaskIsland.tint(state) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            bar
        }
        .padding()
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: DSHTaskIsland.icon(state))
                .font(.title3)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.label).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                Text(DSHTaskIsland.roundLine(state)).font(.caption).lineLimit(2)
            }
            Spacer(minLength: 4)
            DSHTaskBadge(isStale: isStale)
        }
    }

    private var bar: some View {
        let range = DSHTaskIsland.progress(state)
        return ProgressView(value: range.value, total: range.total).tint(tint)
    }
}

/// 尾部语义胶囊：同步中用琥珀色提醒，普通态只做轻量来源标记。
private struct DSHTaskBadge: View {
    let isStale: Bool

    private var color: Color { isStale ? OmniIslandPalette.amber : OmniIslandPalette.textSecondary }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: isStale ? "exclamationmark.triangle.fill" : "desktopcomputer")
            Text(isStale ? String(localized: "待同步") : "DSH")
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(color)
        .lineLimit(1).minimumScaleFactor(0.75)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.16), in: Capsule())
    }
}

// MARK: - Omni Loop 编排实时活动

struct OmniLoopIsland: Widget {
    static func icon(_ s: OmniLoopAttributes.ContentState) -> String {
        switch s.phase {
        case "completed": return "checkmark.circle.fill"
        case "blocked", "failed", "error": return "exclamationmark.triangle.fill"
        case "budget-paused": return "pause.circle.fill"
        default: return "point.3.connected.trianglepath.dotted"
        }
    }

    static func tint(_ s: OmniLoopAttributes.ContentState) -> Color {
        switch s.phase {
        case "completed": return OmniIslandPalette.green
        case "blocked", "failed", "error": return OmniIslandPalette.red
        case "budget-paused": return OmniIslandPalette.amber
        default: return s.terminal ? OmniIslandPalette.amber : OmniIslandPalette.accent
        }
    }

    /// 总步数未知或为 0 时用恒为 1 的分母显示空条，绝不出现 NaN；
    /// 已知总步数时把完成数夹在 0…total，完成态与脏数据都不会越界。
    static func progress(_ s: OmniLoopAttributes.ContentState) -> (value: Double, total: Double) {
        let total = Double(max(s.totalSteps, 0))
        guard total > 0 else { return (0, 1) }
        return (min(Double(max(s.completedSteps, 0)), total), total)
    }

    static func steps(_ s: OmniLoopAttributes.ContentState) -> String {
        "\(s.completedSteps)/\(s.totalSteps)"
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OmniLoopAttributes.self) { context in
            OmniLoopBanner(attributes: context.attributes, state: context.state)
                .widgetURL(context.attributes.link)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Loop", systemImage: Self.icon(context.state))
                        .foregroundStyle(Self.tint(context.state))
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(Self.steps(context.state))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                }
                DynamicIslandExpandedRegion(.bottom) { Self.bottomRegion(context) }
            } compactLeading: {
                Image(systemName: Self.icon(context.state)).foregroundStyle(Self.tint(context.state))
            } compactTrailing: {
                Text(Self.steps(context.state))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            } minimal: {
                Image(systemName: Self.icon(context.state)).foregroundStyle(Self.tint(context.state))
            }
            .widgetURL(context.attributes.link).keylineTint(Self.tint(context.state))
        }
    }

    private static func bottomRegion(_ context: ActivityViewContext<OmniLoopAttributes>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(context.attributes.title).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
            Text(context.attributes.nodeLabel + " · " + context.state.detail).font(.caption).lineLimit(2)
            Text(context.state.activeModel)
                .font(.caption2)
                .foregroundStyle(OmniIslandPalette.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.75)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct OmniLoopBanner: View {
    let attributes: OmniLoopAttributes
    let state: OmniLoopAttributes.ContentState

    private var tint: Color { OmniLoopIsland.tint(state) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(attributes.title).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
            Text("\(state.completedSteps)/\(state.totalSteps) · \(state.activeModel) · \(attributes.nodeLabel)")
                .font(.caption).lineLimit(1).minimumScaleFactor(0.75)
            Text(state.detail).font(.caption).lineLimit(2)
            bar
        }
        .padding()
    }

    private var bar: some View {
        let range = OmniLoopIsland.progress(state)
        return ProgressView(value: range.value, total: range.total).tint(tint)
    }
}
