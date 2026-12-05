import SwiftUI

/// 可搜索的模型/字段选择器（全局复用）。点选项即写入，支持输入列表外的自定义值。
struct ModelPickerView: View {
    let agentID: String
    let fieldKey: String

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel = AgentsViewModel()
    @State private var searchText = ""

    private var agent: AgentDTO? { app.state?.agents.first { $0.id == agentID } }
    private var field: FieldDTO? {
        agent?.fields.first { $0.key == fieldKey } ?? agent?.own?.first { $0.key == fieldKey }
    }
    private nonisolated static let effortOrder = ["off", "none", "minimal", "low", "medium", "high", "xhigh", "max"]

    private var isEffortField: Bool {
        guard let field else { return false }
        let key = field.key.lowercased()
        let label = field.label.lowercased()
        return key == "effort" || key.hasSuffix("_effort") || label == "effort" || label == "thinking" || label.contains("effort")
    }

    private var options: [ModelOption] {
        guard let field, let state = app.state else { return [] }
        let raw = state.options(for: field)
        guard isEffortField else { return raw }
        return Self.orderedEffortOptions(raw, currentValue: field.value)
    }

    /// 对齐 upstream `levelOrder` / `effortStops`：推理档按从低到高排列，当前未在列表内的值也插回其对应档位。
    nonisolated static func orderedEffortOptions(_ options: [ModelOption], currentValue: String) -> [ModelOption] {
        var ranked = options.filter { effortOrder.contains($0.value.lowercased()) }
        ranked.sort {
            (effortOrder.firstIndex(of: $0.value.lowercased()) ?? Int.max)
                < (effortOrder.firstIndex(of: $1.value.lowercased()) ?? Int.max)
        }
        var iter = ranked.makeIterator()
        var ordered = options.map { opt -> ModelOption in
            effortOrder.contains(opt.value.lowercased()) ? (iter.next() ?? opt) : opt
        }
        let cur = currentValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cur.isEmpty, !ordered.contains(where: { $0.value == cur }) else { return ordered }
        let held = ModelOption(value: cur, label: cur, note: String(localized: "当前值"))
        if let rank = effortOrder.firstIndex(of: cur.lowercased()) {
            if let idx = ordered.firstIndex(where: {
                guard let r = effortOrder.firstIndex(of: $0.value.lowercased()) else { return false }
                return r > rank
            }) {
                ordered.insert(held, at: idx)
            } else {
                ordered.append(held)
            }
        } else {
            ordered.insert(held, at: 0)
        }
        return ordered
    }

    private var unservedGroups: [UnservedGroupDTO] {
        let all = field?.unserved ?? []
        guard !searchText.isEmpty else { return all }
        let query = searchText.lowercased()
        return all.filter {
            $0.label.lowercased().contains(query)
                || $0.ref.lowercased().contains(query)
                || $0.value.lowercased().contains(query)
                || $0.why.lowercased().contains(query)
        }
    }

    private var filtered: [ModelOption] {
        guard !searchText.isEmpty else { return options }
        let query = searchText.lowercased()
        return options.filter {
            $0.value.lowercased().contains(query)
                || ($0.label?.lowercased().contains(query) ?? false)
        }
    }

    /// 输入了列表中不存在的值时，提供「使用自定义值」入口。
    private var customValue: String? {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let exact = options.contains { $0.value == trimmed }
        return exact ? nil : trimmed
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let error = viewModel.saveError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(error)
                    }
                    .font(.subheadline)
                    .foregroundStyle(MagpieTheme.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .magpieCard()
                }

                if let customValue {
                    Button {
                        select(customValue)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(MagpieTheme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(localized: "使用输入值"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                Text(customValue)
                                    .font(.caption)
                                    .foregroundStyle(MagpieTheme.accent)
                            }
                            Spacer()
                        }
                        .magpieCard()
                    }
                    .buttonStyle(.plain)
                }

