import SwiftUI
import UIKit
import DSHCore

/// Assistant Markdown, laid out like the desktop's AssistantMarkdown: 16 pt body, 16 pt block gap,
/// code blocks on the code surface with a language banner, tables with hairline rules.
struct MarkdownView: View {
    let text: String

    private static let cache = OmniRenderCache<[MarkdownBlock]>()
    @State private var blocks: [MarkdownBlock] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                MarkdownBlockView(block: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A streamed reply grows block by block; without this the enclosing animation makes every
        // new block fade in, which reads as flicker.
        .animation(nil, value: blocks.count)
        .task(id: text) { [text] in
            let next = await Self.cache.value(for: text) { Markdown.parse(text) }
            if !Task.isCancelled { blocks = next }
        }
    }
}

struct MarkdownBlockView: View {
    let block: MarkdownBlock

    var body: some View {
        switch block {
        case .heading(let level, let text):
            InlineMarkdownText(source: text)
                .font(level == 1 ? DSHFont.h1 : level == 2 ? DSHFont.h2 : DSHFont.h3)
                .foregroundStyle(Theme.labelPrimary)
                .padding(.top, level <= 2 ? 6 : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            InlineMarkdownText(source: text)
                .font(DSHFont.content)
                .foregroundStyle(Theme.labelPrimary)
                .lineSpacing(5)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(ordered ? "\(start + index)." : "•")
                            .font(DSHFont.content)
                            .monospacedDigit()
                            .foregroundStyle(Theme.labelSecondary)
                            .frame(minWidth: ordered ? 18 : 10, alignment: .leading)
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(item.enumerated()), id: \.offset) { _, child in MarkdownBlockView(block: child) }
                        }
                    }
                }
            }
        case .code(let language, let code):
            CodeBlockView(language: language, code: code)
        case .table(let header, let alignments, let rows):
            TableBlockView(header: header, alignments: alignments, rows: rows)
        case .quote(let blocks):
            HStack(alignment: .top, spacing: 14) {
                Rectangle().fill(Theme.labelCaption).frame(width: 2)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, child in MarkdownBlockView(block: child) }
                }
                .foregroundStyle(Theme.labelSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .rule:
            Hairline().padding(.vertical, 16)
        }
    }
}

/// First-frame styling for short runs. A paragraph under this size parses in well under a
/// millisecond, so it is styled synchronously and the reader never sees raw Markdown.
@MainActor private enum InlineFirstFrame {
    static let limit = 2000
    private static var values: [String: AttributedString] = [:]
    private static var order: [String] = []
    private static let capacity = 512

    static func styled(_ source: String, tableCell: Bool) -> AttributedString {
        let key = (tableCell ? "t\u{1}" : "b\u{1}") + source
        if let hit = values[key] { return hit }
        let value = Inline.style(Inline.parse(tableCell ? Inline.breakablePaths(source) : source),
                                 codeSize: tableCell ? .footnote : .subheadline)
        values[key] = value
        order.append(key)
        while order.count > capacity { values.removeValue(forKey: order.removeFirst()) }
        return value
    }
}

private struct InlineMarkdownText: View {
    let source: String
    var tableCell = false
    @State private var styled: AttributedString?
    private static let cache = OmniRenderCache<AttributedString>()

    var body: some View {
        Text(displayed)
            .task(id: source) { [source, tableCell] in
                guard source.utf8.count >= InlineFirstFrame.limit else { return }
                let parsed = await Self.cache.value(for: source, variant: tableCell ? "table" : "body") {
                    Inline.parse(tableCell ? Inline.breakablePaths(source) : source)
                }
                guard !Task.isCancelled else { return }
                styled = Inline.style(parsed, codeSize: tableCell ? .footnote : .subheadline)
            }
    }

    /// Short runs are styled in the first frame; long ones keep the previous version until the
    /// background parse lands, so a growing reply never flashes its raw Markdown.
    @MainActor private var displayed: AttributedString {
        guard source.utf8.count < InlineFirstFrame.limit else { return styled ?? AttributedString(source) }
        return InlineFirstFrame.styled(source, tableCell: tableCell)
    }
}

/// Inline Markdown (emphasis, code spans, links) with the desktop's styling.
enum Inline {
    static func parse(_ source: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
    }

