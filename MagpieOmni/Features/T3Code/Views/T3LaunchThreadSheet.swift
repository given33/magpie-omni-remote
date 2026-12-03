import SwiftUI
import T3MobileCore

struct T3LaunchThreadSheet: View {
    @Environment(T3DomainStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var projectID = ""
    @State private var name = ""
    @State private var title = ""
    @State private var provider = ""
    @State private var model = ""
    @State private var branch = ""
    @State private var base = "HEAD"
    @State private var busy = false
    @State private var custom = false
    @State private var problem: String?

    /// One model choice: the provider instance plus the model id the host expects.
    private struct Candidate: Hashable { let instance: String; let model: String }

    /// De-duplicated candidates: the project's default first, then the models already used by its threads.
    private var candidates: [Candidate] {
        var seen = Set<Candidate>(), out: [Candidate] = []
        func add(_ value: T3Value?) {
            guard let value, let instance = value["instanceId"].text, let model = value["model"].text,
                  !instance.isEmpty, !model.isEmpty else { return }
            let candidate = Candidate(instance: instance, model: model)
            if seen.insert(candidate).inserted { out.append(candidate) }
        }
        add(store.projects.first { $0.id == projectID }?.defaultModelSelection)
        for row in store.threads where row.projectId == projectID { add(row.modelSelection) }
        for row in store.threads { add(row.modelSelection) }
        return out
    }
    private var selected: Candidate? { candidates.first { $0.instance == provider && $0.model == model } }
    private var showCustom: Bool { custom || selected == nil }
    private var launchBlocked: String? {
        if !store.writable { return String(localized: "当前连接只读，无法启动线程") }
        if busy { return String(localized: "正在启动线程…") }
        if projectID.isEmpty { return String(localized: "请先选择或新建项目") }
        if title.isEmpty { return String(localized: "请填写线程标题") }
        if provider.isEmpty || model.isEmpty { return String(localized: "请选择或填写模型") }
        if !branch.isEmpty && base.isEmpty { return String(localized: "请填写起始分支或提交") }
        return nil
    }

    var body: some View {
        NavigationStack { Form {
            if !store.writable {
                Section {
                    Label("当前连接只读，无法新建线程", systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(MagpieTheme.amber)
                        .disabled(false)
                }
            }
            Section("项目") {
                Picker("项目", selection: $projectID) { Text("选择").tag(""); ForEach(store.projects) { Text($0.title).tag($0.id) } }
                TextField("新项目名称", text: $name)
                Button("新建项目") { submit { let r = try await store.call(.projectsCreateNew, ["name": .string(name)]); projectID = r["projectId"].text ?? ""; name = ""; MagpieHaptics.selection() } }.disabled(name.isEmpty)
                Button("使用 Scratch 项目") { submit { let r = try await store.call(.projectsEnsureScratch); projectID = r["projectId"].text ?? ""; MagpieHaptics.selection() } }
            }
            Section("线程") {
                TextField("标题", text: $title)
                Menu {
                    ForEach(candidates, id: \.self) { candidate in
                        Button { provider = candidate.instance; model = candidate.model; custom = false } label: {
                            Label("\(candidate.instance) · \(candidate.model)", systemImage: selected == candidate ? "checkmark" : "cpu")
                        }
                    }
                    if !candidates.isEmpty { Divider() }
                    Button { custom = true } label: { Label("自定义…", systemImage: "pencil") }
                } label: {
                    HStack {
                        Label(provider.isEmpty && model.isEmpty ? "选择模型" : "\(provider) · \(model)", systemImage: "cpu")
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(MagpieTheme.textSecondary)
                    }
                }
                if showCustom {
                    TextField("提供商实例", text: $provider)
                    TextField("模型", text: $model)
                }
                TextField("新 Worktree 分支（可选）", text: $branch)
                if !branch.isEmpty { TextField("起始分支或提交", text: $base) }
                Button("启动线程") { submit {
                    let workspace: T3Value = branch.isEmpty ? ["type": "root"] : ["type": "worktree", "branch": .string(branch), "baseRef": .string(base)]
                    let result = try await store.call(.orchestrationLaunchThread, ["commandId": .string(UUID().uuidString), "projectId": .string(projectID), "title": .string(title), "modelSelection": ["instanceId": .string(provider), "model": .string(model)], "runtimeMode": "default", "interactionMode": "default", "workspaceStrategy": workspace])
                    store.selection = result["threadId"].text
                    MagpieHaptics.success()
                    dismiss()
                } }
                .buttonStyle(MagpiePrimaryButtonStyle())
                .opacity(launchBlocked == nil ? 1 : 0.45)
                .disabled(launchBlocked != nil)
                if let reason = launchBlocked {
                    Label(reason, systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(MagpieTheme.textSecondary)
                        .disabled(false)
                }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(MagpieTheme.red)
                    .disabled(false)
            }
        }.disabled(!store.writable || busy).scrollContentBackground(.hidden).magpiePageBackground().navigationTitle("新建工作")
            .toolbar { Button("关闭") { dismiss() } }.onAppear { projectID = store.projects.first?.id ?? "" }
            .onChange(of: projectID, initial: true) { _, id in
                let choice = store.projects.first { $0.id == id }?.defaultModelSelection ?? store.threads.first { $0.projectId == id }?.modelSelection
                provider = choice?["instanceId"].text ?? ""; model = choice?["model"].text ?? ""
            }
        }
    }
    private func submit(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }; busy = true; problem = nil
        Task { defer { busy = false }; do { try await operation() } catch { problem = error.localizedDescription } }
    }
}
