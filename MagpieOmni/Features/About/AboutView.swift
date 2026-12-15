import SwiftUI
import UIKit

/// About（关于）主视图：薄壳容器委托给 `AboutPageContent`，保持真机 1MB 主线程栈安全。
struct AboutView: View {
    var body: some View {
        MagpieNavigationContainer {
            AboutPageContent()
        }
    }
}

// MARK: - 关于页主体

struct AboutPageContent: View {
    @Environment(AppModel.self) private var app: AppModel?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    @State private var showPrivacyPolicy = false
    @State private var copiedDiagnostics = false
    @State private var copiedVersion = false
    @State private var logoPulseCount = 0

    static let repository = "https://github.com/zxfccmm4/magpie-remote"
    static let issues = "https://github.com/zxfccmm4/magpie-remote/issues"
    static let magpieRepository = "https://github.com/yetone/magpie"

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.0"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    private var serverVersion: String? {
        guard let v = app?.state?.settings?.version, !v.isEmpty else { return nil }
        return v.hasPrefix("v") ? v : "v\(v)"
    }

    private var serverName: String? {
        if let name = app?.activeName, !name.isEmpty { return name }
        if let name = app?.state?.settings?.name, !name.isEmpty { return name }
        return nil
    }

    private var isServerConnected: Bool {
        app?.isConnected == true || serverVersion != nil
    }

    private var osLabel: String {
        let device = UIDevice.current
        return "\(device.systemName) \(device.systemVersion)"
    }

    private var diagnosticSummaryText: String {
        var lines = [
            "Magpie Remote: v\(appVersion) (Build \(buildNumber))",
            "OS: \(osLabel) (\(UIDevice.current.model))"
        ]
        if let serverVersion {
            let instance = serverName.map { " (\($0))" } ?? ""
            lines.append("Magpie Server: \(serverVersion)\(instance)")
        } else {
            lines.append("Magpie Server: Disconnected")
        }
        return lines.joined(separator: "\n")
    }

    private var capabilities: [AboutCapabilityItem] {
        [
            AboutCapabilityItem(
                id: "providers-routing",
                title: String(localized: "模型与路由"),
                subtitle: String(localized: "多密钥、路由组与故障转移"),
                detail: String(localized: "集中管理 magpie 的所有模型提供商与路由组，支持多密钥与订阅账号轮换、权重限流、意图路由与实时决策追踪。"),
                highlights: [
                    String(localized: "管理 Chat、Responses、Anthropic 与 Gemini 协议端点"),
                    String(localized: "多密钥与订阅账号自动健康检查与轮换"),
                    String(localized: "路由组策略、AI 生成草稿与故障自动转移"),
                    String(localized: "查看每条请求的候选来源、耗时与节省统计")
                ],
                docURL: Self.magpieRepository,
                icon: "arrow.triangle.branch",
                tint: MagpieTheme.accent
            ),
            AboutCapabilityItem(
                id: "agents",
                title: String(localized: "智能体管理"),
                subtitle: "Claude Code · Codex · CLI",
                detail: String(localized: "无需登录远端主机，直接在手机或 iPad 上为每个本地 AI 编程工具切换模型、检查 CLI 版本漂移与托管配置。"),
                highlights: [
                    String(localized: "一键为 Claude Code、Codex、Gemini CLI 等切换模型"),
                    String(localized: "远程查看配置漂移、安全断开与快照回滚"),
                    String(localized: "检测 Agent CLI 版本更新与进程运行状态")
                ],
                docURL: Self.magpieRepository,
                icon: "terminal",
                tint: MagpieTheme.cyan
            ),
            AboutCapabilityItem(
                id: "masking",
                title: String(localized: "隐私脱敏"),
                subtitle: String(localized: "本机替换敏感信息与还原"),
                detail: String(localized: "在请求离开网关前于本机自动替换密钥、密码与个人信息，并在厂商回复中还原原值；支持实时流向监控与五步链路审查。"),
                highlights: [
                    String(localized: "凭证密钥、PII、本地模型识别与自定义敏感词"),
                    String(localized: "按请求/按值双模式追溯、原值揭晓与拦截放行"),
                    String(localized: "多机脱敏规则 JSON 一键导出与导入复用")
                ],
                docURL: Self.magpieRepository,
                icon: "shield.lefthalf.filled",
                tint: MagpieTheme.pink
            ),
            AboutCapabilityItem(
                id: "usage",
                title: String(localized: "用量与配额"),
                subtitle: String(localized: "Token、成本与账户余量"),
                detail: String(localized: "按 Agent、模型、账号与网关令牌汇总调用量、缓存命中率、推理速度与成本，并追踪订阅账号配额与重置周期。"),
                highlights: [
                    String(localized: "实时 Token、缓存节省与多币种成本账本"),
                    String(localized: "账号余额、限额进度与每日自动签到"),
                    String(localized: "多维趋势图、吞吐速度榜与活跃热力图")
                ],
                docURL: Self.magpieRepository,
                icon: "chart.bar.xaxis",
                tint: MagpieTheme.green
            ),
            AboutCapabilityItem(
                id: "sessions-library",
                title: String(localized: "会话与资料库"),
                subtitle: String(localized: "历史转写、技能、MCP 与记忆"),
                detail: String(localized: "检索跨 Agent 历史会话与完整转写，统一编排技能库、MCP 服务器、系统指令、子代理、环境变量与长期记忆。"),
                highlights: [
                    String(localized: "跨 Agent 会话搜索、转写预览与回收站恢复"),
                    String(localized: "技能库安装、安全扫描与 MCP 服务器管理"),
                    String(localized: "记忆库蒸馏、夜间整理与多 Agent 指令同步")
                ],
                docURL: Self.magpieRepository,
                icon: "books.vertical",
                tint: MagpieTheme.purple
            ),
            AboutCapabilityItem(
                id: "plugins",
                title: String(localized: "插件生态"),
                subtitle: String(localized: "商店扩展、内置模块与面板"),
                detail: String(localized: "直接从官方商店或 npm / Git 仓库安装提供商、网关中间件、工具与自定义页面插件，并在线配置运行选项与镜像。"),
                highlights: [
                    String(localized: "本周精选推荐、分类筛选与 npm 全量搜索"),
                    String(localized: "一键检查更新、冲突提示与运行选项 JSON 编辑"),
                    String(localized: "管理内置功能模块开关、国内镜像与自定义 Registry")
                ],
                docURL: Self.magpieRepository,
                icon: "puzzlepiece.extension",
                tint: MagpieTheme.amber
            ),
        ]
    }

    private var communityLinks: [AboutLinkItem] {
        [
            AboutLinkItem(
                title: String(localized: "GitHub 仓库"),
                subtitle: String(localized: "查看 Magpie Remote 开源代码与发布版本"),
                trailingHint: "zxfccmm4",
                icon: "chevron.left.forwardslash.chevron.right",
                url: Self.repository,
                tint: MagpieTheme.accent
            ),
            AboutLinkItem(
                title: String(localized: "反馈问题与建议"),
                subtitle: String(localized: "在 GitHub Issues 报告缺陷或提交需求"),
                trailingHint: "Issues",
                icon: "exclamationmark.bubble.fill",
                url: Self.issues,
                tint: MagpieTheme.amber
            ),
        ]
    }

    private var ecosystemLinks: [AboutLinkItem] {
        [
            AboutLinkItem(
                title: "yetone/magpie",
                subtitle: String(localized: "本地开源 AI 网关，App 的全部管理能力源自于此"),
                trailingHint: "GitHub",
                icon: "bird.fill",
                usesMagpieLogo: true,
                url: Self.magpieRepository,
                tint: MagpieTheme.accent
            ),
            AboutLinkItem(
                title: "SwiftUI & Observation",
                subtitle: String(localized: "原生声明式界面、动态字号与 Liquid Glass"),
                icon: "swift",
                url: "https://developer.apple.com/xcode/swiftui/",
                tint: MagpieTheme.amber
            ),
            AboutLinkItem(
                title: "SwiftData & Keychain",
                subtitle: String(localized: "本地连接持久化与凭据硬件级安全存储"),
                icon: "key.fill",
                url: "https://developer.apple.com/documentation/security/keychain_services",
                tint: MagpieTheme.cyan
            ),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                heroIdentityCard
                diagnosticsGridCard
                capabilitiesSection
                groupedLinksSection(title: String(localized: "社区与反馈"), links: communityLinks)
                groupedLinksSection(title: String(localized: "生态与技术致谢"), links: ecosystemLinks)
                privacySection
                colophonFooter
            }
            .frame(maxWidth: horizontalSizeClass == .regular ? 840 : .infinity)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, horizontalSizeClass == .regular ? 24 : 16)
            .padding(.top, 12)
            .padding(.bottom, 34)
        }
        .magpiePageBackground()
        .navigationTitle(String(localized: "关于"))
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $showPrivacyPolicy) {
            PrivacyPolicyView()
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - 1. 顶部品牌身份卡（静态克制 + 点击触觉微动）

    private var heroIdentityCard: some View {
        VStack(spacing: 16) {
            VStack(spacing: 12) {
                Button {
                    MagpieHaptics.light()
                    guard !reduceMotion else { return }
                    logoPulseCount += 1
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(MagpieTheme.cardSecondary)
                            .overlay(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .stroke(MagpieTheme.accent.opacity(0.22), lineWidth: 1)
                            )
                        MagpieLogoView(size: 56, showText: false, isAnimated: false)
                    }
                    .frame(width: 82, height: 82)
                    .shadow(color: MagpieTheme.accent.opacity(0.12), radius: 14, y: 6)
                    .keyframeAnimator(initialValue: 1.0, trigger: logoPulseCount) { content, scale in
                        content.scaleEffect(scale)
                    } keyframes: { _ in
                        SpringKeyframe(1.08, duration: 0.16, spring: .snappy)
                        SpringKeyframe(1.0, duration: 0.28, spring: .bouncy)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Magpie Remote")

                VStack(spacing: 5) {
                    Text("Magpie Remote")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(MagpieTheme.textPrimary)

                    Text(String(localized: "yetone/magpie 官方生态原生 iOS 远程客户端"))
                        .font(.subheadline)
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 8) {
                    Button {
                        UIPasteboard.general.string = "v\(appVersion) (\(buildNumber))"
                        MagpieHaptics.success()
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0)) { copiedVersion = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                            withAnimation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0)) { copiedVersion = false }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copiedVersion ? "checkmark" : "tag")
                                .font(.system(size: 10, weight: .semibold))
                            Text(copiedVersion ? String(localized: "已复制版本") : "v\(appVersion) (\(buildNumber))")
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .foregroundStyle(copiedVersion ? MagpieTheme.green : MagpieTheme.textSecondary)
                        .background(copiedVersion ? MagpieTheme.greenSoft : MagpieTheme.pill, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    if let serverVersion {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(MagpieTheme.green)
                                .frame(width: 6, height: 6)
                            Text("magpie \(serverVersion)")
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(MagpieTheme.green)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(MagpieTheme.greenSoft, in: Capsule())
                    } else {
                        Text(String(localized: "Swift 6 · 0 第三方依赖"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(MagpieTheme.accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(MagpieTheme.accentSoft, in: Capsule())
                    }
                }
            }
            .padding(.top, 6)

            Divider().background(MagpieTheme.borderSubtle)

            HStack(spacing: 8) {
                heroQuickAction(
                    title: String(localized: "更新亮点"),
                    icon: "sparkles",
                    tint: MagpieTheme.accent
                ) {
                    MagpieHaptics.light()
                    WhatsNewStore.shared.presentManually()
                }

                heroQuickAction(
                    title: copiedDiagnostics ? String(localized: "已复制") : String(localized: "复制诊断"),
                    icon: copiedDiagnostics ? "checkmark.circle.fill" : "doc.on.doc",
                    tint: copiedDiagnostics ? MagpieTheme.green : MagpieTheme.textPrimary
                ) {
                    UIPasteboard.general.string = diagnosticSummaryText
                    MagpieHaptics.success()
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0)) { copiedDiagnostics = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0)) { copiedDiagnostics = false }
                    }
                }

                heroQuickAction(
                    title: "GitHub",
                    icon: "arrow.up.forward",
                    tint: MagpieTheme.textPrimary
                ) {
                    if let url = URL(string: Self.repository) {
                        openURL(url)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background {
            ZStack(alignment: .top) {
                MagpieTheme.card
                RadialGradient(
                    colors: [MagpieTheme.accent.opacity(0.11), Color.clear],
                    center: .top,
                    startRadius: 8,
                    endRadius: 210
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.9)
        )
    }

    private func heroQuickAction(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(MagpieTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .padding(.horizontal, 6)
            .background(MagpieTheme.cardSecondary, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(MagpieTheme.borderSubtle, lineWidth: 0.7)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 2. 运行与连接状态网格

    private var diagnosticsGridCard: some View {
        let cols = horizontalSizeClass == .regular
            ? Array(repeating: GridItem(.flexible(), spacing: 1), count: 4)
            : Array(repeating: GridItem(.flexible(), spacing: 1), count: 2)

        return LazyVGrid(columns: cols, spacing: 1) {
            specCell(
                label: String(localized: "客户端版本"),
                value: "v\(appVersion)",
                footnote: "Build \(buildNumber)",
                isMono: true
            )
            specCell(
                label: String(localized: "服务端实例"),
                value: serverVersion ?? String(localized: "未连接"),
                footnote: serverName ?? (isServerConnected ? String(localized: "在线") : String(localized: "前往连接管理")),
                valueColor: serverVersion != nil ? MagpieTheme.green : MagpieTheme.textPrimary,
                isMono: serverVersion != nil
            )
            specCell(
                label: String(localized: "系统环境"),
                value: osLabel,
                footnote: UIDevice.current.model,
                isMono: false
            )
            specCell(
                label: String(localized: "工程架构"),
                value: String(localized: "0 第三方依赖"),
                footnote: "Swift 6 · SwiftUI",
                isMono: false
            )
        }
        .background(MagpieTheme.borderSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
        )
    }

    private func specCell(
        label: String,
        value: String,
        footnote: String,
        valueColor: Color = MagpieTheme.textPrimary,
        isMono: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MagpieTheme.textMuted)
            Text(value)
                .font(isMono ? .system(size: 14, weight: .semibold, design: .monospaced) : .system(size: 14, weight: .semibold))
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(footnote)
                .font(.system(size: 10.5))
                .foregroundStyle(MagpieTheme.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background(MagpieTheme.card)
    }

    // MARK: - 3. 核心能力 Bento 网格（2 列 iPhone / 3 列 iPad）

    private var capabilitiesSection: some View {
        let cols = horizontalSizeClass == .regular
            ? Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)
            : Array(repeating: GridItem(.flexible(), spacing: 10), count: 2)

        return VStack(alignment: .leading, spacing: 9) {
            sectionHeader(String(localized: "核心能力"))

            LazyVGrid(columns: cols, spacing: 10) {
                ForEach(capabilities) { item in
                    NavigationLink {
                        AboutCapabilityDetailView(item: item)
                    } label: {
                        capabilityTile(item)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func capabilityTile(_ item: AboutCapabilityItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(item.tint.opacity(0.13))
                    Image(systemName: item.icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(item.tint)
                }
                .frame(width: 28, height: 28)

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(MagpieTheme.textMuted.opacity(0.75))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MagpieTheme.textPrimary)
                    .lineLimit(1)

                Text(item.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 0)
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 102, maxHeight: .infinity, alignment: .topLeading)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
        )
    }

    // MARK: - 4. Apple HIG 风格分组链接列表

    private func groupedLinksSection(title: String, links: [AboutLinkItem]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionHeader(title)

            VStack(spacing: 0) {
                ForEach(Array(links.enumerated()), id: \.element.id) { index, link in
                    Button {
                        guard let url = URL(string: link.url) else { return }
                        openURL(url)
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(link.tint.opacity(0.12))
                                if link.usesMagpieLogo {
                                    Image("magpie-logo")
                                        .renderingMode(.template)
                                        .resizable()
                                        .scaledToFit()
                                        .foregroundStyle(link.tint)
                                        .padding(6)
                                } else {
                                    Image(systemName: link.icon)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(link.tint)
                                }
                            }
                            .frame(width: 30, height: 30)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(link.title)
                                    .font(.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                if let subtitle = link.subtitle {
                                    Text(subtitle)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(MagpieTheme.textSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                            }

                            Spacer(minLength: 6)

                            HStack(spacing: 4) {
                                if let hint = link.trailingHint, !hint.isEmpty {
                                    Text(hint)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(MagpieTheme.textMuted)
                                        .lineLimit(1)
                                }
                                Image(systemName: "arrow.up.forward")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(MagpieTheme.textMuted)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if index < links.count - 1 {
                        Divider()
                            .background(MagpieTheme.borderSubtle)
                            .padding(.leading, 56)
                    }
                }
            }
            .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
            )
        }
    }

    // MARK: - 5. 隐私与安全

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionHeader(String(localized: "隐私与安全"))

            VStack(alignment: .leading, spacing: 0) {
                Button {
                    MagpieHaptics.light()
                    showPrivacyPolicy = true
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(MagpieTheme.accent.opacity(0.12))
                            Image(systemName: "hand.raised.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(MagpieTheme.accent)
                        }
                        .frame(width: 30, height: 30)

                        Text(String(localized: "隐私政策"))
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(MagpieTheme.textPrimary)

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(MagpieTheme.textMuted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider()
                    .background(MagpieTheme.borderSubtle)
                    .padding(.leading, 56)

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MagpieTheme.green)
                        .padding(.top, 1)
                    Text(String(localized: "不收集任何遥测数据；网关地址与 Web Key 仅加密保存在当前设备 Keychain 中。"))
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }
            .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
            )
        }
    }

    // MARK: - 6. 底部克制署名

    private var colophonFooter: some View {
        Button {
            MagpieHaptics.light()
            guard !reduceMotion else { return }
            logoPulseCount += 1
        } label: {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image("magpie-logo")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 14, height: 14)
                        .foregroundStyle(MagpieTheme.textMuted)
                    Text(String(localized: "为 magpie 而作 · 原生 SwiftUI 零依赖"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(MagpieTheme.textMuted)
                }
                Text("Magpie Remote · Open Source")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(MagpieTheme.textMuted.opacity(0.75))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
            .padding(.bottom, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(MagpieTheme.textSecondary)
            .padding(.horizontal, 4)
    }
}

#Preview {
    AboutView()
}
