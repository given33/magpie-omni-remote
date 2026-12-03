import SwiftUI
import T3MobileCore

struct T3TerminalSheet: View {
    let thread: String, cwd: String?
    @Environment(T3DomainStore.self) private var store
    @State private var buffer = TerminalTextBuffer()
    @State private var input = ""
    @State private var problem: String?
    @State private var opened = false
    @State private var initiated = false
    @State private var terminal = "mobile"
    @State private var columns = 80
    private var identity: [String: T3Value] { ["threadId": .string(thread), "terminalId": .string(terminal)] }
    private var lines: [Substring] { buffer.text.split(separator: "\n", omittingEmptySubsequences: false) }
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if store.terminalAllowed {
                    actions
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(MagpieTheme.amber)
                    }
                    // Terminal rows never wrap: one lazy row per line inside a two-axis scroller.
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                                Text(verbatim: String(line))
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .magpieLiquidCard()
                    HStack { TextField("终端输入", text: $input).autocorrectionDisabled().textInputAutocapitalization(.never)
                        Button("发送") { let sent = input; Task { if await command(.terminalWrite, ["data": .string(sent + "\r")]) && sent == input { input = "" } } }
                    }.disabled(!opened)
                } else { ContentUnavailableView("未授权终端", systemImage: "lock") }
            }.padding().magpiePageBackground().navigationTitle("终端")
            .task(id: store.generation) {
                opened = false; guard let rpc = store.connected, store.terminalAllowed, let cwd else { return }
                do {
                    if !initiated {
                        initiated = true
                        _ = try await store.call(.terminalOpen, .object(identity.merging(["cwd": .string(cwd)]) { _, n in n }))
                    }
                    let events = try await rpc.stream(.terminalAttach, .object(identity.merging(["restartIfNotRunning": .bool(false)]) { _, n in n })); opened = true
                    for try await event in events {
                        try Task.checkCancellation(); switch event["type"].text {
                        case "snapshot", "restarted", "started": buffer = TerminalTextBuffer(); buffer.append(event["snapshot"]["history"].text ?? "")
                        case "output": buffer.append(event["data"].text ?? "")
                        case "cleared": buffer = TerminalTextBuffer()
                        case "exited", "closed", "error": opened = false
                        default: break
                        }
                    }
                } catch { if !Task.isCancelled { problem = error.localizedDescription } }; opened = false
            }
        }
    }

    // MARK: - 顶部胶囊操作

    @ViewBuilder private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { actionButtons }
            VStack(alignment: .leading, spacing: 8) { actionButtons }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(!opened)
    }

    @ViewBuilder private var actionButtons: some View {
        Button { Task { _ = await command(.terminalClear) } } label: { capsuleLabel("清屏", "eraser") }
            .buttonStyle(MagpiePressableStyle())
            .magpieLiquidCapsule(tint: MagpieTheme.accent, interactive: true)
        Button { Task { let next = columns == 80 ? 120 : 80; if await command(.terminalResize, ["cols": .integer(Int64(next)), "rows": .integer(24)]) { columns = next } } } label: { capsuleLabel("\(columns) 列", "arrow.left.and.right") }
            .buttonStyle(MagpiePressableStyle())
            .magpieLiquidCapsule(tint: MagpieTheme.accent, interactive: true)
        Button(role: .destructive) { Task { if await command(.terminalClose) { opened = false } } } label: { capsuleLabel("结束终端", "xmark.circle") }
            .buttonStyle(MagpiePressableStyle())
            .magpieLiquidCapsule(tint: MagpieTheme.red, interactive: true)
    }

    private func capsuleLabel(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
    }

    private func command(_ method: T3Method, _ fields: [String: T3Value] = [:]) async -> Bool {
        do { try await store.call(method, .object(identity.merging(fields) { _, n in n })); return true }
        catch { problem = error.localizedDescription; return false }
    }
}
