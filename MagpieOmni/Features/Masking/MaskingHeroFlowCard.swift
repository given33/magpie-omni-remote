import SwiftUI

/// 原版风格脱敏主视觉卡（「没让厂商看到的」）：
/// 1:1 复刻官方大数字计数、7/30 天柱状图、Agent → Magpie 喜鹊防线 → 提供方动态贝塞尔流向图，
/// 以及底部按 Agent 审查明细条，并自适应 iPhone 竖屏与 iPad 宽屏。
struct MaskingHeroFlowCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass

    var viewModel: MaskingViewModel
    let isMaskingOn: Bool
    let hasCustomWords: Bool
    let onOpenSettings: () -> Void
    let onToggleMasking: (Bool) -> Void
    let onSelectDays: (Int) -> Void
    let onPickAgent: (String) -> Void
    let onPickProvider: (String) -> Void

    @State private var selectedDayIndex: Int?

    private var summary: MaskingSummaryDTO? { viewModel.summary }

    var body: some View {
        if let summary, summary.requests == 0, !isMaskingOn {
            MaskingOffHeroCard(
                isToggling: viewModel.isToggling,
                onTurnOn: { onToggleMasking(true) },
                onOpenSettings: onOpenSettings
            )
        } else {
            activeHeroCard
        }
    }

    private var activeHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerBar

            if let summary {
                if sizeClass == .regular {
                    HStack(alignment: .center, spacing: 26) {
                        metricsBlock(summary)
                            .frame(width: 232, alignment: .leading)
                        flowOrEmptyBlock(summary)
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        metricsBlock(summary)
                        flowOrEmptyBlock(summary)
                    }
                }

                if !summary.checked.isEmpty {
                    Divider()
                        .background(MagpieTheme.borderSubtle)
                        .padding(.top, 2)
                    checkedAgentsStrip(summary.checked)
                }
            } else {
                skeletonBand
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 1)
        )
    }

    // MARK: - 顶部标题与操作栏

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: "没让厂商看到的"))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(MagpieTheme.textPrimary)

                    Text(
                        isMaskingOn
                            ? String(localized: "每个请求离开这台电脑前在本机脱敏，回复里再换回原样")
                            : String(localized: "脱敏已关闭：请求会按原文发给厂商")
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(MagpieTheme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                if sizeClass == .regular {
                    headerActions
                }
            }

            if sizeClass != .regular {
                headerActions
            }
        }
    }

    private var headerActions: some View {
        HStack(spacing: 10) {
            if isMaskingOn {
                Button {
                    onOpenSettings()
                } label: {
                    Text(String(localized: "设置 › 隐私"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(MagpieTheme.accent)
                }
                .buttonStyle(.plain)

                Button {
                    if hasCustomWords {
                        onOpenSettings()
                    } else {
                        onToggleMasking(false)
                    }
                } label: {
                    Text(hasCustomWords ? String(localized: "在设置中关闭") : String(localized: "关闭脱敏"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isToggling)
            } else {
                Button {
                    onToggleMasking(true)
                } label: {
                    Text(String(localized: "开启脱敏"))
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(MagpieTheme.accentSoft, in: Capsule())
                        .foregroundStyle(MagpieTheme.accent)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isToggling)
            }

            if sizeClass != .regular {
                Spacer(minLength: 4)
            }

            if (summary?.requests ?? 0) > 0 || viewModel.days == 30 {
                daysSegmentControl
            }
        }
    }

    private var daysSegmentControl: some View {
        HStack(spacing: 2) {
            daySegmentButton(7, title: String(localized: "7 天"))
            daySegmentButton(30, title: String(localized: "30 天"))
        }
        .padding(2)
        .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.7)
        )
    }

    private func daySegmentButton(_ value: Int, title: String) -> some View {
        let active = viewModel.days == value
        return Button {
            guard viewModel.days != value else { return }
            selectedDayIndex = nil
            MagpieHaptics.light()
            onSelectDays(value)
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? MagpieTheme.textPrimary : MagpieTheme.textMuted)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(active ? MagpieTheme.card : Color.clear)
                        .shadow(color: active ? .black.opacity(0.08) : .clear, radius: 1.5, y: 0.5)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 左侧大数字与 7/30 天柱状图

    private func metricsBlock(_ summary: MaskingSummaryDTO) -> some View {
        let putBack = summary.putBack ?? 0
        let notPutBack = summary.notPutBack ?? 0
        let blocked = summary.blocked ?? 0
        let showRestore = putBack > 0 || notPutBack > 0

        return VStack(alignment: .leading, spacing: 6) {
            Text(MaskingFormat.grouping(summary.n))
                .font(.system(size: sizeClass == .regular ? 46 : 42, weight: .semibold, design: .default))
                .tracking(-1.4)
                .monospacedDigit()
                .foregroundStyle(MagpieTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())

            Text(String(localized: "处已脱敏"))
                .font(.system(size: 12.5))
                .foregroundStyle(MagpieTheme.textSecondary)

            // 统计细分行：对齐原版「321 不同的值  1.9K 请求  86 已恢复  0 未恢复」
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    inlineMetric(value: MaskingFormat.compact(summary.distinct), label: String(localized: "不同的值"))
                    inlineMetric(value: MaskingFormat.compact(summary.requests), label: String(localized: "请求"))
                    if blocked > 0 {
                        inlineMetric(
                            value: MaskingFormat.compact(blocked),
                            label: String(localized: "已拦截"),
                            valueColor: MagpieTheme.red
                        )
                    }
                }

                if showRestore {
                    HStack(spacing: 12) {
                        inlineMetric(value: MaskingFormat.compact(putBack), label: String(localized: "已恢复"))
                        inlineMetric(
                            value: MaskingFormat.compact(notPutBack),
                            label: String(localized: "未恢复"),
                            valueColor: notPutBack > 0 ? MagpieTheme.red : MagpieTheme.textPrimary
                        )
                    }
                }
            }
            .padding(.top, 2)

            if !summary.days.isEmpty {
                dayBarStrip(summary.days)
                    .padding(.top, 6)
            }
        }
    }

    private func inlineMetric(
        value: String,
        label: String,
        valueColor: Color = MagpieTheme.textPrimary
    ) -> some View {
        HStack(spacing: 4) {
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(valueColor)
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(MagpieTheme.textMuted)
        }
    }

    private func dayBarStrip(_ days: [MaskingDayDTO]) -> some View {
        let peak = max(1, days.map(\.n).max() ?? 1)
        let barSpacing: CGFloat = days.count > 14 ? 2 : 4

        return VStack(alignment: .leading, spacing: 4) {
            if let idx = selectedDayIndex, days.indices.contains(idx) {
                let d = days[idx]
                let dayTitle = MaskingFormat.dayLabel(isoDay: d.day, isLast: idx == days.count - 1)
                Text(String(localized: "\(dayTitle) · \(MaskingFormat.compact(d.n)) 处已脱敏 · \(MaskingFormat.compact(d.requests)) 请求"))
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(MagpieTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(MagpieTheme.borderSubtle, lineWidth: 0.7)
                    )
                    .transition(.opacity)
            }

            HStack(alignment: .bottom, spacing: barSpacing) {
                ForEach(Array(days.enumerated()), id: \.element.id) { idx, day in
                    let isToday = idx == days.count - 1
                    let isSelected = selectedDayIndex == idx
                    let ratio = day.n > 0 ? max(0.08, Double(day.n) / Double(peak)) : 0
                    let fillColor: Color = {
                        if day.n == 0 { return MagpieTheme.borderSubtle }
                        if isToday { return MagpieTheme.accent }
                        if isSelected { return MagpieTheme.textPrimary.opacity(0.45) }
                        return MagpieTheme.textPrimary.opacity(0.24)
                    }()

                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            selectedDayIndex = (selectedDayIndex == idx) ? nil : idx
                        }
                        MagpieHaptics.light()
                    } label: {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(fillColor)
                                .frame(height: day.n > 0 ? max(3, CGFloat(ratio) * 28) : 2)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 30)

            HStack {
                if let first = days.first {
                    Text(MaskingFormat.dayLabel(isoDay: first.day, isLast: days.count == 1))
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(MagpieTheme.textMuted)
                }
                Spacer()
                if let last = days.last {
                    Text(MaskingFormat.dayLabel(isoDay: last.day, isLast: true))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(MagpieTheme.accent)
                }
            }
        }
    }

    // MARK: - 右侧流向图或空提示

    @ViewBuilder
    private func flowOrEmptyBlock(_ summary: MaskingSummaryDTO) -> some View {
        if !summary.agents.isEmpty && !summary.providers.isEmpty {
            MaskingFlowDiagramView(
                agents: summary.agents,
                providers: summary.providers,
                selectedAgent: viewModel.agentFilter,
                selectedProvider: viewModel.providerFilter,
                resolveAgent: { viewModel.resolveAgent($0, in: app) },
                resolveProvider: { viewModel.resolveProvider($0) },
                onPickAgent: onPickAgent,
                onPickProvider: onPickProvider
            )
        } else {
            let personalOn = app.state?.settings?.redactPersonal == true
            VStack(spacing: 8) {
                Text(
                    personalOn || !isMaskingOn
                        ? String(localized: "当请求包含密钥、密码或个人信息时，流向与统计会实时出现在这里。")
                        : String(localized: "当前仅脱敏密钥、密码与 Token；开启「个人信息 (PII)」后也会保护邮箱与手机号。")
                )
                .font(.caption)
                .foregroundStyle(MagpieTheme.textMuted)
                .multilineTextAlignment(.center)

                if !personalOn && isMaskingOn {
                    Button(String(localized: "前往设置 › 隐私")) {
                        onOpenSettings()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MagpieTheme.accent)
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .padding(.horizontal, 12)
        }
    }

    // MARK: - 底部按 Agent 检查明细条（对齐截图底栏）

    private func checkedAgentsStrip(_ checked: [MaskingCheckedDTO]) -> some View {
        let items = Array(checked.prefix(8))
        let columns: [GridItem] = sizeClass == .regular
            ? [GridItem(.adaptive(minimum: 270), spacing: 10)]
            : [GridItem(.flexible(), spacing: 6)]

        return LazyVGrid(columns: columns, alignment: .leading, spacing: sizeClass == .regular ? 8 : 4) {
            ForEach(items) { item in
                let isOther = item.name == "other"
                let who = viewModel.resolveAgent(item.name, in: app)
                let isSelected = !isOther && viewModel.agentFilter == item.name

                Button {
                    guard !isOther else { return }
                    MagpieHaptics.light()
                    onPickAgent(isSelected ? "" : item.name)
                } label: {
                    HStack(alignment: .center, spacing: 8) {
                        MaskingCircularNodeIcon(icon: isOther ? nil : who.icon, name: who.name, size: 24)

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(who.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(isOther ? MagpieTheme.textMuted : MagpieTheme.textPrimary)
                                .lineLimit(1)

                            Text(checkedSummaryText(item))
                                .font(.system(size: 10.5))
                                .monospacedDigit()
                                .foregroundStyle(MagpieTheme.textMuted)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(isSelected ? MagpieTheme.accentSoft : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isOther)
            }
        }
    }

    private func checkedSummaryText(_ item: MaskingCheckedDTO) -> String {
        var parts: [String] = []
        if item.looked > 0 {
            parts.append(String(localized: "检查了 \(MaskingFormat.compact(item.looked)) 个"))
            if item.masked > 0 {
                parts.append(String(localized: "\(MaskingFormat.compact(item.masked)) 个有脱敏"))
            } else {
                parts.append(String(localized: "没有要脱敏的"))
            }
        }
        if let whole = item.whole, whole > 0 {
            parts.append(String(localized: "\(MaskingFormat.compact(whole)) 个按原文发送"))
        }
        if let rules = item.rules, rules > 0 {
            parts.append(String(localized: "\(MaskingFormat.compact(rules)) 个仅由规则脱敏"))
        }
        return parts.joined(separator: " · ")
    }

    private var skeletonBand: some View {
        HStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(MagpieTheme.pill)
                .frame(height: 92)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(MagpieTheme.pill)
                .frame(height: 92)
        }
        .redacted(reason: .placeholder)
    }
}

// MARK: - 脱敏关闭且无历史记录时的空状态主卡

private struct MaskingOffHeroCard: View {
    let isToggling: Bool
    let onTurnOn: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(MagpieTheme.accentSoft)
                    .frame(width: 52, height: 52)
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(MagpieTheme.accent)
            }

            Text(String(localized: "请求会按原文发给厂商"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(MagpieTheme.textPrimary)

            Text(String(localized: "开启后，密钥、密码和 Token 在离开本机前会自动替换为占位符，并在回复中还原。开启个人信息脱敏后也会保护邮箱与手机号。"))
                .font(.system(size: 12.5))
                .foregroundStyle(MagpieTheme.textMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                onTurnOn()
            } label: {
                if isToggling {
                    ProgressView().controlSize(.small)
                } else {
                    Text(String(localized: "开启脱敏"))
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                }
            }
            .buttonStyle(MagpiePrimaryButtonStyle(tint: MagpieTheme.accent))
            .disabled(isToggling)

            Button {
                onOpenSettings()
            } label: {
                Text(String(localized: "在设置 › 隐私中精细配置"))
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 18)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 1)
        )
    }
}

// MARK: - 动态贝塞尔流向图（Agent → Magpie 过滤轴 → Provider）

struct MaskingFlowDiagramView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    let agents: [MaskingCountDTO]
    let providers: [MaskingCountDTO]
    let selectedAgent: String
    let selectedProvider: String
    let resolveAgent: (String) -> (name: String, icon: String?)
    let resolveProvider: (String) -> (name: String, icon: String?)
    let onPickAgent: (String) -> Void
    let onPickProvider: (String) -> Void

    struct FlowNode: Identifiable {
        let id: String
        let name: String
        let icon: String?
        let count: Int
        let isOverflow: Bool
    }

    private var fromNodes: [FlowNode] {
        buildNodes(from: agents, resolver: resolveAgent)
    }

    private var toNodes: [FlowNode] {
        buildNodes(from: providers, resolver: resolveProvider)
    }

    private let rowHeight: CGFloat = 34

    private var diagramHeight: CGFloat {
        CGFloat(max(fromNodes.count, toNodes.count, 3)) * rowHeight
    }

    var body: some View {
        let isCompact = sizeClass != .regular
        VStack(spacing: 8) {
            HStack(spacing: isCompact ? 4 : 8) {
                // 左列：智能体（Agent）
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(fromNodes) { node in
                        nodeRow(
                            node,
                            isSelected: !node.isOverflow && selectedAgent == node.id,
                            countColor: MagpieTheme.textSecondary,
                            isCompact: isCompact
                        ) {
                            guard !node.isOverflow else { return }
                            MagpieHaptics.light()
                            onPickAgent(selectedAgent == node.id ? "" : node.id)
                        }
                    }
                }
                .frame(minWidth: isCompact ? 94 : 112, maxWidth: isCompact ? 112 : 148, alignment: .leading)

                // 中央：贝塞尔流向动画 + Magpie 喜鹊过滤中心
                MaskingFlowCanvas(
                    fromCounts: fromNodes.map(\.count),
                    toCounts: toNodes.map(\.count),
                    rowHeight: rowHeight
                )
                .frame(minWidth: isCompact ? 64 : 110, maxWidth: .infinity)
                .frame(height: diagramHeight)

                // 右列：模型提供方（Provider）
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(toNodes) { node in
                        nodeRow(
                            node,
                            isSelected: !node.isOverflow && selectedProvider == node.id,
                            countColor: MagpieTheme.accent,
                            isCompact: isCompact
                        ) {
                            guard !node.isOverflow else { return }
                            MagpieHaptics.light()
                            onPickProvider(selectedProvider == node.id ? "" : node.id)
                        }
                    }
                }
                .frame(minWidth: isCompact ? 106 : 116, maxWidth: isCompact ? 124 : 156, alignment: .leading)
            }
            .frame(height: diagramHeight)

            Text(String(localized: "magpie 在这台电脑上脱敏"))
                .font(.system(size: 10.5))
                .tracking(1.0)
                .foregroundStyle(MagpieTheme.textMuted)
        }
    }

    private func buildNodes(
        from items: [MaskingCountDTO],
        resolver: (String) -> (name: String, icon: String?)
    ) -> [FlowNode] {
        let top = items.prefix(3)
        let rest = items.dropFirst(3)
        var out = top.map { item -> FlowNode in
            let info = resolver(item.name)
            return FlowNode(id: item.name, name: info.name, icon: info.icon, count: item.n, isOverflow: false)
        }
        if !rest.isEmpty {
            let totalRest = rest.reduce(0) { $0 + $1.n }
            out.append(FlowNode(
                id: "__more__",
                name: String(localized: "另外 \(rest.count) 项"),
                icon: nil,
                count: totalRest,
                isOverflow: true
            ))
        }
        return out
    }

    private func nodeRow(
        _ node: FlowNode,
        isSelected: Bool,
        countColor: Color,
        isCompact: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let iconSize: CGFloat = isCompact ? 22 : 24
        return Button(action: action) {
            HStack(spacing: isCompact ? 5 : 7) {
                if node.isOverflow {
                    Color.clear.frame(width: iconSize, height: iconSize)
                } else {
                    MaskingCircularNodeIcon(icon: node.icon, name: node.name, size: iconSize)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(node.name)
                        .font(.system(size: isCompact ? 11.5 : 12, weight: .medium))
                        .foregroundStyle(node.isOverflow ? MagpieTheme.textSecondary : MagpieTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(MaskingFormat.compact(node.count))
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(countColor)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(height: rowHeight)
            .padding(.horizontal, isCompact ? 3 : 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? MagpieTheme.accentSoft : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(node.isOverflow)
    }
}

// MARK: - SwiftUI Canvas 高性能贝塞尔曲线与粒子动效

private struct MaskingFlowCanvas: View {
    let fromCounts: [Int]
    let toCounts: [Int]
    let rowHeight: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false

    var body: some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion || scenePhase != .active || !visible)) { timeline in
                let elapsed = timeline.date.timeIntervalSinceReferenceDate
                Canvas { context, size in
                    drawFlow(in: &context, size: size, time: reduceMotion ? 0 : elapsed)
                }
            }

            // 中央喜鹊圆环徽章（严格复刻 .msk-hub）
            ZStack {
                Circle()
                    .fill(MagpieTheme.card)
                    .frame(width: 36, height: 36)
                Circle()
                    .fill(MagpieTheme.card)
                    .frame(width: 28, height: 28)
                    .overlay(
                        Circle()
                            .stroke(MagpieTheme.accent.opacity(0.6), lineWidth: 1.1)
                    )
                Image("magpie-logo")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 17, height: 17)
                    .foregroundStyle(MagpieTheme.accent)
            }
            .accessibilityHidden(true)
        }
        .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        .onDisappear { visible = false }
    }

    private func drawFlow(in context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let w = size.width
        let h = size.height
        guard w > 12, h > 12 else { return }
        let midX = w / 2

        // 1. 细腻点阵底纹（复刻 .mo-mid::before）
        let gridStep: CGFloat = 14
        var dotPath = Path()
        var gy: CGFloat = 4
        while gy < h {
            var gx: CGFloat = 4
            while gx < w {
                dotPath.addEllipse(in: CGRect(x: gx - 0.6, y: gy - 0.6, width: 1.2, height: 1.2))
                gx += gridStep
            }
            gy += gridStep
        }
        context.fill(dotPath, with: .color(MagpieTheme.textPrimary.opacity(0.07)))

        let maxCount = max(fromCounts.max() ?? 1, toCounts.max() ?? 1, 1)

        // 2. 入站曲线（左侧 Agent → 中央脱敏防线，原始敏感数据以圆点流入）
        drawBundle(
            in: &context,
            counts: fromCounts,
            maxCount: maxCount,
            width: w,
            height: h,
            midX: midX,
            isOutgoing: false,
            time: time
        )

        // 3. 出站曲线（中央脱敏防线 → 右侧提供方，占位符以强调色方块流出）
        drawBundle(
            in: &context,
            counts: toCounts,
            maxCount: maxCount,
            width: w,
            height: h,
            midX: midX,
            isOutgoing: true,
            time: time
        )

        // 4. 中央刻度防线 + 垂直扫描光条
        var axisPath = Path()
        axisPath.move(to: CGPoint(x: midX, y: 0))
        axisPath.addLine(to: CGPoint(x: midX, y: h))
        context.stroke(axisPath, with: .color(MagpieTheme.accent.opacity(0.55)), lineWidth: 1)

        var ticksPath = Path()
        var ty: CGFloat = 0
        while ty <= h {
            ticksPath.move(to: CGPoint(x: midX - 3, y: ty))
            ticksPath.addLine(to: CGPoint(x: midX + 3, y: ty))
            ty += 17
        }
        context.stroke(ticksPath, with: .color(MagpieTheme.accent.opacity(0.35)), lineWidth: 0.65)

        if !reduceMotion && h > 22 {
            let scanCycle = 5.5
            let p = (time.truncatingRemainder(dividingBy: scanCycle)) / scanCycle
            let eased = p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2
            let scanY = CGFloat(eased) * (h - 18)
            let scanAlpha = p < 0.15 ? (p / 0.15) : (p > 0.85 ? (1 - p) / 0.15 : 1)
            let scanRect = CGRect(x: midX - 1, y: scanY, width: 2, height: 18)
            context.fill(
                Path(roundedRect: scanRect, cornerRadius: 1),
                with: .color(MagpieTheme.accent.opacity(0.85 * scanAlpha))
            )
        }
    }

    private func drawBundle(
        in context: inout GraphicsContext,
        counts: [Int],
        maxCount: Int,
        width w: CGFloat,
        height h: CGFloat,
        midX m: CGFloat,
        isOutgoing out: Bool,
        time: TimeInterval
    ) {
        guard !counts.isEmpty else { return }
        let lineCounts = counts.map { max(1, Int((14.0 * Double($0) / Double(maxCount)).rounded())) }
        let totalLines = max(1, lineCounts.reduce(0, +))
        var j = 0
        var rnd: UInt64 = out ? 11 : 7

        for (i, count) in counts.enumerated() {
            let yCenter = (h - CGFloat(counts.count) * rowHeight) / 2 + (CGFloat(i) + 0.5) * rowHeight
            let kLines = lineCounts[i]

            for q in 0..<kLines {
                let atY: CGFloat = totalLines > 1
                    ? h * (0.20 + 0.60 * CGFloat(j) / CGFloat(totalLines - 1))
                    : h / 2
                rnd = (rnd &* 16807) % 2_147_483_647
                let jitter: CGFloat = out ? 0 : CGFloat(Int(rnd % 30) - 15) / 10.0
                let endY = yCenter + (CGFloat(q) - CGFloat(kLines - 1) / 2) * 1.35 + jitter

                let p0 = out ? CGPoint(x: m, y: atY) : CGPoint(x: 0, y: endY)
                let p3 = out ? CGPoint(x: w, y: endY) : CGPoint(x: m, y: atY)
                let c1 = CGPoint(x: (p0.x + p3.x) / 2, y: p0.y)
                let c2 = CGPoint(x: (p0.x + p3.x) / 2, y: p3.y)

                var curve = Path()
                curve.move(to: p0)
                curve.addCurve(to: p3, control1: c1, control2: c2)

                let opacity: Double = kLines == 1
                    ? (out ? 0.78 : 0.36)
                    : (out ? 0.40 : 0.08 + Double(rnd % 18) / 100.0)
                let strokeColor = out
                    ? MagpieTheme.accent.opacity(opacity)
                    : MagpieTheme.textPrimary.opacity(opacity)
                context.stroke(curve, with: .color(strokeColor), lineWidth: kLines == 1 ? 0.9 : 0.65)

                // 每束中心线绘制流动粒子：进站圆点、出站圆角方块
                if q == (kLines >> 1), !reduceMotion {
                    let dotCount = 1 + Int((2.0 * Double(count) / Double(maxCount)).rounded())
                    let duration = 2.0 + Double(i) * 0.55
                    for k in 0..<dotCount {
                        let phaseOffset = (out ? duration * 0.5 : 0) + Double(k) * duration / Double(dotCount)
                        let rawT = ((time + phaseOffset).truncatingRemainder(dividingBy: duration)) / duration
                        let t = CGFloat(max(0, min(1, rawT)))
                        let pt = cubicPoint(p0: p0, c1: c1, c2: c2, p3: p3, t: t)
                        let alpha: Double = rawT < 0.1 ? (rawT / 0.1) : (rawT > 0.85 ? (1.0 - rawT) / 0.15 : 1.0)
                        let r: CGFloat = out ? 1.85 : 1.7
                        let rect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                        let particlePath = out
                            ? Path(roundedRect: rect, cornerRadius: 0.7)
                            : Path(ellipseIn: rect)
                        let particleColor = out
                            ? MagpieTheme.accent.opacity(alpha)
                            : MagpieTheme.textPrimary.opacity(alpha * 0.92)
                        context.fill(particlePath, with: .color(particleColor))
                    }
                }
                j += 1
            }
        }
    }

    private func cubicPoint(p0: CGPoint, c1: CGPoint, c2: CGPoint, p3: CGPoint, t: CGFloat) -> CGPoint {
        let u = 1 - t
        let tt = t * t
        let uu = u * u
        let uuu = uu * u
        let ttt = tt * t
        let x = uuu * p0.x + 3 * uu * t * c1.x + 3 * u * tt * c2.x + ttt * p3.x
        let y = uuu * p0.y + 3 * uu * t * c1.y + 3 * u * tt * c2.y + ttt * p3.y
        return CGPoint(x: x, y: y)
    }
}

// MARK: - 统一圆形描边节点徽章（对齐原版 .mo-node .ic）

struct MaskingCircularNodeIcon: View {
    let icon: String?
    let name: String
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            Circle()
                .fill(MagpieTheme.card)
                .frame(width: size, height: size)
                .overlay(
                    Circle()
                        .stroke(MagpieTheme.borderSubtle, lineWidth: 0.9)
                )

            if let icon, !icon.isEmpty, MagpieIconView.hasAsset(for: icon, name: name) {
                MagpieIconView(icon: icon, name: name, size: size * 0.62, cornerRadius: size * 0.16)
            } else {
                Image(systemName: "cube")
                    .font(.system(size: size * 0.44, weight: .medium))
                    .foregroundStyle(MagpieTheme.textSecondary)
            }
        }
    }
}
