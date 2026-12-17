import ActivityKit
import SwiftUI
import WidgetKit

@main struct OmniTaskIslandBundle: WidgetBundle {
    var body: some Widget { DSHTaskIsland(); MagpieSessionTaskIsland(); MagpieRouteTaskIsland() }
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

// MARK: - T3 sessions and gateway routes

private struct ActivitySummary {
    let source, title, detail, caption, symbol: String
    let tint: Color
    let start: Date
    let end: Date?
    let completed, total: Int
    let stale: Bool

    init(_ state: MagpieSessionTaskAttributes.ContentState, stale: Bool) {
        self.stale = (stale || state.syncLost == true) && !state.phase.isTerminal
        source = "T3 Code"
        title = state.title
        detail = state.detail
        caption = state.model
        start = state.startedAt
        end = state.endedAt
        completed = state.completed
        total = state.total
        switch state.phase {
        case .running: (symbol, tint) = ("waveform", .teal)
        case .waiting: (symbol, tint) = ("hand.raised.fill", .orange)
        case .cancelled: (symbol, tint) = ("stop.circle.fill", .orange)
        case .completed: (symbol, tint) = ("checkmark.circle.fill", .green)
        case .failed: (symbol, tint) = ("exclamationmark.circle.fill", .red)
        }
    }

    init(_ state: MagpieRouteTaskAttributes.ContentState, stale: Bool) {
        self.stale = stale && !state.phase.isTerminal
        source = "Magpie"
        title = state.taskTitle
        detail = state.stepDetail
        caption = [state.agentName, state.modelName.split(separator: "/").last.map(String.init) ?? "",
                   state.chosenAccount].filter { !$0.isEmpty && $0 != "—" }.joined(separator: "  →  ")
        start = state.startedAt
        end = state.endedAt
        completed = state.progressCompleted
        total = state.progressTotal
        switch state.phase {
        case .running: (symbol, tint) = ("point.3.connected.trianglepath.dotted", .indigo)
        case .failover: (symbol, tint) = ("arrow.triangle.2.circlepath", .orange)
        case .completed: (symbol, tint) = ("checkmark.circle.fill", .green)
        case .failed: (symbol, tint) = ("exclamationmark.circle.fill", .red)
        }
    }

    var color: Color { stale ? .orange : tint }
    var icon: String { stale ? "clock.badge.exclamationmark" : symbol }
    var count: String { "\(completed)/\(total)" }
    var status: String {
        guard stale else { return detail }
        return source == "T3 Code" ? String(localized: "上次：\(detail)") : String(localized: "等待同步")
    }
}

private struct ActivityClock: View {
    let summary: ActivitySummary
    var body: some View {
        Group {
            if let end = summary.end {
                Text(Duration.seconds(max(0, end.timeIntervalSince(summary.start))).formatted(.time(pattern: .minuteSecond)))
            } else if summary.stale {
                Text("待同步")
            } else {
                Text(timerInterval: min(summary.start, Date())...Date.distantFuture, countsDown: false)
            }
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
        .multilineTextAlignment(.trailing).frame(width: 68, alignment: .trailing)
    }
}

private struct ActivityGlyph: View {
    let summary: ActivitySummary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Image(systemName: summary.icon).foregroundStyle(summary.color)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.pulse, options: .nonRepeating, isActive: !reduceMotion && !summary.stale && summary.end == nil)
            .accessibilityLabel(summary.status)
    }
}

private struct ActivityBody: View {
    let summary: ActivitySummary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(summary.title).font(.subheadline.weight(.semibold)).privacySensitive()
            HStack(spacing: 8) {
                Text(summary.status).contentTransition(.numericText()).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if summary.total > 0 {
                    Text(summary.count).monospacedDigit().bold().foregroundStyle(summary.color)
                        .contentTransition(.numericText()).layoutPriority(1)
                }
            }.font(.caption)
            if summary.total > 0 {
                ProgressView(value: Double(summary.completed), total: Double(summary.total))
                    .tint(summary.color).accessibilityLabel(summary.source).accessibilityValue(summary.count)
            }
            if !summary.caption.isEmpty {
                Text(summary.caption).font(.caption2).foregroundStyle(.secondary).privacySensitive()
            }
        }
        .lineLimit(1).minimumScaleFactor(0.82).dynamicTypeSize(...DynamicTypeSize.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: summary.completed)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: summary.status)
    }
}

private struct ActivityBanner: View {
    let summary: ActivitySummary
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ActivityGlyph(summary: summary)
                Text(summary.source).fontWeight(.semibold)
                Spacer()
                ActivityClock(summary: summary)
            }.font(.caption).dynamicTypeSize(...DynamicTypeSize.large)
            ActivityBody(summary: summary)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
    }
}

private func activityIsland(_ summary: ActivitySummary) -> DynamicIsland {
    DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
            HStack(spacing: 5) {
                ActivityGlyph(summary: summary)
                Text(summary.source).font(.caption.bold()).lineLimit(1)
            }.padding(.leading, 6)
        }
        DynamicIslandExpandedRegion(.trailing) {
            ActivityClock(summary: summary).font(.caption).padding(.trailing, 6)
        }
        DynamicIslandExpandedRegion(.bottom) {
            ActivityBody(summary: summary).padding(.horizontal, 7).padding(.vertical, 4)
        }
    } compactLeading: {
        ActivityGlyph(summary: summary)
    } compactTrailing: {
        if summary.stale {
            Text(summary.total > 0 ? summary.count : "…").font(.caption2.monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
        } else if summary.total > 0 || summary.end != nil {
            Text(summary.total > 0 ? summary.count : summary.status).font(.caption2.monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
        } else {
            Text(timerInterval: min(summary.start, Date())...Date.distantFuture, countsDown: false)
                .font(.caption2.monospacedDigit()).multilineTextAlignment(.trailing)
                .frame(width: 48).minimumScaleFactor(0.68).lineLimit(1)
        }
    } minimal: {
        ActivityGlyph(summary: summary)
    }.keylineTint(summary.color)
}

struct MagpieSessionTaskIsland: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MagpieSessionTaskAttributes.self) { context in
            ActivityBanner(summary: ActivitySummary(context.state, stale: context.isStale))
        } dynamicIsland: { context in
            activityIsland(ActivitySummary(context.state, stale: context.isStale))
        }
    }
}

struct MagpieRouteTaskIsland: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MagpieRouteTaskAttributes.self) { context in
            ActivityBanner(summary: ActivitySummary(context.state, stale: context.isStale))
        } dynamicIsland: { context in
            activityIsland(ActivitySummary(context.state, stale: context.isStale))
        }
    }
}

#if DEBUG
private let magpieRoutePreview = MagpieRouteTaskAttributes.ContentState(
    agentName: "codex", modelName: "gpt-6.1-sol", strategyLabel: "轮询",
    chosenAccount: "主账号", backupAccount: "备选账号", accentHex: "858ad7", providerColor: "5e95d7",
    isRoutingActive: true, flightPhase: 0.48, taskTitle: "实现路由任务", stepDetail: "等待上游响应",
    completedSteps: 1, totalSteps: 3, startedAt: Date().addingTimeInterval(-42), phase: .running, hasChosenAccount: true
)

#Preview("路由实况 · 浅色") {
    ActivityBanner(summary: ActivitySummary(magpieRoutePreview, stale: false)).environment(\.colorScheme, .light)
}

#Preview("路由实况 · 深色") {
    ActivityBanner(summary: ActivitySummary(magpieRoutePreview, stale: false)).environment(\.colorScheme, .dark)
}
#endif
