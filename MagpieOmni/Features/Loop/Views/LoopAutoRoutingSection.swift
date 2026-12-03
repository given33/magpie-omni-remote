import SwiftUI

struct LoopAutoRoutingSection: View {
    let routing: LoopAutoRouting?
    var body: some View {
        if let routing {
            ForEach(routing.groups.keys.sorted(), id: \.self) { id in
                if let group = routing.groups[id] {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(id).font(.headline)
                        LoopBadge(text: group.status, tint: RoutingStagePalette.color(for: group.tier.rawValue))
                        if group.status == "fallback-medium", let active = group.activeMember { Text("临时使用 medium · " + active).font(.caption) }
                        ForEach(group.members.keys.sorted(), id: \.self) { member in
                            if let health = group.members[member] {
                                HStack(alignment: .top) {
                                    // 健康成员用静态绿点：整页只有一个「正在发生」的光点，避免满屏呼吸。
                                    if health.status == "healthy" {
                                        Circle().fill(MagpieTheme.green).frame(width: 7, height: 7).padding(.top, 5)
                                    } else {
                                        MagpiePulseDot(color: MagpieTheme.amber)
                                    }
                                    VStack(alignment: .leading) {
                                        Text(member).font(.callout)
                                        Text((member == group.activeMember ? "活跃" : "备用") + " · " + health.status).font(.caption)
                                        if health.status == "cooldown" {
                                            TimelineView(.periodic(from: .now, by: 1)) { clock in
                                                Text("冷却 \(max(0, Int(ceil(health.cooldownUntil - clock.date.timeIntervalSince1970)))) 秒").monospacedDigit()
                                            }
                                        }
                                        if let ms = health.latencyMs { Text("\(ms) ms · 连续错误 \(health.failures)").font(.caption) }
                                    }
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).magpieLiquidCard()
                }
            }
            ForEach(routing.switches.reversed()) { change in
                VStack(alignment: .leading, spacing: 6) {
                    Text(change.groupId).font(.headline)
                    let previous = change.oldMember ?? "等待"
                    let next = change.newMember ?? "等待"
                    Text(verbatim: "\(previous) → \(change.displayReason) → \(next)")
                    Text(change.at).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).magpieLiquidCard()
            }
        } else { ContentUnavailableView("节点未提供自动路由状态", systemImage: "arrow.triangle.branch") }
    }
}
