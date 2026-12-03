import SwiftUI

/// 新建 / 编辑路由组：对齐官方 Routing 页的组编辑面板。
/// 支持策略、亲和性、成员排序、模型选择与「仅经路由组使用」。
struct GroupEditView: View {
    /// nil = 新建；否则编辑该组（含自动发现组原地保存）。
    let editing: GroupDTO?
    var onSaved: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @Environment(GroupsViewModel.self) private var viewModel

    @State private var nameDraft = ""
    @State private var idDraft = ""
    @State private var routingDraft = "smart"
    @State private var affinityDraft = ""
    @State private var unlistedDraft = false
    @State private var sinkDraft = false
    @State private var members: [String] = []
    @State private var showingMemberPicker = false
    @State private var showingMemberReorder = false
    @State private var showingManualMember = false
    @State private var manualMember = ""
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var primed = false
    @State private var classifierDraft = ""
    @State private var classifierMoreDraft: [String] = []
    @State private var classifyPromptDraft = ""
    @State private var rulesDraft = ""
    @State private var showingAdvanced = false
    @State private var rulesError: String?

    private var isEditing: Bool { editing != nil }
    private var fromID: String? { editing?.id }
    private var matchedSet: Set<String> { Set(editing?.matched ?? []) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if editing?.auto == true {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "wand.and.stars")
                                .foregroundStyle(MagpieTheme.accent)
                            Text(String(localized: "此组由 magpie 自动发现，保存修改后会保留原标识并转为你的自定义配置。"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textSecondary)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .magpieCard(padding: 12)
                    }

                    if let saveError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text(saveError)
                            Spacer(minLength: 0)
                        }
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .magpieCard(padding: 12)
                    }

                    basicsCard
                    strategyCard
                    advancedCard
                    membersCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .magpiePageBackground()
            .navigationTitle(isEditing ? String(localized: "编辑路由组") : String(localized: "新建路由组"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        if isSaving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "保存")).fontWeight(.semibold)
                        }
                    }
                    .disabled(isSaving || slugifiedID.isEmpty || nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .sheet(isPresented: $showingMemberPicker) {
                GroupMemberPicker(models: viewModel.models, matchedIDs: matchedSet, selected: $members)
            }
            .sheet(isPresented: $showingMemberReorder) {
                let currentInfo = viewModel.group(id: editing?.id ?? "")?.memberInfo ?? editing?.memberInfo ?? []
                GroupMemberOrderSheet(
                    groupName: nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? (editing?.name ?? String(localized: "新建路由组"))
                        : nameDraft.trimmingCharacters(in: .whitespacesAndNewlines),
                    initialMembers: members,
                    memberInfo: currentInfo,
                    modelCatalog: viewModel.models,
                    matchedIDs: matchedSet,
                    offIDs: Set(editing?.off ?? []),
                    weights: editing?.weights ?? [:],
                    isAutoOrigin: editing?.auto == true,
                    mode: .draft { reordered in
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            members = reordered
                        }
                    }
                )
            }
            .alert(String(localized: "手动添加成员"), isPresented: $showingManualMember) {
                TextField("provider/model", text: $manualMember)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(String(localized: "取消"), role: .cancel) { manualMember = "" }
                Button(String(localized: "添加")) {
                    let value = manualMember.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty, !members.contains(value) {
                        members.append(value)
                    }
                    manualMember = ""
                }
            } message: {
                Text(String(localized: "支持固定推理档（provider/model:high）、固定账号（provider/model#id）或嵌套组（group/id）。"))
            }
            .task { primeIfNeeded() }
            .onAppear { primeIfNeeded() }
        }
    }

    // MARK: - 基础信息
    private var basicsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(String(localized: "名称"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textSecondary)
                TextField(String(localized: "例如 Coding 主力组"), text: $nameDraft)
                    .padding(10)
                    .background(MagpieTheme.cardSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(String(localized: "ID（Agent 通过 group/ID 选择它）"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textSecondary)
                TextField("my-group", text: $idDraft)
                    .font(.system(size: 12, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(MagpieTheme.cardSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                let previewRef = (editing != nil && slugifiedID == editing?.id)
                    ? editing!.ref
                    : "group/\(slugifiedID)"
                Text(previewRef)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(MagpieTheme.accent)
            }

            Toggle(isOn: $unlistedDraft) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "仅经路由组使用"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Text(String(localized: "组的模型不直接出现在 Agent 的模型列表"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
            }
            .tint(MagpieTheme.green)
        }
        .magpieCard()
    }

    // MARK: - 策略
    private var strategyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: GroupRouting.icon(routingDraft))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.accent)
                Text(String(localized: "分发策略"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textPrimary)
                Spacer()
                Picker("", selection: $routingDraft) {
                    ForEach(GroupRouting.editable, id: \.id) { item in
                        Text(item.label).tag(item.id)
                    }
                    if !viewModel.jsRoutings.isEmpty {
                        Divider()
                        ForEach(viewModel.jsRoutings) { js in
                            Text(js.displayName).tag(js.id)
                        }
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(MagpieTheme.accent)
            }

            Text(GroupRouting.description(routingDraft))
                .font(.caption)
                .foregroundStyle(MagpieTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider().background(MagpieTheme.borderSubtle)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "对话保持 (Affinity)"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Text(String(localized: "同一会话是否固定在同一账号"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
                Spacer()
                Picker("", selection: $affinityDraft) {
                    Text(String(localized: "自动")).tag("")
                    Text(String(localized: "整个会话")).tag("session")
                    Text(String(localized: "仅当前轮")).tag("turn")
                    Text(String(localized: "不保持")).tag("off")
                    Text(String(localized: "严格保持")).tag("strict")
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(MagpieTheme.textSecondary)
            }

            Divider().background(MagpieTheme.borderSubtle)

            Toggle(isOn: $sinkDraft) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "限流后置"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Text(String(localized: "仍有额度但被限流的账号排到后面"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textSecondary)
                }
            }
            .tint(MagpieTheme.green)
        }
        .magpieCard()
    }

    // MARK: - 规则与分类器
    private var advancedCard: some View {
        DisclosureGroup(isExpanded: $showingAdvanced) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "分类器"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(MagpieTheme.textPrimary)
                        Text(String(localized: "先由它判断难度，再按规则选成员"))
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.textSecondary)
                    }
                    Spacer()
                    Picker("", selection: $classifierDraft) {
                        Text(String(localized: "无")).tag("")
                        ForEach(viewModel.deciders) { model in
                            Text(model.displayName).tag(model.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .tint(MagpieTheme.accent)
                }

                if !classifierDraft.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(String(localized: "备用分类器"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(MagpieTheme.textSecondary)
                            Spacer()
                            Menu {
                                ForEach(viewModel.deciders.filter { $0.id != classifierDraft && !classifierMoreDraft.contains($0.id) }) { model in
                                    Button(model.displayName) {
                                        classifierMoreDraft.append(model.id)
                                    }
                                }
                            } label: {
                                Label(String(localized: "添加备用"), systemImage: "plus.circle")
                                    .font(.caption2.weight(.semibold))
                            }
                        }

                        if !classifierMoreDraft.isEmpty {
                            VStack(spacing: 0) {
                                ForEach(Array(classifierMoreDraft.enumerated()), id: \.element) { index, id in
                                    HStack(spacing: 8) {
                                        Text("\(index + 1)")
                                            .font(.system(size: 10, weight: .bold, design: .rounded))
                                            .foregroundStyle(MagpieTheme.textSecondary)
                                            .frame(width: 18, height: 18)
                                            .background(MagpieTheme.pill, in: Circle())

                                        Text(viewModel.deciders.first(where: { $0.id == id })?.displayName ?? id)
                                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.textPrimary)
                                            .lineLimit(1)

                                        Spacer(minLength: 4)

                                        if classifierMoreDraft.count >= 2 {
                                            HStack(spacing: 5) {
                                                Button {
                                                    moveBackupClassifier(index, by: -1)
                                                } label: {
                                                    Image(systemName: "chevron.up")
                                                        .font(.system(size: 10, weight: .bold))
                                                        .foregroundStyle(index == 0 ? MagpieTheme.textMuted.opacity(0.35) : MagpieTheme.textPrimary)
                                                        .frame(width: 26, height: 26)
                                                        .background(
                                                            index == 0 ? MagpieTheme.pill.opacity(0.45) : MagpieTheme.pill,
                                                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                        )
                                                        .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.plain)
                                                .disabled(index == 0)
                                                .accessibilityLabel(String(localized: "上移"))

                                                Button {
                                                    moveBackupClassifier(index, by: 1)
                                                } label: {
                                                    Image(systemName: "chevron.down")
                                                        .font(.system(size: 10, weight: .bold))
                                                        .foregroundStyle(index == classifierMoreDraft.count - 1 ? MagpieTheme.textMuted.opacity(0.35) : MagpieTheme.textPrimary)
                                                        .frame(width: 26, height: 26)
                                                        .background(
                                                            index == classifierMoreDraft.count - 1 ? MagpieTheme.pill.opacity(0.45) : MagpieTheme.pill,
                                                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                        )
                                                        .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.plain)
                                                .disabled(index == classifierMoreDraft.count - 1)
                                                .accessibilityLabel(String(localized: "下移"))
                                            }
                                        }

                                        Button {
                                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                                classifierMoreDraft.removeAll { $0 == id }
                                            }
                                            MagpieHaptics.light()
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 14))
                                                .foregroundStyle(MagpieTheme.textMuted)
                                                .frame(width: 26, height: 26)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(String(localized: "移除"))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)

                                    if index < classifierMoreDraft.count - 1 {
                                        Divider().background(MagpieTheme.borderSubtle).padding(.leading, 34)
                                    }
                                }
                            }
                            .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(String(localized: "自定义分类提示词（可选）"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MagpieTheme.textSecondary)
                    TextEditor(text: $classifyPromptDraft)
                        .font(.system(size: 10.5, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 72)
                        .padding(8)
                        .background(MagpieTheme.cardSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(String(localized: "规则 (JSON 数组)"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MagpieTheme.textSecondary)
                    TextEditor(text: $rulesDraft)
                        .font(.system(size: 10.5, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 110)
                        .padding(8)
                        .background(MagpieTheme.cardSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text(String(localized: "每条形如 {\"use\":\"provider/model\",\"intent\":\"a hard task…\"}，另可带 effort 与 compact。留空则不写规则。"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textSecondary)
                }

                if let rulesError {
                    Text(rulesError)
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.red)
                }
            }
            .padding(.top, 10)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MagpieTheme.purple)
                Text(String(localized: "规则与分类器"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textPrimary)
                Spacer()
                if !classifierDraft.isEmpty || !rulesDraft.isEmpty {
                    MagpieStatusChip(text: String(localized: "已配置"), color: MagpieTheme.purple)
                }
            }
        }
        .padding(14)
        .magpieCard(padding: 0)
    }

    // MARK: - 成员
    private var membersCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(String(localized: "成员（按顺序尝试）"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textSecondary)
                Text("\(members.count)")
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textSecondary)
                Spacer()
                if members.count >= 2 {
                    Button {
                        showingMemberReorder = true
                    } label: {
                        Label(String(localized: "拖动排序"), systemImage: "arrow.up.arrow.down")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(MagpieTheme.accentSoft, in: Capsule())
                            .foregroundStyle(MagpieTheme.accent)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showingMemberPicker = true
                } label: {
                    Label(String(localized: "添加模型"), systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(MagpieTheme.accent)

                Button {
                    showingManualMember = true
                } label: {
                    Image(systemName: "keyboard")
                        .font(.caption.weight(.semibold))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(MagpieTheme.textSecondary)
                .accessibilityLabel(String(localized: "手动添加成员"))
            }
            .padding(.horizontal, 4)

            if members.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "square.3.layers.3d.slash")
                        .font(.system(size: 26))
                        .foregroundStyle(MagpieTheme.textMuted.opacity(0.7))
                    Text(String(localized: "还没有成员。添加至少一个模型后，组才能就绪。"))
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .magpieCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(members.enumerated()), id: \.element) { index, member in
                        memberRow(member, index: index)
                        if index < members.count - 1 {
                            Divider().background(MagpieTheme.borderSubtle).padding(.leading, 52)
                        }
                    }
                }
                .magpieCard(padding: 0)

                Text(
                    members.count >= 2
                        ? String(localized: "在组内，模型会按此顺序参与故障转移；可点「拖动排序」直接拖拽，或用行尾箭头微调。")
                        : String(localized: "在组内，模型会按此顺序参与故障转移；Smart / Rotate 等策略会在此基础上权衡。")
                )
                .font(.caption2)
                .foregroundStyle(MagpieTheme.textSecondary)
                .padding(.horizontal, 4)
            }
        }
    }

    private func memberRow(_ member: String, index: Int) -> some View {
        let providerID = member.split(separator: "/").first.map(String.init) ?? member
        let info = (viewModel.group(id: editing?.id ?? "")?.memberInfo ?? editing?.memberInfo)?.first { $0.id == member }
        let catalogRef = viewModel.models.first { $0.id == member }
        let isMatched = matchedSet.contains(member)
        let displayName = info?.displayName ?? catalogRef?.displayName ?? member
        let iconName = info?.icon ?? catalogRef?.icon ?? providerID
        let iconTitle = info?.name ?? catalogRef?.providerName ?? member

        return HStack(spacing: 10) {
            Text("\(index + 1)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(index == 0 ? MagpieTheme.accent : MagpieTheme.textSecondary)
                .frame(width: 20, height: 20)
                .background(index == 0 ? MagpieTheme.accentSoft : MagpieTheme.pill)
                .clipShape(Circle())

            MagpieIconView(icon: iconName, name: iconTitle, size: 28, cornerRadius: 6)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(displayName)
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textPrimary)
                        .lineLimit(1)
                    if isMatched {
                        MagpieStatusChip(text: String(localized: "规则匹配"), color: MagpieTheme.purple)
                    }
                }
                HStack(spacing: 6) {
                    Text(member)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .lineLimit(1)
                    if let billing = info?.billing, !billing.isEmpty {
                        MagpieStatusChip(text: billing.uppercased(), color: billing == "plan" ? MagpieTheme.green : MagpieTheme.amber)
                    }
                }
            }

            Spacer(minLength: 4)

            if members.count >= 2 {
                HStack(spacing: 6) {
                    Button {
                        moveMember(index, by: -1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(index == 0 ? MagpieTheme.textMuted.opacity(0.35) : MagpieTheme.textPrimary)
                            .frame(width: 30, height: 30)
                            .background(
                                index == 0 ? MagpieTheme.pill.opacity(0.45) : MagpieTheme.pill,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(index == 0)
                    .accessibilityLabel(String(localized: "上移"))

                    Button {
                        moveMember(index, by: 1)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(index == members.count - 1 ? MagpieTheme.textMuted.opacity(0.35) : MagpieTheme.textPrimary)
                            .frame(width: 30, height: 30)
                            .background(
                                index == members.count - 1 ? MagpieTheme.pill.opacity(0.45) : MagpieTheme.pill,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(index == members.count - 1)
                    .accessibilityLabel(String(localized: "下移"))
                }
            }

            if !isMatched {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        members.remove(at: index)
                    }
                    MagpieHaptics.light()
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(MagpieTheme.red.opacity(0.85))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "移除"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - 逻辑
    private var slugifiedID: String {
        let lowered = idDraft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.")
        var out = ""
        for scalar in lowered.unicodeScalars {
            if allowed.contains(scalar) { out.unicodeScalars.append(scalar) }
            else if scalar == " " || scalar == "_" || scalar == "/" { out.append("-") }
        }
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
    }

    private func moveMember(_ index: Int, by offset: Int) {
        let target = index + offset
        guard members.indices.contains(index), members.indices.contains(target) else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            members.swapAt(index, target)
        }
        MagpieHaptics.light()
    }

    private func moveBackupClassifier(_ index: Int, by offset: Int) {
        let target = index + offset
        guard classifierMoreDraft.indices.contains(index), classifierMoreDraft.indices.contains(target) else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            classifierMoreDraft.swapAt(index, target)
        }
        MagpieHaptics.light()
    }

    private func primeIfNeeded() {
        guard !primed else { return }
        primed = true
        guard let editing else {
            nameDraft = ""
            idDraft = ""
            routingDraft = "smart"
            return
        }
        nameDraft = editing.name
        idDraft = editing.id
        routingDraft = (editing.routing?.isEmpty == false) ? editing.routing! : "smart"
        affinityDraft = editing.affinity ?? ""
        unlistedDraft = editing.unlists ?? false
        sinkDraft = editing.sink ?? false
        members = editing.orderedMembers
        classifierDraft = editing.classifier ?? ""
        classifierMoreDraft = editing.classifierMore ?? []
        classifyPromptDraft = editing.classifyPrompt ?? ""
        rulesDraft = editing.rules?.prettyText ?? ""
    }

    private func save() {
        guard let client = app.client else { return }
        saveError = nil
        rulesError = nil

        var rulesValue: JSONValue?
        let rulesText = rulesDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rulesText.isEmpty {
            guard let parsed = JSONValue.parse(rulesText) else {
                rulesError = String(localized: "规则不是合法的 JSON。")
                showingAdvanced = true
                return
            }
            if case .array = parsed {
                rulesValue = parsed
            } else {
                rulesError = String(localized: "规则需要是一个 JSON 数组。")
                showingAdvanced = true
                return
            }
        }

        isSaving = true
        let trimmedName = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let classifier = classifierDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = GroupDraft(
            id: slugifiedID,
            name: trimmedName,
            members: members,
            routing: routingDraft,
            affinity: affinityDraft,
            unlists: unlistedDraft,
            sink: sinkDraft,
            keys: editing?.keys,
            accounts: editing?.accounts,
            classifier: classifier.isEmpty ? nil : classifier,
            classifierMore: classifierMoreDraft.isEmpty ? nil : classifierMoreDraft,
            classifyPrompt: classifyPromptDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil
                : classifyPromptDraft.trimmingCharacters(in: .whitespacesAndNewlines),
            rules: rulesValue
        )
        Task {
            let ok = await viewModel.save(client: client, draft: draft, editing: editing, from: fromID)
            isSaving = false
            if ok {
                onSaved?(draft.id)
                dismiss()
            } else {
                saveError = viewModel.errorMessage ?? String(localized: "保存失败")
            }
        }
    }
}

// MARK: - 成员选择器
private struct GroupMemberPicker: View {
    let models: [GroupModelRefDTO]
    let matchedIDs: Set<String>
    @Binding var selected: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var filtered: [GroupModelRefDTO] {
        guard !searchText.isEmpty else { return models }
        let q = searchText.lowercased()
        return models.filter {
            $0.id.lowercased().contains(q)
                || $0.displayName.lowercased().contains(q)
                || ($0.providerName?.lowercased().contains(q) ?? false)
        }
    }

    private var grouped: [(provider: String, items: [GroupModelRefDTO])] {
        let dict = Dictionary(grouping: filtered) { $0.providerName ?? $0.provider ?? "—" }
        return dict.keys.sorted().map { key in
            let sortedItems = dict[key]!.sorted { a, b in
                let ra = a.released ?? ""
                let rb = b.released ?? ""
                if ra != rb {
                    if ra.isEmpty { return false }
                    if rb.isEmpty { return true }
                    return ra > rb
                }
                return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            }
            return (key, sortedItems)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text(String(localized: "已选 \(selected.count) 个成员"))
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.textSecondary)
                        Spacer()
                        Button(String(localized: "清空")) {
                            selected.removeAll { !matchedIDs.contains($0) }
                        }
                        .font(.caption.weight(.semibold))
                    }
                }

                ForEach(grouped.indices, id: \.self) { groupIndex in
                    let group = grouped[groupIndex]
                    Section {
                        ForEach(group.items) { model in
                            let isMatched = matchedIDs.contains(model.id)
                            Button {
                                if !isMatched {
                                    toggle(model.id)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    MagpieIconView(icon: model.icon ?? model.provider, name: model.providerName ?? model.provider ?? "model", size: 22, cornerRadius: 5)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 5) {
                                            Text(model.displayName)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(MagpieTheme.textPrimary)
                                            if isMatched {
                                                MagpieStatusChip(text: String(localized: "规则匹配"), color: MagpieTheme.purple)
                                            }
                                        }
                                        Text(model.id)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(MagpieTheme.textSecondary)
                                    }
                                    Spacer()
                                    if selected.contains(model.id) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(isMatched ? MagpieTheme.purple : MagpieTheme.accent)
                                    } else {
                                        Image(systemName: "circle")
                                            .foregroundStyle(MagpieTheme.textMuted.opacity(0.5))
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text(group.provider)
                    }
                }
            }
            .searchable(text: $searchText, prompt: String(localized: "搜索模型或提供方…"))
            .navigationTitle(String(localized: "选择成员模型"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
        }
    }

    private func toggle(_ id: String) {
        if let index = selected.firstIndex(of: id) {
            selected.remove(at: index)
        } else {
            selected.append(id)
        }
        MagpieHaptics.light()
    }
}
