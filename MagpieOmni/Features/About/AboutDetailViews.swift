import SwiftUI

// MARK: - 数据模型

struct AboutLinkItem: Identifiable {
    let title: String
    var subtitle: String? = nil
    var trailingHint: String? = nil
    let icon: String
    var usesMagpieLogo: Bool = false
    let url: String
    let tint: Color

    var id: String { "\(title)|\(url)" }
}

struct AboutCapabilityItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let detail: String
    let highlights: [String]
    let docURL: String
    let icon: String
    let tint: Color
}

// MARK: - 能力详情页

struct AboutCapabilityDetailView: View {
    let item: AboutCapabilityItem
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(item.tint.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(item.tint.opacity(0.24), lineWidth: 0.9)
                            )
                        Image(systemName: item.icon)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(item.tint)
                    }
                    .frame(width: 52, height: 52)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.title3.bold())
                            .foregroundStyle(MagpieTheme.textPrimary)
                        Text(item.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(MagpieTheme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
                )

                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "功能概览"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .padding(.horizontal, 4)

                    Text(item.detail)
                        .font(.subheadline)
                        .foregroundStyle(MagpieTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
                        )
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "核心要点"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        ForEach(Array(item.highlights.enumerated()), id: \.offset) { index, highlight in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(item.tint)
                                    .padding(.top, 1.5)
                                Text(highlight)
                                    .font(.subheadline)
                                    .foregroundStyle(MagpieTheme.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)

                            if index < item.highlights.count - 1 {
                                Divider().background(MagpieTheme.borderSubtle).padding(.leading, 38)
                            }
                        }
                    }
                    .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
                    )
                }

                if let url = URL(string: item.docURL) {
                    Button {
                        openURL(url)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "book")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(item.tint)
                            Text(String(localized: "了解上游 magpie 实现"))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(MagpieTheme.textPrimary)
                            Spacer()
                            Image(systemName: "arrow.up.forward")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(MagpieTheme.textMuted)
                        }
                        .padding(14)
                        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .stroke(MagpieTheme.borderSubtle, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .magpieReadableContent()
        }
        .magpiePageBackground()
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 隐私政策（保持 PrivacyPolicyView 公开名称兼容）

struct PrivacyPolicyView: View {
    @Environment(\.dismiss) private var dismiss

    private var sections: [(icon: String, tint: Color, title: String, body: String)] {
        [
            (
                "iphone.radiowaves.left.and.right",
                MagpieTheme.accent,
                String(localized: "这是一个客户端"),
                String(localized: "Magpie Remote 只是你自建 magpie 实例的原生客户端。它不会创建账号，也不会上传你的数据到开发者服务器。")
            ),
            (
                "lock.shield.fill",
                MagpieTheme.green,
                String(localized: "本机保存的内容"),
                String(localized: "连接地址、Web Key 与界面偏好保存在这台设备上。Web Key 使用 Keychain Services 存储，连接记录使用 SwiftData 持久化。")
            ),
            (
                "network",
                MagpieTheme.cyan,
                String(localized: "网络请求"),
                String(localized: "当你浏览页面、执行测试或修改配置时，App 会直接请求你配置的 magpie 网关。请求内容由你的网关处理，处理方式取决于你自己的部署。")
            ),
            (
                "eye.slash.fill",
                MagpieTheme.purple,
                String(localized: "不包含追踪"),
                String(localized: "App 不包含分析、广告或第三方追踪 SDK，也不会在后台收集使用行为。")
            ),
            (
                "trash.fill",
                MagpieTheme.amber,
                String(localized: "删除数据"),
                String(localized: "断开或删除连接时，App 会移除对应的本机连接记录与 Keychain 中的 Web Key。")
            ),
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(spacing: 0) {
                        ForEach(Array(sections.enumerated()), id: \.offset) { index, item in
                            HStack(alignment: .top, spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(item.tint.opacity(0.13))
                                    Image(systemName: item.icon)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(item.tint)
                                }
                                .frame(width: 30, height: 30)
                                .padding(.top, 1)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(MagpieTheme.textPrimary)
                                    Text(item.body)
                                        .font(.caption)
                                        .foregroundStyle(MagpieTheme.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 13)

                            if index < sections.count - 1 {
                                Divider().background(MagpieTheme.borderSubtle).padding(.leading, 56)
                            }
                        }
                    }
                    .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(MagpieTheme.borderSubtle, lineWidth: 0.85)
                    )

                    Text(String(localized: "最后更新：2026 年 12 月"))
                        .font(.caption)
                        .foregroundStyle(MagpieTheme.textMuted)
                        .padding(.horizontal, 4)
                }
                .padding(16)
            }
            .magpiePageBackground()
            .navigationTitle(String(localized: "隐私政策"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
        }
    }
}
