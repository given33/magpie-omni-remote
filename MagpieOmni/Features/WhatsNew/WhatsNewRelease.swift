import SwiftUI

/// What's New 特性适用平台。
enum WhatsNewPlatform: String, Codable, Hashable, Sendable, CaseIterable {
    case all
    case mobile
    case desktop

    /// 当前运行环境对应的目标平台。
    static var current: WhatsNewPlatform {
        #if os(macOS)
        .desktop
        #else
        .mobile
        #endif
    }

    /// 判断当前条目是否应在指定平台上展示。
    func matches(_ target: WhatsNewPlatform) -> Bool {
        self == .all || self == target
    }
}

/// What's New 特性图标的语义强调色。
enum WhatsNewAccentColor: String, Codable, Hashable, Sendable {
    case indigo
    case green
    case blue
    case teal
    case orange
    case purple
    case pink

    var color: Color {
        switch self {
        case .indigo:
            MagpieTheme.accent
        case .green:
            MagpieTheme.green
        case .blue:
            Color(uiColor: .systemBlue)
        case .teal:
            MagpieTheme.cyan
        case .orange:
            MagpieTheme.amber
        case .purple:
            MagpieTheme.purple
        case .pink:
            MagpieTheme.pink
        }
    }
}

/// 单条版本更新亮点。
struct WhatsNewFeature: Identifiable, Hashable, Sendable {
    let id: String
    let symbolName: String
    let accentColor: WhatsNewAccentColor
    let title: String
    let summary: String
    let platform: WhatsNewPlatform

    init(
        id: String,
        symbolName: String,
        accentColor: WhatsNewAccentColor,
        title: String,
        summary: String,
        platform: WhatsNewPlatform = .all
    ) {
        self.id = id
        self.symbolName = symbolName
        self.accentColor = accentColor
        self.title = title
        self.summary = summary
        self.platform = platform
    }
}

/// 单个版本的更新亮点集合与完整日志链接。
struct WhatsNewRelease: Identifiable, Hashable, Sendable {
    let id: String
    let version: String
    let displayVersion: String
    let releaseNotesURL: URL
    let features: [WhatsNewFeature]

    init(
        id: String? = nil,
        version: String,
        displayVersion: String? = nil,
        releaseNotesURL: URL,
        features: [WhatsNewFeature]
    ) {
        self.id = id ?? version
        self.version = version
        self.displayVersion = displayVersion ?? version
        self.releaseNotesURL = releaseNotesURL
        self.features = features
    }

    /// 按目标平台筛选可展示的特性列表。
    func filtered(for platform: WhatsNewPlatform) -> [WhatsNewFeature] {
        features.filter { $0.platform.matches(platform) }
    }
}

/// 按版本维护的更新日志数据源，支持平台筛选与未知版本自动兜底。
enum WhatsNewCatalog {
    static let fallbackReleaseNotesURL = URL(string: "https://github.com/zxfccmm4/magpie-remote/releases")!

