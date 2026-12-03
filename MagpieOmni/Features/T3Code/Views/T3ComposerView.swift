import SwiftUI
import T3MobileCore

struct T3ComposerView: View {
    let thread: String
    @Environment(T3DomainStore.self) private var store
    @State private var draft = ""
    @State private var busy = false
    @State private var problem: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !store.writable {
                Label("当前连接只读或离线", systemImage: "lock")
                    .font(.footnote).foregroundStyle(MagpieTheme.amber)
            }
            if let problem {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(MagpieTheme.red)
                    Spacer(minLength: 0)
                    Button("重试") { send() }
                        .font(.footnote.weight(.semibold))
                        .disabled(!store.writable || busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            TextField("发送到当前线程", text: $draft, axis: .vertical).lineLimit(1...6).disabled(!store.writable)
            HStack {
                OmniVoiceInput(draft: $draft)
                if store.activeRun(thread) {
                    Button("停止", role: .destructive) { Task {
                        do { try await store.call(.orchestrationForceStopThread, ["threadId": .string(thread)]); problem = nil }
                        catch { if !Task.isCancelled { problem = error.localizedDescription } }
                    } }
                }
                Spacer(); Button("发送") { send() }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
            }.disabled(!store.writable)
        }.magpieLiquidCard()
    }
    private func send() {
        guard !busy, store.writable else { return }
        busy = true; problem = nil
        let text = draft
        Task { defer { busy = false }
            let mode: T3Value = store.activeRun(thread) ? "queue_after_active" : "start_immediately"
            let command: T3Value = ["type": "message.dispatch", "commandId": .string(UUID().uuidString), "messageId": .string(UUID().uuidString), "threadId": .string(thread), "text": .string(text), "attachments": [], "dispatchMode": ["type": mode]]
            do { try await store.call(.orchestrationDispatchCommand, command); if draft == text { draft = "" } }
            catch { if !Task.isCancelled { problem = error.localizedDescription } } // A failed send stays inline, next to the draft.
        }
    }
}
extension T3DomainStore {
    func activeRun(_ id: String) -> Bool { threads.first { $0.id == id }?.activeRunId != nil }
}
