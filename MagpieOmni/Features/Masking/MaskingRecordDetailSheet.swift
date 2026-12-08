import SwiftUI
import UIKit

/// 原版风格单条请求脱敏详情（对齐官方 `drawMaskOne`）：
/// 1. 头部路由与 5 步流转流水线（收到 → 发现 → 替换 → 发送/拦截 → 回复还原）
/// 2. 拦截说明卡片与一键「改为脱敏发送」
/// 3. 请求内容对比（原值 / 厂商看到的 / 对比）
/// 4. 逐项脱敏明细（点击展开原值、复制、加入永不脱敏）
struct MaskingRecordDetailSheet: View {
    let initialRecord: MaskingRecordDTO
    var viewModel: MaskingViewModel

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private enum ContentViewMode: String, CaseIterable, Identifiable {
        case both
        case original
        case vendor

        var id: String { rawValue }

        var title: String {
            switch self {
            case .original: return String(localized: "原值")
            case .vendor: return String(localized: "厂商看到的")
            case .both: return String(localized: "对比")
            }
        }
    }

    @State private var record: MaskingRecordDTO
    @State private var sentBody: String?
    @State private var revealedValues: [String: String] = [:]
    @State private var isLoadingBody = true
    @State private var contentMode: ContentViewMode = .both
    @State private var pickedPlaceholder: String?
    @State private var allowed: Set<String> = []
    @State private var copiedPlaceholder: String?
    @State private var noticeMessage: String?
    @State private var switchedToMask = false

    init(record: MaskingRecordDTO, viewModel: MaskingViewModel) {
        self.initialRecord = record
        self.viewModel = viewModel
        _record = State(initialValue: record)
    }

    private var summaryKinds: [MaskingCountDTO] {
        viewModel.summary?.kinds ?? []
    }

    private var agentInfo: (name: String, icon: String?) {
        viewModel.resolveAgent(record.agent, in: app)
    }

    private var providerInfo: (name: String, icon: String?) {
        viewModel.resolveProvider(record.provider)
    }

