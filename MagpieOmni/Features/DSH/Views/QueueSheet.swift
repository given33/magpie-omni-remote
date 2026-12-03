import SwiftUI
import DSHCore

struct QueueSheet: View {
    let sessionID: String
    @Environment(DSHDomainStore.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: QueuedInput?
    @State private var removing: QueuedInput?
    @State private var editedText = ""
    @State private var busy = false
    @State private var problem: String?

    private var items: [QueuedInput] { model.directory[sessionID]?.queuedInputs ?? [] }

    var body: some View {
        NavigationStack {
            List {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(MagpieTheme.red)
                        .accessibilityElement(children: .combine)
                }
                if items.isEmpty {
                    ContentUnavailableView {
                        Label(String(localized: "暂无排队消息"), systemImage: "text.line.first.and.arrowtriangle.forward")
                    } description: {
                        Text(String(localized: "这个会话没有等待发送的消息。"))
                    }
                }
                ForEach(items) { item in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.steering ? String(localized: "引导当前任务") : String(localized: "等待发送"))
                                .font(DSHFont.meta).foregroundStyle(Theme.meta)
                            Text(item.text.isEmpty ? String(localized: "附件消息") : item.text)
                                .font(DSHFont.content).textSelection(.enabled)
                        }
                        Spacer()
                        if model.canWrite {
                            Menu {
                                if item.textOnly && item.source["kind"].string == "user" {
                                    Button(String(localized: "编辑")) { editedText = item.text; editing = item }
                                }
                                if !item.steering {
                                    Button(String(localized: "引导当前任务")) { Task { await apply("steer", to: item) } }
                                }
                                Button(String(localized: "移除"), role: .destructive) { removing = item }
                            } label: {
                                Image(systemName: "ellipsis.circle").frame(minWidth: MagpieCardMetrics.minimumHit, minHeight: MagpieCardMetrics.minimumHit)
                            }
                            .accessibilityLabel(String(localized: "排队消息操作"))
                            .disabled(busy)
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "排队消息")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView().accessibilityLabel(String(localized: "正在处理排队消息"))
                    } else {
                        Button(String(localized: "完成")) { dismiss() }
                            .accessibilityLabel(String(localized: "关闭排队消息"))
                    }
                }
            }
            .alert(String(localized: "编辑排队消息"), isPresented: binding($editing), presenting: editing) { item in
                TextField(String(localized: "消息"), text: $editedText)
                Button(String(localized: "保存")) {
                    let value = editedText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty { Task { await apply("edit", to: item, text: value) } }
                }
                Button(String(localized: "取消"), role: .cancel) {}
            }
            .confirmationDialog(String(localized: "移除排队消息？"), isPresented: binding($removing), titleVisibility: .visible, presenting: removing) { item in
                Button(String(localized: "移除"), role: .destructive) { Task { await apply("remove", to: item) } }
                Button(String(localized: "取消"), role: .cancel) {}
            }
        }
    }

    private func binding(_ item: Binding<QueuedInput?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    private func apply(_ kind: String, to item: QueuedInput, text: String? = nil) async {
        guard !busy, items.contains(where: { $0.id == item.id }) else { return }
        busy = true; problem = nil
        defer { busy = false }
        var action: [String: JSON] = ["kind": .string(kind)]
        if let text { action["content"] = .array([.object(["type": .string("text"), "text": .string(text)])]) }
        do {
            try await model.mutate("session/updateQueue", fields: ["sessionId": .string(sessionID),
                "itemId": .string(item.id), "action": .object(action)])
        } catch { problem = error.localizedDescription }
    }
}
