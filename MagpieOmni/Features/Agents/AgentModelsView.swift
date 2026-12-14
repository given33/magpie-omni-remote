import SwiftUI

/// per-Agent 模型列表：对齐官方「Showing n / m models」面板。
/// All / Shown / Order 三个视图，点按即时保存；支持仅我选的、隐藏自带模型、
/// 全部显示/隐藏与自定义顺序。
struct AgentModelsView: View {
    let agentID: String

    @Environment(AppModel.self) private var app
    @State private var viewModel = AgentModelsViewModel()
    @State private var mode: Mode = .all
    @State private var groupByMaker = false
    @State private var searchText = ""
    @State private var editMode: EditMode = .inactive

    enum Mode: String, CaseIterable, Identifiable {
        case all
        case shown
        case order

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return String(localized: "全部")
            case .shown: return String(localized: "已显示")
            case .order: return String(localized: "顺序")
            }
        }
    }

    private var agentName: String {
        app.state?.agents.first { $0.id == agentID }?.name ?? agentID
    }

    private var filteredModels: [AgentModelDTO] {
        var list = viewModel.models
        if mode == .shown {
            list = list.filter { !$0.isHidden }
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return list }
        return list.filter {
            $0.displayName.localizedCaseInsensitiveContains(query)
                || $0.id.localizedCaseInsensitiveContains(query)
                || $0.groupName.localizedCaseInsensitiveContains(query)
        }
    }

    private var hasMakers: Bool {
        viewModel.models.contains { !($0.maker ?? "").isEmpty }
    }

    private var groupedModels: [(group: String, models: [AgentModelDTO])] {
        let dict = Dictionary(grouping: filteredModels) { model in
            (groupByMaker && hasMakers) ? model.makerGroupName : model.groupName
        }
        return dict.keys.sorted().map { key in
            let items = dict[key]!.sorted { a, b in
                if !viewModel.isOrdered {
                    let ra = a.released ?? ""
                    let rb = b.released ?? ""
                    if ra != rb {
                        if ra.isEmpty { return false }
                        if rb.isEmpty { return true }
                        return ra > rb
                    }
                }
                return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            }
            return (key, items)
        }
    }

    private var orderedModels: [AgentModelDTO] {
        let byID = Dictionary(filteredModels.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let order = viewModel.orderedList(visibleIDs: [])
        return order.compactMap { byID[$0] }
    }

    private var visibleCount: Int {
        viewModel.models.filter { !$0.isHidden }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $mode) {
                ForEach(Mode.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            HStack {
                Text(String(localized: "显示 \(visibleCount) / \(viewModel.models.count) 个模型"))
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.textSecondary)
                if viewModel.only {
                    MagpieStatusChip(text: String(localized: "仅我选的"), color: MagpieTheme.accent)
                }
                if viewModel.ownHidden {
                    MagpieStatusChip(text: String(localized: "已隐藏自带"), color: MagpieTheme.amber)
                }
                Spacer()
                if viewModel.isSaving {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)

            if viewModel.isLoading && viewModel.models.isEmpty {
                ProgressView(String(localized: "读取模型列表…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredModels.isEmpty {
                ContentUnavailableView(
                    String(localized: "没有匹配的模型"),
                    systemImage: "square.grid.2x2",
                    description: Text(String(localized: "换一个关键词，或把视图切到「全部」。"))
                )
                .frame(maxHeight: .infinity)
            } else {
                modelList
            }

            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
        .magpiePageBackground()
        .navigationTitle(String(localized: "模型列表"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: String(localized: "搜索模型或提供方…"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Toggle(String(localized: "仅我选的模型"), isOn: Binding(
                        get: { viewModel.only },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { await viewModel.setOnly(client: client, agentID: agentID, on: on) }
                        }
                    ))

                    if viewModel.only {
                        Toggle(String(localized: "自动加入提供商勾选的模型"), isOn: Binding(
                            get: { viewModel.joins },
                            set: { on in
                                guard let client = app.client else { return }
                                Task { await viewModel.setJoins(client: client, agentID: agentID, joins: on) }
                            }
                        ))
                    }

                    Toggle(String(localized: "隐藏 Agent 自带模型"), isOn: Binding(
                        get: { viewModel.ownHidden },
                        set: { on in
                            guard let client = app.client else { return }
                            Task { await viewModel.setOwnHidden(client: client, agentID: agentID, on: on) }
                        }
                    ))

                    if hasMakers && mode != .order {
                        Toggle(String(localized: "按模型厂商分组"), isOn: $groupByMaker)
                    }

                    Divider()

                    Button(String(localized: "全部显示")) {
                        showAll()
                    }
                    Button(String(localized: "全部隐藏")) {
                        hideAll()
                    }
                    Button(String(localized: "恢复默认顺序")) {
                        guard let client = app.client else { return }
                        Task { await viewModel.setOrder(client: client, agentID: agentID, order: []) }
                    }

                    Divider()

                    Button(String(localized: "重新检测")) {
                        load()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }

            if mode == .order {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                }
            }
        }
        .environment(\.editMode, $editMode)
        .onChange(of: mode) { _, newMode in
            editMode = newMode == .order ? .active : .inactive
        }
        .task {
            if viewModel.models.isEmpty { load() }
        }
        .refreshable {
            if let client = app.client {
                await viewModel.load(client: client, agentID: agentID)
            }
        }
    }

    @ViewBuilder
    private var modelList: some View {
        if mode == .order {
            List {
                Section {
                    ForEach(orderedModels) { model in
                        row(model)
                            .deleteDisabled(true)
                    }
                    .onMove { source, destination in
                        viewModel.moveOrder(
                            from: source,
                            to: destination,
                            visibleIDs: orderedModels.map(\.id)
                        )
                        saveOrder()
                    }
                } footer: {
                    Text(String(localized: "顺序决定这个 Agent 的模型选择器里的排列。"))
                }
            }
            .scrollContentBackground(.hidden)
            .listStyle(.insetGrouped)
        } else {
            List {
                ForEach(groupedModels.indices, id: \.self) { index in
                    let section = groupedModels[index]
                    Section(section.group) {
                        ForEach(section.models) { model in
                            row(model)
                        }
                    }
                }

                if !viewModel.leftOut.isEmpty {
                    Section {
                        ForEach(viewModel.leftOut) { item in
                            HStack(spacing: 10) {
                                MagpieIconView(
                                    icon: item.icon ?? item.id,
                                    name: item.name,
                                    size: 22,
                                    cornerRadius: 5
                                )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(MagpieTheme.textPrimary)
                                    let viaText = item.via.joined(separator: "、")
                                    Text(
                                        viaText.isEmpty
                                            ? String(localized: "仅经路由组提供 (\(item.models.count) 个模型)")
                                            : String(localized: "通过路由组「\(viaText)」提供 (\(item.models.count) 个模型)")
                                    )
                                    .font(.caption2)
                                    .foregroundStyle(MagpieTheme.textSecondary)
                                }
                            }
                        }
                    } header: {
                        Text(String(localized: "未直接列出的提供商"))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .listStyle(.insetGrouped)
        }
    }

    private func row(_ model: AgentModelDTO) -> some View {
        Button {
            if model.isOff { return }
            toggle(model)
        } label: {
            HStack(spacing: 11) {
                MagpieIconView(
                    icon: model.icon ?? model.logo,
                    name: model.groupName,
                    size: 26,
                    cornerRadius: 6
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(model.displayName)
                            .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                            .foregroundStyle((model.isHidden || model.isOff) ? MagpieTheme.textMuted : MagpieTheme.textPrimary)
                            .lineLimit(1)
                        if model.isOff {
                            MagpieStatusChip(text: String(localized: "全局已关"), color: MagpieTheme.amber)
                        }
                        if model.inUse == true {
                            MagpieStatusChip(text: String(localized: "使用中"), color: MagpieTheme.green)
                        }
                        if model.own == true {
                            MagpieStatusChip(text: String(localized: "自带"), color: MagpieTheme.cyan)
                        }
                        if model.isKept == true {
                            MagpieStatusChip(
                                text: (model.kept?.isEmpty == false) ? model.kept!.joined(separator: "/") : String(localized: "已保留"),
                                color: MagpieTheme.purple
                            )
                        }
                    }
                    HStack(spacing: 6) {
                        Text(model.id)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textSecondary)
                            .lineLimit(1)
                        if let context = model.context, context > 0 {
                            Text(UsageDTO.formatTokens(context))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textSecondary.opacity(0.85))
                        }
                        if let released = model.released, !released.isEmpty {
                            Text(released)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(MagpieTheme.textSecondary.opacity(0.75))
                        }
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: (model.isHidden || model.isOff) ? "circle" : "checkmark.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle((model.isHidden || model.isOff) ? MagpieTheme.textMuted.opacity(0.4) : MagpieTheme.accent)
            }
            .contentShape(Rectangle())
            .opacity(model.isOff ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .disabled(model.isOff)
    }

    private func toggle(_ model: AgentModelDTO) {
        guard let client = app.client else { return }
        Task {
            if viewModel.only {
                var shown = Set(viewModel.models.filter { !$0.isHidden }.map(\.id))
                if shown.contains(model.id) {
                    shown.remove(model.id)
                } else {
                    shown.insert(model.id)
                }
                await viewModel.setShown(client: client, agentID: agentID, shown: Array(shown).sorted())
            } else {
                if model.isHidden && model.isKept == true {
                    await viewModel.widen(client: client, agentID: agentID, ids: [model.id])
                }
                var hidden = Set(viewModel.models.filter { $0.isHidden }.map(\.id))
                if hidden.contains(model.id) {
                    hidden.remove(model.id)
                } else {
                    hidden.insert(model.id)
                }
                await viewModel.setHidden(client: client, agentID: agentID, hidden: Array(hidden).sorted())
            }
        }
    }

    private func showAll() {
        guard let client = app.client else { return }
        Task {
            if viewModel.only {
                await viewModel.setShown(
                    client: client,
                    agentID: agentID,
                    shown: viewModel.models.map(\.id).sorted()
                )
            } else {
                await viewModel.widen(
                    client: client,
                    agentID: agentID,
                    ids: viewModel.models.map(\.id)
                )
                await viewModel.setHidden(client: client, agentID: agentID, hidden: [])
            }
        }
    }

    private func hideAll() {
        guard let client = app.client else { return }
        Task {
            if viewModel.only {
                await viewModel.setShown(client: client, agentID: agentID, shown: [])
            } else {
                await viewModel.setHidden(
                    client: client,
                    agentID: agentID,
                    hidden: viewModel.models.map(\.id).sorted()
                )
            }
        }
    }

    private func saveOrder() {
        guard let client = app.client else { return }
        Task {
            await viewModel.setOrder(
                client: client,
                agentID: agentID,
                order: viewModel.orderedList(visibleIDs: [])
            )
        }
    }

    private func load() {
        guard let client = app.client else { return }
        Task { await viewModel.load(client: client, agentID: agentID) }
    }
}
