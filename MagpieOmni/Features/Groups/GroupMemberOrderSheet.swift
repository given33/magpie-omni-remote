import SwiftUI

/// 路由组模型来源（成员）原生拖拽排序面板。
/// 打开即启用系统 `EditMode` 拖拽手柄，同时支持详情页直接保存与编辑页草稿回写。
struct GroupMemberOrderSheet: View {
    enum Mode {
        /// 详情页直接持久化排序。
        case persist(onSave: ([String]) async -> String?)
        /// 编辑页回写本地草稿，点「保存」时一并提交。
        case draft(onApply: ([String]) -> Void)
    }

    let groupName: String
    let initialMembers: [String]
    let memberInfo: [GroupMemberDTO]
    let modelCatalog: [GroupModelRefDTO]
    let matchedIDs: Set<String>
    let offIDs: Set<String>
    let weights: [String: Int]
    let isAutoOrigin: Bool
    let mode: Mode

    @Environment(\.dismiss) private var dismiss
    @State private var orderedMembers: [String] = []
    @State private var working = false
    @State private var errorMessage: String?
    @State private var primed = false

    private var infoByID: [String: GroupMemberDTO] {
        Dictionary(memberInfo.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    private var modelByID: [String: GroupModelRefDTO] {
        Dictionary(modelCatalog.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    private var normalizedInitialMembers: [String] {
        var seen = Set<String>()
        return initialMembers.filter { seen.insert($0).inserted }
    }

    private var hasChanges: Bool {
        orderedMembers != normalizedInitialMembers
    }

    private var isPersistMode: Bool {
        if case .persist = mode { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(orderedMembers, id: \.self) { memberID in
                        let index = orderedMembers.firstIndex(of: memberID) ?? 0
                        memberRow(memberID, index: index)
                            .deleteDisabled(true)
                            .accessibilityActions {
                                if index > 0 {
                                    Button(String(localized: "上移")) {
                                        moveSingle(from: index, to: index - 1)
                                    }
                                    Button(String(localized: "移到最前")) {
                                        moveSingle(from: index, to: 0)
                                    }
                                }
                                if index < orderedMembers.count - 1 {
                                    Button(String(localized: "下移")) {
                                        moveSingle(from: index, to: index + 1)
                                    }
                                }
                            }
                    }
                    .onMove(perform: moveMembers)
                } header: {
                    Text(String(localized: "\(groupName)（\(orderedMembers.count) 个模型来源）"))
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "按住右侧手柄拖动即可调整模型来源顺序。排第一的模型决定该组对外的默认能力，顺序故障转移模式下会按此顺序依次尝试。"))
                        if isAutoOrigin {
                            Text(String(localized: "此组由 magpie 自动发现，保存排序后会保留原标识并转为你的自定义配置。"))
                                .foregroundStyle(MagpieTheme.accent)
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text(errorMessage)
                        }
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .magpieListStyle()
            .background(MagpieAuroraBackground())
            .environment(\.editMode, .constant(.active))
            .navigationTitle(String(localized: "调整模型来源顺序"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                        .disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        commit()
                    } label: {
                        if working {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(isPersistMode ? String(localized: "保存") : String(localized: "完成"))
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(working || (isPersistMode && !hasChanges))
                }
            }
            .onAppear {
                guard !primed else { return }
                primed = true
                orderedMembers = normalizedInitialMembers
            }
        }
    }

    private func memberRow(_ memberID: String, index: Int) -> some View {
        let info = infoByID[memberID]
        let ref = modelByID[memberID]
        let providerID = info?.provider ?? ref?.provider ?? memberID.split(separator: "/").first.map(String.init) ?? memberID
        let displayName = info?.displayName ?? ref?.displayName ?? memberID
        let iconName = info?.icon ?? ref?.icon ?? providerID
        let isOff = offIDs.contains(memberID)
        let isMatched = matchedIDs.contains(memberID)
        let weight = weights[memberID] ?? 1

        return HStack(spacing: 11) {
            Text("\(index + 1)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(index == 0 ? MagpieTheme.accent : MagpieTheme.textSecondary)
                .frame(width: 22, height: 22)
                .background(index == 0 ? MagpieTheme.accentSoft : MagpieTheme.pill)
                .clipShape(Circle())

            MagpieIconView(
                icon: iconName,
                name: info?.name ?? ref?.providerName ?? displayName,
                size: 28,
                cornerRadius: 6
            )
            .opacity(isOff ? 0.55 : 1)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(displayName)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(isOff ? MagpieTheme.textMuted : MagpieTheme.textPrimary)
                        .lineLimit(1)

                    if info?.group == true {
                        MagpieStatusChip(text: String(localized: "嵌套组"), color: MagpieTheme.purple)
                    }
                    if isMatched {
                        MagpieStatusChip(text: String(localized: "规则匹配"), color: MagpieTheme.purple)
                    }
                    if isOff {
                        MagpieStatusChip(text: String(localized: "已停用"), color: MagpieTheme.amber)
                    }
                    if weight > 1 {
                        MagpieStatusChip(text: "×\(weight)", color: MagpieTheme.cyan)
                    }
                }

                Text(memberID)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)
        }
        .padding(.vertical, 2)
    }

    private func moveMembers(from source: IndexSet, to destination: Int) {
        orderedMembers.move(fromOffsets: source, toOffset: destination)
        MagpieHaptics.light()
    }

    private func moveSingle(from sourceIndex: Int, to targetIndex: Int) {
        guard orderedMembers.indices.contains(sourceIndex),
              orderedMembers.indices.contains(targetIndex),
              sourceIndex != targetIndex else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            let item = orderedMembers.remove(at: sourceIndex)
            orderedMembers.insert(item, at: targetIndex)
        }
        MagpieHaptics.light()
    }

    private func commit() {
        switch mode {
        case .draft(let onApply):
            onApply(orderedMembers)
            MagpieHaptics.success()
            dismiss()
        case .persist(let onSave):
            working = true
            errorMessage = nil
            let nextOrder = orderedMembers
            Task {
                let error = await onSave(nextOrder)
                working = false
                if let error {
                    errorMessage = error
                    MagpieHaptics.error()
                } else {
                    dismiss()
                }
            }
        }
    }
}
