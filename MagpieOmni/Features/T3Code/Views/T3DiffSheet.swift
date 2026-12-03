import SwiftUI
import T3MobileCore

struct T3DiffSheet: View {
    private static let cache = OmniRenderCache<[T3DiffFile]>()
    let thread: String
    @Environment(T3DomainStore.self) private var store
    @State private var full = false
    @State private var turn = 0
    @State private var files: [T3DiffFile] = []
    @State private var problem: String?
    @State private var loading = true
    private var latest: Int { store.projection?.checkpoints.compactMap { if case .integer(let n) = $0["appRunOrdinal"] { return Int(n) }; return nil }.max() ?? 0 }
    var body: some View {
        NavigationStack { List {
            Picker("范围", selection: $full) { Text("Turn Diff").tag(false); Text("Full Thread").tag(true) }.pickerStyle(.segmented)
            if !full && latest > 0 { Stepper("轮次 \(turn)", value: $turn, in: 1...latest) }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(MagpieTheme.amber)
            }
            if loading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载 Diff…").font(.footnote).foregroundStyle(MagpieTheme.textSecondary)
                }
            } else if files.isEmpty && problem == nil {
                ContentUnavailableView("没有文件更改", systemImage: "doc.text.magnifyingglass", description: Text("所选范围内没有差异。"))
            }
            ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                DisclosureGroup(file.path) {
                    ForEach(Array(file.hunks.enumerated()), id: \.offset) { _, hunk in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hunk.header).font(.caption.monospaced()).foregroundStyle(MagpieTheme.accent)
                            // Diff lines never wrap: each row keeps its own width inside a horizontal scroller.
                            ScrollView(.horizontal, showsIndicators: true) {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    ForEach(Array(hunk.lines.enumerated()), id: \.offset) { _, line in
                                        Text(verbatim: line)
                                            .font(.caption.monospaced())
                                            .textSelection(.enabled)
                                            .fixedSize(horizontal: true, vertical: false)
                                            .background(line.hasPrefix("+") ? MagpieTheme.green.opacity(0.12) : line.hasPrefix("-") ? MagpieTheme.red.opacity(0.12) : Color.clear)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }.scrollContentBackground(.hidden).magpiePageBackground().navigationTitle("Diff").onAppear { turn = latest }
            .task(id: "\(turn)-\(full)-\(store.generation)") {
                files = []; problem = nil; loading = true
                defer { loading = false }
                let to = full ? latest : turn
                guard to > 0 else { return }
                var payload: [String: T3Value] = ["threadId": .string(thread), "toTurnCount": .integer(Int64(to))]
                if !full { payload["fromTurnCount"] = .integer(Int64(to - 1)) }
                do { let r = try await store.call(full ? .orchestrationGetFullThreadDiff : .orchestrationGetTurnDiff, .object(payload))
                    var parsed: [T3DiffFile] = []
                    for diff in ([r] + r["repositories"].list).compactMap({ $0["diff"].text }) where !diff.isEmpty {
                        parsed += await Self.cache.value(for: diff) { T3DiffFile.parse(diff) }
                        try Task.checkCancellation()
                    }
                    files = parsed
                } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            }
        }
    }
}
