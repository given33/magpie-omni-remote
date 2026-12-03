import SwiftUI
import DSHCore

struct GoalSheet: View {
    let sessionID: String
    @Environment(DSHDomainStore.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var goal: JSON = .null
    @State private var loaded = false
    @State private var editing = false
    @State private var clearing = false
    @State private var saving = false
    @State private var objective = ""
    @State private var rounds = ""
    @State private var editRef: JSON = .null
    @State private var problem: String?
    @FocusState private var roundsFocused: Bool

    private var active: Bool { !goal["id"].string.isEmpty }
    private var phase: String { goal["phase"].string }
    private var allowed: Bool { model.canWrite && loaded && !saving }
    private var ref: JSON { .object(["id": goal["id"], "revision": goal["revision"]]) }
    private var projection: JSON { model.directory[sessionID]?.projection["goal"] ?? .null }
    private var cleanObjective: String { objective.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cap: Int? { Int(rounds) }

    var body: some View {
        NavigationStack {
            Form {
                if let problem { errorRow(problem) }
                if !loaded && problem == nil { ProgressView(String(localized: "正在读取会话目标")) }
                if active {
                    Section(String(localized: "当前目标")) {
                        Text(goal["objective"].string).textSelection(.enabled)
                        LabeledContent(String(localized: "状态"), value: status)
                        LabeledContent(String(localized: "已开始的轮次"), value: "\(goal["roundsStarted"].int) / \(goal["maxGoalRounds"].int)")
                        if !goal["blockedReason"]["message"].string.isEmpty {
                            // 受阻是会话状态（警告），与操作失败（错误）区分开。
                            Label(goal["blockedReason"]["message"].string, systemImage: "exclamationmark.octagon.fill")
                                .foregroundStyle(MagpieTheme.amber)
                        }
                    }
                    if model.canWrite {
                        Section(String(localized: "目标操作")) {
                            if phase != "complete" {
                                Button(String(localized: "编辑目标")) { begin() }
                                if phase == "active" && goal["activation"].string != "disarmed" {
                                    Button(String(localized: "暂停")) { perform("pause", ref: ref) }
                                } else if phase == "paused" || phase == "active" {
                                    Button(String(localized: "继续")) { perform("resume", ref: ref) }
                                }
                                Button(String(localized: "标记为完成")) { perform("complete", ref: ref) }
                            }
                            Button(String(localized: "清除目标"), role: .destructive) { clearing = true }
                        }.disabled(!allowed)
                    }
                } else if loaded {
                    Section {
                        Text(String(localized: "这个会话没有目标。")).foregroundStyle(Theme.meta)
                        if model.canWrite { Button(String(localized: "创建目标")) { begin() }.disabled(!allowed) }
                    }
                }
                if loaded && !model.canWrite { Label(String(localized: "当前仅可查看"), systemImage: "lock") }
            }
            .navigationTitle(String(localized: "会话目标")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "完成")) { dismiss() } } }
            .task(id: model.isOnline) { if model.isOnline { await load() } }
            .onChange(of: projection) { _, _ in
                if model.isOnline && !saving { Task { await load() } }
            }
            .refreshable { await load() }
            .confirmationDialog(String(localized: "清除当前目标？"), isPresented: $clearing, titleVisibility: .visible) {
                Button(String(localized: "清除"), role: .destructive) { perform("clear", ref: ref) }
                Button(String(localized: "取消"), role: .cancel) {}
            }
            .sheet(isPresented: $editing) { editor }
        }
    }

    /// 创建 / 编辑目标。数字键盘没有确认键，补一条「完成」工具栏收起键盘。
    private var editor: some View {
        NavigationStack {
            Form {
                Section(String(localized: "目标描述")) {
                    TextField(String(localized: "希望完成什么？"), text: $objective, axis: .vertical).lineLimit(4...10)
                }
                Section(String(localized: "最大轮次")) {
                    TextField(String(localized: "留空使用默认值"), text: $rounds)
                        .keyboardType(.numberPad)
                        .focused($roundsFocused)
                        .accessibilityLabel(String(localized: "最大轮次"))
                }
                if let problem { errorRow(problem) }
            }
            .navigationTitle(editRef == .null ? String(localized: "创建目标") : String(localized: "编辑目标"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "取消")) { editing = false }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "保存")) { save() }
                        .disabled(!allowed || cleanObjective.isEmpty || (!rounds.isEmpty && (cap ?? 0) < 1))
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(String(localized: "完成")) { roundsFocused = false }
                        .accessibilityLabel(String(localized: "收起键盘"))
                }
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private func errorRow(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(MagpieTheme.red)
            .accessibilityElement(children: .combine)
    }

    private var status: String {
        switch phase {
        case "active": goal["activation"].string == "disarmed" ? String(localized: "等待继续") : String(localized: "进行中")
        case "paused": String(localized: "已暂停")
        case "blocked": String(localized: "受阻")
        case "complete": String(localized: "已完成")
        default: phase
        }
    }

    private func begin() {
        objective = active ? goal["objective"].string : ""
        rounds = active ? String(goal["maxGoalRounds"].int) : ""
        editRef = active ? ref : .null
        problem = nil
        editing = true
    }

    private func save() {
        roundsFocused = false
        var fields: [String: JSON] = ["objective": .string(cleanObjective)]
        if let cap { fields["maxGoalRounds"] = .number(Double(cap)) }
        perform(editRef == .null ? "create" : "edit", ref: editRef, request: .object(fields))
    }

    private func perform(_ action: String, ref: JSON, request: JSON = .null) {
        guard allowed else { return }
        saving = true
        problem = nil
        var args: [String: JSON] = ["agentId": .string(sessionID)]
        if ref != .null { args["ref"] = ref }
        if request != .null { args["request"] = request }
        Task {
            defer { saving = false }
            do {
                try await model.action("goals/\(action)", args: .object(args))
                editing = false
                await load()
            } catch {
                problem = error.localizedDescription
                MagpieHaptics.error()
            }
        }
    }

    private func load() async {
        do {
            let value = try await model.read("goals/get", args: .object(["agentId": .string(sessionID)]))
            guard !Task.isCancelled else { return }
            goal = value
            loaded = true
            if !editing { problem = nil }
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}