    /// 规范化版本号（去除首尾空白及可选的 `v` 前缀）。
    static func normalizeVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    /// 按从新到旧排列的版本更新目录。
    static func allReleases() -> [WhatsNewRelease] {
        [
            WhatsNewRelease(
                version: "0.3.0",
                releaseNotesURL: URL(string: "https://github.com/zxfccmm4/magpie-remote/releases/tag/v0.3.0")!,
                features: [
                    WhatsNewFeature(
                        id: "0.3.0-masking-redesign",
                        symbolName: "shield.lefthalf.filled",
                        accentColor: .pink,
                        title: String(localized: "焕新脱敏总览与五步链路追踪"),
                        summary: String(localized: "复刻官方「没让厂商看到的」流向筛选图与 7/30 天柱状图，新增按请求/按值双模式、Facet 筛选与五步脱敏详情。"),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "0.3.0-plugins-redesign",
                        symbolName: "puzzlepiece.extension.fill",
                        accentColor: .indigo,
                        title: String(localized: "全新插件商店与运行环境管理"),
                        summary: String(localized: "收束为商店、已安装与内置三段式体验，引入本周精选榜单、分类排序、插件详情卡与变更日志，支持内置模块与插件页面管理。"),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "0.3.0-upstream-parity",
                        symbolName: "arrow.triangle.2.circlepath",
                        accentColor: .teal,
                        title: String(localized: "完整同步上游 magpie 最新能力"),
                        summary: String(localized: "同步路由组 AI 草稿与故障预演、智能体 CLI 检查与断开预览、备份与跨机同步、技能安全扫描、记忆夜间整理与网关 MCP 过滤。"),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "0.3.0-about-redesign",
                        symbolName: "info.circle.fill",
                        accentColor: .blue,
                        title: String(localized: "重构关于页与一键连接诊断"),
                        summary: String(localized: "采用原生分组与核心能力矩阵，实时展示客户端与服务端版本，支持一键复制诊断信息用于反馈问题。"),
                        platform: .mobile
                    ),
                    WhatsNewFeature(
                        id: "0.3.0-icons-i18n",
                        symbolName: "globe",
                        accentColor: .green,
                        title: String(localized: "五语本地化与暗色品牌图标升级"),
                        summary: String(localized: "完整覆盖简中、繁中、英文、日文与韩文，补齐上游品牌矢量图标并优化暗色模式下的单色图标显示。"),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.2.9",
                releaseNotesURL: URL(string: "https://github.com/zxfccmm4/magpie-remote/releases/tag/v0.2.9")!,
                features: [
                    WhatsNewFeature(
                        id: "0.2.9-env",
                        symbolName: "key.horizontal.fill",
                        accentColor: .indigo,
                        title: String(localized: "全链路环境变量管理"),
                        summary: String(localized: "支持共享环境变量、Agent 级变量开关、.env 批量导入以及 MCP / Provider 密文键值编辑。"),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "0.2.9-library-automation",
                        symbolName: "sparkles.rectangle.stack.fill",
                        accentColor: .purple,
                        title: String(localized: "规则、斜杠命令、子代理与 Hooks"),
                        summary: String(localized: "Library 新增共享规则、斜杠命令导入、自定义子代理与生命周期 Hooks 全套编排。"),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "0.2.9-mcp-rtk",
                        symbolName: "server.rack",
                        accentColor: .teal,
                        title: String(localized: "MCP 诊断与省 Token 增强"),
                        summary: String(localized: "支持 MCP 服务启停、实时工具探测、${VAR} 变量引用以及 RTK / billion-context 一键安装升级。"),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "0.2.9-telemetry-sessions",
                        symbolName: "shield.lefthalf.filled",
                        accentColor: .green,
                        title: String(localized: "Agent 遥测控制与子代理会话汇总"),
                        summary: String(localized: "支持按 Agent 或全局关闭遥测，并完整呈现包含子代理在内的会话 Token 与费用总额。"),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.2.7",
                releaseNotesURL: URL(string: "https://github.com/zxfccmm4/magpie-remote/releases/tag/v0.2.7")!,
                features: [
                    WhatsNewFeature(
                        id: "0.2.7-upstream-sync",
                        symbolName: "arrow.triangle.2.circlepath",
                        accentColor: .indigo,
                        title: String(localized: "与上游 magpie 完整同步"),
                        summary: String(localized: "同步最新模型目录、路由组策略、Agent 调优、WebDAV 同步与告警通道配置，远程管理更完整。"),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "0.2.7-mtls",
                        symbolName: "lock.shield.fill",
                        accentColor: .green,
                        title: String(localized: "mTLS 客户端证书认证"),
                        summary: String(localized: "支持为服务器连接导入客户端证书与私钥，在自建反代与企业内网环境下安全接入。"),
                        platform: .mobile
                    ),
                    WhatsNewFeature(
                        id: "0.2.7-routing-perf",
                        symbolName: "bolt.fill",
                        accentColor: .blue,
                        title: String(localized: "实时路由性能升级"),
                        summary: String(localized: "缓存路由时间戳并合并高频刷新事件，大幅降低重绘开销，滚动与实时追踪更顺滑。"),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "0.2.7-icons-i18n",
                        symbolName: "globe",
                        accentColor: .teal,
                        title: String(localized: "品牌图标库与四语本地化"),
                        summary: String(localized: "补齐上游 Provider 与 Agent 品牌图标，新增繁体中文，完整覆盖简中、繁中、英文与日文。"),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "0.2.7-whats-new",
                        symbolName: "sparkles",
                        accentColor: .orange,
                        title: String(localized: "优雅的更新速览与关于页"),
                        summary: String(localized: "版本升级后自动展示核心亮点，随时可在设置与关于页回看更新说明与完整发布日志。"),
                        platform: .mobile
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.2.0",
                releaseNotesURL: URL(string: "https://github.com/zxfccmm4/magpie-remote/releases/tag/v0.2.0")!,
                features: [
                    WhatsNewFeature(
                        id: "0.2.0-liquid-glass",
                        symbolName: "sparkles.rectangle.stack.fill",
                        accentColor: .indigo,
                        title: String(localized: "原生 Liquid Glass 界面"),
                        summary: String(localized: "全面适配 iOS 26 语义色彩与液态玻璃层次，在 iPhone 与 iPad 上提供 120Hz 流畅体验。"),
                        platform: .mobile
                    ),
                    WhatsNewFeature(
                        id: "0.2.0-custom-tabs",
                        symbolName: "slider.horizontal.3",
                        accentColor: .blue,
                        title: String(localized: "可自定义底部栏与液态「更多」"),
                        summary: String(localized: "自由固定 2–4 个常用页面并拖拽排序，按住底栏即可滑选其余全部功能模块。"),
                        platform: .mobile
                    ),
                    WhatsNewFeature(
                        id: "0.2.0-otlp",
                        symbolName: "waveform.path.ecg",
                        accentColor: .teal,
                        title: String(localized: "OTLP 可观测性配置"),
                        summary: String(localized: "直接在设置页配置 OpenTelemetry 端点、请求头与导出粒度，轻松对接各类监控面板。"),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "0.2.0-multi-instance",
                        symbolName: "key.radiowaves.forward.fill",
                        accentColor: .orange,
                        title: String(localized: "多实例安全连接管理"),
                        summary: String(localized: "通过 Keychain 与 SwiftData 在本机安全保存多台 magpie 网关连接与凭证，零第三方依赖。"),
                        platform: .all
                    ),
                ]
            ),
        ]
    }

    /// 根据当前版本号与平台解析更新内容；未命中时兜底到最新一组有效特性，并保留真实显示版本号。
    static func resolve(
        version rawVersion: String,
        platform: WhatsNewPlatform = .current,
        releases: [WhatsNewRelease] = allReleases()
    ) -> WhatsNewRelease? {
        let normalized = normalizeVersion(rawVersion)

        if !normalized.isEmpty,
           let exact = releases.first(where: {
               normalizeVersion($0.version) == normalized && !$0.filtered(for: platform).isEmpty
           }) {
            return WhatsNewRelease(
                id: exact.id,
                version: exact.version,
                displayVersion: normalized,
                releaseNotesURL: exact.releaseNotesURL,
                features: exact.filtered(for: platform)
            )
        }

        guard let fallback = releases.first(where: { !$0.filtered(for: platform).isEmpty }) else {
            return nil
        }

        return WhatsNewRelease(
            id: fallback.id,
            version: fallback.version,
            displayVersion: normalized.isEmpty ? fallback.version : normalized,
            releaseNotesURL: normalized.isEmpty ? fallback.releaseNotesURL : fallbackReleaseNotesURL,
            features: fallback.filtered(for: platform)
        )
    }
}
