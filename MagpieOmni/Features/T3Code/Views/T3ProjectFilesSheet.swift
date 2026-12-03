import SwiftUI
import T3MobileCore

struct T3ProjectFilesSheet: View {
    let cwd: String?
    @Environment(T3DomainStore.self) private var store
    @State private var directory = ""
    @State private var entries: [Entry] = []
    @State private var problem: String?
    @State private var truncated = false
    @State private var loading = true
    struct Entry: Decodable, Sendable { let path, kind: String }
    var body: some View {
        NavigationStack { List {
            if !directory.isEmpty { Button("上一级") { directory = directory.split(separator: "/").dropLast().joined(separator: "/") } }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(MagpieTheme.amber)
            }
            if loading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在读取目录…").font(.footnote).foregroundStyle(MagpieTheme.textSecondary)
                }
            } else if entries.isEmpty && problem == nil {
                ContentUnavailableView("此目录为空", systemImage: "folder", description: Text("宿主没有返回任何条目。"))
            }
            ForEach(entries, id: \.path) { entry in
                if entry.kind == "directory" { Button { directory = entry.path } label: { Label(entry.path, systemImage: "folder") } }
                else { Label(entry.path, systemImage: "doc").textSelection(.enabled) }
            }
            if truncated { Text("宿主已限制列表长度").font(.footnote).foregroundStyle(MagpieTheme.textSecondary) }
        }.navigationTitle(directory.isEmpty ? "工作区文件" : directory).scrollContentBackground(.hidden).magpiePageBackground()
            .task(id: directory + store.generation.uuidString) {
                entries = []; problem = nil; truncated = false; loading = true
                defer { loading = false }
                guard let cwd else { problem = "工作区不可用"; return }
                do { let r = try await store.call(.projectsListEntries, ["cwd": .string(cwd), "directoryPath": .string(directory)]); entries = try r["entries"].decode([Entry].self); truncated = r["truncated"] == .bool(true) }
                catch { if !Task.isCancelled { problem = error.localizedDescription } }
            }
        }
    }
}
