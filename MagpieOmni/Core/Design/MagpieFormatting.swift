import Foundation
import SwiftUI

// MARK: - 统一时间与倒计时格式化

enum MagpieDateFormat {
    /// 兼容含微秒/毫秒与不含小数秒的 ISO-8601 时间字符串解析。
    static func parseISO8601(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) {
            return date
        }

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: raw) {
            return date
        }

        let posix = Locale(identifier: "en_US_POSIX")
        for pattern in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            let df = DateFormatter()
            df.locale = posix
            df.timeZone = .current
            df.dateFormat = pattern
            if let date = df.date(from: raw) {
                return date
            }
        }
        return nil
    }

    /// 会话列表与卡片友好本地时间：今天 HH:mm / 昨天 HH:mm / MM-dd HH:mm / yyyy-MM-dd HH:mm。
    static func friendlySessionTime(_ raw: String?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return "—"
        }
        guard let date = parseISO8601(raw) else {
            return String(raw.prefix(16)).replacingOccurrences(of: "T", with: " ")
        }

        let hm = DateFormatter()
        hm.locale = Locale(identifier: "en_US_POSIX")
        hm.timeZone = calendar.timeZone
        hm.dateFormat = "HH:mm"
        let timePart = hm.string(from: date)

        if calendar.isDate(date, inSameDayAs: now) {
            return String(localized: "今天 \(timePart)")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "昨天 \(timePart)")
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            let md = DateFormatter()
            md.locale = Locale(identifier: "en_US_POSIX")
            md.timeZone = calendar.timeZone
            md.dateFormat = "MM-dd HH:mm"
            return md.string(from: date)
        }
        let full = DateFormatter()
        full.locale = Locale(identifier: "en_US_POSIX")
        full.timeZone = calendar.timeZone
        full.dateFormat = "yyyy-MM-dd HH:mm"
        return full.string(from: date)
    }

    /// 请求账本行时间戳：今日显示 `HH:mm:ss`，跨日显示本地 `MM-dd HH:mm:ss`。
    static func ledgerTimestamp(_ raw: String?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return "—"
        }
        guard let date = parseISO8601(raw) else {
            return raw
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = calendar.timeZone
        if calendar.isDate(date, inSameDayAs: now) {
            df.dateFormat = "HH:mm:ss"
        } else if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            df.dateFormat = "MM-dd HH:mm:ss"
        } else {
            df.dateFormat = "yyyy-MM-dd HH:mm"
        }
        return df.string(from: date)
    }

    /// 详情面板完整本地时间：`yyyy-MM-dd HH:mm:ss`。
    static func fullLocalTimestamp(_ raw: String?, calendar: Calendar = .current) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return "—"
        }
        guard let date = parseISO8601(raw) else {
            return raw
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = calendar.timeZone
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df.string(from: date)
    }

    /// 订阅配额重置时间格式化：例如 `重置：12月7日 17:32（6 天后）`。
    static func quotaResetDescription(
        _ raw: String?,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return ""
        }
        guard let date = parseISO8601(raw) else {
            return String(localized: "重置：\(raw)")
        }

        let hmFormatter = DateFormatter()
        hmFormatter.locale = Locale(identifier: "en_US_POSIX")
        hmFormatter.timeZone = calendar.timeZone
        hmFormatter.dateFormat = "HH:mm"
        let hm = hmFormatter.string(from: date)

        let absoluteText: String
        if calendar.isDate(date, inSameDayAs: now) {
            absoluteText = String(localized: "今天 \(hm)")
        } else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
                  calendar.isDate(date, inSameDayAs: tomorrow) {
            absoluteText = String(localized: "明天 \(hm)")
        } else {
            let df = DateFormatter()
            df.locale = locale
            df.timeZone = calendar.timeZone
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            df.setLocalizedDateFormatFromTemplate(sameYear ? "MMMdHHmm" : "yyyyMMMdHHmm")
            absoluteText = df.string(from: date)
        }

        let remaining = relativeRemainingText(to: date, from: now)
        return String(localized: "重置：\(absoluteText)（\(remaining)）")
    }

    static func relativeRemainingText(to target: Date, from now: Date = Date()) -> String {
        let seconds = target.timeIntervalSince(now)
        if seconds <= 60 {
            return String(localized: "即将重置")
        }
        let totalMinutes = Int(seconds / 60)
        if totalMinutes < 60 {
            return String(localized: "\(totalMinutes) 分钟后")
        }
        let totalHours = totalMinutes / 60
        let remMinutes = totalMinutes % 60
        if totalHours < 24 {
            if totalHours < 6 && remMinutes > 0 {
                return String(localized: "\(totalHours) 小时 \(remMinutes) 分后")
            }
            return String(localized: "\(totalHours) 小时后")
        }
        let days = totalHours / 24
        let remHours = totalHours % 24
        if days < 3 && remHours > 0 {
            return String(localized: "\(days) 天 \(remHours) 小时后")
        }
        return String(localized: "\(days) 天后")
    }
}

