import SwiftUI

enum LoopSection: String, CaseIterable, Identifiable {
    case decisions = "实时决策", prs = "PR 队列", deploy = "双机部署", lessons = "复盘日报", workflows = "编排任务", autoRoute = "自动路由"
    var id: Self { self }
}

enum LoopFilter: String, CaseIterable, Identifiable {
    case all = "全部 PR", reviewing = "审查中", merged = "已合并 / 部署", blocked = "拦截 / 熔断", promotion = "待晋升"
    var id: Self { self }
    func accepts(_ pr: LoopPR) -> Bool {
        switch self {
        case .all: true
        case .reviewing: pr.isReviewing
        case .merged: pr.isMerged
        case .blocked: pr.isBlocked
        case .promotion: false
        }
    }
}

struct LoopObservation: ViewModifier {
    let store: LoopStore
    @State private var id = UUID()
    @State private var visible = false
    @Environment(\.scenePhase) private var phase
    func body(content: Content) -> some View {
        content.onAppear { visible = true; store.observe(id, visible: phase == .active) }
            .onDisappear { visible = false; store.observe(id, visible: false) }
            .onChange(of: phase) { _, phase in store.observe(id, visible: visible && phase == .active) }
    }
}

struct LoopNodeStatus: View {
    let store: LoopStore
    var body: some View {
        HStack {
            if store.online { MagpiePulseDot(color: MagpieTheme.green) }
            else { Image(systemName: "circle.dashed").foregroundStyle(.secondary) }
            Text(store.active?.name ?? store.selected.title)
            Spacer()
            Text(store.statusText).font(.caption).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine)
    }
}

struct LoopBadge: View {
    let text: String
    var tint = MagpieTheme.accent
    var body: some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(tint)
            .padding(.horizontal, 9).padding(.vertical, 4).background(tint.opacity(0.12), in: Capsule())
    }
}

struct LoopCenterView: View {
    var store: LoopStore = .shared
    @State private var section = LoopSection.decisions
    @State private var filter = LoopFilter.all
    @State private var composing = false
    @State private var editing: LoopNodeRole?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MagpieNavigationContainer {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        nodesCard
                        if let message = store.message { Label(message, systemImage: "exclamationmark.circle").font(.callout) }
                        if store.active == nil {
                            ContentUnavailableView {
                                Label("连接 Loop 状态节点", systemImage: "server.rack")
                            } description: {
                                Text("添加\(store.selected.title)的服务地址和设备凭据，即可查看该节点的审查与发布进度。")
                            } actions: { Button("添加节点") { editing = store.selected }.buttonStyle(.borderedProminent) }
                            .magpieLiquidCard()
                        } else if let snapshot = store.snapshot {
                            LoopWorkflowStageCard(store: store, filter: filter, select: applyFilter)
                            segments
                            switch section {
                            case .workflows: LoopWorkflowsSection(store: store)
                            case .autoRoute: LoopAutoRoutingSection(routing: snapshot.magpieAutoRouting)
                            case .decisions:
                                LoopDecisionsList(decisions: snapshot.decisions) {
                                    withAnimation(MagpieMotion.snappy(reduceMotion: reduceMotion)) {
                                        proxy.scrollTo(LoopSection.decisions, anchor: .top)
                                    }
                                }
                                .id(LoopSection.decisions)
                            case .prs: LoopPRList(store: store, filter: filter)
                            case .deploy: LoopDeploymentsSection(store: store)
                            case .lessons: LoopLessonsAndDigestsSection(snapshot: snapshot, promotionsOnly: filter == .promotion)
                            }
                        } else if let cached = store.preview.rows {
                            OmniPreviewRows(rows: cached, reconnect: { store.refresh() })
                        } else if store.state == .loading || store.state == .retrying { ProgressView("读取节点快照") }
                    }.padding(16).magpieReadableContent()
                }
            }
            .magpiePageBackground().navigationTitle("自动循环")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if section == .workflows {
                        Button { composing = true } label: { Label("发起新编排任务", systemImage: "plus") }
                    }
                    Button { store.refresh() } label: { Label("刷新", systemImage: "arrow.clockwise") }.disabled(store.active == nil)
                    Button { editing = store.selected } label: { Label("节点设置", systemImage: "slider.horizontal.3") }
                }
            }
            .sheet(isPresented: $composing) { LoopWorkflowComposer(store: store) }
            .sheet(item: $editing) { role in LoopEndpointSheet(store: store, initialRole: role) }
        }.modifier(LoopObservation(store: store))
    }

    private var nodesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("状态节点", selection: Binding(get: { store.selected }, set: { role in
                MagpieHaptics.selection()
                withAnimation(MagpieMotion.snappy(reduceMotion: reduceMotion)) { store.select(role) }
            })) {
                ForEach(LoopNodeRole.allCases) { role in Text(role.title).tag(role) }
            }.pickerStyle(.segmented)
            LoopNodeStatus(store: store)
            LoopIPACountdown(store: store)
        }.magpieLiquidCard()
    }
    private var segments: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(LoopSection.allCases) { item in
                    Button {
                        MagpieHaptics.selection()
                        withAnimation(MagpieMotion.snappy(reduceMotion: reduceMotion)) { section = item; filter = .all }
                    } label: {
                        Text(item.rawValue).font(.subheadline.weight(.semibold)).padding(.vertical, 8).padding(.horizontal, 12)
                            .magpieLiquidCapsule(tint: section == item ? MagpieTheme.accent : nil)
                    }.buttonStyle(.plain).accessibilityAddTraits(section == item ? .isSelected : [])
                }
            }.padding(.vertical, 3)
        }
    }
    private func applyFilter(_ item: LoopFilter) {
        MagpieHaptics.selection()
        withAnimation(MagpieMotion.snappy(reduceMotion: reduceMotion)) {
            filter = item
            section = item == .promotion ? .lessons : .prs
        }
    }
}

private struct LoopIPACountdown: View {
    let store: LoopStore
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            LoopBadge(text: "7 天 IPA · " + store.ipaCountdown(at: clock.date), tint: MagpieTheme.cyan)
        }
    }
}
