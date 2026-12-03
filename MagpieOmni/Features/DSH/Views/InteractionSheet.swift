import SwiftUI
import DSHCore

/// 次级 CTA：中性胶囊，热区不小于 44pt。
private struct SecondaryCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(MagpieTheme.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(MagpieTheme.pill, in: Capsule())
            .overlay(Capsule().stroke(MagpieTheme.borderSubtle, lineWidth: 0.8))
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

/// 危险 CTA：红色前景 + 淡红胶囊，热区不小于 44pt。
private struct DangerCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(MagpieTheme.red)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(MagpieTheme.redSoft, in: Capsule())
            .overlay(Capsule().stroke(MagpieTheme.red.opacity(0.35), lineWidth: 0.8))
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

struct InteractionSheet: View {
    let interaction: PendingInteraction
    @Environment(DSHDomainStore.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selections: [String: [String]] = [:]
    @State private var custom: [String: String] = [:]
    @State private var submitting = false
    @State private var problem: String?
    @State private var approveConfirm = false

    private var live: Bool { model.pending(for: interaction.sessionId).contains(interaction) }
    private var actionable: Bool { live && model.canWrite && !submitting }
    private var questions: [JSON] { interaction.request["questions"].array.filter { !$0["id"].string.isEmpty } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !live {
                        Label(String(localized: "此请求已由其他设备处理，或已结束。"), systemImage: "info.circle")
                            .foregroundStyle(Theme.meta)
                    } else if !model.canWrite {
                        Label(String(localized: "需要在电脑上开启「允许手机操作」。"), systemImage: "lock")
                            .foregroundStyle(Theme.meta)
                    }
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(MagpieTheme.red)
                    }
                    if interaction.kind == .approval {
                        approval
                    } else {
                        ForEach(Array(questions.enumerated()), id: \.offset) { _, item in question(item) }
                        // 主 CTA：提交答案。
                        Button {
                            MagpieHaptics.light()
                            Task { await submit(ActionPayload.answers(answers)) }
                        } label: {
                            Text(String(localized: "提交")).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(MagpiePrimaryButtonStyle())
                        .disabled(!actionable || questions.isEmpty || answers.count != questions.count)
                        .accessibilityIdentifier("submit-question")
                        // 次 CTA：不做决定，直接收起。
                        Button(String(localized: "稍后处理")) { dismiss() }
                            .buttonStyle(SecondaryCapsuleButtonStyle())
                            .disabled(submitting)
                    }
                }
                .padding(20)
                .frame(maxWidth: 620).frame(maxWidth: .infinity, alignment: .center)
            }
            .background(MagpieTheme.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "关闭")) { dismiss() }
                        .disabled(submitting)
                        .accessibilityLabel(String(localized: "关闭此请求"))
                }
            }
            .confirmationDialog(String(localized: "允许执行这项操作？"), isPresented: $approveConfirm, titleVisibility: .visible) {
                Button(String(localized: "仅允许本次")) { Task { await submit(.string("allowed-once")) } }.disabled(!actionable)
                Button(String(localized: "取消"), role: .cancel) {}
            } message: { Text(interaction.summary) }
        }
        .interactiveDismissDisabled(submitting)
    }

    private var title: String {
        switch interaction.kind {
        case .approval: String(localized: "审批请求")
        case .question: String(localized: "回答问题")
        case .planReview: String(localized: "审阅计划")
        }
    }

    private var approval: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(interaction.summary).font(.title3.bold())
            if !interaction.detail.isEmpty { Text(interaction.detail).textSelection(.enabled) }
            let callID = interaction.request["callId"].string
            if let tool = model.tool(callID), !tool.argsRaw.isEmpty {
                Text(String(localized: "请求执行的参数")).font(.headline)
                CodeBlockView(language: "json", code: tool.argsRaw)
            } else if let args = [interaction.request["arguments"], interaction.request["input"], interaction.request["args"]]
                .first(where: { $0 != .null }) {
                CodeBlockView(language: "json", code: args.string.isEmpty ? args.pretty : args.string)
            }
            // 主 CTA：允许一次（先经确认对话框）。
            Button {
                MagpieHaptics.light()
                approveConfirm = true
            } label: {
                Text(String(localized: "仅允许本次")).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(MagpiePrimaryButtonStyle())
            .disabled(!actionable)
            .accessibilityIdentifier("approve-once")
            // 危险 CTA：拒绝执行。
            Button {
                MagpieHaptics.warning()
                Task { await submit(.string("rejected")) }
            } label: {
                Label(String(localized: "拒绝"), systemImage: "xmark.circle.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(DangerCapsuleButtonStyle())
            .disabled(!actionable)
            .accessibilityIdentifier("reject-approval")
            // 次 CTA：不做决定，稍后再说。
            Button(String(localized: "稍后处理")) { dismiss() }
                .buttonStyle(SecondaryCapsuleButtonStyle())
                .disabled(submitting)
        }
    }

    private func question(_ value: JSON) -> some View {
        let id = value["id"].string
        let intent = value["intent"]["kind"].string
        let display = value["intent"]["display"]
        let fixed = intent == "plan-review" || intent == "approval"
        let multiple = !fixed && value["multiSelect"].bool
        let selected = selections[id, default: []]
        return VStack(alignment: .leading, spacing: 8) {
            if !value["header"].string.isEmpty { Text(value["header"].string).font(DSHFont.meta).foregroundStyle(Theme.meta) }
            Text(localized(display["question"], fallback: value["question"].string)).font(.headline)
            let detail = localized(display["detail"], fallback: value["detail"].string)
            if !detail.isEmpty { MarkdownView(text: detail) }
            ForEach(Array(value["options"].array.enumerated()), id: \.offset) { _, option in
                let label = option["label"].string
                if !label.isEmpty {
                    Button {
                        MagpieHaptics.selection()
                        if multiple {
                            selections[id] = selected.contains(label) ? selected.filter { $0 != label } : selected + [label]
                        } else {
                            selections[id] = [label]; custom[id] = nil
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: selected.contains(label) ? "checkmark.circle.fill" : "circle")
                            VStack(alignment: .leading, spacing: 3) {
                                Text(label).font(DSHFont.content)
                                if !option["description"].string.isEmpty {
                                    Text(option["description"].string).font(DSHFont.meta).foregroundStyle(Theme.meta)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(9).frame(minHeight: 44)
                        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(MagpieTheme.borderSubtle, lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected.contains(label) ? .isSelected : [])
                }
            }
            if !fixed {
                TextField(String(localized: "其他回答"), text: Binding(get: { custom[id, default: ""] }, set: {
                    custom[id] = $0
                    if !multiple && !$0.isEmpty { selections[id] = [] }
                }), axis: .vertical)
                .lineLimit(2...5)
                .padding(10).background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(MagpieTheme.borderSubtle, lineWidth: 0.6))
                .accessibilityLabel(String(localized: "其他回答"))
            }
            Hairline()
        }
        .disabled(!actionable)
    }

    private var answers: [QuestionAnswer] {
        questions.compactMap { value in
            let id = value["id"].string
            let labels = selections[id, default: []]
            let text = custom[id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !labels.isEmpty || !text.isEmpty else { return nil }
            return QuestionAnswer(id: id, selected: labels, custom: text)
        }
    }

    private func localized(_ value: JSON, fallback: String) -> String {
        let text = value["zh"].string
        return text.isEmpty ? (fallback.isEmpty ? value["en"].string : fallback) : text
    }

    private func submit(_ value: JSON) async {
        guard actionable else { return }
        submitting = true; problem = nil
        defer { submitting = false }
        do {
            try await model.resolve(interaction, with: value)
            MagpieHaptics.success()
            dismiss()
        } catch {
            problem = error.localizedDescription
            MagpieHaptics.error()
        }
    }
}
