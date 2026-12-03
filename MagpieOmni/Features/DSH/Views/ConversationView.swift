import SwiftUI
import DSHCore

/// One session's conversation, built and folded exactly as the desktop Chat does.
struct ConversationView: View {
    let sessionID: String
    @Environment(DSHDomainStore.self) private var model
    /// One route for every sheet. Twelve `isPresented` flags re-evaluated the whole body on each
    /// tap and could ask for two sheets in the same transaction.
    @State private var sheet: ConversationSheet?
    @State private var window = WindowedHistorySlice()
    @State private var atBottom = true

    enum ConversationSheet: Identifiable {
        case tool(ToolRow), interaction(PendingInteraction)
        case stats, goal, permissions, presets, subagents, files, git, terminals, jobs, queue
        var id: String {
            switch self {
            case .tool(let tool): "tool:" + tool.id
            case .interaction(let item): "interaction:" + item.id
            case .stats: "stats"
            case .goal: "goal"
            case .permissions: "permissions"
            case .presets: "presets"
            case .subagents: "subagents"
            case .files: "files"
            case .git: "git"
            case .terminals: "terminals"
            case .jobs: "jobs"
            case .queue: "queue"
            }
        }
    }

    private var row: SessionRow? { model.directory[sessionID] }
    private var status: SessionStatus { model.status(of: sessionID) }