    @MainActor static func style(_ parsed: AttributedString, codeSize: Font.TextStyle) -> AttributedString {
        var text = parsed
        for run in text.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                text[run.range].font = .system(codeSize, design: .monospaced)
                text[run.range].backgroundColor = Theme.hover
            }
            if run.link != nil {
                text[run.range].foregroundColor = Theme.link
                text[run.range].underlineStyle = nil
            }
        }
        return text
    }

    /// Paths in narrow table cells may break after a slash, never inside a name.
    static func breakablePaths(_ source: String) -> String {
        var out = "", inCode = false
        for ch in source {
            if ch == "`" { inCode.toggle() }
            out.append(ch)
            if inCode && ch == "/" { out.append("\u{200B}") }
        }
        return out
    }
}

struct CodeBlockView: View {
    let language: String
    let code: String
    private static let cache = OmniRenderCache<[CodeHighlight.Segment]>()
    @State private var segments: [CodeHighlight.Segment] = []
    @State private var copied = false
    @State private var copyReset: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "text" : language)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(Theme.labelPrimary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    MagpieHaptics.light()
                    copied = true
                    // A second copy must not be reset by the first one's pending timer.
                    copyReset?.cancel()
                    copyReset = Task { try? await Task.sleep(for: .seconds(1.5)); if !Task.isCancelled { copied = false } }
                } label: {
                    if copied { DSHIcon("check-outline") } else { DSHIcon("copy-outline") }
                }
                .foregroundStyle(Theme.labelSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .accessibilityLabel(copied ? "已复制" : "复制代码")
            }
            .padding(.leading, 14)
            .frame(height: 44)
            .background(Theme.codeBanner)
            Hairline(color: Theme.borderL1)
            highlighted
                .font(DSHFont.code)
                .lineSpacing(5)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 14)
        }
        .task(id: [language, code]) { [code, language] in
            let next = await Self.cache.value(for: code, variant: language) {
                CodeHighlight.segments(code.hasSuffix("\n") ? String(code.dropLast()) : code, language: language)
            }
            if !Task.isCancelled { segments = next }
        }
        .onDisappear { copyReset?.cancel(); copyReset = nil }
        .background(Theme.codeBlock)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Highlighting runs off the main actor, so the first frame shows the code itself rather than
    /// an empty block that pops in a moment later.
    @ViewBuilder private var highlighted: some View {
        if segments.isEmpty {
            Text(verbatim: code).foregroundStyle(Theme.labelPrimary)
        } else {
            segments.reduce(Text("")) { result, segment in
                let color: Color = switch segment.kind {
                case .plain: Theme.labelPrimary
                case .keyword: Theme.codeKeyword
                case .string: Theme.codeString
                case .comment: Theme.codeComment
                case .number: Theme.codeNumber
                case .function: Theme.codeFunction
                }
                return result + Text(segment.text).foregroundColor(color)
            }
        }
    }
}

struct TableBlockView: View {
    let header: [String]
    let alignments: [MarkdownBlock.Alignment]
    let rows: [[String]]

    var body: some View {
        // Up to three columns wrap inside the screen; wider tables scroll sideways, as on the desktop.
        if header.count <= 3 {
            grid(minCell: 0).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView(.horizontal, showsIndicators: false) { grid(minCell: 100) }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }

    private func grid(minCell: CGFloat) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(header.enumerated()), id: \.offset) { index, text in
                    cell(text, column: index, head: true, minWidth: minCell)
                }
            }
            GridRow { Hairline(color: Theme.borderL3).gridCellColumns(max(1, header.count)) }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { index, text in
                        cell(text, column: index, head: false, minWidth: minCell)
                    }
                }
                GridRow { Hairline().gridCellColumns(max(1, header.count)) }
            }
        }
    }

    private func cell(_ text: String, column: Int, head: Bool, minWidth: CGFloat) -> some View {
        let alignment: Alignment = switch column < alignments.count ? alignments[column] : .leading {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
        return InlineMarkdownText(source: text, tableCell: true)
            .font(head ? DSHFont.secondary.weight(.medium) : DSHFont.secondary)
            .foregroundStyle(Theme.labelPrimary)
            .lineSpacing(3)
            .padding(.vertical, 10)
            .padding(.trailing, 12)
            .frame(minWidth: minWidth, maxWidth: minWidth > 0 ? 320 : .infinity, alignment: alignment)
    }
}