// MARK: - 订阅配额标签与请求来源本地化

enum MagpieQuotaFormat {
    /// 返回去重且本地化后的（窗口名称，周期胶囊）。当胶囊与标题表达同一时长时自动省略重复胶囊。
    static func localizedWindow(name: String, periodLabel: String?) -> (title: String, badge: String?) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let rawBadge = periodLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerBadge = (rawBadge ?? "").lowercased()

        let localizedTitle: String
        var impliedBadges: Set<String> = []

        switch lower {
        case "7 days", "7d", "weekly", "week", "7-day":
            localizedTitle = String(localized: "7 天额度")
            impliedBadges = ["7d", "7 days", "1w", "week", "weekly"]
        case "5 hours", "5h", "5-hour":
            localizedTitle = String(localized: "5 小时额度")
            impliedBadges = ["5h", "5 hours"]
        case "3 hours", "3h", "3-hour":
            localizedTitle = String(localized: "3 小时额度")
            impliedBadges = ["3h", "3 hours"]
        case "1 hour", "1h":
            localizedTitle = String(localized: "1 小时额度")
            impliedBadges = ["1h", "1 hour"]
        case "1 day", "24 hours", "24h", "daily", "day":
            localizedTitle = String(localized: "每日额度")
            impliedBadges = ["1d", "24h", "day", "daily"]
        case "30 days", "30d", "monthly", "month":
            localizedTitle = String(localized: "月度额度")
            impliedBadges = ["30d", "1m", "month", "monthly"]
        case "image generation", "images", "image":
            localizedTitle = String(localized: "图像生成")
        case "code review", "review":
            localizedTitle = String(localized: "代码审查")
        case "web search", "search":
            localizedTitle = String(localized: "联网搜索")
        case "sonnet":
            localizedTitle = String(localized: "Sonnet 额度")
        case "opus":
            localizedTitle = String(localized: "Opus 额度")
        case "haiku":
            localizedTitle = String(localized: "Haiku 额度")
        default:
            // 动态匹配 "<N> days" / "<N> hours"
            if let days = parseLeadingInt(lower, suffixes: [" days", " day"]), days > 0 {
                localizedTitle = String(localized: "\(days) 天额度")
                impliedBadges = ["\(days)d", "\(days) days", "\(days) day"]
            } else if let hours = parseLeadingInt(lower, suffixes: [" hours", " hour"]), hours > 0 {
                localizedTitle = String(localized: "\(hours) 小时额度")
                impliedBadges = ["\(hours)h", "\(hours) hours", "\(hours) hour"]
            } else {
                localizedTitle = trimmed
            }
        }

