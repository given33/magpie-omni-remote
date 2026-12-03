import SwiftUI
import DSHCore

struct AgentPresetsSheet: View {
    let sessionID: String
    @Environment(DSHDomainStore.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var presets: [JSON]?
    @State private var selected: String?
    @State private var problem: String?

    private var active: String { selected ?? model.directory[sessionID]?.raw["agentPreset"].string ?? "" }

    var body: some View {
        NavigationStack {
            List {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(MagpieTheme.red)
                        .accessibilityElement(children: .combine)
                }
                if presets == nil && problem == nil { ProgressView(String(localized: "正在读取智能体预设")) }
                if presets?.isEmpty == true {
                    ContentUnavailableView {
                        Label(String(localized: "暂无智能体预设"), systemImage: "person.crop.rectangle.stack")
                    } description: {
                        Text(String(localized: "电脑没有发布可用的智能体预设。"))
                    }
                }
                ForEach(presets ?? [], id: \.self) { row in
                    NavigationLink {
                        PresetDetail(sessionID: sessionID, row: row, selected: $selected,
                                     isCurrent: active == row["id"].string || (active.isEmpty && row["isDefault"].bool))
                    } label: {
                        LabeledContent(row["name"].string.isEmpty ? row["id"].string : row["name"].string,
                                       value: active == row["id"].string || (active.isEmpty && row["isDefault"].bool) ? String(localized: "当前") : "")
                    }
                }
            }
            .navigationTitle(String(localized: "智能体预设")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                        .accessibilityLabel(String(localized: "关闭智能体预设"))
                }
            }
            .task { await load() }.refreshable { await load() }
        }
    }

    private func load() async {
        do { presets = try await model.read("agentPresets/list", args: .object([:]))["presets"].array; problem = nil }
        catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}

private struct PresetDetail: View {
    let sessionID: String
    let row: JSON
    @Binding var selected: String?
    let isCurrent: Bool
    @Environment(DSHDomainStore.self) private var model
    @State private var document: JSON?
    @State private var problem: String?
    @State private var busy = false
    @State private var confirm = false

    private var id: String { row["id"].string }
    private var name: String { row["name"].string.isEmpty ? id : row["name"].string }

    var body: some View {
        List {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(MagpieTheme.red)
                    .accessibilityElement(children: .combine)
            }
            if !row["description"].string.isEmpty { Text(row["description"].string) }
            if !row["broken"].string.isEmpty {
                Label(row["broken"].string, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(MagpieTheme.red)
            }
            if let document { Text(document["content"].string).font(DSHFont.code).textSelection(.enabled) }
            if document == nil && problem == nil { ProgressView(String(localized: "正在读取预设内容")) }
            if isCurrent || selected == id { Text(String(localized: "此会话正在使用该预设。")) }
            else {
                Button(String(localized: "用于当前会话")) { confirm = true }
                    .frame(minHeight: MagpieCardMetrics.minimumHit)
                    .disabled(!model.canWrite || busy || !row["broken"].string.isEmpty)
            }
        }
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .task {
            do { document = try await model.read("agentPresets/read", args: .object(["agentPreset": .string(id)])) }
            catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
        .confirmationDialog(String(localized: "切换智能体预设？"), isPresented: $confirm, titleVisibility: .visible) {
            Button(String(localized: "使用「\(name)」")) { Task { await apply() } }
            Button(String(localized: "取消"), role: .cancel) {}
        }
    }

    private func apply() async {
        guard !busy else { return }
        busy = true; problem = nil; defer { busy = false }
        do {
            let result = try await model.action("agentPresets/select", args: .object(["agentId": .string(sessionID), "agentPreset": .string(id)]))
            selected = result.string.isEmpty ? id : result.string
        } catch { problem = error.localizedDescription }
    }
}
