import SwiftUI

struct LoopPRList: View {
    let store: LoopStore
    let filter: LoopFilter
    @State private var project: String?
    private var keys: [String] {
        (store.snapshot?.prs ?? [:]).filter { (_, pr) in
            filter.accepts(pr) && (project == nil || pr.project == project)
        }.keys.sorted()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 顶栏：规范分组标题（筛选名 + 条数）+ 上游筛选菜单。
            HStack(spacing: 8) {
                MagpieSectionLabel(title: filter.rawValue, detail: "\(keys.count)")
                Picker(String(localized: "上游项目"), selection: $project) {
                    Text(String(localized: "全部上游")).tag(String?.none)
                    ForEach(LoopSnapshotDTO.projects, id: \.self) { Text($0).tag(Optional($0)) }
                }
                .pickerStyle(.menu)
                .frame(minHeight: MagpieCardMetrics.minimumHit)
                .accessibilityLabel(String(localized: "筛选上游项目"))
            }
            if keys.isEmpty {
                ContentUnavailableView {
                    Label(String(localized: "此筛选下暂无 PR"), systemImage: "tray")
                } description: {
                    Text(String(localized: "换一个筛选条件或上游项目后再试。"))
                }
            }
            ForEach(keys, id: \.self) { key in
                if let pr = store.snapshot?.prs[key] {
                    NavigationLink { LoopPRDetailView(store: store, key: key) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(key).font(.headline)
                                LoopTokenBadge(usage: pr.tokenUsage, budget: pr.tokenBudget)
                                Text([pr.project, pr.status, pr.difficultyTier?.rawValue].compactMap { $0 }.joined(separator: " · ")).font(.caption)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.magpieLiquidCard()
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}