        guard let badge = rawBadge, !badge.isEmpty else {
            return (localizedTitle, nil)
        }
        if impliedBadges.contains(lowerBadge) || lower == lowerBadge {
            return (localizedTitle, nil)
        }
        return (localizedTitle, badge)
    }

    private static func parseLeadingInt(_ lower: String, suffixes: [String]) -> Int? {
        for suffix in suffixes where lower.hasSuffix(suffix) {
            let numPart = lower.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)
            if let val = Int(numPart) {
                return val
            }
        }
        return nil
    }

    static func localizedLedgerSource(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return "—"
        }
        switch raw.lowercased() {
        case "log", "logs": return String(localized: "本地日志")
        case "proxy", "gateway": return String(localized: "网关代理")
        case "probe", "test": return String(localized: "连通探测")
        default: return raw
        }
    }

    static func localizedContextTag(_ key: String) -> String {
        switch key.lowercased() {
        case "cache-friendly": return String(localized: "高缓存复用")
        case "cache-misses": return String(localized: "缓存命中低")
        case "lean": return String(localized: "上下文精简")
        case "bloated", "heavy": return String(localized: "上下文偏重")
        case "tool-heavy": return String(localized: "密集工具调用")
        case "near-full": return String(localized: "接近窗口上限")
        case "compacts": return String(localized: "含自动压缩")
        case "steady": return String(localized: "增长平稳")
        case "growing", "spiky": return String(localized: "快速增长")
        default: return key
        }
    }

    static func displayAgentName(_ raw: String) -> String {
        switch raw.lowercased() {
        case "claude", "claude-code": return "Claude Code"
        case "claude-desktop": return "Claude Desktop"
        case "codex": return "Codex"
        case "gemini", "gemini-cli": return "Gemini CLI"
        case "antigravity", "antigravity-cli": return "Antigravity CLI"
        case "pi": return "Pi"
        case "orca": return "Orca"
        case "cursor", "cursor-cli": return "Cursor CLI"
        case "opencode": return "OpenCode"
        case "zed": return "Zed"
        case "raycast": return "Raycast"
        case "copilot", "github-copilot": return "GitHub Copilot"
        case "dsh", "deepseek-harness": return "DeepSeek Harness"
        case "billion-context", "bili": return "billion-context"
        default: return raw
        }
    }
}

// MARK: - 精准隐私脱敏（仅遮蔽个人账号/邮箱/密钥，保留公开厂商与模型名）

enum MagpiePrivacyMask {
    /// 对已知属于个人账号、邮箱或调用 Key 的字段执行脱敏。
    static func maskAccount(_ text: String, isMasked: Bool) -> String {
        guard isMasked, !text.isEmpty else { return text }
        return RoutingFormat.maskString(text, isMasked: true)
    }

    /// 对混合副标题（如 `"ChatGPT · sample@example.invalid"` 或 `"OpenAI (sk-123456)"`）仅脱敏其中的邮箱与密钥片段，
    /// 保留公开品牌与提供商名称可读。
    static func maskCompositeSubline(_ text: String, isMasked: Bool) -> String {
        guard isMasked, !text.isEmpty else { return text }
        let parts = text.components(separatedBy: " · ")
        if parts.count > 1 {
            return parts.map { maskTokenIfSensitive($0) }.joined(separator: " · ")
        }
        return maskTokenIfSensitive(text)
    }

    private static func maskTokenIfSensitive(_ segment: String) -> String {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return segment }
        if trimmed.contains("@") {
            return RoutingFormat.maskString(trimmed, isMasked: true)
        }
        let lower = trimmed.lowercased()
        for prefix in ["sk-", "rk-", "pk-", "ak-", "ghp_", "gho_", "xoxb-", "xoxp-", "ai-", "key-"] {
            if lower.hasPrefix(prefix) {
                return RoutingFormat.maskString(trimmed, isMasked: true)
            }
        }
        return segment
    }

    /// 对外部发现的未纳管 MCP URL 自动遮罩其中的高熵路径密钥或敏感查询参数，防止截图/录屏泄露。
    static func maskSensitiveURL(_ raw: String) -> String {
        guard let components = URLComponents(string: raw), components.scheme != nil else {
            return raw
        }
        var copy = components
        let sensitiveQueryNames: Set<String> = ["key", "k", "token", "access_token", "api_key", "apikey", "secret", "auth", "password"]
        if let items = copy.queryItems, !items.isEmpty {
            copy.queryItems = items.map { item in
                if sensitiveQueryNames.contains(item.name.lowercased()), let val = item.value, !val.isEmpty {
                    let prefix = String(val.prefix(3))
                    return URLQueryItem(name: item.name, value: "\(prefix)••••••")
                }
                return item
            }
        }
        let pathSegments = copy.path.split(separator: "/", omittingEmptySubsequences: false)
        var maskedAnySegment = false
        let rebuiltSegments = pathSegments.map { seg -> String in
            let s = String(seg)
            // 识别长度 >= 20 且同时含字母与数字（或纯高熵随机串）的私有路径 Token
            let hasLetter = s.contains(where: \.isLetter)
            let hasDigit = s.contains(where: \.isNumber)
            let hasCommonWords = s.contains("-") && s.count < 32
            if s.count >= 20 && hasLetter && hasDigit && !hasCommonWords {
                maskedAnySegment = true
                return "\(s.prefix(4))••••••••"
            }
            if maskedAnySegment && s.count >= 4 {
                return "••••"
            }
            return s
        }
        copy.path = rebuiltSegments.joined(separator: "/")
        return (copy.string ?? raw).replacingOccurrences(of: "%E2%80%A2", with: "•")
    }
}