    var body: some View {
        let turns = model.turns
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // Always offered while the server has more: the loaded window can be exactly
                    // full, which used to hide the only way to reach earlier turns.
                    HistoryHeader()
                    HistoryWindowControls(window: $window, count: turns.count) { withAnimation(.dsh()) { proxy.scrollTo("bottom", anchor: .bottom) } }
                    ForEach(window.visible(turns)) { turn in
                        TurnView(turn: turn, mode: model.displayMode, cwd: row?.cwd ?? "") { sheet = .tool($0) }
                            .padding(.bottom, 24)
                    }
                    if let error = model.followError {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(error, systemImage: "exclamationmark.circle")
                            Button("重新同步会话") { model.retryConversation() }.frame(minHeight: 44)
                        }
                        .font(DSHFont.meta).foregroundStyle(Theme.meta).padding(.vertical, 8)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { atBottom = true }
                        .onDisappear { atBottom = false }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.never)
            .onChange(of: turns.last) { _, _ in
                if atBottom { withAnimation(.dsh(0.16)) { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
            .overlay(alignment: .bottomTrailing) {
                if !atBottom && !turns.isEmpty {
                    Button { withAnimation(.dsh()) { proxy.scrollTo("bottom", anchor: .bottom) } } label: {
                        DSHIcon("chevron-down-outline")
                            .foregroundStyle(Theme.labelSecondary)
                            .frame(width: 40, height: 40)
                            .background(Theme.sheet, in: Circle())
                            .overlay(Circle().strokeBorder(Theme.borderL3, lineWidth: 0.5))
                            .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("回到底部")
                    .padding(.trailing, 12)
                    .padding(.bottom, 8)
                }
            }
            .overlay {
                if turns.isEmpty && model.followError == nil {
                    if model.hasSnapshot {
                        ContentUnavailableView("开始 DSH 对话", systemImage: "bubble.left.and.bubble.right", description: Text("输入任务、添加附件，或按住麦克风听写。"))
                            .foregroundStyle(Theme.meta)
                    } else if model.isOnline { ProgressView().controlSize(.regular) }
                    else { ConnectingPlaceholder() }
                }
            }
        }
        .background(Theme.bgBase)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                dock
                SessionComposer(sessionID: sessionID).id(sessionID)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarRole(.editor)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(row?.title ?? "新会话").font(.headline).foregroundStyle(Theme.labelPrimary).lineLimit(1)
                    Text(subtitle).font(DSHFont.caption).foregroundStyle(Theme.meta).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let row, model.canWrite { SessionActionMenu(session: row) }
                Menu {
                    Button { sheet = .stats } label: { Label("会话统计", systemImage: "chart.bar") }
                    Button { sheet = .goal } label: { Label("会话目标", systemImage: "target") }
                    Button { sheet = .permissions } label: { Label("会话权限", systemImage: "shield") }
                    Button { sheet = .presets } label: { Label("智能体预设", systemImage: "slider.horizontal.3") }
                    Button { sheet = .subagents } label: { Label("子任务", systemImage: "point.3.connected.trianglepath.dotted") }
                    Button { sheet = .files } label: { Label("工作区文件", systemImage: "folder") }
                    Button { sheet = .git } label: { Label("Git 变更", systemImage: "arrow.triangle.branch") }
                    Button { sheet = .terminals } label: { Label("终端", systemImage: "terminal") }
                    Button { sheet = .jobs } label: { Label("后台任务", systemImage: "list.bullet.rectangle") }
                    Button { sheet = .queue } label: { Label("排队消息", systemImage: "tray") }
                } label: {
                    Image(systemName: "info.circle").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("会话详情")
            }
        }
        .sheet(item: $sheet) { item in sheetContent(item) }
    }

    @ViewBuilder private func sheetContent(_ item: ConversationSheet) -> some View {
        switch item {
        case .tool(let tool): ToolDetailSheet(tool: tool, cwd: row?.cwd ?? "")
        case .interaction(let value): InteractionSheet(interaction: value)
        case .stats: SessionStatsSheet(sessionID: sessionID)
        case .goal: GoalSheet(sessionID: sessionID)
        case .permissions: PermissionSheet(sessionID: sessionID)
        case .presets: AgentPresetsSheet(sessionID: sessionID)
        case .subagents: SubagentsSheet(sessionID: sessionID)
        case .files: WorkspaceFilesSheet(sessionID: sessionID)
        case .git: GitChangesSheet(sessionID: sessionID)
        case .terminals: TerminalsSheet(sessionID: sessionID)
        case .jobs: BackgroundJobsSheet(sessionID: sessionID)
        case .queue: QueueSheet(sessionID: sessionID)
        }
    }

    private var subtitle: String {
        guard let row else { return "" }
        let name = row.workspaceName
        return name.isEmpty ? status.label : "\(name) · \(status.label)"
    }

    /// Bottom dock: a pending question or approval takes the place of the to-do panel.
    @ViewBuilder private var dock: some View {
        let pending = model.pending(for: sessionID)
        if let first = pending.first {
            VStack(spacing: 4) {
                Button { sheet = .interaction(first) } label: {
                    PendingCard(interaction: first, compact: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pending-interaction")
                if pending.count > 1 {
                    Menu("另外 \(pending.count - 1) 项待处理") {
                        ForEach(pending.dropFirst()) { item in Button(item.summary) { sheet = .interaction(item) } }
                    }
                    .font(DSHFont.meta).frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 8)
        } else if let row, !row.todoItems.isEmpty {
            TodoDock(items: row.todoItems, progress: row.todoProgress ?? "")
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
        }
    }
}

/// "加载更早" at the top of the loaded window.
struct HistoryHeader: View {
    @Environment(DSHDomainStore.self) private var model
    var body: some View {
        if model.transcript.hasMore {
            Group {
                switch model.history {
                case .loading:
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("载入历史…") }
                case .failed(let message):
                    Button { Task { await model.loadEarlier() } } label: { Text("历史加载失败：\(message)") }
                case .idle:
                    Button { Task { await model.loadEarlier() } } label: { Text("加载更早") }
                }
            }
            .font(DSHFont.meta)
            .foregroundStyle(Theme.meta)
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
    }
}

// MARK: - Turn

struct TurnView: View {
    let turn: Turn
    let mode: DisplayMode
    let cwd: String
    var attachmentSessionID: String? = nil
    /// Fold control owned by the caller (the subagent sheet). When nil the turn keeps its own
    /// state, so folding one turn no longer re-renders every turn in the conversation.
    private let externalOpen: Binding<Bool>?
    private let externalGroups: Binding<[String: Bool]>?
    @State private var open: Bool
    @State private var manual = false
    let onTool: (ToolRow) -> Void

    init(turn: Turn, mode: DisplayMode, cwd: String, attachmentSessionID: String? = nil,
         open: Binding<Bool>? = nil, groupOpen: Binding<[String: Bool]>? = nil,
         onTool: @escaping (ToolRow) -> Void) {
        self.turn = turn; self.mode = mode; self.cwd = cwd; self.attachmentSessionID = attachmentSessionID
        self.externalOpen = open; self.externalGroups = groupOpen; self.onTool = onTool
        _open = State(initialValue: open?.wrappedValue ?? !(turn.foldable && mode != .verbose))
    }

    private var isOpen: Bool { externalOpen?.wrappedValue ?? open }
    private var followsDefault: Bool { !(turn.foldable && mode != .verbose) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(turn.opening) { input in UserInputView(input: input, attachmentSessionID: attachmentSessionID).padding(.bottom, 10) }
            if showsControl {
                TurnControl(turn: turn, open: isOpen, collapsible: collapsible) {
                    manual = true
                    withAnimation(.dsh()) {
                        if let externalOpen { externalOpen.wrappedValue.toggle() } else { open.toggle() }
                    }
                }
                .padding(.bottom, 10)
            }
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                elementView(item)
                    .padding(.top, index == 0 ? 0 : gap(before: index))
            }
            if turn.outcome == .running {
                RunningIndicator(since: turn.startedAt).padding(.top, 12)
            }
            if case .failed(let message, let code) = turn.outcome {
                TurnErrorRow(message: message, code: code).padding(.top, visible.isEmpty ? 0 : 8)
            }
        }
        // Follow the display mode until the reader folds this turn by hand.
        .onChange(of: followsDefault) { _, value in
            if externalOpen == nil, !manual { open = value }
        }
    }

    // Verbose keeps the header without a collapse action; failed and stopped turns are never foldable.
    private var collapsible: Bool { turn.foldable && mode != .verbose }
    private var showsControl: Bool { turn.isClosed && (turn.hasProcess || !turn.controlLabel.isEmpty) && !turn.elements.isEmpty }

    /// Folding hides process groups and retries; every reply stays ("All replies", the desktop default).
    private var visible: [TurnElement] {
        guard collapsible && !isOpen else { return turn.elements }
        return turn.elements.filter {
            switch $0 { case .reply, .input: return true; case .group, .retry: return false }
        }
    }

    private func gap(before index: Int) -> CGFloat {
        if case .reply = visible[index - 1] { return 12 }
        return 6
    }

    @ViewBuilder private func elementView(_ element: TurnElement) -> some View {
        switch element {
        case .input(let input): UserInputView(input: input, attachmentSessionID: attachmentSessionID)
        case .reply(let reply): MarkdownView(text: reply.text)
        case .retry(let retry): RetryRowView(retry: retry, settled: turn.isClosed)
        case .group(let group):
            let running = !turn.isClosed
            ProcessGroupView(group: group, mode: mode, running: running, cwd: cwd,
                             open: externalGroups.map { groups in
                                 Binding(get: { groups.wrappedValue[group.id] ?? ProcessGroupView.defaultOpen(mode: mode, running: running) },
                                         set: { groups.wrappedValue[group.id] = $0 })
                             },
                             onTool: onTool)
        }
    }
}

/// Gives the bubble 82 % of the row it sits in. `containerRelativeFrame` measured the scroll
/// view instead, so on iPad landscape the bubble was sized against the screen and overflowed the
/// 720 pt conversation column.
private struct BubbleRow: Layout {
    var fraction: CGFloat = 0.82

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limited = proposal.width.map { ProposedViewSize(width: $0 * fraction, height: nil) } ?? ProposedViewSize(width: nil, height: nil)
        let size = subviews[0].sizeThatFits(limited)
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width * fraction
        let size = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        subviews[0].place(at: CGPoint(x: bounds.maxX, y: bounds.minY),
                          anchor: .topTrailing,
                          proposal: ProposedViewSize(width: width, height: size.height))
    }
}

struct UserInputView: View {
    let input: UserInput
    var attachmentSessionID: String? = nil
    @Environment(DSHDomainStore.self) private var model
    @State private var imageRef: JSON?
    var body: some View {
        switch input.kind {
        case .user:
            VStack(alignment: .trailing, spacing: 6) {
                BubbleRow {
                    Text(input.text.isEmpty && input.attachments > 0 ? "[\(input.attachments) 个附件]" : input.text)
                        .font(DSHFont.content)
                        .foregroundStyle(Theme.labelPrimary)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 16)
                        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(input.attachmentBlocks.enumerated()), id: \.offset) { _, block in
                    let ref = block["attachment"]
                    let photo = block["type"].string == "image"
                    let name = ref["name"].string.isEmpty ? (photo ? "图片附件" : "文件附件") : ref["name"].string
                    if photo {
                        Button { imageRef = ref } label: {
                            Label(name, systemImage: "photo").font(DSHFont.meta).lineLimit(1)
                                .padding(.horizontal, 12).frame(minHeight: 44)
                                .background(Theme.bubble, in: Capsule())
                        }.buttonStyle(.plain).disabled(!model.isOnline)
                    } else {
                        Label(name, systemImage: "doc").font(DSHFont.meta).foregroundStyle(Theme.meta)
                            .lineLimit(1).padding(.trailing, 4)
                    }
                }
                Text(MessageTime.label(input.time))
                    .font(DSHFont.meta).monospacedDigit()
                    .foregroundStyle(Theme.meta)
                    .padding(.trailing, 4)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .sheet(isPresented: Binding(get: { imageRef != nil }, set: { if !$0 { imageRef = nil } })) {
                if let imageRef, let sessionID = attachmentSessionID ?? model.selection { ImageAttachmentSheet(reference: imageRef, sessionID: sessionID) }
            }
        case .trigger(let label):
            HStack(spacing: 6) {
                DSHIcon("sparkle")
                Text(label).lineLimit(1)
                if !input.text.isEmpty {
                    SeparatorDot()
                    Text(input.text.split(separator: "\n").first.map(String.init) ?? "").lineLimit(1)
                }
            }
            .font(DSHFont.secondary)
            .foregroundStyle(Theme.process)
            .frame(minHeight: 44, alignment: .leading)
        }
    }
}

/// "已完成，用时 6秒" with its chevron and hairline.
struct TurnControl: View {
    let turn: Turn
    let open: Bool
    let collapsible: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                (Text(turn.controlLabel) + DurationText.text(turn.durationLabel ?? ""))
                    .lineLimit(1)
                if collapsible { DSHIcon(open ? "chevron-up-outline" : "chevron-down-outline") }
                Spacer(minLength: 0)
            }
            .font(DSHFont.content)
            .foregroundStyle(Theme.process)
            .frame(height: 44)
            .overlay(alignment: .bottom) { Hairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!collapsible)
        .accessibilityIdentifier("turn-control")
        .accessibilityValue(collapsible ? (open ? "已展开" : "已收起") : "")
    }
}

