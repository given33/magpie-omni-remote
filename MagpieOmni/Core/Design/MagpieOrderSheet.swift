import SwiftUI

/// 通用原生拖拽排序条目，供 Agents / Providers / Groups / Gateway / Usage 等排序面板复用。
struct MagpieOrderItem: Identifiable, Hashable, Sendable {
    enum Tone: Hashable, Sendable {
        case accent
        case green
        case amber
        case red
        case purple
        case cyan
        case muted

        var color: Color {
            switch self {
            case .accent: return MagpieTheme.accent
            case .green: return MagpieTheme.green
            case .amber: return MagpieTheme.amber
            case .red: return MagpieTheme.red
            case .purple: return MagpieTheme.purple
            case .cyan: return MagpieTheme.cyan
            case .muted: return MagpieTheme.textMuted
            }
        }

        var softBackground: Color {
            switch self {
            case .accent: return MagpieTheme.accentSoft
            case .green: return MagpieTheme.greenSoft
            case .amber: return MagpieTheme.amberSoft
            case .red: return MagpieTheme.redSoft
            case .purple: return MagpieTheme.purple.opacity(0.12)
            case .cyan: return MagpieTheme.cyan.opacity(0.12)
            case .muted: return MagpieTheme.pill
            }
        }
    }

    struct Badge: Hashable, Sendable {
        let text: String
        let tone: Tone
    }

    var id: String
    var title: String
    var subtitle: String? = nil
    var icon: String? = nil
    var iconName: String? = nil
    var systemIcon: String? = nil
    var systemIconTone: Tone = .accent
    var badges: [Badge] = []
    var isDimmed: Bool = false
    /// 当服务端要求首位必须处于启用状态（如提供方多密钥/多账号排序）时使用。
    var canBeFirst: Bool = true
}

/// 统一 Apple HIG 原生拖拽排序 Sheet：打开即启用系统 `EditMode` 拖拽手柄，
/// 禁用左侧删除控件并提供 VoiceOver 移动操作，所有板块保持一致手感与低栈开销。
struct MagpieOrderSheet: View {
    let title: String
    let sectionHeader: String?
    let footerText: String
    let firstItemInvalidMessage: String?
    let items: [MagpieOrderItem]
    let onSave: ([String]) async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var orderedItems: [MagpieOrderItem] = []
    @State private var working = false
    @State private var errorMessage: String?
    @State private var primed = false

    init(
        title: String,
        sectionHeader: String? = nil,
        footerText: String,
        firstItemInvalidMessage: String? = nil,
        items: [MagpieOrderItem],
        onSave: @escaping ([String]) async -> String?
    ) {
        self.title = title
        self.sectionHeader = sectionHeader
        self.footerText = footerText
        self.firstItemInvalidMessage = firstItemInvalidMessage
        self.items = items
        self.onSave = onSave
    }

    private var normalizedInitialItems: [MagpieOrderItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    private var hasChanges: Bool {
        orderedItems.map(\.id) != normalizedInitialItems.map(\.id)
    }

    private var isFirstInvalid: Bool {
        guard firstItemInvalidMessage != nil, let first = orderedItems.first else { return false }
        return !first.canBeFirst
    }

    var body: some View {
        NavigationStack {
            List {
                if isFirstInvalid, let warning = firstItemInvalidMessage {
                    Section {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(MagpieTheme.amber)
                            Text(warning)
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textPrimary)
                        }
                    }
                }

                Section {
                    ForEach(orderedItems) { item in
                        let index = orderedItems.firstIndex(where: { $0.id == item.id }) ?? 0
                        row(item, index: index)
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
                                if index < orderedItems.count - 1 {
                                    Button(String(localized: "下移")) {
                                        moveSingle(from: index, to: index + 1)
                                    }
                                }
                            }
                    }
                    .onMove(perform: moveItems)
                } header: {
                    if let sectionHeader, !sectionHeader.isEmpty {
                        Text(sectionHeader)
                    }
                } footer: {
                    Text(footerText)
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
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                        .disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        if working {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "保存")).fontWeight(.semibold)
                        }
                    }
                    .disabled(working || !hasChanges || isFirstInvalid)
                }
            }
            .onAppear {
                guard !primed else { return }
                primed = true
                orderedItems = normalizedInitialItems
            }
        }
    }

    private func row(_ item: MagpieOrderItem, index: Int) -> some View {
        HStack(spacing: 11) {
            Text("\(index + 1)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(index == 0 ? MagpieTheme.accent : MagpieTheme.textSecondary)
                .frame(width: 22, height: 22)
                .background(index == 0 ? MagpieTheme.accentSoft : MagpieTheme.pill)
                .clipShape(Circle())

            if let systemIcon = item.systemIcon {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(item.isDimmed ? MagpieTheme.pill : item.systemIconTone.softBackground)
                        .frame(width: 28, height: 28)
                    Image(systemName: systemIcon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(item.isDimmed ? MagpieTheme.textSecondary : item.systemIconTone.color)
                }
            } else {
                MagpieIconView(
                    icon: item.icon ?? item.id,
                    name: item.iconName ?? item.title,
                    size: 28,
                    cornerRadius: 6
                )
                .opacity(item.isDimmed ? 0.55 : 1)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(item.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(item.isDimmed ? MagpieTheme.textSecondary : MagpieTheme.textPrimary)
                        .lineLimit(1)

                    ForEach(Array(item.badges.enumerated()), id: \.offset) { _, badge in
                        MagpieStatusChip(text: badge.text, color: badge.tone.color)
                    }
                }

                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)
        }
        .padding(.vertical, 2)
    }

    private func moveItems(from source: IndexSet, to destination: Int) {
        orderedItems.move(fromOffsets: source, toOffset: destination)
        MagpieHaptics.light()
    }

    private func moveSingle(from sourceIndex: Int, to targetIndex: Int) {
        guard orderedItems.indices.contains(sourceIndex),
              orderedItems.indices.contains(targetIndex),
              sourceIndex != targetIndex else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            let element = orderedItems.remove(at: sourceIndex)
            orderedItems.insert(element, at: targetIndex)
        }
        MagpieHaptics.light()
    }

    private func save() {
        working = true
        errorMessage = nil
        let order = orderedItems.map(\.id)
        Task {
            let error = await onSave(order)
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
