import SwiftUI
import T3MobileCore

struct T3SidebarView: View {
    @Environment(T3DomainStore.self) private var store
    @State private var query = ""
    @State private var launch = false
    @State private var matches: [Match] = []
    @State private var searching = false
    @State private var searchProblem: String?
    @State private var loadingOlder = false
    @State private var olderProblem: String?
    struct Match: Decodable, Sendable { let threadId, projectId: String; let snippet: String? }

    var body: some View {
        List {
            if store.connected == nil {
                if let cached = store.preview.rows {
                    OmniPreviewSummary(rows: cached) { Task { await store.retryConnection() } }
                        .listRowBackground(Color.clear)
                } else { ProgressView("正在连接宿主") }
            } else if query.count >= 2 {
                searchSection
            } else {
                threadSections
            }
        }.navigationTitle("T3 Code").searchable(text: $query, prompt: "搜索线程")
        .scrollContentBackground(.hidden).magpiePageBackground()
        .toolbar { Button { launch = true } label: { Label("新建", systemImage: "plus") }.disabled(!store.writable) }
        .sheet(isPresented: $launch) { T3LaunchThreadSheet() }
        .task(id: query + store.generation.uuidString) { await search() }
    }

    // MARK: - 搜索

    @ViewBuilder private var searchSection: some View {
        if let searchProblem {
            Label(searchProblem, systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(MagpieTheme.amber)
        }
        if searching && matches.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在搜索…").font(.footnote).foregroundStyle(MagpieTheme.textSecondary)
            }
        } else if matches.isEmpty && searchProblem == nil {
            ContentUnavailableView.search(text: query)
        }
        ForEach(Array(matches.enumerated()), id: \.offset) { _, hit in
            Button { store.selection = hit.threadId } label: { hitRow(hit) }
                .buttonStyle(MagpiePressableStyle())
                .listRowBackground(store.selection == hit.threadId ? MagpieTheme.accentSoft : Color.clear)
        }
    }

    private func hitRow(_ hit: Match) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(store.threads.first { $0.id == hit.threadId }?.title ?? hit.threadId)
                .font(.headline).lineLimit(2)
            Text(store.projects.first { $0.id == hit.projectId }?.title ?? hit.projectId)
                .font(.caption).foregroundStyle(MagpieTheme.textSecondary)
            if let snippet = hit.snippet, !snippet.isEmpty {
                Text(snippet).font(.footnote).foregroundStyle(MagpieTheme.textSecondary).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(MagpieTheme.textPrimary)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func search() async {
        matches = []; searchProblem = nil
        guard query.count >= 2 else { searching = false; return }
        searching = true
        defer { searching = false }
        do {
            try await Task.sleep(for: .milliseconds(250))
            let result = try await store.call(.orchestrationSearchThreads, ["query": .string(query)])
            matches = try result["matches"].decode([Match].self)
        } catch {
            // A search failure is local to this list: it must not blank out the whole app banner.
            if !Task.isCancelled { searchProblem = error.localizedDescription }
        }
    }

    // MARK: - 线程

    @ViewBuilder private var threadSections: some View {
        ForEach(store.projects) { project in
            Section(project.title) {
                ForEach(store.threads.filter { $0.projectId == project.id }) { row in
                    Button { store.selection = row.id } label: { threadRow(row) }
                        .buttonStyle(MagpiePressableStyle())
                        .listRowBackground(store.selection == row.id ? MagpieTheme.accentSoft : Color.clear)
                }
            }
        }
        if store.olderBefore != nil { olderRow }
        if let olderProblem {
            Label(olderProblem, systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(MagpieTheme.amber)
        }
    }

    private func threadRow(_ row: T3ThreadSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                statusDot(row)
                Text(row.title).font(.headline).lineLimit(2)
                Spacer(minLength: 0)
                if let when = Self.relative(row.settledAt ?? row.archivedAt) {
                    Text(when).font(.caption).monospacedDigit().foregroundStyle(MagpieTheme.textSecondary)
                }
            }
            ViewThatFits { HStack { badges(row) }; VStack(alignment: .leading) { badges(row) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(MagpieTheme.textPrimary)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func statusDot(_ row: T3ThreadSummary) -> some View {
        if T3StatusKind.of(row.badge) == .running {
            MagpiePulseDot(color: MagpieTheme.accent)
        } else if T3StatusKind.of(row.badge) == .waiting || T3StatusKind.of(row.badge) == .failure {
            Circle().fill(T3StatusKind.of(row.badge).color).frame(width: 8, height: 8).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var olderRow: some View {
        Button { Task { await loadOlder() } } label: {
            HStack(spacing: 8) {
                if loadingOlder { ProgressView().controlSize(.small) }
                Text(loadingOlder ? "正在加载更早的线程…" : "展开更早的 Settled 线程")
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(MagpieTheme.accent)
        }
        .buttonStyle(MagpiePressableStyle())
        .disabled(loadingOlder)
    }

    private func loadOlder() async {
        guard !loadingOlder else { return }
        loadingOlder = true; olderProblem = nil
        defer { loadingOlder = false }
        do { try await store.loadOlder() }
        catch { if !Task.isCancelled { olderProblem = error.localizedDescription } }
    }

    private static func relative(_ raw: String?) -> String? {
        guard let raw, let date = MagpieDateFormat.parseISO8601(raw) else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    @ViewBuilder private func badges(_ row: T3ThreadSummary) -> some View {
        T3Badge(text: T3Label.status(row.badge), color: T3StatusKind.of(row.badge).color, icon: T3StatusKind.of(row.badge).icon)
        if let branch = row.branch { Label(branch, systemImage: "arrow.triangle.branch").font(.caption).lineLimit(1) }
        if row.archivedAt != nil { Image(systemName: "archivebox").accessibilityLabel("已归档") }
        if row.linkedPullRequest != nil || row.pullRequests?.isEmpty == false { T3Badge(text: "PR") }
    }
}