/// "深度求索中，用时 1分12秒 ···"
struct RunningIndicator: View {
    let since: Int?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 6) {
                LoadingIcon()
                Text(Elapsed.running(since: since, now: Int(context.date.timeIntervalSince1970 * 1000)))
                    .monospacedDigit()
            }
            .font(DSHFont.secondary)
            .foregroundStyle(Theme.deepDiving)
        }
        .accessibilityElement(children: .combine)
    }
}

struct RetryRowView: View {
    let retry: RetryRow
    let settled: Bool
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.dsh(0.12)) { open.toggle() } } label: {
                HStack(spacing: 7) {
                    Text(retry.status(settled: settled)).monospacedDigit()
                    DSHIcon(open ? "chevron-up-outline" : "chevron-down-outline", size: 14)
                }
                .font(DSHFont.secondary)
                .foregroundStyle(Theme.process)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 2) {
                    if !retry.failure.isEmpty {
                        (Text("失败原因：").foregroundColor(Theme.labelSecondary) + Text(retry.failure))
                    }
                    (Text("重试延迟：").foregroundColor(Theme.labelSecondary) + Text(String(format: "%.1fs", Double(retry.delayMs) / 1000)))
                }
                .font(DSHFont.meta)
                .foregroundStyle(Theme.process)
                .padding(.leading, 14)
                .padding(.bottom, 6)
            }
        }
    }
}

/// Red dot, "本轮运行失败", the provider message and its code.
struct TurnErrorRow: View {
    let message: String
    let code: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(Theme.error).frame(width: 8, height: 8).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            VStack(alignment: .leading, spacing: 2) {
                (Text("本轮运行失败  ").fontWeight(.semibold).foregroundColor(Theme.error)
                 + Text(message).foregroundColor(Theme.labelSecondary))
                    .font(DSHFont.secondary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                if !code.isEmpty {
                    Text(code).font(.system(.footnote, design: .monospaced)).foregroundStyle(Theme.meta)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
