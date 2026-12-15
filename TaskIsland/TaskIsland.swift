import ActivityKit
import SwiftUI
import WidgetKit

@main struct OmniTaskIslandBundle: WidgetBundle {
    var body: some Widget { DSHTaskIsland(); MagpieRouteTaskIsland() }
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

// MARK: - Magpie 原版路由舞台实况活动

struct MagpieRouteTaskIsland: Widget {
    private static func tint(_ state: MagpieRouteTaskAttributes.ContentState) -> Color {
        switch state.phase {
        case .completed: return OmniIslandPalette.green
        case .failed: return OmniIslandPalette.red
        case .failover: return OmniIslandPalette.amber
        case .running: return MagpieRouteBrand.color(hex: state.accentHex)
        }
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MagpieRouteTaskAttributes.self) { context in
            MagpieRouteBanner(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(MagpieAnimationPalette.standard.card)
                .activitySystemActionForegroundColor(MagpieAnimationPalette.standard.feather)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    MagpieRouteHeading(state: context.state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    MagpieRouteMetrics(state: context.state, isStale: context.isStale)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        MagpieRouteActivityStage(state: context.state)
                        MagpieRouteProgress(state: context.state, tint: Self.tint(context.state))
                    }
                }
            } compactLeading: {
                MagpieRouteCompactBird(state: context.state)
            } compactTrailing: {
                Text(context.state.stepsLabel)
                    .font(.caption2.monospacedDigit()).foregroundStyle(Self.tint(context.state))
                    .lineLimit(1).minimumScaleFactor(0.7)
            } minimal: {
                MagpieRouteCompactBird(state: context.state)
            }
            .keylineTint(Self.tint(context.state))
        }
    }
}

private struct MagpieRouteCompactBird: View {
    let state: MagpieRouteTaskAttributes.ContentState

    var body: some View {
        OriginalFlyingMagpie(color: MagpieRouteBrand.color(hex: state.accentHex),
                             progress: state.safeFlightPhase, isReturn: state.phase == .failover)
            .scaleEffect(0.31)
            .frame(width: 28, height: 20)
            .accessibilityLabel(String(localized: "Magpie 路由"))
    }
}

private struct MagpieRouteHeading: View {
    let state: MagpieRouteTaskAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(state.modelName).font(.caption.weight(.semibold))
                .foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.7)
            Text(state.strategyLabel).font(.system(size: 10, weight: .medium))
                .foregroundStyle(MagpieRouteBrand.color(hex: state.accentHex))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(MagpieRouteBrand.color(hex: state.accentHex).opacity(0.13), in: Capsule())
                .lineLimit(1)
        }
    }
}

private struct MagpieRouteMetrics: View {
    let state: MagpieRouteTaskAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(state.stepsLabel).font(.caption.monospacedDigit().weight(.semibold))
            if isStale && !state.phase.isTerminal {
                Text(String(localized: "等待同步")).font(.caption2).foregroundStyle(.secondary)
            } else if state.phase.isTerminal {
                Text(Duration.seconds(state.elapsed(at: Date())).formatted(.time(pattern: .minuteSecond)))
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text(timerInterval: min(state.startedAt, Date())...Date.distantFuture, countsDown: false)
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}

private struct MagpieRouteProgress: View {
    let state: MagpieRouteTaskAttributes.ContentState
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(state.taskTitle).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(state.stepDetail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            ProgressView(value: state.progress).tint(tint)
                .accessibilityLabel(String(localized: "路由进度"))
                .accessibilityValue(state.stepsLabel)
        }
    }
}

private struct MagpieRouteBanner: View {
    let state: MagpieRouteTaskAttributes.ContentState
    var isStale = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top) {
                MagpieRouteHeading(state: state)
                Spacer(minLength: 8)
                MagpieRouteMetrics(state: state, isStale: isStale).frame(maxWidth: 100, alignment: .trailing)
            }
            MagpieRouteActivityStage(state: state)
            MagpieRouteProgress(state: state, tint: MagpieRouteBrand.color(hex: state.accentHex))
        }
        .padding(14)
        .background(MagpieAnimationPalette.standard.card)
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
    MagpieRouteBanner(state: magpieRoutePreview).environment(\.colorScheme, .light)
}

#Preview("路由实况 · 深色") {
    MagpieRouteBanner(state: magpieRoutePreview).environment(\.colorScheme, .dark)
}
#endif
