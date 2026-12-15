import SwiftUI
import UIKit

/// Masking（脱敏）页：参照 Magpie 官方原版界面重构。
/// 主视口由「没让厂商看到的」英雄流向卡、按请求/按值切换与 Facet 筛选条、
/// 按天分组的请求表格（或高频脱敏值排行）构成；规则配置与沙盒预览收纳在原生 Sheet 中保持主面清爽。
struct MaskingView: View {
    @State private var viewModel = MaskingViewModel()
    @State private var modals = MaskingModalState()

    var body: some View {
        MagpieNavigationContainer {
            MaskingPageContent(viewModel: viewModel, modals: $modals)
        }
    }
}

struct MaskingModalState {
    var selectedRecord: MaskingRecordDTO?
    var showingSettingsSheet = false
    var showingTrySandbox = false
    var showingClearConfirm = false
}

// MARK: - 页面主体（轻量拆分，保持真机 1MB 主线程栈安全）

private struct MaskingPageContent: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var lastPoll: ContinuousClock.Instant?
    @Bindable var viewModel: MaskingViewModel
    @Binding var modals: MaskingModalState

    @State private var lastSearchedQuery = ""

    private var settings: SettingsDTO? { app.state?.settings }
    private var hasCustomWords: Bool { !(settings?.redactWords ?? []).isEmpty }
    private var isMaskingOn: Bool {
        (settings?.redact == true) || (settings?.redactPersonal == true) || hasCustomWords
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                MaskingHeroFlowCard(
                    viewModel: viewModel,
                    isMaskingOn: isMaskingOn,
                    hasCustomWords: hasCustomWords,
                    onOpenSettings: { modals.showingSettingsSheet = true },
                    onToggleMasking: { enable in
                        guard let client = app.client else { return }
                        Task { await viewModel.setMaskingEnabled(client: client, app: app, enable: enable) }
                    },
                    onSelectDays: { newDays in
                        viewModel.days = newDays
                        Task { if let client = app.client { await viewModel.load(client: client) } }
                    },
                    onPickAgent: { agentID in
                        viewModel.agentFilter = agentID
                        Task { if let client = app.client { await viewModel.reloadRecords(client: client) } }
                    },
                    onPickProvider: { providerID in
                        viewModel.providerFilter = providerID
                        Task { if let client = app.client { await viewModel.reloadRecords(client: client) } }
                    }
                )

                MaskingListSection(
                    viewModel: viewModel,
                    onSelectRecord: { modals.selectedRecord = $0 },
                    onRequestClear: { modals.showingClearConfirm = true }
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .padding(.bottom, 28)
            .magpieReadableContent()
        }
        .magpiePageBackground()
        .searchable(text: $viewModel.query, prompt: String(localized: "查找脱敏过的词或占位符…"))
        .task(id: viewModel.query) {
            guard viewModel.query != lastSearchedQuery else { return }
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
            lastSearchedQuery = viewModel.query
            if let client = app.client {
                await viewModel.reloadRecords(client: client)
            }
        }
        .navigationTitle(String(localized: "脱敏"))
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    modals.showingTrySandbox = true
                } label: {
                    Image(systemName: "wand.and.stars")
                }
                .accessibilityLabel(String(localized: "试一试脱敏预览"))
            }

            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        modals.showingSettingsSheet = true
                    } label: {
                        Label(String(localized: "脱敏规则与配置…"), systemImage: "slider.horizontal.3")
                    }

                    Button {
                        modals.showingTrySandbox = true
                    } label: {
                        Label(String(localized: "试一试脱敏预览…"), systemImage: "wand.and.stars")
                    }

                    Divider()

                    Button {
                        Task { if let client = app.client { await viewModel.load(client: client) } }
                    } label: {
                        Label(String(localized: "刷新"), systemImage: "arrow.clockwise")
                    }

                    Button(role: .destructive) {
                        modals.showingClearConfirm = true
                    } label: {
                        Label(String(localized: "清空全部记录"), systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .refreshable {
            if let client = app.client { await viewModel.load(client: client) }
        }
        .task(id: scenePhase == .active) {
            guard scenePhase == .active, let client = app.client else { return }
            if lastPoll == nil {
                await viewModel.load(client: client)
                guard !Task.isCancelled else { return }
                lastPoll = .now
            }
            while !Task.isCancelled, let previous = lastPoll {
                do { try await Task.sleep(until: previous.advanced(by: .seconds(15)), clock: .continuous) } catch { return }
                guard !Task.isCancelled else { return }
                await viewModel.pollSilently(client: client)
                if !Task.isCancelled { lastPoll = .now }
            }
        }
        .alert(String(localized: "清空全部脱敏记录？"), isPresented: $modals.showingClearConfirm) {
            Button(String(localized: "清空"), role: .destructive) {
                Task { if let client = app.client { _ = await viewModel.clearRecords(client: client) } }
            }
            Button(String(localized: "取消"), role: .cancel) {}
        } message: {
            Text(String(localized: "记录只保存在服务器内存与本地文件中，清空后无法恢复；脱敏规则保持不变。"))
        }
        .sheet(item: $modals.selectedRecord) { record in
            MaskingRecordDetailSheet(record: record, viewModel: viewModel)
                .presentationDetents([.large])
        }
        .sheet(isPresented: $modals.showingSettingsSheet) {
            MaskingQuickSettingsSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $modals.showingTrySandbox) {
            MaskingTrySandboxSheet(viewModel: viewModel)
        }
    }
}

