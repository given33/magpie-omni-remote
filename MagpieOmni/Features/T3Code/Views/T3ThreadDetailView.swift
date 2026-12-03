import SwiftUI
import T3MobileCore

struct T3ThreadDetailView: View {
    let id: String
    @Environment(T3DomainStore.self) private var store
    @State private var window = WindowedHistorySlice()
    @State private var sheet: Panel?
    @State private var liveBranch: String?
    @State private var dirty: Bool?
    @State private var worktreeCount: Int?
    @State private var vcsProblem: String?
    @State private var worktreeProblem: String?
    @State private var problem: String?
    private enum Panel: String, Identifiable { case diff, files, terminal, handoff; var id: Self { self } }
    /// DSH user-bubble ceiling (82 % of the 720 pt readable column).
    private static let bubbleMaxWidth: CGFloat = 590
    private var project: T3Project? { store.projects.first { $0.id == store.projection?.thread.projectId } }
    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if store.connected != nil, let p = store.projection, p.thread.id == id {
                    header(p)
                    HistoryWindowControls(window: $window, count: p.messages.count) {
                        if let latest = p.messages.last { withAnimation { proxy.scrollTo(latest.id, anchor: .bottom) } }
                    }
                    ForEach(window.visible(p.messages)) { message in messageRow(message) }
                    ForEach(p.nodes.filter { !["root_turn", "assistant_message", "user_message"].contains($0.kind) }) { tool in toolCard(tool) }
                    ForEach(Array(p.subagents.enumerated()), id: \.offset) { _, child in subagentCard(child) }
                    ForEach(store.children) { child in childCard(child) }
                    ForEach(p.runtimeRequests.filter { $0.status == "pending" }) { request in
                        T3RequestCard(thread: id, request: request, item: p.visibleTurnItems.map { $0["item"] }.first { $0["requestId"].text == request.id } ?? .null)
                    }
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(MagpieTheme.red)
                    }
                } else if store.connected == nil {
                    offline
                } else { ProgressView("加载线程") }
            }.padding()
        }
        }.magpiePageBackground().navigationTitle(store.projection?.thread.title ?? "线程").navigationBarTitleDisplayMode(.inline)
        .toolbar { Menu {
            Button("Diff") { sheet = .diff }; Button("工作区文件") { sheet = .files }
            Button("终端") { sheet = .terminal }.disabled(!store.terminalAllowed)
            Button("Family 接力") { sheet = .handoff }
        } label: { Label("线程操作", systemImage: "ellipsis.circle") } }
        .safeAreaInset(edge: .bottom) { T3ComposerView(thread: id) }
        .task(id: store.generation) { await store.observeThread(id) }
        .task(id: workspaceKey) { await observeVCS(.subscribeVcsBranch) }
        .task(id: workspaceKey) { await observeVCS(.subscribeVcsStatus) }
        .task(id: workspaceKey) {
            worktreeCount = nil; worktreeProblem = nil
            guard let path = store.projection?.thread.worktreePath else { return }
            do {
                let r = try await store.call(.orchestrationGetWorktreeThreadIds, ["worktreePath": .string(path)])
                worktreeCount = r["threadIds"].list.count
            } catch { if !Task.isCancelled { worktreeProblem = error.localizedDescription } }
        }
        .sheet(item: $sheet) { panel in
            let cwd = store.projection?.thread.worktreePath ?? project?.workspaceRoot
            switch panel {
            case .diff: T3DiffSheet(thread: id)
            case .files: T3ProjectFilesSheet(cwd: cwd)
            case .terminal: T3TerminalSheet(thread: id, cwd: cwd)
            case .handoff: T3HandoffSheet()
            }
        }
    }
    private var workspace: String? { store.projection?.thread.worktreePath ?? project?.workspaceRoot }
    private var workspaceKey: String { store.generation.uuidString + (workspace ?? "") }

    // MARK: - 头部与离线态

    private func header(_ p: T3ThreadProjection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(project?.title ?? p.thread.projectId).font(.headline)
            if let branch = liveBranch ?? p.thread.branch { Label(branch, systemImage: "arrow.triangle.branch").font(.subheadline) }
            if dirty == true {
                Label("工作区有未提交的更改", systemImage: "pencil.line")
                    .font(.caption).foregroundStyle(MagpieTheme.amber)
            }
            if let worktreeCount {
                Text("Worktree 线程数 \(worktreeCount)").font(.caption).monospacedDigit().foregroundStyle(MagpieTheme.textSecondary)
            }
            if let path = p.thread.worktreePath { Text(path).font(.caption).foregroundStyle(MagpieTheme.textSecondary).textSelection(.enabled) }
            HStack { T3Badge(text: store.writable ? "可写" : "只读"); if store.terminalAllowed { T3Badge(text: "终端") } }
            if let vcsProblem {
                Label(vcsProblem, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(MagpieTheme.amber)
            }
            if let worktreeProblem {
                Label(worktreeProblem, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(MagpieTheme.amber)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .magpieLiquidCard()
    }

    private var offline: some View {
        ContentUnavailableView {
            Label("设备离线", systemImage: "wifi.slash")
        } description: {
            Text("宿主连接已断开，重新连接后即可查看此线程。")
        } actions: {
            Button("重试") { Task { await store.retryConnection() } }
                .buttonStyle(MagpiePrimaryButtonStyle())
        }
    }

    // MARK: - 消息

    @ViewBuilder private func messageRow(_ message: T3Message) -> some View {
        if message.role == "user" {
            VStack(alignment: .trailing, spacing: 6) {
                Text(T3Label.role(message.role))
                    .font(.caption.weight(.semibold)).foregroundStyle(MagpieTheme.textSecondary)
                Text(message.text)
                    .font(DSHFont.content)
                    .foregroundStyle(MagpieTheme.textPrimary)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 16)
                    .background(MagpieTheme.accentSoft, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .frame(maxWidth: Self.bubbleMaxWidth, alignment: .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(T3Label.role(message.role))
                    .font(.caption.weight(.semibold)).foregroundStyle(MagpieTheme.accent)
                if message.role == "assistant" { MarkdownView(text: message.text) } else { Text(message.text).textSelection(.enabled) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magpieLiquidCard()
        }
    }

    // MARK: - 工具与委派

    private func toolCard(_ tool: T3Activity) -> some View {
        let kind = T3StatusKind.of(tool.status)
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 4) {
                Text(T3Label.activity(tool.kind)).font(.footnote).foregroundStyle(MagpieTheme.textSecondary)
                if let status = tool.status { Text(status).font(.caption.monospaced()).foregroundStyle(MagpieTheme.textSecondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: kind.icon ?? "circle.dotted").foregroundStyle(kind.color).accessibilityHidden(true)
                Text(tool.title ?? T3Label.activity(tool.kind)).font(.subheadline.weight(.medium)).lineLimit(2)
                Spacer(minLength: 0)
                MagpieStatusChip(text: T3Label.status(tool.status), color: kind.color, icon: kind.icon)
            }
        }
        .magpieLiquidCard()
    }

    private func subagentCard(_ child: T3Value) -> some View {
        let status = child["status"].text
        let kind = T3StatusKind.of(status)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(MagpieTheme.accent).accessibilityHidden(true)
                Text(child["title"].text ?? child["role"].text.map(T3Label.role) ?? String(localized: "委派任务"))
                    .font(.subheadline.weight(.medium)).lineLimit(2)
                Spacer(minLength: 0)
                MagpieStatusChip(text: T3Label.status(status), color: kind.color, icon: kind.icon)
            }
            if status == "running", let sub = child["id"].text {
                Button("停止工作流", role: .destructive) { Task {
                    do { try await store.call(.orchestrationStopWorkflow, ["threadId": .string(id), "subagentId": .string(sub)]) }
                    catch { if !Task.isCancelled { problem = error.localizedDescription } }
                } }
                .buttonStyle(MagpiePressableStyle())
                .disabled(!store.writable)
                if !store.writable {
                    Label("当前连接只读，无法停止工作流", systemImage: "lock.fill")
                        .font(.caption).foregroundStyle(MagpieTheme.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .magpieLiquidCard()
    }

    private func childCard(_ child: NativeChildWork) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text(child.prompt).font(.footnote).foregroundStyle(MagpieTheme.textPrimary)
                ForEach(Array((child.steps ?? []).enumerated()), id: \.offset) { _, step in
                    Text(step["text"].text ?? step["type"].text ?? "")
                        .font(.caption).foregroundStyle(MagpieTheme.textSecondary)
                }
                if child.truncated { Text("较早的步骤已折叠").font(.caption).foregroundStyle(MagpieTheme.textSecondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "person.2.badge.gearshape").foregroundStyle(MagpieTheme.accent).accessibilityHidden(true)
                Text(T3Label.role(child.role)).font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                MagpieStatusChip(text: child.truncated ? String(localized: "已折叠") : String(localized: "子任务"), color: MagpieTheme.accent)
            }
        }
        .magpieLiquidCard()
    }

    private func observeVCS(_ method: T3Method) async {
        if method == .subscribeVcsStatus { dirty = nil } else { liveBranch = nil }
        guard let cwd = workspace, let rpc = store.connected else { return }
        do {
            let stream = try await rpc.stream(method, ["cwd": .string(cwd)])
            for try await update in stream {
                try Task.checkCancellation()
                if method == .subscribeVcsBranch { liveBranch = update["refName"].text }
                else if case .bool(let changed) = update["local"]["hasWorkingTreeChanges"] { dirty = changed }
            }
        } catch {
            // A workspace that is not a Git repository is a local condition, not an app-wide failure.
            if !Task.isCancelled { vcsProblem = error.localizedDescription }
        }
    }
}

private struct T3RequestCard: View {
    @Environment(T3DomainStore.self) private var store
    let thread: String, request: T3PendingRequest, item: T3Value
    @State private var answers: [String: String] = [:]
    @State private var submitting = false
    @State private var problem: String?

    private var notResumable: Bool { request.responseCapability?["type"].text == "not_resumable" }
    private var blocked: Bool { !store.writable || notResumable || submitting }
    private var trimmed: [String: String] { answers.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
    /// A pure-whitespace answer is never submitted: the card says so instead of failing on the host.
    private var blankAnswer: Bool { !trimmed.isEmpty && trimmed.values.contains(where: \.isEmpty) }
    private var canSubmit: Bool { !trimmed.isEmpty && !blankAnswer }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item["prompt"].text ?? item["reason"].text ?? request.kind).font(.headline)
            if item["type"].text == "approval_request" {
                HStack {
                    Button("同意一次") { respond(["decision": "accept"]) }
                    Button("拒绝") { respond(["decision": "decline"]) }
                }
                .buttonStyle(MagpiePressableStyle())
                .disabled(blocked)
            } else if item["type"].text == "user_input_request" {
                ForEach(Array(item["questions"].list.enumerated()), id: \.offset) { _, question in
                    if let key = question["id"].text {
                        TextField(question["question"].text ?? key, text: Binding(get: { answers[key] ?? "" }, set: { answers[key] = $0 }))
                            .disabled(blocked)
                    }
                }
                Button("提交回答") { respond(["answers": .object(trimmed.mapValues { .string($0) })]) }
                    .buttonStyle(MagpiePressableStyle())
                    .disabled(blocked || !canSubmit)
                if blankAnswer {
                    Label("回答不能是空白字符", systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(MagpieTheme.amber)
                }
            }
            if !store.writable {
                Label("当前连接只读，无法响应此请求", systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(MagpieTheme.amber)
            } else if notResumable {
                Label("此请求无法在手机上恢复", systemImage: "iphone.slash")
                    .font(.caption).foregroundStyle(MagpieTheme.amber)
            }
            if submitting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在提交…").font(.caption).foregroundStyle(MagpieTheme.textSecondary)
                }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(MagpieTheme.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .magpieLiquidCard(tint: MagpieTheme.amber)
    }

    private func respond(_ fields: [String: T3Value]) {
        guard !submitting else { return }
        submitting = true; problem = nil
        Task { defer { submitting = false }
            let base: [String: T3Value] = ["type": "runtime-request.respond", "threadId": .string(thread), "requestId": .string(request.id), "commandId": .string(UUID().uuidString)]
            do {
                try await store.call(.orchestrationDispatchCommand, .object(base.merging(fields) { _, new in new }))
                MagpieHaptics.success()
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
}
