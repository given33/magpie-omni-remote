import SwiftUI
import DSHCore

struct DSHBatchSessions: View {
    @Environment(DSHDomainStore.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var busy = false
    @State private var confirm = false
    @State private var problem: String?

    private var rows: [SessionRow] { model.directory.visible }

    /// 会话 → 工作区名，用于行内第二行信息（与侧栏分组一致）。
    private var workspaceTitles: [String: String] {
        var map: [String: String] = [:]
        for group in model.directory.groups {
            for row in group.sessions where map[row.id] == nil { map[row.id] = group.title }
        }
        return map
    }

    var body: some View {
        NavigationStack {
            List(selection: $selected) {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(MagpieTheme.red)
                        .accessibilityElement(children: .combine)
                }
                if rows.isEmpty {
                    ContentUnavailableView {
                        Label(String(localized: "暂无会话"), systemImage: "tray")
                    } description: {
                        Text(String(localized: "电脑上的会话列表是空的。"))
                    }
                }
                ForEach(rows) { row in
                    TimelineView(.everyMinute) { clock in
                        batchRow(row, now: clock.date)
                    }
                    .tag(row.id)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(String(localized: "批量管理"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                        .accessibilityLabel(String(localized: "关闭批量管理"))
                }
                ToolbarItem(placement: .primaryAction) {
                    if busy {
                        ProgressView().accessibilityLabel(String(localized: "正在处理所选会话"))
                    } else {
                        Menu {
                            Button(String(localized: "置顶")) { Task { await apply("workspace/pinSession") } }
                            Button(String(localized: "归档"), role: .destructive) { confirm = true }
                        } label: {
                            Text(String(localized: "操作"))
                        }
                        .accessibilityLabel(String(localized: "批量操作"))
                        .disabled(selected.isEmpty || busy || !model.canWrite)
                    }
                }
            }
            .confirmationDialog(String(localized: "归档所选会话？"), isPresented: $confirm) {
                Button(String(localized: "归档"), role: .destructive) { Task { await apply("workspace/archiveSession") } }
            }
            .alert(String(localized: "部分操作未完成"), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button(String(localized: "好")) { problem = nil }
            } message: { Text(problem ?? "") }
        }.interactiveDismissDisabled(busy)
    }

    /// 批量行：状态标识 + 标题 + 工作区名 + 更新时间，信息层级与 `SessionRowView` 一致。
    private func batchRow(_ row: SessionRow, now: Date) -> some View {
        let status = model.status(of: row.id)
        let workspace = workspaceTitles[row.id] ?? String(localized: "未分组")
        let time = RelativeTime.label(row.updatedAt, now: now)
        return HStack(spacing: 0) {
            StatusMark(status: status)
                .frame(width: 18, height: 22)
                .padding(.trailing, 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(DSHFont.rowTitle)
                    .foregroundStyle(Theme.labelPrimary)
                    .lineLimit(1)
                Text(workspace)
                    .font(DSHFont.meta)
                    .foregroundStyle(Theme.meta)
                    .lineLimit(1)
            }
            Spacer(minLength: 10)
            Text(time)
                .font(DSHFont.meta)
                .monospacedDigit()
                .foregroundStyle(Theme.meta)
                .lineLimit(1)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.title)
        .accessibilityValue("\(status.label)，\(workspace)，\(time)")
    }

    private func apply(_ method: String) async {
        guard !busy else { return }; busy = true; defer { busy = false }
        let host = model.desktop?.id
        do {
            for id in selected.sorted() {
                guard model.desktop?.id == host else { throw CancellationError() }
                try await model.mutate(method, fields: ["sessionId": .string(id)]); selected.remove(id)
            }
            try await model.refreshList()
        } catch {
            problem = error.localizedDescription
            MagpieHaptics.error()
        }
    }
}