// MARK: - 列表控制栏 + Facet 筛选 + 按请求 / 按值主体

struct MaskingListSection: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var app
    var viewModel: MaskingViewModel
    let onSelectRecord: (MaskingRecordDTO) -> Void
    let onRequestClear: () -> Void

    private var summary: MaskingSummaryDTO? { viewModel.summary }

    private var availableAgentIDs: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in (summary?.agents ?? []) + (summary?.checked.map { MaskingCountDTO(name: $0.name, n: $0.masked) } ?? []) {
            if !item.name.isEmpty, item.name != "other", seen.insert(item.name).inserted {
                out.append(item.name)
            }
        }
        if !viewModel.agentFilter.isEmpty && !seen.contains(viewModel.agentFilter) {
            out.insert(viewModel.agentFilter, at: 0)
        }
        return out
    }

    private var availableProviderIDs: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in summary?.providers ?? [] {
            if !item.name.isEmpty, seen.insert(item.name).inserted {
                out.append(item.name)
            }
        }
        if !viewModel.providerFilter.isEmpty && !seen.contains(viewModel.providerFilter) {
            out.insert(viewModel.providerFilter, at: 0)
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            controlBar
            facetsStrip

            if let error = viewModel.errorMessage, !error.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(error)
                }
                .font(.caption)
                .foregroundStyle(MagpieTheme.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .magpieCard(padding: 12)
            }

            if viewModel.hasUnknownSearchValues && !viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(MagpieTheme.amber)
                    Text(String(localized: "部分重启前的记录原文已不在内存中，无法按原词检索，仅支持按占位符匹配。"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .magpieCard(padding: 10)
            }

            if viewModel.mode == .requests {
                requestListBody
            } else {
                topValuesBody
            }

            footerBar
        }
    }

    // MARK: - 控制条（「按请求 | 按值 · ● 实时」 + 「所有智能体 ▾」「所有提供方 ▾」）

    private var controlBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                modeAndLiveGroup
                Spacer(minLength: 6)
                if viewModel.mode == .requests {
                    dropdownFiltersGroup
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    modeAndLiveGroup
                    Spacer()
                }
                if viewModel.mode == .requests {
                    dropdownFiltersGroup
                }
            }
        }
    }

    private var modeAndLiveGroup: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                modeButton(.requests, title: String(localized: "按请求"))
                modeButton(.values, title: String(localized: "按值"))
            }
            .padding(2)
            .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(MagpieTheme.borderSubtle, lineWidth: 0.7)
            )

            HStack(spacing: 5) {
                MagpiePulseDot(color: MagpieTheme.green)
                Text(String(localized: "实时"))
                    .font(.system(.caption))
                    .foregroundStyle(MagpieTheme.textSecondary)
            }
        }
    }

    private func modeButton(_ mode: MaskingListMode, title: String) -> some View {
        let active = viewModel.mode == mode
        return Button {
            withAnimation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0)) {
                viewModel.mode = mode
            }
            MagpieHaptics.light()
        } label: {
            Text(title)
                .font(.system(.caption, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? MagpieTheme.textPrimary : MagpieTheme.textSecondary)
                .padding(.horizontal, 11)
                .frame(minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(active ? MagpieTheme.card : Color.clear)
                        .shadow(color: active ? .black.opacity(0.08) : .clear, radius: 1.5, y: 0.5)
                )
        }
        .buttonStyle(.plain)
    }

    private var dropdownFiltersGroup: some View {
        HStack(spacing: 8) {
            Menu {
                Button {
                    setAgentFilter("")
                } label: {
                    if viewModel.agentFilter.isEmpty {
                        Label(String(localized: "所有智能体"), systemImage: "checkmark")
                    } else {
                        Text(String(localized: "所有智能体"))
                    }
                }
                ForEach(availableAgentIDs, id: \.self) { id in
                    let title = viewModel.resolveAgent(id, in: app).name
                    Button {
                        setAgentFilter(id)
                    } label: {
                        if viewModel.agentFilter == id {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            } label: {
                dropdownPill(
                    title: viewModel.agentFilter.isEmpty
                        ? String(localized: "所有智能体")
                        : viewModel.resolveAgent(viewModel.agentFilter, in: app).name,
                    active: !viewModel.agentFilter.isEmpty
                )
            }

            Menu {
                Button {
                    setProviderFilter("")
                } label: {
                    if viewModel.providerFilter.isEmpty {
                        Label(String(localized: "所有提供方"), systemImage: "checkmark")
                    } else {
                        Text(String(localized: "所有提供方"))
                    }
                }
                ForEach(availableProviderIDs, id: \.self) { id in
                    let title = viewModel.resolveProvider(id).name
                    Button {
                        setProviderFilter(id)
                    } label: {
                        if viewModel.providerFilter == id {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            } label: {
                dropdownPill(
                    title: viewModel.providerFilter.isEmpty
                        ? String(localized: "所有提供方")
                        : viewModel.resolveProvider(viewModel.providerFilter).name,
                    active: !viewModel.providerFilter.isEmpty
                )
            }
        }
    }

    private func dropdownPill(title: String, active: Bool) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(.caption, weight: active ? .semibold : .medium))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(.caption2, weight: .semibold))
                .opacity(0.65)
        }
        .foregroundStyle(active ? MagpieTheme.accent : MagpieTheme.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(active ? MagpieTheme.accentSoft : MagpieTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(active ? MagpieTheme.accent.opacity(0.35) : MagpieTheme.borderSubtle, lineWidth: 0.8)
        )
    }

    // MARK: - Facet 筛选胶囊（「全部 5.8K」「● 机密 4.9K」「● 规则 4.8K」「● 本地模型 1.0K」）

    private var facetsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MaskingFacet.allCases) { item in
                    let count = summary.map { item.count(in: $0) } ?? 0
                    if item == .all || count > 0 || viewModel.facet == item {
                        let selected = viewModel.facet == item && viewModel.kindFilter.isEmpty
                        Button {
                            viewModel.facet = item
                            viewModel.kindFilter = ""
                            MagpieHaptics.light()
                            Task { if let client = app.client { await viewModel.reloadRecords(client: client) } }
                        } label: {
                            HStack(spacing: 5) {
                                if item != .all {
                                    Circle()
                                        .fill(item.dotColor)
                                        .frame(width: 6, height: 6)
                                }
                                Text(item.title)
                                    .font(.system(.caption, weight: selected ? .semibold : .medium))
                                if summary != nil {
                                    Text(MaskingFormat.compact(count))
                                        .font(.system(.caption, weight: .semibold))
                                        .monospacedDigit()
                                        .opacity(selected ? 0.95 : 0.72)
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(selected ? MagpieTheme.accentSoft : MagpieTheme.card)
                            )
                            .foregroundStyle(selected ? MagpieTheme.accent : MagpieTheme.textSecondary)
                            .overlay(
                                Capsule()
                                    .stroke(selected ? MagpieTheme.accent.opacity(0.35) : MagpieTheme.borderSubtle, lineWidth: 0.8)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !viewModel.kindFilter.isEmpty {
                    let dot = MaskingFormat.kindColor(viewModel.kindFilter, in: summary?.kinds ?? [])
                    Button {
                        viewModel.kindFilter = ""
                        MagpieHaptics.light()
                        Task { if let client = app.client { await viewModel.reloadRecords(client: client) } }
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(dot).frame(width: 6, height: 6)
                            Text(MaskingFormat.kindName(viewModel.kindFilter))
                                .font(.system(.caption, weight: .semibold))
                            Image(systemName: "xmark")
                                .font(.system(.caption2, weight: .bold))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(MagpieTheme.accentSoft, in: Capsule())
                        .foregroundStyle(MagpieTheme.accent)
                        .overlay(Capsule().stroke(MagpieTheme.accent.opacity(0.35), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollClipDisabled()
    }

    // MARK: - 按请求：按天分组的单表列表（对齐 masking-zh-dark.png）

    @ViewBuilder
    private var requestListBody: some View {
        if viewModel.isLoading && viewModel.records.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(String(localized: "加载脱敏记录…"))
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 30)
        } else if viewModel.records.isEmpty {
            emptyRecordsCard
        } else {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(viewModel.groupedRecords, id: \.dayKey) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(group.title)
                            .font(.system(.caption, weight: .medium))
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .padding(.horizontal, 2)

                        VStack(spacing: 0) {
                            ForEach(Array(group.items.enumerated()), id: \.element.id) { index, record in
                                Button {
                                    onSelectRecord(record)
                                } label: {
                                    requestRow(record)
                                }
                                .buttonStyle(.plain)

                                if index < group.items.count - 1 {
                                    Divider()
                                        .background(MagpieTheme.borderSubtle)
                                        .padding(.leading, 14)
                                }
                            }
                        }
                        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(MagpieTheme.borderSubtle, lineWidth: 1)
                        )
                    }
                }
            }
        }
    }

    private func requestRow(_ record: MaskingRecordDTO) -> some View {
        let agent = viewModel.resolveAgent(record.agent, in: app)
        let provider = viewModel.resolveProvider(record.provider)
        let ranked = record.rankedKindCounts
        let summaryKinds = summary?.kinds ?? []

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(MaskingFormat.timeHM(record.date))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .frame(width: 38, alignment: .leading)

                HStack(spacing: 5) {
                    if record.agent?.isEmpty == false {
                        MaskingCircularNodeIcon(icon: agent.icon, name: agent.name, size: 20)
                        Text(agent.name)
                            .font(.system(.subheadline, weight: .medium))
                            .foregroundStyle(MagpieTheme.textPrimary)
                            .lineLimit(1)
                        Text("→")
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.textSecondary)
                    }
                    if record.provider?.isEmpty == false {
                        MaskingCircularNodeIcon(icon: provider.icon, name: provider.name, size: 20)
                    }
                    Text(provider.name)
                        .font(.system(.subheadline, weight: .medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(MaskingFormat.compact(record.n))
                    .font(.system(.subheadline, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(record.isBlocked ? MagpieTheme.red : MagpieTheme.textPrimary)

                Image(systemName: "chevron.right")
                    .font(.system(.caption2, weight: .semibold))
                    .foregroundStyle(MagpieTheme.textSecondary)
            }

            // 第二行：类型彩色圆点芯片 + 模型名（在 iPhone 窄屏下同样清晰不拥挤）
            HStack(spacing: 6) {
                if record.isBlocked {
                    Text(String(localized: "已拦截"))
                        .font(.system(.caption2, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(MagpieTheme.redSoft, in: Capsule())
                        .foregroundStyle(MagpieTheme.red)
                } else if let what = record.what, !what.isEmpty, what != "chat" {
                    Text(MaskingFormat.whatName(what))
                        .font(.system(.caption2, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(MagpieTheme.pill, in: Capsule())
                        .foregroundStyle(MagpieTheme.textSecondary)
                }

                ForEach(ranked.prefix(3), id: \.kind) { entry in
                    let dotColor = MaskingFormat.kindColor(entry.kind, in: summaryKinds)
                    HStack(spacing: 4) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 6, height: 6)
                        Text(MaskingFormat.kindName(entry.kind))
                            .font(.system(.caption2, weight: .medium))
                        Text("×\(MaskingFormat.compact(entry.count))")
                            .font(.system(.caption2, weight: .semibold))
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule()
                            .fill(entry.isHit ? MagpieTheme.accentSoft : MagpieTheme.cardSecondary)
                    )
                    .foregroundStyle(entry.isHit ? MagpieTheme.accent : MagpieTheme.textSecondary)
                }

                if ranked.count > 3 {
                    Text("+\(ranked.count - 3)")
                        .font(.system(.caption2, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(MagpieTheme.cardSecondary, in: Capsule())
                        .foregroundStyle(MagpieTheme.textSecondary)
                }

                Spacer(minLength: 4)

                if let model = record.model, !model.isEmpty {
                    Text(model)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(.leading, 46)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(record.isBlocked ? MagpieTheme.redSoft.opacity(0.18) : Color.clear)
        .contentShape(Rectangle())
    }

    // MARK: - 按值：高频脱敏值排行榜（对齐官方 maskValueList）

    @ViewBuilder
    private var topValuesBody: some View {
        let items = viewModel.filteredTopValues
        if summary == nil && viewModel.isLoading {
            ProgressView(String(localized: "加载中…"))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
        } else if items.isEmpty {
            emptyRecordsCard
        } else {
            let maxCount = max(1, items.first?.n ?? 1)
            let summaryKinds = summary?.kinds ?? []

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(String(localized: "脱敏最多"))
                        .font(.system(.caption, weight: .semibold))
                        .foregroundStyle(MagpieTheme.textSecondary)
                    Spacer()
                    Text(String(localized: "点击某项按该类型筛选请求"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
                .padding(.horizontal, 2)

                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let dotColor = MaskingFormat.kindColor(item.kind, in: summaryKinds)
                        let ratio = max(0.04, Double(item.n) / Double(maxCount))

                        Button {
                            viewModel.mode = .requests
                            viewModel.facet = .all
                            viewModel.kindFilter = item.kind
                            MagpieHaptics.light()
                            Task { if let client = app.client { await viewModel.reloadRecords(client: client) } }
                        } label: {
                            HStack(spacing: 10) {
                                Text(String(format: "%02d", index + 1))
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.textSecondary)
                                    .frame(width: 20, alignment: .leading)

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(MaskingFormat.shape(head: item.head, len: item.len))
                                            .font(.system(.caption, design: .monospaced, weight: .medium))
                                            .foregroundStyle(MagpieTheme.textPrimary)
                                            .lineLimit(1)
                                        Circle()
                                            .fill(dotColor)
                                            .frame(width: 6, height: 6)
                                        Text(MaskingFormat.kindName(item.kind))
                                            .font(.system(.caption))
                                            .foregroundStyle(MagpieTheme.textSecondary)
                                            .lineLimit(1)
                                    }

                                    HStack(spacing: 6) {
                                        Text(MaskingFormat.byName(item.by))
                                        Text("·")
                                        Text(String(localized: "\(MaskingFormat.compact(item.requests)) 次请求"))
                                        if let last = item.lastDate {
                                            Text("·")
                                            Text(MaskingFormat.relative(last))
                                        }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.textSecondary)
                                    .lineLimit(1)
                                }

                                Spacer(minLength: 6)

                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(MagpieTheme.cardSecondary)
                                        Capsule()
                                            .fill(dotColor.opacity(0.65))
                                            .frame(width: geo.size.width * CGFloat(ratio))
                                    }
                                }
                                .frame(width: 48, height: 5)

                                Text(MaskingFormat.compact(item.n))
                                    .font(.system(.caption, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                    .frame(minWidth: 28, alignment: .trailing)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if index < items.count - 1 {
                            Divider()
                                .background(MagpieTheme.borderSubtle)
                                .padding(.leading, 44)
                        }
                    }
                }
                .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(MagpieTheme.borderSubtle, lineWidth: 1)
                )
            }
        }
    }

    private var emptyRecordsCard: some View {
        VStack(spacing: 8) {
            Text(
                viewModel.hasActiveNarrowing
                    ? String(localized: "当前筛选条件下没有脱敏记录")
                    : String(localized: "还没有脱敏记录")
            )
            .font(.subheadline.weight(.medium))
            .foregroundStyle(MagpieTheme.textSecondary)

            if viewModel.hasActiveNarrowing {
                Button(String(localized: "清除筛选")) {
                    viewModel.facet = .all
                    viewModel.kindFilter = ""
                    viewModel.agentFilter = ""
                    viewModel.providerFilter = ""
                    viewModel.query = ""
                    Task { if let client = app.client { await viewModel.reloadRecords(client: client) } }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(MagpieTheme.accent)
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 1)
        )
    }

    // MARK: - 底部说明与操作栏（对齐截图页脚）

    private var footerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if viewModel.mode == .requests && viewModel.hasMore {
                Button {
                    Task { if let client = app.client { await viewModel.loadMore(client: client) } }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isLoadingMore {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.down.circle")
                        }
                        Text(String(localized: "加载更早的记录"))
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(MagpieTheme.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.vertical, 6)
                    .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isLoadingMore)
            }

            HStack(spacing: 10) {
                Text(String(localized: "记录只存在这台电脑上，保留 30 天，不含原值"))
                    .font(.system(.caption))
                    .foregroundStyle(MagpieTheme.textSecondary)
                Spacer(minLength: 6)
                if !viewModel.records.isEmpty || (summary?.requests ?? 0) > 0 {
                    Button(String(localized: "清空记录…")) {
                        onRequestClear()
                    }
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .buttonStyle(.plain)
                    .disabled(viewModel.isClearing)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func setAgentFilter(_ id: String) {
        viewModel.agentFilter = id
        MagpieHaptics.light()
        Task { if let client = app.client { await viewModel.reloadRecords(client: client) } }
    }

    private func setProviderFilter(_ id: String) {
        viewModel.providerFilter = id
        MagpieHaptics.light()
        Task { if let client = app.client { await viewModel.reloadRecords(client: client) } }
    }
}

// MARK: - 脱敏规则与导入导出快速设置 Sheet

private struct MaskingQuickSettingsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var viewModel: MaskingViewModel

    @State private var showingImportSheet = false
    @State private var importText = ""
    @State private var copiedNotice = false

    private var settings: SettingsDTO? { app.state?.settings }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(String(localized: "凭证与密钥（API Key / 私钥 / Token / 密码）"), isOn: binding("redact", settings?.redact ?? false))
                        .tint(MagpieTheme.green)
                    Toggle(String(localized: "个人信息 PII（邮箱 / 电话 / 证件 / 银行卡）"), isOn: binding("redactPersonal", settings?.redactPersonal ?? false))
                        .tint(MagpieTheme.green)
                    Toggle(String(localized: "保持密钥形状（同格式假密钥）"), isOn: binding("redactShape", settings?.redactShape ?? false))
                        .tint(MagpieTheme.green)
                    Toggle(String(localized: "本地模型识别（姓名与住址）"), isOn: binding("redactModel", settings?.redactModel ?? false))
                        .tint(MagpieTheme.green)
                    Toggle(String(localized: "自定义敏感词忽略大小写"), isOn: binding("redactWordsAnyCase", settings?.redactWordsAnyCase ?? false))
                        .tint(MagpieTheme.green)
                } header: {
                    Text(String(localized: "脱敏规则（即时生效）"))
                } footer: {
                    Text(String(localized: "更精细的本地模型下载、计算设备（GPU/CPU）及自定义正则规则可在「设置 › 隐私」中管理。"))
                }

                Section {
                    if let fp = settings?.maskingPrint, !fp.isEmpty {
                        LabeledContent(String(localized: "配置指纹")) {
                            Text(fp)
                                .font(.caption.monospaced())
                                .foregroundStyle(MagpieTheme.textSecondary)
                        }
                    }

                    if let set = settings?.maskingSet {
                        Button {
                            let enc = JSONEncoder()
                            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                            if let data = try? enc.encode(set),
                               let str = String(data: data, encoding: .utf8) {
                                UIPasteboard.general.string = str
                                copiedNotice = true
                                MagpieHaptics.success()
                            }
                        } label: {
                            Label(
                                copiedNotice ? String(localized: "已复制脱敏配置到剪贴板") : String(localized: "复制全部脱敏配置 JSON"),
                                systemImage: copiedNotice ? "checkmark" : "doc.on.doc"
                            )
                        }
                    }

                    Button {
                        viewModel.errorMessage = nil
                        showingImportSheet = true
                    } label: {
                        Label(String(localized: "导入全部脱敏配置…"), systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text(String(localized: "多机复用配置"))
                }
            }
            .navigationTitle(String(localized: "脱敏规则与配置"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .sheet(isPresented: $showingImportSheet) {
                NavigationStack {
                    Form {
                        Section {
                            TextEditor(text: $importText)
                                .font(.caption.monospaced())
                                .frame(minHeight: 180)
                        } header: {
                            Text(String(localized: "粘贴另一台 magpie 复制的脱敏配置 JSON"))
                        } footer: {
                            if let err = viewModel.errorMessage, !err.isEmpty {
                                Text(err).foregroundStyle(MagpieTheme.red)
                            } else {
                                Text(String(localized: "仅替换脱敏规则、词表与本地模型配置，不会改动密钥、提供方或端口。"))
                            }
                        }
                    }
                    .navigationTitle(String(localized: "导入全部脱敏设置"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(String(localized: "取消")) { showingImportSheet = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(String(localized: "导入")) {
                                guard let client = app.client else { return }
                                Task {
                                    if await viewModel.importMaskingSettings(client: client, text: importText) != nil {
                                        await app.refresh()
                                        importText = ""
                                        showingImportSheet = false
                                        MagpieHaptics.success()
                                    }
                                }
                            }
                            .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
        }
    }

    private func binding(_ key: String, _ current: Bool) -> Binding<Bool> {
        Binding(
            get: { current },
            set: { newValue in
                guard let client = app.client else { return }
                MagpieHaptics.light()
                Task {
                    if (try? await client.patchSettings(key: key, value: newValue)) != nil {
                        await app.refresh()
                    }
                }
            }
        )
    }
}

// MARK: - 试一试实时脱敏沙盒 Sheet

private struct MaskingTrySandboxSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var viewModel: MaskingViewModel

    @State private var sample = """
    curl https://api.example.com/v1 \\
      -H "Authorization: Bearer test-web-key-placeholder" \\
      -d '{"email":"sample@example.invalid","phone":"+1 415 555 0132"}'
    """

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(String(localized: "输入任意文本测试当前生效的脱敏规则；沙盒内容不会写入历史记录或内存。"))
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textSecondary)

                    TextEditor(text: $sample)
                        .font(.system(.caption, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 110)
                        .padding(10)
                        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(MagpieTheme.borderSubtle, lineWidth: 1)
                        )

                    Button {
                        Task { if let client = app.client { await viewModel.runPreview(client: client, text: sample) } }
                    } label: {
                        HStack {
                            Spacer()
                            if viewModel.isPreviewing {
                                ProgressView().controlSize(.small)
                            } else {
                                Label(String(localized: "运行脱敏预览"), systemImage: "wand.and.stars")
                                    .font(.subheadline.weight(.semibold))
                            }
                            Spacer()
                        }
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(MagpiePrimaryButtonStyle(tint: MagpieTheme.accent))
                    .disabled(viewModel.isPreviewing)

                    if let preview = viewModel.preview {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(String(localized: "发送给厂商的内容"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(MagpieTheme.textSecondary)
                                Spacer()
                                if preview.off == true {
                                    MagpieStatusChip(text: String(localized: "脱敏已关闭"), color: MagpieTheme.amber)
                                } else {
                                    MagpieStatusChip(
                                        text: String(localized: "\(preview.hits.count) 处替换"),
                                        color: preview.hits.isEmpty ? MagpieTheme.textSecondary : MagpieTheme.green
                                    )
                                }
                            }

                            Text(preview.text.isEmpty ? String(localized: "（没有内容）") : preview.text)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textPrimary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(MagpieTheme.borderSubtle, lineWidth: 1)
                                )

                            if !preview.hits.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(preview.hits) { hit in
                                            let c = MaskingFormat.kindColor(hit.kind, in: viewModel.summary?.kinds ?? [])
                                            HStack(spacing: 5) {
                                                Circle().fill(c).frame(width: 6, height: 6)
                                                Text(MaskingFormat.kindName(hit.kind))
                                                    .font(.system(.caption2, weight: .semibold))
                                                Text(MaskingFormat.byName(hit.by))
                                                    .font(.system(.caption2))
                                                    .foregroundStyle(MagpieTheme.textSecondary)
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(MagpieTheme.card, in: Capsule())
                                            .overlay(Capsule().stroke(MagpieTheme.borderSubtle, lineWidth: 0.7))
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if let err = viewModel.previewError, !err.isEmpty {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }
                .padding(16)
            }
            .magpiePageBackground()
            .navigationTitle(String(localized: "试一试脱敏预览"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
