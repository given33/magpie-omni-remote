import SwiftUI

struct LoopLessonsAndDigestsSection: View {
    let snapshot: LoopSnapshotDTO
    let promotionsOnly: Bool
    var body: some View {
        Text("LESSONS.md").font(.headline)
        let keys = promotionsOnly ? snapshot.promotionCandidates.keys.sorted() : snapshot.lessons.keys.sorted()
        if keys.isEmpty { Text(promotionsOnly ? "暂无待晋升规则" : "尚无复盘记录").foregroundStyle(.secondary) }
        ForEach(keys, id: \.self) { key in
            VStack(alignment: .leading, spacing: 6) {
                Text(key).font(.subheadline.bold())
                if let lesson = snapshot.lessons[key] {
                    Text(lesson.detail); Text("\(Set(lesson.days).count) 个 UTC 日期 · " + lesson.days.joined(separator: "、")).font(.caption)
                }
                if let candidate = snapshot.promotionCandidates[key] {
                    LoopBadge(text: "待晋升 code-standards.md", tint: MagpieTheme.amber)
                    Text(candidate.rule).font(.callout)
                    Text("首次达标 · " + candidate.firstQualifiedOn).font(.caption)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).magpieLiquidCard()
        }
        if !promotionsOnly {
            Text("每日 Bark 简报").font(.headline)
            if snapshot.digests.isEmpty { Text("暂无日报").foregroundStyle(.secondary) }
            ForEach(snapshot.digests.keys.sorted(by: >), id: \.self) { day in
                if let digest = snapshot.digests[day] {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(day + " · " + digest.status).font(.subheadline.bold())
                        Text(digest.summary).font(.callout)
                        if let draft = digest.retrospectiveDraft, !digest.summary.contains(draft) { Text(draft).font(.caption) }
                    }.frame(maxWidth: .infinity, alignment: .leading).magpieLiquidCard()
                }
            }
        }
    }
}