    private var blockedKinds: [String] {
        Array(Set((record.values ?? []).filter { $0.action == "block" }.map(\.k))).sorted()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    routeAndStepsCard

                    if record.isBlocked {
                        blockedBannerCard
                    }

                    contentDiffCard

                    howMaskedCard

                    if let noticeMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(MagpieTheme.accent)
                            Text(noticeMessage)
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.textSecondary)
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .padding(.bottom, 24)
            }
            .magpiePageBackground()
            .navigationTitle(String(localized: "脱敏详情"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .task {
                await loadDetails()
            }
        }
    }

    // MARK: - 1. 路由头部与 5 步流转

    private var routeAndStepsCard: some View {
        let valuesCount = record.values?.count ?? 0
        let detectors = Array(Set((record.values ?? []).map { MaskingFormat.byName($0.b) })).sorted().joined(separator: "、")
        let restored = record.totalRestored
        let hasMemory = sentBody != nil || !revealedValues.isEmpty || !(record.snips ?? [:]).isEmpty

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if record.agent?.isEmpty == false {
                    MaskingCircularNodeIcon(icon: agentInfo.icon, name: agentInfo.name, size: 26)
                    Text(agentInfo.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MagpieTheme.textPrimary)
                        .lineLimit(1)
                    Image(systemName: "arrow.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MagpieTheme.textMuted)
                }

                MaskingCircularNodeIcon(icon: providerInfo.icon, name: providerInfo.name, size: 26)
                Text(providerInfo.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(MaskingFormat.timeHM(record.date))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(MagpieTheme.textMuted)
            }

            HStack(spacing: 6) {
                if let model = record.model, !model.isEmpty {
                    Text(model)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(MagpieTheme.pill, in: Capsule())
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .lineLimit(1)
                }
                if let what = record.what, !what.isEmpty, what != "chat" {
                    MagpieStatusChip(text: MaskingFormat.whatName(what), color: MagpieTheme.cyan)
                }
                if record.isBlocked {
                    MagpieStatusChip(text: String(localized: "已拦截"), color: MagpieTheme.red)
                }
            }

            Divider().background(MagpieTheme.borderSubtle)

            // 5 步流转流水线（对齐官方 maskSteps）
            VStack(alignment: .leading, spacing: 10) {
                stepRow(
                    index: 1,
                    title: String(localized: "收到请求"),
                    subtitle: {
                        var parts: [String] = []
                        if record.agent?.isEmpty == false {
                            parts.append(String(localized: "来自 \(agentInfo.name)"))
                        }
                        if let sentBody {
                            parts.append(ByteCountFormatter.string(fromByteCount: Int64(sentBody.utf8.count), countStyle: .file))
                        }
                        return parts.joined(separator: " · ")
                    }(),
                    tint: MagpieTheme.accent
                )

                stepRow(
                    index: 2,
                    title: String(localized: "发现 \(valuesCount) 个敏感值"),
                    subtitle: {
                        var parts: [String] = []
                        if !detectors.isEmpty { parts.append(detectors) }
                        if let took = record.took, took > 0 {
                            parts.append(MaskingFormat.took(took))
                        }
                        return parts.joined(separator: " · ")
                    }(),
                    tint: MagpieTheme.accent
                )

                stepRow(
                    index: 3,
                    title: String(localized: "替换 \(record.n) 处"),
                    subtitle: String(localized: "在本机转为安全占位符"),
                    tint: MagpieTheme.accent
                )

                stepRow(
                    index: 4,
                    title: record.isBlocked ? String(localized: "已拦截请求") : String(localized: "已发给厂商"),
                    subtitle: record.isBlocked
                        ? String(localized: "未发往 \(providerInfo.name)")
                        : [providerInfo.name, record.model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                    tint: record.isBlocked ? MagpieTheme.red : MagpieTheme.green
                )

                stepRow(
                    index: 5,
                    title: record.isBlocked
                        ? String(localized: "回复还原")
                        : (restored > 0 ? String(localized: "回复已还原 \(restored) 处") : String(localized: "无需还原")),
                    subtitle: record.isBlocked
                        ? String(localized: "请求未发出")
                        : (restored > 0
                            ? String(localized: "在返回给 \(agentInfo.name) 前已换回原样")
                            : (hasMemory ? String(localized: "回复中未引用占位符") : String(localized: "服务端重启后不保留内存记录"))),
                    tint: restored > 0 ? MagpieTheme.green : MagpieTheme.textMuted
                )
            }
        }
        .magpieCard()
    }

    private func stepRow(index: Int, title: String, subtitle: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(index)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .frame(width: 20, height: 20)
                .background(tint.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(MagpieTheme.textPrimary)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - 2. 拦截说明卡

    private var blockedBannerCard: some View {
        let kindNames = blockedKinds.map(MaskingFormat.kindName).joined(separator: "、")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(MagpieTheme.red)
                Text(String(localized: "此请求已被拦截，未发往厂商"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MagpieTheme.red)
            }

            Text(
                String(localized: "请求中包含已设为拦截的敏感类型（\(kindNames.isEmpty ? String(localized: "敏感值") : kindNames)），magpie 已阻止发往 \(providerInfo.name)。")
            )
            .font(.caption)
            .foregroundStyle(MagpieTheme.textSecondary)

            if !blockedKinds.isEmpty {
                Button {
                    guard let client = app.client else { return }
                    Task {
                        if await viewModel.switchKindsToMask(client: client, app: app, kinds: blockedKinds) {
                            switchedToMask = true
                            noticeMessage = String(localized: "已将对应类型改为脱敏发送，后续请求将自动替换为占位符。")
                        }
                    }
                } label: {
                    Label(
                        switchedToMask ? String(localized: "已改为脱敏发送") : String(localized: "改为脱敏发送"),
                        systemImage: switchedToMask ? "checkmark.circle.fill" : "shield.lefthalf.filled"
                    )
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(switchedToMask ? MagpieTheme.green : MagpieTheme.accent)
                .controlSize(.small)
                .disabled(switchedToMask)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(MagpieTheme.redSoft.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(MagpieTheme.red.opacity(0.25), lineWidth: 1)
        )
    }

    // MARK: - 3. 请求内容对比（原值 / 厂商看到的 / 对比）

    private var contentDiffCard: some View {
        let excerpts = extractChangedExcerpts()
        let hasMemory = sentBody != nil || !revealedValues.isEmpty

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "请求内容"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Text(String(localized: "仅展示脱敏改写过的片段"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
                Spacer()
                if isLoadingBody {
                    ProgressView().controlSize(.small)
                }
            }

            Picker("", selection: $contentMode) {
                ForEach(ContentViewMode.allCases) { m in
                    Text(m.title).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if isLoadingBody {
                Text(String(localized: "正在读取请求内容…"))
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            } else if excerpts.isEmpty {
                Text(
                    hasMemory
                        ? String(localized: "没有可展开的改写文本片段。")
                        : String(localized: "请求正文与原值只保存在服务器内存中，重启或超出缓存数量后不再保留；脱敏记录仍保存类型、长度与前缀。")
                )
                .font(.caption)
                .foregroundStyle(MagpieTheme.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                VStack(spacing: 10) {
                    ForEach(excerpts) { item in
                        excerptBlock(item)
                    }
                }
            }
        }
        .magpieCard()
    }

    private struct TextExcerpt: Identifiable {
        let id: String
        let role: String
        let path: String
        let vendorText: String
    }

    private func extractChangedExcerpts() -> [TextExcerpt] {
        let placeholders = (record.values ?? []).map(\.p).filter { !$0.isEmpty }
        guard !placeholders.isEmpty else { return [] }

        if let body = sentBody, !body.isEmpty {
            // 从 JSON 叶子提取包含占位符的文本段
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                var results: [TextExcerpt] = []
                collectLeaves(obj, path: "", role: "", placeholders: placeholders, into: &results)
                if !results.isEmpty {
                    return Array(results.prefix(12))
                }
            }
            return [TextExcerpt(id: "raw", role: "", path: "", vendorText: snippetWindow(body, around: placeholders))]
        }

        // 退化为 snips 片段
        let snips = (record.snips ?? [:]).sorted { $0.key < $1.key }
        return snips.map { key, snip in
            TextExcerpt(id: key, role: "", path: key, vendorText: snip)
        }
    }

    private func collectLeaves(
        _ node: Any,
        path: String,
        role: String,
        placeholders: [String],
        into out: inout [TextExcerpt]
    ) {
        if out.count >= 12 { return }
        if let str = node as? String {
            if placeholders.contains(where: { str.contains($0) }) {
                out.append(TextExcerpt(
                    id: "\(path)|\(out.count)",
                    role: role,
                    path: path,
                    vendorText: snippetWindow(str, around: placeholders)
                ))
            }
            return
        }
        if let arr = node as? [Any] {
            for (idx, item) in arr.enumerated() {
                collectLeaves(item, path: "\(path)[\(idx)]", role: role, placeholders: placeholders, into: &out)
            }
            return
        }
        if let dict = node as? [String: Any] {
            let nextRole = (dict["role"] as? String) ?? (role.isEmpty ? (dict["type"] as? String ?? "") : role)
            for key in dict.keys.sorted() {
                let nextPath = path.isEmpty ? key : "\(path).\(key)"
                if let child = dict[key] {
                    collectLeaves(child, path: nextPath, role: nextRole, placeholders: placeholders, into: &out)
                }
            }
        }
    }

    private func snippetWindow(_ text: String, around placeholders: [String]) -> String {
        guard text.count > 420 else { return text }
        for p in placeholders {
            if let range = text.range(of: p) {
                let start = text.index(range.lowerBound, offsetBy: -110, limitedBy: text.startIndex) ?? text.startIndex
                let end = text.index(range.upperBound, offsetBy: 140, limitedBy: text.endIndex) ?? text.endIndex
                let prefix = start > text.startIndex ? "…" : ""
                let suffix = end < text.endIndex ? "…" : ""
                return prefix + String(text[start..<end]) + suffix
            }
        }
        return String(text.prefix(400)) + "…"
    }

    private func excerptBlock(_ item: TextExcerpt) -> some View {
        let originalText = restoreOriginals(in: item.vendorText)
        return VStack(alignment: .leading, spacing: 8) {
            if !item.role.isEmpty || !item.path.isEmpty {
                HStack(spacing: 6) {
                    if !item.role.isEmpty {
                        Text(item.role)
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(MagpieTheme.accentSoft, in: Capsule())
                            .foregroundStyle(MagpieTheme.accent)
                    }
                    if !item.path.isEmpty {
                        Text(item.path)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textMuted)
                            .lineLimit(1)
                    }
                }
            }

            switch contentMode {
            case .original:
                diffTextBox(title: nil, text: originalText, tint: MagpieTheme.amber)
            case .vendor:
                diffTextBox(title: nil, text: item.vendorText, tint: MagpieTheme.accent)
            case .both:
                VStack(spacing: 6) {
                    diffTextBox(title: String(localized: "本机原文"), text: originalText, tint: MagpieTheme.amber)
                    diffTextBox(title: String(localized: "发给厂商的内容"), text: item.vendorText, tint: MagpieTheme.accent)
                }
            }
        }
        .padding(10)
        .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func diffTextBox(title: String?, text: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
            }
            Text(text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(MagpieTheme.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(8)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func restoreOriginals(in vendorText: String) -> String {
        var result = vendorText
        for v in record.values ?? [] {
            let replacement = revealedValues[v.p] ?? MaskingFormat.shape(head: v.h, len: v.l)
            result = result.replacingOccurrences(of: v.p, with: replacement)
        }
        return result
    }

    // MARK: - 4. 逐项脱敏明细（How it was masked）

    private var howMaskedCard: some View {
        let values = record.values ?? []
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(localized: "脱敏明细"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textPrimary)
                Spacer()
                Text(String(localized: "\(values.count) 个值 · \(record.n) 处"))
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textMuted)
            }

            if values.isEmpty {
                Text(String(localized: "这条记录没有保留具体值。"))
                    .font(.caption)
                    .foregroundStyle(MagpieTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .magpieCard()
            } else {
                VStack(spacing: 8) {
                    ForEach(values) { value in
                        valueDetailCard(value)
                    }
                }
            }

            Text(String(localized: "原值仅保留在服务器内存中（重启后清空），点击单项可查看或复制原值；磁盘记录仅保留类型、长度与前缀。"))
                .font(.caption2)
                .foregroundStyle(MagpieTheme.textMuted)
                .padding(.horizontal, 2)
        }
    }

    private func valueDetailCard(_ value: MaskingValueDTO) -> some View {
        let dotColor = MaskingFormat.kindColor(value.k, in: summaryKinds)
        let isPicked = pickedPlaceholder == value.p
        let original = revealedValues[value.p]
        let displayOriginal = (isPicked && original != nil) ? original! : MaskingFormat.shape(head: value.h, len: value.l)
        let backCount = record.back?[value.p] ?? 0

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    pickedPlaceholder = isPicked ? nil : value.p
                }
                MagpieHaptics.light()
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 7, height: 7)
                        Text(MaskingFormat.kindName(value.k))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(MagpieTheme.textPrimary)
                        if value.action == "warn" {
                            MagpieStatusChip(text: String(localized: "明文放行"), color: MagpieTheme.amber)
                        } else if value.action == "block" {
                            MagpieStatusChip(text: String(localized: "拦截"), color: MagpieTheme.red)
                        }
                        Spacer()
                        Text("×\(max(1, value.n))")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textSecondary)
                    }

                    HStack(spacing: 6) {
                        Text(displayOriginal)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(isPicked && original != nil ? MagpieTheme.amber : MagpieTheme.textPrimary)
                            .lineLimit(2)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(MagpieTheme.textMuted)
                        Text(value.action == "warn" ? String(localized: "按原文发送") : value.p)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(dotColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(dotColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .lineLimit(1)
                    }

                    HStack(spacing: 12) {
                        Text(String(localized: "识别：\(MaskingFormat.byName(value.b))"))
                        if backCount > 0 {
                            Text(String(localized: "回复还原 \(backCount) 处"))
                                .foregroundStyle(MagpieTheme.green)
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textMuted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                if let original, !original.isEmpty {
                    Button {
                        UIPasteboard.general.string = original
                        copiedPlaceholder = value.p
                        MagpieHaptics.success()
                    } label: {
                        Label(
                            copiedPlaceholder == value.p ? String(localized: "已复制原值") : String(localized: "复制原值"),
                            systemImage: copiedPlaceholder == value.p ? "checkmark" : "doc.on.doc"
                        )
                        .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                if value.action != "warn" {
                    if allowed.contains(value.p) {
                        Label(String(localized: "已加入永不脱敏"), systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(MagpieTheme.green)
                    } else {
                        Button {
                            allowPlaceholder(value.p)
                        } label: {
                            Text(String(localized: "不再脱敏"))
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isPicked ? dotColor.opacity(0.55) : MagpieTheme.borderSubtle, lineWidth: isPicked ? 1.2 : 0.8)
        )
    }

    // MARK: - 加载与操作

    private func loadDetails() async {
        guard let client = app.client else {
            isLoadingBody = false
            return
        }
        isLoadingBody = true
        if let fresh = await viewModel.fetchRecord(client: client, key: record.key) {
            record = fresh
        }
        let ps = (record.values ?? []).map(\.p)
        async let sentTask = viewModel.fetchSent(client: client, key: record.key)
        async let valsTask = viewModel.revealValues(client: client, placeholders: ps)
        sentBody = await sentTask
        revealedValues = await valsTask
        if sentBody == nil && revealedValues.isEmpty {
            contentMode = .vendor
        }
        isLoadingBody = false
    }

    private func allowPlaceholder(_ p: String) {
        guard let client = app.client else { return }
        Task {
            if await viewModel.allow(client: client, placeholder: p) {
                allowed.insert(p)
                noticeMessage = String(localized: "已加入「永不脱敏」，新消息将按原文发送。")
                MagpieHaptics.success()
            } else {
                noticeMessage = String(localized: "服务器已不再记得这个值的原文（重启后失效）。")
            }
        }
    }
}
