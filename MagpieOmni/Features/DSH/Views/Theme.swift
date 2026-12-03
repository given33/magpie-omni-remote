import SwiftUI
import UIKit
import DSHCore

enum Theme {
    static let bgBase = MagpieTheme.background
    static let sidebarFill = MagpieTheme.background
    static let sheet = MagpieTheme.card
    static let grouped = MagpieTheme.background
    static let groupedCell = MagpieTheme.card
    static let bubble = MagpieTheme.accentSoft
    static let codeBlock = MagpieTheme.cardSecondary
    static let codeBanner = MagpieTheme.pill
    static let navActive = MagpieTheme.accentSoft
    static let hover = MagpieTheme.cardSecondary
    static let active = MagpieTheme.pill
    static let menu = MagpieTheme.pill
    static let toast = MagpieTheme.card
    static let warnTertiary = MagpieTheme.amberSoft
    static let labelPrimary = MagpieTheme.textPrimary
    static let labelSecondary = MagpieTheme.textSecondary
    static let labelTertiary = MagpieTheme.textMuted
    static let labelCaption = MagpieTheme.textMuted
    static let primaryFill = MagpieTheme.accent
    static let primaryForeground = Color.white
    static let link = MagpieTheme.accent
    static let business = MagpieTheme.accent
    static let deepDiving = MagpieTheme.accent
    /// Shimmer highlight: a tertiary-label band disappears on dark backgrounds, so the sweep
    /// uses the primary label at 90 % and stays visible in both appearances.
    static let shimmer = MagpieTheme.textPrimary.opacity(0.9)
    static let borderL1 = MagpieTheme.borderSubtle
    static let borderL2 = MagpieTheme.borderSubtle
    static let borderL3 = MagpieTheme.border
    static let borderL4 = MagpieTheme.border
    static let success = MagpieTheme.green
    static let error = MagpieTheme.red
    static let warn = MagpieTheme.amber
    static let warnLabel = MagpieTheme.amber
    static let idle = MagpieTheme.textMuted
    static let process = MagpieTheme.textSecondary
    static let meta = MagpieTheme.textSecondary
    static let mark = MagpieTheme.textSecondary
    static let warnText = MagpieTheme.amber
    static let codeKeyword = MagpieTheme.pink
    static let codeString = MagpieTheme.green
    static let codeComment = MagpieTheme.textSecondary
    static let codeNumber = MagpieTheme.accent
    static let codeFunction = MagpieTheme.purple
}

/// DSH content type plus the +2 pt phone delta, mapped to Dynamic Type styles.
enum DSHFont {
    /// Replies, bubbles, process headers: 16 pt.
    static let content = Font.callout
    /// Tool rows, retry rows, table cells: 15 pt.
    static let secondary = Font.subheadline
    static let meta = Font.footnote
    static let caption = Font.caption
    static let code = Font.system(.footnote, design: .monospaced)
    static let h1 = Font.title2.weight(.bold)
    static let h2 = Font.title3.weight(.bold)
    static let h3 = Font.headline
    static let rowTitle = Font.callout
}

/// The DSH ease, cubic-bezier(.4, 0, .2, 1).
extension Animation {
    static func dsh(_ duration: Double = 0.2) -> Animation { .timingCurve(0.4, 0, 0.2, 1, duration: duration) }
}


/// DSH's own 16 px line icons (`@deepseek-ai/dsh-client-ui-primitives`, MIT), shipped as template SVGs.
struct DSHIcon: View {
    let name: String
    var size: CGFloat
    @ScaledMetric(relativeTo: .callout) private var scale: CGFloat = 1

    init(_ name: String, size: CGFloat = 16) { self.name = name; self.size = size }

    var body: some View {
        Group {
            if let image = UIImage(named: "dsh-" + name) {
                Image(uiImage: image).renderingMode(.template).resizable().scaledToFit()
            } else {
                Image(systemName: fallback).font(.system(size: size * scale))
            }
        }
        .frame(width: size * scale, height: size * scale)
        .accessibilityHidden(true)
    }

    private var fallback: String {
        switch name {
        case "check-outline": "checkmark"
        case "copy-outline": "doc.on.doc"
        case "flat-list-outline": "list.bullet"
        case "sparkle": "sparkles"
        case "globe-outline": "globe"
        case "warning-outline": "exclamationmark.triangle"
        case "chevron-right-outline": "chevron.right"
        case "question-outline": "questionmark.circle"
        case "plan-outline": "list.clipboard"
        default: "circle"
        }
    }
}

extension ToolCategory {
    /// The process-group icon, as `PROCESS_ICONS` in the desktop Chat.
    var icon: String {
        switch self {
        case .read, .readImage, .webFetch: "browse-outline"
        case .search: "search-outline"
        case .write, .edit: "edit-outline"
        case .commands: "api-outline"
        case .code: "code-outline"
        case .webSearch: "globe-outline"
        case .subagents: "agent-preset-outline"
        case .plan: "plan-outline"
        case .questions: "question-outline"
        case .tools: "sparkle"
        }
    }
}

/// A .5 pt line, as the desktop's `.5px` borders.
struct Hairline: View {
    var color: Color = Theme.borderL2
    @Environment(\.displayScale) private var scale
    var body: some View { Rectangle().fill(color).frame(height: max(0.5, 1 / scale)) }
}

extension View {
    /// DSH `--dsw-elevation-panel`: a .5 pt stroke and two soft shadows.
    func panelElevation(radius: CGFloat = 16, stroke: Color = Theme.borderL2) -> some View {
        self
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(stroke, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.05), radius: 4, y: 3)
            .shadow(color: .black.opacity(0.03), radius: 8)
    }
}
