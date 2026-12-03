import SwiftUI
import T3MobileCore

struct T3RootView: View {
    @Environment(T3DomainStore.self) private var store
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.scenePhase) private var phase
    @State private var route: Route?

    /// One sheet identity for the whole root: two `isPresented` sheets cannot be presented at once,
    /// and a nested sheet inside a child page would collide with them.
    private enum Route: String, Identifiable { case pairing, settings; var id: String { rawValue } }

    var body: some View {
        Group {
            if store.nodes.isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    Label("连接 T3 Code", systemImage: "desktopcomputer").font(.title2.bold())
                    Text("在电脑的 Mobile Link 面板显示配对码。")
                        .foregroundStyle(MagpieTheme.textSecondary)
                    Button("扫码或粘贴链接") { store.presentPairing() }
                        .buttonStyle(MagpiePrimaryButtonStyle())
                        .accessibilityIdentifier("t3-present-pairing")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .magpieLiquidCard()
                .padding()
            } else if size == .regular {
                NavigationSplitView { sidebar } detail: { detail }
            } else {
                NavigationStack {
                    sidebar.navigationDestination(isPresented: Binding(get: { store.selection != nil }, set: { if !$0 { store.selection = nil } })) { detail }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).magpiePageBackground()
        .safeAreaInset(edge: .bottom) { banner }
        .sheet(item: $route) { route in
            switch route {
            case .pairing: T3PairingView()
            case .settings: T3SettingsView()
            }
        }
        .onChange(of: store.pairing, initial: true) { _, presenting in
            if presenting { if route != .pairing { route = .pairing } }
            else if route == .pairing { route = nil }
        }
        .onChange(of: route) { _, next in
            guard next != .pairing, store.pairing || !store.pairText.isEmpty else { return }
            store.pairing = false; store.pairText = ""
        }
        .task(id: phase == .active ? store.bindingKey : "background") { if phase == .active { await store.observeShell() } }
    }

    private var sidebar: some View {
        T3SidebarView().toolbar { Button { route = .settings } label: { Label("T3 设置", systemImage: "gearshape") } }
    }

    @ViewBuilder private var detail: some View {
        if let id = store.selection { T3ThreadDetailView(id: id).id(id) }
        else { ContentUnavailableView("选择线程", systemImage: "bubble.left.and.bubble.right") }
    }

    /// A connection that is merely down is a warning; anything else is a failure.
    @ViewBuilder private var banner: some View {
        if let problem = store.problem {
            T3ProblemBanner(message: problem, warning: store.connected == nil) {
                withAnimation(.snappy) { store.problem = nil }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transition(.magpieContent)
            .task(id: problem) {
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled, store.problem == problem else { return }
                withAnimation(.snappy) { store.problem = nil }
            }
        }
    }
}

/// Bottom problem banner: icon, semantic colour, auto-dismiss and an explicit close button.
struct T3ProblemBanner: View {
    let message: String
    var warning = false
    var dismiss: () -> Void

    private var tint: Color { warning ? MagpieTheme.amber : MagpieTheme.red }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: warning ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(warning ? "需要注意" : "出错了")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(MagpieTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel("关闭")
        }
        .magpieLiquidCard(padding: 12, cornerRadius: 16, tint: tint)
        .accessibilityElement(children: .contain)
    }
}

/// Semantic tone shared by badges, status dots and tool / subagent cards.
enum T3StatusKind: Equatable {
    case running, waiting, failure, success, plain

    var color: Color {
        switch self {
        case .running: MagpieTheme.accent
        case .waiting: MagpieTheme.amber
        case .failure: MagpieTheme.red
        case .success: MagpieTheme.green
        case .plain: MagpieTheme.accent
        }
    }

    var icon: String? {
        switch self {
        case .running: "bolt.horizontal.circle.fill"
        case .waiting: "clock.fill"
        case .failure: "xmark.octagon.fill"
        case .success: "checkmark.circle.fill"
        case .plain: nil
        }
    }

    static func of(_ raw: String?) -> Self {
        guard let raw else { return .plain }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "running", "active", "in_progress", "inprogress", "started", "streaming", "busy", "working", "运行中", "进行中":
            return .running
        case "waiting", "pending", "queued", "awaiting", "needs_input", "needs-input", "input_required",
             "approval", "paused", "suspended", "degraded", "等待", "等待中", "排队", "待确认", "需要输入", "暂停", "只读":
            return .waiting
        case "failed", "failure", "error", "errored", "cancelled", "canceled", "interrupted", "denied",
             "rejected", "aborted", "stopped", "timeout", "timed_out", "失败", "错误", "已取消", "已中断", "已拒绝", "已停止":
            return .failure
        case "success", "succeeded", "completed", "complete", "done", "ok", "settled", "idle",
             "finished", "passed", "成功", "完成", "已结算", "空闲", "可写":
            return .success
        default: return .plain
        }
    }
}

/// Localised role / status / activity names for the T3 surfaces.
enum T3Label {
    static func role(_ raw: String) -> String {
        switch raw.lowercased() {
        case "user": return String(localized: "用户")
        case "assistant": return String(localized: "助手")
        case "system": return String(localized: "系统")
        case "tool": return String(localized: "工具")
        case "implementation": return String(localized: "实现")
        case "research": return String(localized: "研究")
        case "review": return String(localized: "评审")
        case "design": return String(localized: "设计")
        case "test": return String(localized: "测试")
        case "general": return String(localized: "通用")
        case "plan": return String(localized: "计划")
        default: return raw
        }
    }

    static func status(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return String(localized: "未知") }
        switch T3StatusKind.of(raw) {
        case .running: return String(localized: "运行中")
        case .waiting: return String(localized: "等待中")
        case .failure: return String(localized: "失败")
        case .success: return String(localized: "成功")
        case .plain: return raw
        }
    }

    static func activity(_ kind: String) -> String {
        switch kind.lowercased() {
        case "root_turn": return String(localized: "回合")
        case "assistant_message": return String(localized: "助手消息")
        case "user_message": return String(localized: "用户消息")
        case "tool_call", "tool": return String(localized: "工具调用")
        case "subagent", "delegation": return String(localized: "委派任务")
        case "command", "shell": return String(localized: "命令")
        case "file_edit", "edit", "write": return String(localized: "文件修改")
        case "web_search", "search": return String(localized: "搜索")
        default: return kind.replacingOccurrences(of: "_", with: " ")
        }
    }

    static func health(_ raw: String) -> String {
        switch raw.lowercased() {
        case "online": return String(localized: "在线")
        case "offline": return String(localized: "离线")
        case "degraded": return String(localized: "降级")
        case "probing": return String(localized: "探测中")
        default: return raw
        }
    }

    static func hostRole(_ raw: String) -> String {
        switch raw.lowercased() {
        case "local": return String(localized: "本机")
        case "cloud": return String(localized: "云端")
        default: return raw
        }
    }
}

/// Semantic capsule: failure red, waiting amber, success green, anything else accent.
struct T3Badge: View {
    let text: String
    var color: Color? = nil
    var icon: String? = nil

    private var kind: T3StatusKind { T3StatusKind.of(text) }

    var body: some View {
        HStack(spacing: 4) {
            if let symbol = icon ?? kind.icon {
                Image(systemName: symbol).font(.caption2.weight(.bold)).accessibilityHidden(true)
            }
            Text(text).font(.caption)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .magpieLiquidCapsule(tint: color ?? kind.color)
    }
}