// MARK: - Agent 字段名本地化与去重

enum MagpieFieldFormat {
    /// 将后端原始小写字段名映射为清晰的本地化显示名，同时保留测试或插件显式传入的自定义大写标题。
    static func displayTitle(for field: FieldDTO) -> String {
        if let settingLabel = field.setting?.displayLabel, !settingLabel.isEmpty {
            return settingLabel
        }
        let rawLabel = field.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawKey = field.key.trimmingCharacters(in: .whitespacesAndNewlines)

        // 若 label 已经是非全小写的自定义人类可读标题（例如 "Model"、"Subagent Model" 或中文名），原样保留。
        if !rawLabel.isEmpty, rawLabel != rawLabel.lowercased() {
            return rawLabel
        }

        let normalized = (rawLabel.isEmpty ? rawKey : rawLabel)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")

        switch normalized {
        case "model": return String(localized: "默认模型")
        case "effort", "reasoning_effort", "thinking": return String(localized: "推理强度")
        case "ultracode": return String(localized: "Ultracode 模型")
        case "opus": return String(localized: "Opus 槽位模型")
        case "sonnet": return String(localized: "Sonnet 槽位模型")
        case "haiku": return String(localized: "Haiku 槽位模型")
        case "fable": return String(localized: "Fable 槽位模型")
        case "subagent", "subagents", "subagent_model": return String(localized: "子代理模型")
        case "opus_effort": return String(localized: "Opus 推理强度")
        case "sonnet_effort": return String(localized: "Sonnet 推理强度")
        case "haiku_effort": return String(localized: "Haiku 推理强度")
        case "fable_effort": return String(localized: "Fable 推理强度")
        case "subagent_effort": return String(localized: "子代理推理强度")
        case "auto_mode": return String(localized: "自动模式")
        case "advisor", "advisor_model": return String(localized: "顾问模型")
        case "login", "sign_in": return String(localized: "登录与计费方式")
        case "statusline", "status_line": return String(localized: "终端状态栏")
        case "permission_mode": return String(localized: "权限模式")
        case "fast_mode": return String(localized: "快速模式")
        case "small_model", "fast_model": return String(localized: "轻量模型")
        default:
            return rawLabel.isEmpty ? rawKey : rawLabel
        }
    }

    /// 当标题与底层字段键归一化后完全一致（如 `ultracode` / `ultracode`）时不重复显示副标题。
    static func shouldShowKeySubtitle(title: String, key: String) -> Bool {
        let normTitle = title.lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        let normKey = key.lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        return !normKey.isEmpty && normTitle != normKey
    }
}

// MARK: - iPad 大屏居中阅读宽度修饰符

extension View {
    /// 在 iPad 宽屏（特别是横屏 1194pt+）下限制表单与列表的最大阅读宽度并水平居中，
    /// 避免单行左右控件相隔过远，同时保持 ScrollView 全宽触控与滚动条贴边。
    func magpieReadableContent(maxWidth: CGFloat = 960) -> some View {
        self
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
    }
}