                if isEffortField && !options.isEmpty {
                    T4ReasoningEffortSlider(
                        stops: options.map { T4EffortStop(id: $0.value, label: $0.displayName) },
                        selectedID: field?.value ?? options.first?.value ?? "",
                        onSelect: { select($0) }
                    )
                    .magpieCard(padding: 14, cornerRadius: 18)
                }

                // 选项列表
                VStack(spacing: 0) {
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, option in
                        Button {
                            select(option.value)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.displayName)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(option.value == field?.value ? MagpieTheme.accent : MagpieTheme.textPrimary)

                                    if !option.value.isEmpty && option.label != nil {
                                        Text(option.value)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.textSecondary)
                                    }
                                    if let note = option.note, !note.isEmpty {
                                        Text(note)
                                            .font(.caption2)
                                            .foregroundStyle(MagpieTheme.textSecondary)
                                    }

                                    let refKey = option.ref ?? option.value
                                    let speedText = viewModel.modelSpeeds[refKey]?.compactSummary
                                    let loadText = viewModel.modelLoads.loadLabel(for: refKey)
                                    let dynamicTag = viewModel.modelLoads.tagLabel(for: refKey) ?? option.tag
                                    if speedText != nil || loadText != nil || (dynamicTag?.isEmpty == false) || option.free == true || option.zero == true {
                                        HStack(spacing: 6) {
                                            if option.free == true || option.zero == true {
                                                MagpieStatusChip(text: String(localized: "免费"), color: MagpieTheme.green)
                                            }
                                            if let speedText {
                                                MagpieStatusChip(text: speedText, color: MagpieTheme.cyan)
                                            }
                                            if let loadText {
                                                MagpieStatusChip(text: String(localized: "负载 \(loadText)"), color: MagpieTheme.amber)
                                            }
                                            if let dynamicTag, !dynamicTag.isEmpty {
                                                MagpieStatusChip(text: dynamicTag, color: MagpieTheme.textMuted)
                                            }
                                        }
                                        .padding(.top, 2)
                                    }
                                }
                                Spacer()
                                if let fastFor = option.fastFor, !fastFor.isEmpty, let ref = option.ref, !ref.isEmpty {
                                    Button {
                                        cycleFastTier(forAgent: fastFor, option: option, ref: ref)
                                    } label: {
                                        let label: String = {
                                            if option.ultra == true { return "Ultra" }
                                            if option.fast == true { return "Fast" }
                                            return String(localized: "标准")
                                        }()
                                        let color: Color = option.ultra == true
                                            ? MagpieTheme.amber
                                            : (option.fast == true ? MagpieTheme.green : MagpieTheme.textMuted)
                                        Label(label, systemImage: "bolt.fill")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(color)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(color.opacity(0.12), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                                if option.value == field?.value {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(MagpieTheme.accent)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(option.value == field?.value ? MagpieTheme.accentSoft.opacity(0.3) : Color.clear)
                        }
                        .buttonStyle(.plain)

                        if index < filtered.count - 1 {
                            Divider()
                                .background(MagpieTheme.borderSubtle)
                        }
                    }
                }
                .magpieCard(padding: 0)

                // 未提供的路由组（upstream field.unserved）
                if !unservedGroups.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "未在此列表中的路由组"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            ForEach(Array(unservedGroups.enumerated()), id: \.element.id) { index, item in
                                if item.isPickable {
                                    Button {
                                        selectUnserved(item)
                                    } label: {
                                        unservedRowContent(item)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    unservedRowContent(item)
                                        .opacity(0.6)
                                }

                                if index < unservedGroups.count - 1 {
                                    Divider()
                                        .background(MagpieTheme.borderSubtle)
                                }
                            }
                        }
                        .magpieCard(padding: 0)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .padding(.bottom, 28)
            .magpieReadableContent()
        }
        .magpiePageBackground()
        .searchable(text: $searchText, prompt: String(localized: "搜索模型或配置…"))
        .navigationTitle(field.map { MagpieFieldFormat.displayTitle(for: $0) } ?? String(localized: "选择模型"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if viewModel.isSaving {
                ProgressView(String(localized: "正在应用…"))
                    .padding(20)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .task {
            guard !isEffortField, let client = app.client else { return }
            await viewModel.loadSpeedsAndLoads(client: client)
        }
    }

    @ViewBuilder
    private func unservedRowContent(_ item: UnservedGroupDTO) -> some View {
        HStack(spacing: 12) {
            if let firstIcon = item.icons?.first, !firstIcon.isEmpty {
                MagpieIconView(icon: firstIcon, name: item.label, size: 22, cornerRadius: 5)
            } else {
                Image(systemName: item.isPickable ? "square.stack.3d.up" : "eye.slash")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(item.isPickable ? MagpieTheme.accent : MagpieTheme.textMuted)
                    .frame(width: 22)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.label)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(item.isPickable ? MagpieTheme.textPrimary : MagpieTheme.textSecondary)
                    if item.isPickable {
                        MagpieStatusChip(text: String(localized: "可重新显示"), color: MagpieTheme.accent)
                    }
                }
                if !item.ref.isEmpty {
                    Text(item.ref)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
                if !item.why.isEmpty {
                    Text(item.why)
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private func cycleFastTier(forAgent: String, option: ModelOption, ref: String) {
        guard let client = app.client else { return }
        let nextFast: Bool
        let nextUltra: Bool
        if option.ultra == true {
            nextFast = false
            nextUltra = false
        } else if option.fast == true {
            if option.ultraOk == true {
                nextFast = true
                nextUltra = true
            } else {
                nextFast = false
                nextUltra = false
            }
        } else {
            nextFast = true
            nextUltra = false
        }
        Task {
            _ = await viewModel.setAgentFast(
                client: client,
                app: app,
                forAgent: forAgent,
                ref: ref,
                fast: nextFast,
                ultra: nextUltra
            )
        }
    }

    private func select(_ value: String) {
        guard let client = app.client else { return }
        Task {
            if await viewModel.pick(client: client, app: app, agentID: agentID, fieldKey: fieldKey, value: value) {
                dismiss()
            }
        }
    }

    private func selectUnserved(_ item: UnservedGroupDTO) {
        guard let client = app.client else { return }
        Task {
            if await viewModel.showAndPick(
                client: client,
                app: app,
                agentID: agentID,
                fieldKey: fieldKey,
                ref: item.ref,
                value: item.value
            ) {
                dismiss()
            }
        }
    }
}


// MARK: - t4code Capsule Reasoning Power Slider & EffortGlyph

struct T4EffortStop: Identifiable, Equatable {
    let id: String
    let label: String
}

/// 1:1 port of t4code EffortGlyph (4 rising vertical bars, 2pt wide, 4pt step, no sparkle icons).
struct T4EffortGlyph: View {
    let levelID: String
    let activeCount: Int
    private let heights: [CGFloat] = [4, 6.5, 9.5, 12.5]

    init(levelID: String) {
        self.levelID = levelID
        let id = levelID.lowercased()
        if ["none", "off"].contains(id) { activeCount = 0 }
        else if ["minimal", "low"].contains(id) { activeCount = 1 }
        else if ["medium", "default", "normal"].contains(id) { activeCount = 2 }
        else if ["high"].contains(id) { activeCount = 3 }
        else { activeCount = 4 }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(index < activeCount ? Color.primary : Color.primary.opacity(0.24))
                    .frame(width: 2, height: heights[index])
            }
        }
        .frame(height: 14, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// 1:1 port of t4code ComposerModelEffort Capsule Reasoning Power Slider (neutral / cobalt / prism tiers).
struct T4ReasoningEffortSlider: View {
    let stops: [T4EffortStop]
    let selectedID: String
    let onSelect: (String) -> Void

    private enum PowerTier { case neutral, cobalt, prism }

    private var selectedIndex: Int {
        stops.firstIndex { $0.id.caseInsensitiveCompare(selectedID) == .orderedSame } ?? 0
    }

    private var tier: PowerTier {
        let id = selectedID.lowercased()
        let prismIDs: Set<String> = ["max", "ultra", "ultracode", "ultrathink"]
        let cobaltIDs: Set<String> = ["high", "xhigh", "extra_high", "extra-high", "extrahigh"]
        if prismIDs.contains(id) || (stops.count >= 4 && selectedIndex == stops.count - 1 && !cobaltIDs.contains(id)) {
            return .prism
        }
        if cobaltIDs.contains(id) || (stops.count > 1 && Double(selectedIndex) / Double(stops.count - 1) >= 0.65) {
            return .cobalt
        }
        return .neutral
    }

    private var fillFraction: CGFloat {
        guard stops.count > 1 else { return 1 }
        let ratio = CGFloat(selectedIndex) / CGFloat(stops.count - 1)
        let id = selectedID.lowercased()
        if selectedIndex == 0 && (id == "none" || id == "off") { return 0.14 }
        return 0.24 + ratio * 0.76
    }

    private var fillStyle: LinearGradient {
        switch tier {
        case .neutral:
            return LinearGradient(
                colors: [Color.secondary.opacity(0.35), Color.secondary.opacity(0.52)],
                startPoint: .leading, endPoint: .trailing
            )
        case .cobalt:
            return LinearGradient(
                colors: [Color(red: 0.23, green: 0.51, blue: 0.96), Color(red: 0.15, green: 0.39, blue: 0.92)],
                startPoint: .leading, endPoint: .trailing
            )
        case .prism:
            return LinearGradient(
                colors: [
                    Color(red: 0.39, green: 0.40, blue: 0.95),
                    Color(red: 0.93, green: 0.28, blue: 0.60),
                    Color(red: 0.02, green: 0.71, blue: 0.83),
                ],
                startPoint: .leading, endPoint: .trailing
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                T4EffortGlyph(levelID: selectedID)
                Text(String(localized: "推理强度"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textSecondary)
                Spacer()
                Text(stops.indices.contains(selectedIndex) ? stops[selectedIndex].label : selectedID)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textPrimary)
            }

            GeometryReader { geo in
                let trackWidth = max(geo.size.width, 1)
                let fillWidth = max(26, trackWidth * fillFraction)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 26)

                    Capsule()
                        .fill(fillStyle)
                        .frame(width: fillWidth, height: 26)
                        .overlay(alignment: .trailing) {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 20, height: 20)
                                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                                .padding(.trailing, 3)
                        }
                        .animation(.spring(response: 0.24, dampingFraction: 0.82), value: selectedIndex)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { value in
                            guard !stops.isEmpty else { return }
                            let ratio = min(max(value.location.x / trackWidth, 0), 1)
                            let idx = Int(round(ratio * CGFloat(max(stops.count - 1, 0))))
                            let chosen = stops[min(max(idx, 0), stops.count - 1)]
                            if chosen.id != selectedID {
                                MagpieHaptics.light()
                                onSelect(chosen.id)
                            }
                        }
                )
            }
            .frame(height: 26)

            HStack(spacing: 4) {
                ForEach(stops) { stop in
                    Button {
                        if stop.id != selectedID {
                            MagpieHaptics.light()
                            onSelect(stop.id)
                        }
                    } label: {
                        Text(stop.label)
                            .font(.system(size: 11, weight: stop.id.caseInsensitiveCompare(selectedID) == .orderedSame ? .semibold : .regular))
                            .foregroundStyle(stop.id.caseInsensitiveCompare(selectedID) == .orderedSame ? MagpieTheme.textPrimary : MagpieTheme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
