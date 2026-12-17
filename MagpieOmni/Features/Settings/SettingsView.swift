import SwiftUI
import UIKit

/// Settings：与官方 Web 端一致的设置中心，采用原生 Apple 分组卡片布局。
/// 各业务区块拆分为独立的轻量子视图结构体，避免深层泛型 `TupleView` 与长修饰符链叠加造成主线程栈溢出。
struct SettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SettingsSessionView().id(app.client.map(ObjectIdentifier.init))
    }
}

private struct SettingsSessionView: View {
    @State private var viewModel = SettingsViewModel()
    @State private var modals = SettingsModalState()

    var body: some View {
        MagpieNavigationContainer {
            SettingsPageContent(viewModel: viewModel, modals: $modals)
                .modifier(
                    SettingsPresentationsModifier(
                        viewModel: viewModel,
                        modals: $modals
                    )
                )
        }
    }
}

// MARK: - 全软件设置入口

private struct SettingsConnectionsSectionView: View {
    @Environment(T3DomainStore.self) private var t3
    @Environment(\.openFleetPanel) private var openFleetPanel
    @State private var showingPairing = false

    var body: some View {
        SettingsSectionContainer(String(localized: "连接与设备"), icon: "arrow.left.arrow.right", tint: MagpieTheme.cyan) {
            NavigationLink {
                ConnectionListView().environment(\.magpieEmbeddedNavigation, true)
            } label: {
                SettingsCenterRow(title: String(localized: "Magpie 服务器管理"),
                                  subtitle: String(localized: "支持 /omni-magpie/ 与 /local-magpie/ 路径前缀"), icon: "server.rack")
            }
            SettingsRowDividerView()
            Button { t3.pairText = ""; showingPairing = true } label: {
                SettingsCenterRow(title: String(localized: "配对 T3 Code 宿主"),
                                  subtitle: t3.active?.host.name ?? String(localized: "扫描或粘贴宿主配对链接"), icon: "qrcode")
            }
            SettingsRowDividerView()
            Button(action: openFleetPanel) {
                SettingsCenterRow(title: String(localized: "桌面与云端切换"),
                                  subtitle: String(localized: "Magpie 与 T3 Code 节点切换"), icon: "desktopcomputer")
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showingPairing) { T3PairingView() }
    }
}

private struct SettingsClientNavigationSectionView: View {
    @State private var customizing = false

    var body: some View {
        SettingsSectionContainer(String(localized: "客户端与隐私"), icon: "iphone", tint: MagpieTheme.accent) {
            Button { customizing = true } label: {
                SettingsCenterRow(title: String(localized: "自定义底栏"),
                                  subtitle: String(localized: "选择和排序常用页面"), icon: "slider.horizontal.3")
            }
            SettingsRowDividerView()
            NavigationLink { AppPage.masking.destination.environment(\.magpieEmbeddedNavigation, true) } label: {
                SettingsCenterRow(title: String(localized: "隐私脱敏规则"),
                                  subtitle: String(localized: "管理 Magpie 敏感数据过滤"), icon: "shield.lefthalf.filled")
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $customizing) { TabBarCustomizationSheet() }
    }
}

private struct SettingsT3PreferencesSectionView: View {
    @Environment(T3DomainStore.self) private var t3
    @State private var hostSettings = false

    private var permission: String {
        guard let initialProps = t3.rnInitialProps else { return String(localized: "未连接") }
        return initialProps.permissions.actions ? String(localized: "可写") : String(localized: "只读")
    }

    var body: some View {
        SettingsSectionContainer(String(localized: "T3 Code 偏好"), icon: "chevron.left.forwardslash.chevron.right", tint: MagpieTheme.purple) {
            LabeledContent(String(localized: "当前宿主"), value: t3.active?.host.name ?? String(localized: "未配对"))
                .padding(16)
            SettingsRowDividerView()
            LabeledContent(String(localized: "React Native 会话"), value: t3.rnInitialProps == nil ? String(localized: "未连接") :
                           t3.painted ? String(localized: "会话已就绪") : String(localized: "正在载入会话"))
                .padding(16)
            SettingsRowDividerView()
            LabeledContent(String(localized: "连接权限"), value: permission)
                .padding(16)
            SettingsRowDividerView()
            LabeledContent(String(localized: "终端权限"), value: t3.rnInitialProps?.permissions.actions == true && t3.rnInitialProps?.permissions.terminal == true ?
                           String(localized: "可用") : String(localized: "未授权"))
                .padding(16)
            SettingsRowDividerView()
            Button { hostSettings = true } label: {
                SettingsCenterRow(title: String(localized: "T3 宿主与 Family"),
                                  subtitle: String(localized: "安全码、连接探测、切换与撤销配对"), icon: "server.rack")
            }
            .buttonStyle(.plain)
            Text(String(localized: "工作流、模型与终端偏好由当前 T3 Code 官方前端管理。"))
                .font(.caption).foregroundStyle(MagpieTheme.textSecondary)
                .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .sheet(isPresented: $hostSettings) { T3SettingsView() }
    }
}

private struct SettingsAboutPrivacySectionView: View {
    var body: some View {
        SettingsSectionContainer(String(localized: "关于与隐私"), icon: "info.circle", tint: MagpieTheme.cyan) {
            NavigationLink { AboutView().environment(\.magpieEmbeddedNavigation, true) } label: {
                SettingsCenterRow(title: String(localized: "版本、致谢与隐私"),
                                  subtitle: String(localized: "关于 Magpie Omni Remote"), icon: "info.circle")
            }
            SettingsRowDividerView()
            Text(String(localized: "设备凭据保存在本机钥匙串；连接与切换遵循各宿主的授权。"))
                .font(.caption).foregroundStyle(MagpieTheme.textSecondary).padding(16)
        }.buttonStyle(.plain)
    }
}

private struct SettingsCenterRow: View {
    let title: String
    let subtitle: String
    let icon: String

    var body: some View {
        HStack(spacing: 12) {
            SettingsGlyphView(icon: icon, tint: MagpieTheme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(MagpieTheme.textPrimary)
                Text(subtitle).font(.caption2).foregroundStyle(MagpieTheme.textSecondary)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(MagpieTheme.textMuted)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - 弹窗状态聚合

struct SettingsModalState: Sendable {
    var showingDisconnect = false
    var showingRestartConfirm = false
    var showingProxies = false
    var showingAlertChannels = false
    var showingAgentTuning = false
    var showingSecurity = false
    var showingPrivacyModel = false
    var showingBackupImport = false
    var showingAutoBackup = false
    var showingCloudSync = false
    var showingHelperModels = false
    var showingSearchAndCheckin = false
    var showingAdvancedGateway = false
    var showingServerWhatsNew = false
    var showingBackupSheet = false
    var pendingBackupPath: String?
    var backupPath: String?
    var backupError: String?
    var showingDavsync = false
    var davsyncStatus: JSONValue?
    var davsyncResult: String?

    mutating func openBackupSheet() {
        pendingBackupPath = nil
        showingBackupSheet = true
    }

    mutating func handleBackupExported(path: String?) {
        backupError = nil
        guard let path else {
            pendingBackupPath = nil
            return
        }
        if showingBackupSheet {
            pendingBackupPath = path
        } else {
            pendingBackupPath = nil
            backupPath = path
        }
    }

    mutating func handleBackupSheetDismissed() {
        if let pending = pendingBackupPath {
            pendingBackupPath = nil
            backupPath = pending
        }
    }
}

// MARK: - 设置页主体滚动容器（独立结构体，保持极小值类型体积）

struct SettingsPageContent: View {
    @Environment(AppModel.self) private var app
    @Bindable var viewModel: SettingsViewModel
    @Binding var modals: SettingsModalState

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                DeviceAppearanceSection()
                SettingsConnectionsSectionView()
                VStack(alignment: .leading, spacing: 14) {
                    MagpieSectionLabel(title: String(localized: "Magpie 设置"))
                    SettingsClientNavigationSectionView()
                    if app.client == nil {
                        Text(String(localized: "连接 Magpie 后可修改服务器偏好；T3 Code 的连接和设置可独立使用。"))
                            .font(.callout).foregroundStyle(MagpieTheme.textSecondary)
                    } else {
                        SettingsServerSections(viewModel: viewModel, modals: $modals)
                            .disabled(viewModel.isLoading || viewModel.isSaving)
                    }
                }
                SettingsT3PreferencesSectionView()
                SettingsAboutPrivacySectionView()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .padding(.bottom, 28)
            .magpieReadableContent()
        }
        .magpiePageBackground()
        .navigationTitle(String(localized: "设置中心"))
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .navigationBarTitleDisplayMode(.large)
        .task(id: app.activeID) {
            if let client = app.client {
                await viewModel.load(client: client)
                if let loaded = viewModel.settings {
                    app.syncSettings(loaded, from: client)
                }
            }
        }
        .refreshable {
            if let client = app.client {
                await viewModel.load(client: client)
                if let loaded = viewModel.settings {
                    app.syncSettings(loaded, from: client)
                }
            }
        }
        .onChange(of: viewModel.settings) { _, settings in
            if let settings, let client = viewModel.sourceClient { app.syncSettings(settings, from: client) }
        }
        .safeAreaInset(edge: .bottom) {
            if let error = viewModel.errorMessage {
                MagpieProblemBanner(kind: .error, message: error, dismiss: { viewModel.errorMessage = nil })
                    .padding(.horizontal, 16)
            }
        }
        .overlay {
            if viewModel.isLoading && viewModel.settings == nil {
                ProgressView(String(localized: "读取设置…"))
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if viewModel.isSaving {
                    ProgressView().controlSize(.small)
                }
            }
        }
    }
}

private struct SettingsServerSections: View {
    @Environment(AppModel.self) private var app
    @Bindable var viewModel: SettingsViewModel
    @Binding var modals: SettingsModalState

    var body: some View {
        VStack(spacing: 18) {
            SettingsServerHeroCard(viewModel: viewModel)
            SettingsStatusBannersView(
                actionNotice: viewModel.actionNotice,
                configBlocked: (viewModel.settings ?? app.state?.settings)?.configBlocked,
                onRepairConfig: {
                    guard let client = app.client else { return }
                    Task { _ = await viewModel.repairConfig(client: client) }
                }
            )
            SettingsAppearanceSectionView(
                viewModel: viewModel,
                onUpdateString: updateString,
                onUpdateInt: updateInt
            )
            SettingsUsageSectionView(
                viewModel: viewModel,
                onUpdateString: updateString,
                onUpdateInt: updateInt,
                onUpdateBool: updateBool
            )
            SettingsNetworkSectionView(
                viewModel: viewModel,
                onUpdateBool: updateBool,
                onOpenProxies: { modals.showingProxies = true },
                onOpenAlertChannels: { modals.showingAlertChannels = true },
                onOpenSecurity: { modals.showingSecurity = true }
            )
            SettingsModelsSectionView(
                viewModel: viewModel,
                onUpdateString: updateString,
                onUpdateBool: updateBool,
                onOpenAgentTuning: { modals.showingAgentTuning = true }
            )
            SettingsPrivacySectionView(
                viewModel: viewModel,
                onUpdateBool: updateBool,
                onOpenPrivacyModel: { modals.showingPrivacyModel = true }
            )
            SettingsObservabilitySectionView(viewModel: viewModel)
            SettingsBackupSectionView(
                backupError: modals.backupError,
                onOpenAutoBackup: { modals.showingAutoBackup = true },
                onOpenBackup: { modals.openBackupSheet() },
                onOpenImport: { modals.showingBackupImport = true }
            )
            SettingsUpstreamHubSectionView(
                onOpenHelperModels: { modals.showingHelperModels = true },
                onOpenSearchAndCheckin: { modals.showingSearchAndCheckin = true },
                onOpenAdvancedGateway: { modals.showingAdvancedGateway = true }
            )
            SettingsDavsyncSectionView(
                davsyncStatus: modals.davsyncStatus,
                davsyncResult: modals.davsyncResult,
                onOpenDavsync: { modals.showingCloudSync = true }
            )
            SettingsAboutSectionView(
                viewModel: viewModel,
                onUpdateString: updateString,
                onOpenServerWhatsNew: { modals.showingServerWhatsNew = true },
                onRequestRestart: { modals.showingRestartConfirm = true },
                onRequestDisconnect: { modals.showingDisconnect = true }
            )
        }
    }

    private func updateString(_ key: String, _ value: String) {
        performUpdate(key, value)
    }

    private func updateInt(_ key: String, _ value: Int) {
        performUpdate(key, value)
    }

    private func updateBool(_ key: String, _ value: Bool) {
        performUpdate(key, value)
    }

    private func performUpdate<V: Encodable & Sendable>(_ key: String, _ value: V) {
        guard let client = app.client else { return }
        MagpieHaptics.light()
        Task {
            await viewModel.update(client: client, key: key, value: value)
            guard client === app.client, viewModel.errorMessage == nil else {
                MagpieHaptics.error()
                return
            }
            MagpieHaptics.success()
        }
    }

    private func openDavsync() {
        modals.showingDavsync = true
        guard let client = app.client else { return }
        Task {
            if let status = await viewModel.davsync(client: client, action: "now") {
                modals.davsyncStatus = status
                modals.davsyncResult = status.string("error") ?? String(localized: "同步完成")
            }
        }
    }
}

// MARK: - 弹窗与告警修饰符（拆分修饰符链，消除重复嵌套与 Sheet/Alert 竞争）

private struct SettingsPresentationsModifier: ViewModifier {
    @Environment(AppModel.self) private var app
    let viewModel: SettingsViewModel
    @Binding var modals: SettingsModalState

    func body(content: Content) -> some View {
        content
            .modifier(SettingsAlertsModifier(viewModel: viewModel, modals: $modals))
            .modifier(SettingsSheetsModifier(viewModel: viewModel, modals: $modals, app: app))
    }
}

private struct SettingsAlertsModifier: ViewModifier {
    @Environment(AppModel.self) private var app
    let viewModel: SettingsViewModel
    @Binding var modals: SettingsModalState

    func body(content: Content) -> some View {
        content
            .alert(String(localized: "断开当前连接？"), isPresented: $modals.showingDisconnect) {
                Button(String(localized: "断开"), role: .destructive) {
                    app.disconnect()
                }
                Button(String(localized: "取消"), role: .cancel) {}
            } message: {
                Text(String(localized: "断开后需要重新选择服务器并输入 Web Key。"))
            }
            .alert(String(localized: "重启 magpie 服务端？"), isPresented: $modals.showingRestartConfirm) {
                Button(String(localized: "立即重启"), role: .destructive) {
                    guard let client = app.client else { return }
                    Task { _ = await viewModel.restartServer(client: client) }
                }
                Button(String(localized: "取消"), role: .cancel) {}
            } message: {
                Text(String(localized: "服务端将重新启动，正在进行的请求可能短暂中断。"))
            }
            .alert(
                String(localized: "备份已导出"),
                isPresented: Binding(
                    get: { modals.backupPath != nil },
                    set: { if !$0 { modals.backupPath = nil } }
                )
            ) {
                Button(String(localized: "复制路径")) {
                    if let path = modals.backupPath {
                        UIPasteboard.general.string = path
                    }
                    modals.backupPath = nil
                }
                Button(String(localized: "完成"), role: .cancel) {
                    modals.backupPath = nil
                }
            } message: {
                Text(modals.backupPath ?? "")
            }
    }
}

private struct SettingsSheetsModifier: ViewModifier {
    let viewModel: SettingsViewModel
    @Binding var modals: SettingsModalState
    let app: AppModel

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $modals.showingProxies) {
                ProxiesSheet(viewModel: viewModel)
            }
            .sheet(isPresented: $modals.showingAlertChannels) {
                SettingsAlertChannelsSheet(viewModel: viewModel)
            }
            .sheet(isPresented: $modals.showingAgentTuning) {
                SettingsAgentTuningSheet(viewModel: viewModel)
                    .modifier(SettingsRequestFeedback(viewModel: viewModel))
            }
            .sheet(
                isPresented: $modals.showingBackupSheet,
                onDismiss: {
                    modals.handleBackupSheetDismissed()
                }
            ) {
                BackupExportSheet(
                    onExport: { passphrase, keys, signIns, usage in
                        guard let client = app.client else { return nil }
                        let result = await viewModel.exportBackup(
                            client: client,
                            passphrase: passphrase,
                            includeKeys: keys,
                            includeSignIns: signIns,
                            includeUsage: usage
                        )
                        if let result {
                            modals.handleBackupExported(path: result.path)
                        } else {
                            modals.backupError = viewModel.errorMessage ?? String(localized: "导出失败")
                        }
                        return result
                    }
                )
            }
            .sheet(isPresented: $modals.showingDavsync) {
                DavsyncSheet(
                    status: modals.davsyncStatus,
                    onSave: { url, user, pass in
                        guard let client = app.client else { return false }
                        let body: [String: Any] = ["url": url, "user": user, "pass": pass]
                        let result = await viewModel.davsync(client: client, action: "save", body: body)
                        modals.davsyncStatus = result
                        return result != nil
                    },
                    onSync: {
                        guard let client = app.client else { return false }
                        let result = await viewModel.davsync(client: client, action: "now")
                        modals.davsyncStatus = result
                        return result != nil
                    },
                    onOff: {
                        guard let client = app.client else { return false }
                        let result = await viewModel.davsync(client: client, action: "off")
                        modals.davsyncStatus = result
                        return result != nil
                    }
                )
            }
            .modifier(SettingsExtendedSheetsModifier(viewModel: viewModel, modals: $modals))
    }
}

private struct SettingsExtendedSheetsModifier: ViewModifier {
    var viewModel: SettingsViewModel
    @Binding var modals: SettingsModalState

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $modals.showingSecurity) {
                SettingsSecuritySheet(viewModel: viewModel)
            }
            .sheet(isPresented: $modals.showingPrivacyModel) {
                SettingsPrivacyModelSheet(viewModel: viewModel)
            }
            .sheet(isPresented: $modals.showingBackupImport) {
                SettingsBackupImportSheet(viewModel: viewModel)
            }
            .sheet(isPresented: $modals.showingServerWhatsNew) {
                SettingsServerWhatsNewSheet(viewModel: viewModel)
            }
            .sheet(isPresented: $modals.showingAutoBackup) {
                SettingsAutoBackupSheet(viewModel: viewModel)
            }
            .sheet(isPresented: $modals.showingCloudSync) {
                SettingsCloudSyncSheet(viewModel: viewModel)
            }
            .sheet(isPresented: $modals.showingHelperModels) {
                SettingsHelperModelsSheet(viewModel: viewModel)
                    .modifier(SettingsRequestFeedback(viewModel: viewModel))
            }
            .sheet(isPresented: $modals.showingSearchAndCheckin) {
                SettingsSearchAndCheckinSheet(viewModel: viewModel)
                    .modifier(SettingsRequestFeedback(viewModel: viewModel))
            }
            .sheet(isPresented: $modals.showingAdvancedGateway) {
                SettingsAdvancedGatewayAndAlertsSheet(viewModel: viewModel)
                    .modifier(SettingsRequestFeedback(viewModel: viewModel))
            }
    }
}

private struct SettingsRequestFeedback: ViewModifier {
    let viewModel: SettingsViewModel

    func body(content: Content) -> some View {
        content
            .disabled(viewModel.isSaving)
            .safeAreaInset(edge: .bottom) {
                if viewModel.isSaving {
                    ProgressView("正在保存…").padding().background(.regularMaterial, in: Capsule())
                } else if let error = viewModel.errorMessage {
                    MagpieProblemBanner(kind: .error, message: error, dismiss: { viewModel.errorMessage = nil })
                        .padding()
                }
            }
    }
}

// MARK: - 服务器头部与提示横幅

private struct SettingsServerHeroCard: View {
    @Environment(AppModel.self) private var app
    let viewModel: SettingsViewModel

    private var settings: SettingsDTO? {
        viewModel.settings ?? app.state?.settings
    }

    private var resolvedInstanceName: String {
        if let name = settings?.name, !name.isEmpty {
            return name
        }
        if let nameEnv = settings?.nameEnv, !nameEnv.isEmpty {
            return nameEnv
        }
        return app.activeName.isEmpty ? String(localized: "服务器") : app.activeName
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(MagpieTheme.accent.gradient)
                        .frame(width: 42, height: 42)
                    Image(systemName: "bird.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(resolvedInstanceName)
                            .font(.headline)
                            .foregroundStyle(MagpieTheme.textPrimary)
                        if app.isConnected {
                            HStack(spacing: 4) {
                                MagpiePulseDot(color: MagpieTheme.green)
                                Text(String(localized: "已连接"))
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(MagpieTheme.greenSoft, in: Capsule())
                            .foregroundStyle(MagpieTheme.green)
                        } else {
                            MagpieStatusChip(
                                text: String(localized: "离线"),
                                color: MagpieTheme.amber
                            )
                        }
                    }

                    if let url = app.activeURL {
                        Text(url.absoluteString)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(MagpieTheme.textMuted)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)
            }

            Divider().background(MagpieTheme.borderSubtle)

            HStack(spacing: 0) {
                serverStat(String(localized: "版本"), settings?.version ?? "—")
                Spacer()
                serverStat(String(localized: "网关"), settings?.gateway ?? "—")
            }
        }
        .magpieLiquidCard(padding: 16, cornerRadius: 20)
    }

    private func serverStat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(MagpieTheme.textMuted)
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(MagpieTheme.textSecondary)
                .lineLimit(1)
        }
    }
}

private struct SettingsStatusBannersView: View {
    let actionNotice: String?
    let configBlocked: String?
    let onRepairConfig: () -> Void

    var body: some View {
        if let blocked = configBlocked, !blocked.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                        .foregroundStyle(MagpieTheme.amber)
                    Text(String(localized: "配置目录不可写：\(blocked)"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MagpieTheme.textPrimary)
                }
                Button(String(localized: "修复配置目录权限")) {
                    onRepairConfig()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magpieCard(padding: 12)
        }
        if let notice = actionNotice {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                Text(notice)
            }
            .font(.caption)
            .foregroundStyle(MagpieTheme.green)
            .frame(maxWidth: .infinity, alignment: .leading)
            .magpieCard(padding: 12)
        }
    }
}

// MARK: - 外观与语言

private struct SettingsAppearanceSectionView: View {
    @Environment(AppModel.self) private var app
    let viewModel: SettingsViewModel
    let onUpdateString: (String, String) -> Void
    let onUpdateInt: (String, Int) -> Void

    @State private var instanceNameDraft = ""
    @State private var instanceNameEdited = false
    @State private var timeZoneDraft = ""
    @State private var timeZoneEdited = false

    private var settings: SettingsDTO? {
        viewModel.settings ?? app.state?.settings
    }

    private var loadedSettings: SettingsDTO? {
        viewModel.settings
    }

    private var instancePlaceholder: String {
        if let envName = settings?.nameEnv, !envName.isEmpty {
            return envName
        }
        return String(localized: "例如 Home Mac / Studio")
    }

    var body: some View {
        SettingsSectionContainer(String(localized: "服务器 Web 外观与语言"), icon: "paintbrush.fill", tint: MagpieTheme.accent) {
            SettingsFieldRowView(
                title: String(localized: "实例名称"),
                subtitle: String(localized: "用于在浏览器标签页与多实例中区分这台 magpie"),
                icon: "tag.fill",
                tint: MagpieTheme.accent,
                placeholder: instancePlaceholder,
                text: Binding(
                    get: { instanceNameDraft },
                    set: {
                        instanceNameEdited = true
                        instanceNameDraft = $0
                    }
                ),
                isSecret: false
            ) {
                onUpdateString("name", instanceNameDraft.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            SettingsRowDividerView()
            SettingsStringPickerRowView(
                title: String(localized: "Web 主题"), subtitle: String(localized: "只影响服务器 Web UI"),
                icon: "circle.lefthalf.filled", tint: MagpieTheme.accent,
                selection: SettingsBindings.string(from: settings, key: "theme", fallback: "system", onSet: onUpdateString),
                options: [("system", String(localized: "跟随系统")), ("light", String(localized: "浅色")), ("dark", String(localized: "深色"))]
            )
            SettingsRowDividerView()
            SettingsStringPickerRowView(
                title: String(localized: "界面语言"),
                subtitle: String(localized: "服务端 Web UI 的显示语言"),
                icon: "globe",
                tint: MagpieTheme.cyan,
                selection: SettingsBindings.string(from: settings, key: "lang", fallback: "system", onSet: onUpdateString),
                options: [
                    ("system", String(localized: "跟随系统")),
                    ("zh", "简体中文"),
                    ("zh-TW", "繁體中文"),
                    ("en", "English"),
                    ("ja", "日本語")
                ]
            )
            SettingsRowDividerView()
            SettingsIntPickerRowView(
                title: String(localized: "文字大小"),
                subtitle: String(localized: "缩放 Web UI 的字号"),
                icon: "textformat.size",
                tint: MagpieTheme.amber,
                selection: SettingsBindings.int(from: settings, key: "textSize", fallback: 100, onSet: onUpdateInt),
                options: [
                    (90, String(localized: "紧凑")),
                    (100, String(localized: "标准")),
                    (110, String(localized: "较大")),
                    (120, String(localized: "特大"))
                ]
            )
            SettingsRowDividerView()
            SettingsStringPickerRowView(
                title: String(localized: "对比度"),
                subtitle: String(localized: "Web UI 的界面对比度"),
                icon: "circle.righthalf.filled",
                tint: MagpieTheme.purple,
                selection: SettingsBindings.string(from: settings, key: "contrast", fallback: "", onSet: onUpdateString),
                options: [
                    ("", String(localized: "跟随系统")),
                    ("normal", String(localized: "标准")),
                    ("more", String(localized: "更高对比度"))
                ]
            )
            SettingsRowDividerView()
            SettingsFieldRowView(
                title: String(localized: "时区"),
                subtitle: String(localized: "例如 Asia/Shanghai；留空跟随服务器系统时区"),
                icon: "clock.badge.checkmark",
                tint: MagpieTheme.cyan,
                placeholder: TimeZone.current.identifier,
                text: Binding(
                    get: { timeZoneDraft },
                    set: {
                        timeZoneEdited = true
                        timeZoneDraft = $0
                    }
                ),
                isSecret: false
            ) {
                onUpdateString("timeZone", timeZoneDraft.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        .onAppear {
            syncDrafts(from: loadedSettings ?? settings)
        }
        .onChange(of: loadedSettings) { _, newValue in
            syncDrafts(from: newValue)
        }
    }

    private func syncDrafts(from source: SettingsDTO?) {
        guard let source else { return }
        if !instanceNameEdited || instanceNameDraft.trimmingCharacters(in: .whitespacesAndNewlines) == (source.name ?? "") {
            instanceNameEdited = false
            instanceNameDraft = source.name ?? ""
        }
        if !timeZoneEdited || timeZoneDraft.trimmingCharacters(in: .whitespacesAndNewlines) == (source.timeZone ?? "") {
            timeZoneEdited = false
            timeZoneDraft = source.timeZone ?? ""
        }
    }
}

private struct DeviceAppearanceSection: View {
    @AppStorage(DeviceAppearance.modeKey) private var mode = "system"
    @AppStorage(DeviceAppearance.accentKey) private var accent = DeviceAppearance.original
    private let choices = [
        (DeviceAppearance.original, String(localized: "靛紫（默认）")), ("1677E8", String(localized: "蓝色")),
        ("009688", String(localized: "青绿")), ("29934F", String(localized: "绿色")),
        ("E87A18", String(localized: "橙色")), ("D7357A", String(localized: "玫红"))
    ]

    var body: some View {
        SettingsSectionContainer(String(localized: "本机主题"), icon: "paintpalette.fill", tint: MagpieTheme.accent) {
            SettingsThemeRowView(selection: $mode)
            SettingsRowDividerView()
            VStack(alignment: .leading, spacing: 6) {
                ColorPicker(selection: Binding(
                    get: { DeviceAppearance.swatch(accent, adjusted: false) },
                    set: { if let value = DeviceAppearance.hex($0) { accent = value } }
                ), supportsOpacity: false) {
                    Label(String(localized: "自选强调色"), systemImage: "eyedropper")
                        .font(.subheadline.weight(.medium))
                }
                .accessibilityIdentifier("magpie.accent.custom")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 80), spacing: 0)], spacing: 4) {
                    ForEach(choices, id: \.0) { value, label in
                        let selected = accent == value || (value == DeviceAppearance.original && DeviceAppearance.rgb(accent) == nil)
                        Button { accent = value } label: {
                            Circle().fill(DeviceAppearance.swatch(value))
                                .frame(width: 28, height: 28)
                                .overlay {
                                    if selected {
                                        Circle().strokeBorder(.background, lineWidth: 2)
                                            .padding(-1)
                                        Circle().strokeBorder(.primary, lineWidth: 2).padding(-4)
                                    }
                                }
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(label)
                        .accessibilityIdentifier("magpie.accent.\(value)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                Text("应用于本机导航、控件和会话。颜色会随背景调整以保持清晰。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
    }
}

struct SettingsThemeRowView: View {
    let selection: Binding<String>

    static func normalizedTheme(_ raw: String) -> String {
        switch raw {
        case "light", "dark", "system":
            return raw
        default:
            return "system"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                SettingsGlyphView(icon: "circle.lefthalf.filled", tint: MagpieTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "主题外观"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Text(String(localized: "跟随系统、浅色或深色"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
                Spacer()
            }

            Picker(
                "",
                selection: Binding(
                    get: { Self.normalizedTheme(selection.wrappedValue) },
                    set: { selection.wrappedValue = $0 }
                )
            ) {
                Text(String(localized: "跟随系统")).tag("system")
                Text(String(localized: "浅色")).tag("light")
                Text(String(localized: "深色")).tag("dark")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel(String(localized: "主题外观"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

// MARK: - 用量与货币

private struct SettingsUsageSectionView: View {
    @Environment(AppModel.self) private var app
    let viewModel: SettingsViewModel
    let onUpdateString: (String, String) -> Void
    let onUpdateInt: (String, Int) -> Void
    let onUpdateBool: (String, Bool) -> Void

    private var settings: SettingsDTO? {
        viewModel.settings ?? app.state?.settings
    }

    var body: some View {
        SettingsSectionContainer(String(localized: "用量与货币"), icon: "chart.pie.fill", tint: MagpieTheme.green) {
            SettingsStringPickerRowView(
                title: String(localized: "计价货币"),
                subtitle: String(localized: "费用与总额的显示货币"),
                icon: app.currency.circleFillIcon,
                tint: MagpieTheme.green,
                selection: SettingsBindings.string(from: settings, key: "currency", fallback: "usd", onSet: onUpdateString),
                options: [
                    ("usd", String(localized: "美元 $")),
                    ("cny", String(localized: "人民币 ¥"))
                ]
            )
            SettingsRowDividerView()
            SettingsIntPickerRowView(
                title: String(localized: "每日统计切分时间"),
                subtitle: String(localized: "用量图表与每日额度的切分整点"),
                icon: "clock.fill",
                tint: MagpieTheme.cyan,
                selection: SettingsBindings.int(from: settings, key: "dayStart", fallback: 0, onSet: onUpdateInt),
                options: (0...6).map { ($0, String(format: "%02d:00", $0)) }
            )
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "显示剩余额度"),
                subtitle: String(localized: "配额显示为剩余量而非已用量"),
                icon: "gauge.with.dots.needle.33percent",
                tint: MagpieTheme.amber,
                isOn: SettingsBindings.bool(from: settings, key: "quotaLeft", fallback: false, onSet: onUpdateBool)
            )
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "中文数字单位"),
                subtitle: String(localized: "使用万 / 亿显示较大的计数"),
                icon: "character.book.closed.fill",
                tint: MagpieTheme.purple,
                isOn: SettingsBindings.bool(from: settings, key: "chineseUnits", fallback: false, onSet: onUpdateBool)
            )
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "输入列不含缓存"),
                subtitle: String(localized: "请求明细的输入列仅统计未命中缓存的 Token"),
                icon: "tray.and.arrow.down",
                tint: MagpieTheme.accent,
                isOn: SettingsBindings.bool(from: settings, key: "inUncached", fallback: false, onSet: onUpdateBool)
            )
        }
    }
}

// MARK: - 网络与共享

private struct SettingsNetworkSectionView: View {
    @Environment(AppModel.self) private var app
    let viewModel: SettingsViewModel
    let onUpdateBool: (String, Bool) -> Void
    let onOpenProxies: () -> Void
    let onOpenAlertChannels: () -> Void
    let onOpenSecurity: () -> Void

    private var settings: SettingsDTO? {
        viewModel.settings ?? app.state?.settings
    }

    var body: some View {
        SettingsSectionContainer(String(localized: "网络与共享"), icon: "network", tint: MagpieTheme.cyan) {
            SettingsToggleRowView(
                title: String(localized: "局域网共享"),
                subtitle: String(localized: "允许局域网设备通过 Gateway Key 访问"),
                icon: "wifi.router.fill",
                tint: MagpieTheme.cyan,
                isOn: SettingsBindings.bool(from: settings, key: "lan", fallback: false, onSet: onUpdateBool)
            )
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "记录网关对话"),
                subtitle: String(localized: "为 Sessions 与用量统计保留请求内容"),
                icon: "bubble.left.and.text.bubble.right.fill",
                tint: MagpieTheme.accent,
                isOn: SettingsBindings.bool(from: settings, key: "gatewayConversations", fallback: true, onSet: onUpdateBool)
            )
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "保持系统唤醒"),
                subtitle: String(localized: "magpie 运行时阻止机器休眠，避免网关中断"),
                icon: "cup.and.saucer.fill",
                tint: MagpieTheme.green,
                isOn: SettingsBindings.bool(
                    from: settings,
                    key: "keepAwake",
                    fallback: false,
                    onSet: onUpdateBool
                )
            )
            if let keyID = settings?.lanKeyId, !keyID.isEmpty {
                SettingsRowDividerView()
                SettingsCopyRowView(
                    title: String(localized: "LAN 默认密钥 ID"),
                    value: keyID,
                    icon: "key.fill",
                    tint: MagpieTheme.amber
                )
            }
            if let proxyNow = settings?.proxyNow, !proxyNow.isEmpty {
                SettingsRowDividerView()
                SettingsInfoRowView(
                    title: String(localized: "当前默认代理"),
                    value: proxyNow,
                    icon: "network",
                    tint: MagpieTheme.cyan
                )
            }
            SettingsRowDividerView()
            SettingsNavRowView(
                title: String(localized: "命名代理 (HTTP / SOCKS5 / SSH)"),
                subtitle: String(localized: "管理已保存的代理与 SSH 转发隧道"),
                icon: "network.badge.shield.half.filled",
                tint: MagpieTheme.purple,
                action: onOpenProxies
            ) {
                let count = settings?.proxies?.count ?? 0
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(MagpieTheme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(MagpieTheme.pill, in: Capsule())
                }
            }
            SettingsRowDividerView()
            SettingsNavRowView(
                title: String(localized: "推送告警通道 (Telegram / Discord)"),
                subtitle: String(localized: "配置配额或异常通知的 Telegram、Discord 与 Pushover 通道"),
                icon: "bell.badge.fill",
                tint: MagpieTheme.amber,
                action: onOpenAlertChannels
            ) {
                if settings?.telegramSet == true || settings?.discordSet == true || settings?.pushoverSet == true {
                    MagpieStatusChip(text: String(localized: "已配置"), color: MagpieTheme.green)
                }
            }
            SettingsRowDividerView()
            SettingsNavRowView(
                title: String(localized: "安全、证书与上游远程"),
                subtitle: String(localized: "管理 HTTPS、mTLS 客户端证书、Passkeys 与上级远程节点"),
                icon: "lock.shield.fill",
                tint: MagpieTheme.green,
                action: onOpenSecurity
            ) {
                if settings?.mtls == true {
                    MagpieStatusChip(text: "mTLS", color: MagpieTheme.green)
                }
            }
        }
    }
}

// MARK: - 模型与优化（拆分为两个轻量分组，杜绝 20+ 子项巨型 TupleView）

private struct SettingsModelsSectionView: View {
    let viewModel: SettingsViewModel
    let onUpdateString: (String, String) -> Void
    let onUpdateBool: (String, Bool) -> Void
    let onOpenAgentTuning: () -> Void

    var body: some View {
        SettingsSectionContainer(String(localized: "模型与优化"), icon: "cpu.fill", tint: MagpieTheme.purple) {
            SettingsClaudeModelsSubgroup(
                viewModel: viewModel,
                onUpdateString: onUpdateString,
                onUpdateBool: onUpdateBool
            )
            SettingsRowDividerView()
            SettingsCodexGatewayModelsSubgroup(
                viewModel: viewModel,
                onUpdateString: onUpdateString,
                onUpdateBool: onUpdateBool,
                onOpenAgentTuning: onOpenAgentTuning
            )
        }
    }
}

private struct SettingsClaudeModelsSubgroup: View {
    @Environment(AppModel.self) private var app
    let viewModel: SettingsViewModel
    let onUpdateString: (String, String) -> Void
    let onUpdateBool: (String, Bool) -> Void

    private var settings: SettingsDTO? {
        viewModel.settings ?? app.state?.settings
    }

    private var cacheTTLValue: String {
        settings?.claudeCacheKnobs?.first { $0.knob == "cache_ttl" }?.value ?? ""
    }

    var body: some View {
        if let vision = settings?.visionAutoModel, !vision.isEmpty {
            SettingsInfoRowView(
                title: String(localized: "默认视觉模型"),
                value: vision,
                icon: "photo.on.rectangle.angled",
                tint: MagpieTheme.purple
            )
            SettingsRowDividerView()
        }

        SettingsToggleRowView(
            title: String(localized: "Claude 提示词缓存"),
            subtitle: String(localized: "保持缓存活跃以降低 Token 费用"),
            icon: "bolt.horizontal.circle.fill",
            tint: MagpieTheme.amber,
            isOn: SettingsBindings.bool(from: settings, key: "claudeCache", fallback: true, onSet: onUpdateBool)
        )
        SettingsRowDividerView()
        SettingsStringPickerRowView(
            title: String(localized: "Claude 缓存时长"),
            subtitle: String(localized: "提示词缓存 TTL（cache_ttl）"),
            icon: "clock.fill",
            tint: MagpieTheme.amber,
            selection: Binding(
                get: { cacheTTLValue },
                set: { value in
                    guard let client = app.client else { return }
                    Task {
                        await viewModel.setClaudeCache(
                            client: client,
                            knob: "cache_ttl",
                            value: value
                        )
                    }
                }
            ),
            options: [
                ("", String(localized: "默认（5 分钟）")),
                ("1h", String(localized: "1 小时"))
            ]
        )
        SettingsRowDividerView()
        SettingsToggleRowView(
            title: String(localized: "保留 Claude 署名"),
            subtitle: String(localized: "在提交与 PR 中保留自动署名"),
            icon: "signature",
            tint: MagpieTheme.textSecondary,
            isOn: Binding(
                get: { (settings?.claudeAttributionRaw ?? "on") != "off" },
                set: { onUpdateString("claudeAttribution", $0 ? "on" : "off") }
            )
        )
        SettingsRowDividerView()
        SettingsToggleRowView(
            title: String(localized: "Claude 禁用额外付费额度"),
            subtitle: String(localized: "订阅额度用尽后直接跳过，不触发 Anthropic Extra Usage 扣费"),
            icon: "creditcard.trianglebadge.exclamationmark",
            tint: MagpieTheme.amber,
            isOn: SettingsBindings.bool(from: settings, key: "claudeNoExtraUsage", fallback: false, onSet: onUpdateBool)
        )
        SettingsRowDividerView()
        SettingsToggleRowView(
            title: String(localized: "不支持地区暂停 Claude 请求"),
            subtitle: String(localized: "当检测到网络出口不在 Anthropic 支持地区时暂缓发往 Claude 订阅的请求"),
            icon: "globe.badge.chevron.backward",
            tint: MagpieTheme.red,
            isOn: SettingsBindings.bool(from: settings, key: "claudeRegionHold", fallback: false, onSet: onUpdateBool)
        )
    }
}

private struct SettingsCodexGatewayModelsSubgroup: View {
    @Environment(AppModel.self) private var app
    let viewModel: SettingsViewModel
    let onUpdateString: (String, String) -> Void
    let onUpdateBool: (String, Bool) -> Void
    let onOpenAgentTuning: () -> Void

    @State private var codexSuggestionsDraft = ""
    @State private var codexSuggestionsEdited = false

    private var settings: SettingsDTO? {
        viewModel.settings ?? app.state?.settings
    }

    private var loadedSettings: SettingsDTO? {
        viewModel.settings
    }

    var body: some View {
        SettingsStringPickerRowView(
            title: String(localized: "生图默认分辨率"),
            subtitle: String(localized: "Image MCP 未指定尺寸时的默认清晰度"),
            icon: "photo.fill",
            tint: MagpieTheme.purple,
            selection: SettingsBindings.string(from: settings, key: "imageResolution", fallback: "", onSet: onUpdateString),
            options: [
                ("", String(localized: "模型默认")),
                ("1K", "1K"),
                ("2K", "2K"),
                ("4K", "4K")
            ]
        )
        SettingsRowDividerView()
        SettingsToggleRowView(
            title: String(localized: "完整上下文窗口"),
            subtitle: String(localized: "告知 Agent 模型的完整窗口，而不是可用工作窗口"),
            icon: "rectangle.expand.vertical",
            tint: MagpieTheme.cyan,
            isOn: SettingsBindings.bool(from: settings, key: "fullContext", fallback: false, onSet: onUpdateBool)
        )
        SettingsRowDividerView()
        SettingsToggleRowView(
            title: String(localized: "Codex 多 Agent V1"),
            subtitle: String(localized: "Codex 的 OpenAI 模型声明 multi-agent V1"),
            icon: "person.3.fill",
            tint: MagpieTheme.purple,
            isOn: SettingsBindings.bool(from: settings, key: "codexAgentsV1", fallback: false, onSet: onUpdateBool)
        )
        SettingsRowDividerView()
        SettingsFieldRowView(
            title: String(localized: "Codex 提示词建议模型"),
            subtitle: String(localized: "后台 ambient_suggestions 使用的模型 ID，留空沿用 Codex 默认"),
            icon: "sparkles",
            tint: MagpieTheme.cyan,
            placeholder: "provider/model",
            text: Binding(
                get: { codexSuggestionsDraft },
                set: {
                    codexSuggestionsEdited = true
                    codexSuggestionsDraft = $0
                }
            ),
            isSecret: false
        ) {
            guard let client = app.client else { return }
            let trimmed = codexSuggestionsDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            Task {
                await viewModel.setCodexSuggestions(client: client, model: trimmed)
            }
        }
        .onAppear {
            if !codexSuggestionsEdited, let src = loadedSettings ?? settings {
                codexSuggestionsDraft = src.codexSuggestions ?? ""
            }
        }
        .onChange(of: loadedSettings?.codexSuggestions) { _, newValue in
            if !codexSuggestionsEdited {
                codexSuggestionsDraft = newValue ?? ""
            }
        }
        SettingsRowDividerView()
        SettingsToggleRowView(
            title: String(localized: "网关暴露裸模型 ID"),
            subtitle: String(localized: "允许客户端用不含 provider/ 前缀的模型名请求网关"),
            icon: "textformat.abc",
            tint: MagpieTheme.accent,
            isOn: Binding(
                get: { settings?.bareModelIDs ?? false },
                set: { on in
                    guard let client = app.client else { return }
                    let only = on ? (settings?.bareModelIDsOnly ?? false) : false
                    Task { await viewModel.setBareModelIDs(client: client, on: on, only: only) }
                }
            )
        )
        if settings?.bareModelIDs == true {
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "仅暴露裸模型 ID"),
                subtitle: String(localized: "隐藏带 provider/ 前缀的模型名，只保留裸名称"),
                icon: "textformat.abc.dottedunderline",
                tint: MagpieTheme.accent,
                isOn: Binding(
                    get: { settings?.bareModelIDsOnly ?? false },
                    set: { only in
                        guard let client = app.client else { return }
                        Task { await viewModel.setBareModelIDs(client: client, on: true, only: only) }
                    }
                )
            )
        }
        SettingsRowDividerView()
        SettingsNavRowView(
            title: String(localized: "Agent 与订阅调优"),
            subtitle: String(localized: "Claude 出口白名单、Codex 额度重置规则、各 Agent 压缩阈值"),
            icon: "tuningfork",
            tint: MagpieTheme.purple,
            action: onOpenAgentTuning
        ) {
            EmptyView()
        }
    }
}

// MARK: - 隐私与脱敏

private struct SettingsPrivacySectionView: View {
    @Environment(AppModel.self) private var app
    let viewModel: SettingsViewModel
    let onUpdateBool: (String, Bool) -> Void
    let onOpenPrivacyModel: () -> Void

    private var settings: SettingsDTO? {
        viewModel.settings ?? app.state?.settings
    }

    var body: some View {
        SettingsSectionContainer(String(localized: "隐私与脱敏"), icon: "shield.lefthalf.filled", tint: MagpieTheme.green) {
            SettingsToggleRowView(
                title: String(localized: "启用脱敏"),
                subtitle: String(localized: "请求离开设备前替换凭证与密钥"),
                icon: "key.slash.fill",
                tint: MagpieTheme.green,
                isOn: SettingsBindings.bool(from: settings, key: "redact", fallback: false, onSet: onUpdateBool)
            )
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "个人信息 (PII)"),
                subtitle: String(localized: "邮箱、电话、证件与银行卡号"),
                icon: "person.text.rectangle.fill",
                tint: MagpieTheme.cyan,
                isOn: SettingsBindings.bool(from: settings, key: "redactPersonal", fallback: false, onSet: onUpdateBool)
            )
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "保持密钥形状"),
                subtitle: String(localized: "使用同格式的假密钥替换"),
                icon: "signature",
                tint: MagpieTheme.amber,
                isOn: SettingsBindings.bool(from: settings, key: "redactShape", fallback: false, onSet: onUpdateBool)
            )
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "本地模型识别"),
                subtitle: String(localized: "识别规则找不到的姓名与地址"),
                icon: "brain.head.profile",
                tint: MagpieTheme.purple,
                isOn: SettingsBindings.bool(from: settings, key: "redactModel", fallback: false, onSet: onUpdateBool)
            )
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "自定义词忽略大小写"),
                subtitle: String(localized: "脱敏词表不区分大小写进行匹配"),
                icon: "textformat",
                tint: MagpieTheme.cyan,
                isOn: SettingsBindings.bool(from: settings, key: "redactWordsAnyCase", fallback: false, onSet: onUpdateBool)
            )
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "隐藏请求正文"),
                subtitle: String(localized: "关闭请求内容展示，网关内存中不保留请求正文文本"),
                icon: "eye.slash.fill",
                tint: MagpieTheme.amber,
                isOn: SettingsBindings.bool(from: settings, key: "hideRequestText", fallback: false, onSet: onUpdateBool)
            )
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "关闭全部 Agent 遥测"),
                subtitle: String(localized: "统一为所有已检测及后续新增的 Agent 写入关闭遥测配置"),
                icon: "antenna.radiowaves.left.and.right.slash",
                tint: MagpieTheme.green,
                isOn: Binding(
                    get: { settings?.agentTelemetryOff ?? false },
                    set: { off in
                        guard let client = app.client else { return }
                        Task {
                            await viewModel.setAgentTelemetryOff(client: client, off: off)
                            await app.refresh()
                        }
                    }
                )
            )
            if let modelDir = settings?.redactModelDir, !modelDir.isEmpty {
                SettingsRowDividerView()
                SettingsCopyRowView(
                    title: String(localized: "本地模型目录"),
                    value: modelDir,
                    icon: "folder.fill",
                    tint: MagpieTheme.amber
                )
            }
            SettingsRowDividerView()
            SettingsNavRowView(
                title: String(localized: "本地脱敏模型（PII）"),
                subtitle: String(localized: "选择或下载本地识别模型、调整置信度阈值"),
                icon: "cpu.fill",
                tint: MagpieTheme.purple,
                action: onOpenPrivacyModel
            ) {
                if settings?.redactModel == true {
                    MagpieStatusChip(text: String(localized: "已开启"), color: MagpieTheme.green)
                }
            }
        }
    }
}

// MARK: - 可观测性（OTLP）

private struct SettingsObservabilitySectionView: View {
    @Environment(AppModel.self) private var app
    let viewModel: SettingsViewModel

    @State private var otelEndpointDraft = ""
    @State private var otelEndpointEdited = false
    @State private var otelHeadersDraft = ""
    @State private var otelHeadersEdited = false

    private var settings: SettingsDTO? {
        viewModel.settings ?? app.state?.settings
    }

    private var loadedSettings: SettingsDTO? {
        viewModel.settings
    }

    private var otel: OtelSettingsDTO {
        settings?.otel ?? OtelSettingsDTO()
    }

    private var contentMode: String {
        !(otel.bodies ?? false)
            ? "metadata"
            : ((otel.bodiesWhole ?? false) ? "full" : "limited")
    }

    var body: some View {
        SettingsSectionContainer(String(localized: "可观测性"), icon: "waveform.path.ecg", tint: MagpieTheme.cyan) {
            SettingsToggleRowView(
                title: String(localized: "OTLP 导出"),
                subtitle: String(localized: "把网关请求元数据发送到你的采集器；账号凭证始终留在本机"),
                icon: "paperplane.fill",
                tint: MagpieTheme.cyan,
                isOn: Binding(
                    get: { otel.enabled ?? false },
                    set: { setOtel(enabled: $0) }
                )
            )
            SettingsRowDividerView()
            SettingsFieldRowView(
                title: String(localized: "OTLP 端点"),
                subtitle: String(localized: "采集器的基础地址，或 Langfuse 的 /api/public/otel 端点"),
                icon: "link",
                tint: MagpieTheme.cyan,
                placeholder: "http://localhost:4318",
                text: Binding(
                    get: { otelEndpointDraft },
                    set: {
                        otelEndpointEdited = true
                        otelEndpointDraft = $0
                    }
                ),
                isSecret: false
            ) {
                setOtel(endpoint: otelEndpointDraft.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            SettingsRowDividerView()
            SettingsFieldRowView(
                title: String(localized: "OTLP 请求头"),
                subtitle: String(localized: "逗号分隔的 name=value；值里的空格与逗号用百分号编码"),
                icon: "list.bullet.rectangle",
                tint: MagpieTheme.amber,
                placeholder: "Authorization=Bearer%20token",
                text: Binding(
                    get: { otelHeadersDraft },
                    set: {
                        otelHeadersEdited = true
                        otelHeadersDraft = $0
                    }
                ),
                isSecret: true
            ) {
                commitOtelHeaders()
            }
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "导出指标"),
                subtitle: String(localized: "同时发送时长与 Token 直方图；Langfuse 等仅接受 Trace 的服务请关闭"),
                icon: "chart.bar.xaxis",
                tint: MagpieTheme.green,
                isOn: Binding(
                    get: { otel.metrics ?? false },
                    set: { setOtel(metrics: $0) }
                )
            )
            SettingsRowDividerView()
            SettingsToggleRowView(
                title: String(localized: "追踪 Agent 会话"),
                subtitle: String(localized: "读取本机各 Agent 的会话事件，包括未经 magpie 的调用"),
                icon: "point.3.connected.trianglepath.dotted",
                tint: MagpieTheme.purple,
                isOn: Binding(
                    get: { otel.sessions ?? false },
                    set: { setOtel(sessions: $0) }
                )
            )
            SettingsRowDividerView()
            SettingsStringPickerRowView(
                title: String(localized: "Trace 内容"),
                subtitle: String(localized: "随链路导出请求与回复正文的粒度"),
                icon: "text.alignleft",
                tint: MagpieTheme.cyan,
                selection: Binding(
                    get: { contentMode },
                    set: { mode in
                        switch mode {
                        case "full": setOtel(bodies: true, bodiesWhole: true)
                        case "limited": setOtel(bodies: true, bodiesWhole: false)
                        default: setOtel(bodies: false, bodiesWhole: false)
                        }
                    }
                ),
                options: [
                    ("metadata", String(localized: "仅元数据")),
                    ("limited", String(localized: "最多 256 KB")),
                    ("full", String(localized: "完整内容"))
                ]
            )
        }
        .onAppear {
            syncOtelDrafts(from: (loadedSettings ?? settings)?.otel)
        }
        .onChange(of: loadedSettings?.otel) { _, newValue in
            syncOtelDrafts(from: newValue)
        }
    }

    private func syncOtelDrafts(from source: OtelSettingsDTO?) {
        guard let source else { return }
        if !otelEndpointEdited {
            otelEndpointDraft = source.endpoint ?? ""
        }
        if !otelHeadersEdited {
            otelHeadersDraft = (source.headers ?? [:])
                .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0.value)" }
                .sorted()
                .joined(separator: ",")
        }
    }

    private func setOtel(
        enabled: Bool? = nil,
        endpoint: String? = nil,
        headers: [String: String]? = nil,
        metrics: Bool? = nil,
        sessions: Bool? = nil,
        bodies: Bool? = nil,
        bodiesWhole: Bool? = nil
    ) {
        guard let client = app.client else { return }
        var next = settings?.otel ?? OtelSettingsDTO()
        if let enabled { next.enabled = enabled }
        if let endpoint { next.endpoint = endpoint }
        if let headers { next.headers = headers }
        if let metrics { next.metrics = metrics }
        if let sessions { next.sessions = sessions }
        if let bodies { next.bodies = bodies }
        if let bodiesWhole { next.bodiesWhole = bodiesWhole }
        Task { await viewModel.update(client: client, key: "otel", value: next) }
    }

    private func commitOtelHeaders() {
        let raw = otelHeadersDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            setOtel(headers: [:])
            return
        }
        var values: [String: String] = [:]
        for part in raw.split(separator: ",") where !part.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let index = part.firstIndex(of: "="), index != part.startIndex else {
                return
            }
            let name = part[..<index].trimmingCharacters(in: .whitespaces)
            let value = part[part.index(after: index)...].trimmingCharacters(in: .whitespaces)
            values[name] = value.removingPercentEncoding ?? value
        }
        setOtel(headers: values)
    }
}

// MARK: - 备份与 WebDAV 同步

private struct SettingsBackupSectionView: View {
    let backupError: String?
    let onOpenAutoBackup: () -> Void
    let onOpenBackup: () -> Void
    let onOpenImport: () -> Void

    var body: some View {
        SettingsSectionContainer(String(localized: "备份与恢复"), icon: "externaldrive.fill", tint: MagpieTheme.cyan) {
            SettingsNavRowView(
                title: String(localized: "定时自动备份与 iCloud Drive"),
                subtitle: String(localized: "配置自动备份频率、保留份数、iCloud 目录及一键快照恢复"),
                icon: "clock.arrow.circlepath",
                tint: MagpieTheme.green,
                verticalPadding: 13,
                action: onOpenAutoBackup
            ) {
                EmptyView()
            }
            SettingsRowDividerView()
            SettingsNavRowView(
                title: String(localized: "导出备份到服务器"),
                subtitle: String(localized: "打包提供方、方案快照、Agent 与知识库设置，写入服务器 Downloads 目录"),
                icon: "square.and.arrow.up.on.square.fill",
                tint: MagpieTheme.cyan,
                verticalPadding: 13,
                action: onOpenBackup
            ) {
                EmptyView()
            }
            SettingsRowDividerView()
            SettingsNavRowView(
                title: String(localized: "导入配置备份"),
                subtitle: String(localized: "通过 Base64 备份文件恢复提供方、知识库、记忆与登录态"),
                icon: "square.and.arrow.down.on.square.fill",
                tint: MagpieTheme.accent,
                verticalPadding: 13,
                action: onOpenImport
            ) {
                EmptyView()
            }

            if let backupError {
                SettingsRowDividerView()
                Text(backupError)
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
        }
    }
}

private struct SettingsUpstreamHubSectionView: View {
    let onOpenHelperModels: () -> Void
    let onOpenSearchAndCheckin: () -> Void
    let onOpenAdvancedGateway: () -> Void

    var body: some View {
        SettingsSectionContainer(String(localized: "多模态、搜索与进阶控制"), icon: "slider.horizontal.3", tint: MagpieTheme.accent) {
            SettingsNavRowView(
                title: String(localized: "多模态与辅助模型（STT / TTS / 翻译 / 起草）"),
                subtitle: String(localized: "配置语音转写、语音合成、视觉/生图、简洁输出、命名规则与上下文上限"),
                icon: "waveform.and.mic",
                tint: MagpieTheme.accent,
                verticalPadding: 13,
                action: onOpenHelperModels
            ) {
                EmptyView()
            }
            SettingsRowDividerView()
            SettingsNavRowView(
                title: String(localized: "联网搜索、网页抓取与每日签到"),
                subtitle: String(localized: "管理搜索 API、web_fetch 阅读器及 WorkBuddy / Trae / MiniMax / 中转站签到"),
                icon: "magnifyingglass.circle.fill",
                tint: MagpieTheme.cyan,
                verticalPadding: 13,
                action: onOpenSearchAndCheckin
            ) {
                EmptyView()
            }
            SettingsRowDividerView()
            SettingsNavRowView(
                title: String(localized: "Bark / 钉钉推送、Codex 预热与访问白名单"),
                subtitle: String(localized: "配置 Bark / 钉钉 / Server 酱、Codex 层级与预热、接入密码、IP/CORS 与镜像"),
                icon: "bell.badge.fill",
                tint: MagpieTheme.amber,
                verticalPadding: 13,
                action: onOpenAdvancedGateway
            ) {
                EmptyView()
            }
        }
    }
}

private struct SettingsDavsyncSectionView: View {
    let davsyncStatus: JSONValue?
    let davsyncResult: String?
    let onOpenDavsync: () -> Void

    var body: some View {
        SettingsSectionContainer(String(localized: "云端同步"), icon: "arrow.triangle.2.circlepath", tint: MagpieTheme.purple) {
            Button(action: onOpenDavsync) {
                HStack(spacing: 12) {
                    SettingsGlyphView(icon: "arrow.triangle.2.circlepath", tint: MagpieTheme.purple)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "WebDAV / S3 / Git / Azure 云端同步"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(MagpieTheme.textPrimary)
                        Text(String(localized: "支持变更预览、撤销同步、仅跟随云端与 Azure Blob 等多后端同步"))
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if let status = davsyncStatus {
                        let hasError = status.string("error")?.isEmpty == false
                        MagpieStatusChip(
                            text: hasError ? String(localized: "有错误") : String(localized: "已配置"),
                            color: hasError ? MagpieTheme.red : MagpieTheme.green
                        )
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(MagpieTheme.textMuted.opacity(0.7))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let davsyncResult {
                SettingsRowDividerView()
                Text(davsyncResult)
                    .font(.caption2)
                    .foregroundStyle(MagpieTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
        }
    }
}

// MARK: - 关于与服务端维护

private struct SettingsAboutSectionView: View {
    @Environment(AppModel.self) private var app
    @Bindable var viewModel: SettingsViewModel
    let onUpdateString: (String, String) -> Void
    let onOpenServerWhatsNew: () -> Void
    let onRequestRestart: () -> Void
    let onRequestDisconnect: () -> Void

    private var settings: SettingsDTO? {
        viewModel.settings ?? app.state?.settings
    }

    private var appVersionLabel: String {
        let short = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"
        if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String, !build.isEmpty {
            return "Magpie Remote \(short) (\(build))"
        }
        return "Magpie Remote \(short)"
    }

    var body: some View {
        SettingsSectionContainer(String(localized: "关于与服务端维护"), icon: "info.circle.fill", tint: MagpieTheme.textSecondary) {
            SettingsInfoRowView(
                title: String(localized: "客户端"),
                value: appVersionLabel,
                icon: "iphone",
                tint: MagpieTheme.accent
            )
            SettingsRowDividerView()
            SettingsNavRowView(
                title: String(localized: "更新亮点"),
                subtitle: String(localized: "查看当前版本的新功能与改进"),
                icon: "sparkles",
                tint: MagpieTheme.accent,
                action: {
                    MagpieHaptics.light()
                    WhatsNewStore.shared.presentManually()
                }
            ) {
                EmptyView()
            }
            SettingsRowDividerView()
            SettingsNavRowView(
                title: String(localized: "服务端公告与开源许可"),
                subtitle: String(localized: "查看服务端实时发行说明与第三方开源许可声明"),
                icon: "doc.plaintext.fill",
                tint: MagpieTheme.cyan,
                action: onOpenServerWhatsNew
            ) {
                EmptyView()
            }
            SettingsRowDividerView()
            SettingsInfoRowView(
                title: String(localized: "服务端"),
                value: settings?.version ?? viewModel.updateStatus?.current ?? "—",
                icon: "server.rack",
                tint: MagpieTheme.cyan
            )
            SettingsRowDividerView()
            SettingsStringPickerRowView(
                title: String(localized: "更新频道"),
                subtitle: String(localized: "控制服务端接收的版本推送节奏"),
                icon: "arrow.triangle.2.circlepath.circle.fill",
                tint: MagpieTheme.accent,
                selection: SettingsBindings.string(from: settings, key: "updateChannel", fallback: "", onSet: onUpdateString),
                options: [
                    ("", String(localized: "全部版本")),
                    ("daily", String(localized: "每日构建")),
                    ("stable", String(localized: "稳定版"))
                ]
            )
            SettingsRowDividerView()
            SettingsServerUpdateRowView(viewModel: viewModel)
            SettingsRowDividerView()
            SettingsCopyRowView(
                title: String(localized: "数据目录"),
                value: settings?.dir,
                icon: "folder.fill",
                tint: MagpieTheme.amber
            )
            SettingsRowDividerView()
            Button(action: onRequestRestart) {
                HStack(spacing: 12) {
                    SettingsGlyphView(icon: "arrow.clockwise.circle.fill", tint: MagpieTheme.amber)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "重启 magpie 服务端"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(MagpieTheme.textPrimary)
                        Text(String(localized: "重新拉起远端网关与 Web 服务"))
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.textMuted)
                    }
                    Spacer()
                    if viewModel.isRestarting {
                        ProgressView().controlSize(.small)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isRestarting)
            SettingsRowDividerView()
            Button(action: onRequestDisconnect) {
                HStack(spacing: 12) {
                    SettingsGlyphView(icon: "rectangle.portrait.and.arrow.right", tint: MagpieTheme.red)
                    Text(String(localized: "断开当前连接"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(MagpieTheme.red)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

private struct SettingsServerUpdateRowView: View {
    @Environment(AppModel.self) private var app
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        let status = viewModel.updateStatus
        HStack(spacing: 12) {
            SettingsGlyphView(
                icon: "arrow.down.circle.fill",
                tint: status?.hasUpdate == true ? MagpieTheme.green : MagpieTheme.textSecondary
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "服务端更新"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(MagpieTheme.textPrimary)
                if let status {
                    if status.state == "ready", let latest = status.latest {
                        Text(String(localized: "新版本 \(latest) 已就绪，重启即可生效"))
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.green)
                    } else if (status.state == "available" || status.state == "found"), let latest = status.latest {
                        Text(String(localized: "发现新版本 \(latest)"))
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.accent)
                    } else if status.state == "downloading" {
                        Text(String(localized: "正在下载更新…"))
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.accent)
                    } else if let err = status.error, !err.isEmpty {
                        Text(err)
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.red)
                            .lineLimit(2)
                    } else {
                        Text(String(localized: "已是最新"))
                            .font(.caption2)
                            .foregroundStyle(MagpieTheme.textMuted)
                    }
                } else {
                    Text(String(localized: "检查是否有可用的 magpie 新版本"))
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
            }
            Spacer(minLength: 8)
            if viewModel.isCheckingUpdate {
                ProgressView().controlSize(.small)
            } else if status?.state == "ready" || status?.state == "available" || status?.state == "found" {
                Button(status?.state == "ready" ? String(localized: "重启更新") : String(localized: "安装更新")) {
                    guard let client = app.client else { return }
                    Task { await viewModel.installUpdate(client: client) }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(MagpieTheme.green, in: Capsule())
                .buttonStyle(.plain)
            } else {
                Button(String(localized: "检查更新")) {
                    guard let client = app.client else { return }
                    Task { await viewModel.checkUpdate(client: client) }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(MagpieTheme.accent)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

// MARK: - 绑定构造辅助

private enum SettingsBindings {
    static func string(
        from settings: SettingsDTO?,
        key: String,
        fallback: String,
        onSet: @escaping (String, String) -> Void
    ) -> Binding<String> {
        Binding(
            get: {
                let value = settings?.value(for: key) ?? ""
                return value.isEmpty ? fallback : value
            },
            set: { onSet(key, $0) }
        )
    }

    static func int(
        from settings: SettingsDTO?,
        key: String,
        fallback: Int,
        onSet: @escaping (String, Int) -> Void
    ) -> Binding<Int> {
        Binding(
            get: { settings?.intValue(for: key) ?? fallback },
            set: { onSet(key, $0) }
        )
    }

    static func bool(
        from settings: SettingsDTO?,
        key: String,
        fallback: Bool,
        onSet: @escaping (String, Bool) -> Void
    ) -> Binding<Bool> {
        Binding(
            get: { settings?.boolValue(for: key) ?? fallback },
            set: { onSet(key, $0) }
        )
    }
}

// MARK: - 轻量可复用行与分组容器结构体

private struct SettingsSectionContainer<Content: View>: View {
    let title: String
    let icon: String
    let tint: Color
    let content: Content

    init(
        _ title: String,
        icon: String,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title.uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(MagpieTheme.textMuted)
                Spacer()
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content
            }
            .magpieCard(padding: 0, cornerRadius: 18)
        }
    }
}

private struct SettingsGlyphView: View {
    let icon: String
    let tint: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.opacity(0.13))
                .frame(width: 30, height: 30)
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(tint)
                .environment(\.locale, Locale(identifier: "en_US"))
        }
    }
}

private struct SettingsRowDividerView: View {
    var body: some View {
        Divider()
            .background(MagpieTheme.borderSubtle)
            .padding(.leading, 58)
    }
}

private struct SettingsToggleRowView: View {
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let isOn: Binding<Bool>

    var body: some View {
        HStack(spacing: 12) {
            Button { isOn.wrappedValue.toggle() } label: {
                HStack(spacing: 12) {
                    SettingsGlyphView(icon: icon, tint: tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.subheadline.weight(.medium)).foregroundStyle(MagpieTheme.textPrimary)
                        Text(subtitle).font(.caption2).foregroundStyle(MagpieTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHidden(true)
            Toggle(title, isOn: isOn).labelsHidden().accessibilityHint(subtitle).tint(MagpieTheme.green)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

private struct SettingsFieldRowView: View {
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let placeholder: String
    let text: Binding<String>
    let isSecret: Bool
    let onCommit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                SettingsGlyphView(icon: icon, tint: tint)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)
            }

            Group {
                if isSecret {
                    SecureField(placeholder, text: text)
                } else {
                    TextField(placeholder, text: text)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.system(size: 12, design: .monospaced))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(MagpieTheme.pill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .submitLabel(.done)
            .onSubmit(onCommit)
            Button(String(localized: "保存"), action: onCommit)
                .buttonStyle(.bordered)
                .accessibilityLabel(String(localized: "保存\(title)"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

struct SettingsStringPickerRowView: View {
    let title: String
    let subtitle: String?
    let icon: String
    let tint: Color
    let selection: Binding<String>
    let options: [(String, String)]

    /// 保证当前选中项始终存在于候选 Tag 列表中且无重复 Tag，避免服务端非常规字段值触发 Picker 失配。
    static func resolvedOptions(_ options: [(String, String)], current: String) -> [(String, String)] {
        var seen: Set<String> = []
        var result: [(String, String)] = []
        for item in options where seen.insert(item.0).inserted {
            result.append(item)
        }
        if seen.insert(current).inserted {
            result.append((current, current.isEmpty ? "—" : current))
        }
        return result
    }

    var body: some View {
        let effectiveOptions = Self.resolvedOptions(options, current: selection.wrappedValue)
        let currentLabel = effectiveOptions.first(where: { $0.0 == selection.wrappedValue })?.1 ?? selection.wrappedValue
        Menu {
            Picker(title, selection: selection) {
                ForEach(effectiveOptions, id: \.0) { item in Text(item.1).tag(item.0) }
            }
        } label: {
            SettingsPickerLabel(title: title, subtitle: subtitle, icon: icon, tint: tint, currentLabel: currentLabel)
        }
    }
}

struct SettingsIntPickerRowView: View {
    let title: String
    let subtitle: String?
    let icon: String
    let tint: Color
    let selection: Binding<Int>
    let options: [(Int, String)]

    /// 保证当前整数选中项始终具有唯一匹配 Tag，兼容服务端自定义字号或切分时间。
    static func resolvedOptions(_ options: [(Int, String)], current: Int) -> [(Int, String)] {
        var seen: Set<Int> = []
        var result: [(Int, String)] = []
        for item in options where seen.insert(item.0).inserted {
            result.append(item)
        }
        if seen.insert(current).inserted {
            result.append((current, "\(current)"))
        }
        return result
    }

    var body: some View {
        let effectiveOptions = Self.resolvedOptions(options, current: selection.wrappedValue)
        let currentLabel = effectiveOptions.first(where: { $0.0 == selection.wrappedValue })?.1 ?? "\(selection.wrappedValue)"
        Menu {
            Picker(title, selection: selection) {
                ForEach(effectiveOptions, id: \.0) { item in Text(item.1).tag(item.0) }
            }
        } label: {
            SettingsPickerLabel(title: title, subtitle: subtitle, icon: icon, tint: tint, currentLabel: currentLabel)
        }
    }
}

private struct SettingsPickerLabel: View {
    let title: String
    let subtitle: String?
    let icon: String
    let tint: Color
    let currentLabel: String

    var body: some View {
        HStack(spacing: 12) {
            SettingsGlyphView(icon: icon, tint: tint)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(MagpieTheme.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Text(currentLabel).font(.subheadline.weight(.medium)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(MagpieTheme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(MagpieTheme.pill, in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .multilineTextAlignment(.leading)
    }
}

private struct SettingsInfoRowView: View {
    let title: String
    let value: String
    let icon: String
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            SettingsGlyphView(icon: icon, tint: tint)
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(MagpieTheme.textPrimary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(MagpieTheme.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

private struct SettingsCopyRowView: View {
    @State private var copied = false
    let title: String
    let value: String?
    let icon: String
    let tint: Color

    private var nonEmptyValue: String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    var body: some View {
        Button {
            guard let nonEmptyValue else { return }
            UIPasteboard.general.string = nonEmptyValue
            copied = true
            MagpieHaptics.success()
        } label: {
            HStack(spacing: 12) {
                SettingsGlyphView(icon: icon, tint: tint)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(MagpieTheme.textPrimary)
                Spacer(minLength: 8)
                Text(nonEmptyValue ?? "—")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(MagpieTheme.textMuted)
                    .lineLimit(1)
                if nonEmptyValue != nil {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(MagpieTheme.textMuted.opacity(0.7))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(nonEmptyValue == nil)
        .accessibilityValue(copied ? String(localized: "已复制") : nonEmptyValue ?? "—")
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = false }
        }
    }
}

private struct SettingsNavRowView<Trailing: View>: View {
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    var verticalPadding: CGFloat = 12
    let action: () -> Void
    let trailing: Trailing

    init(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        verticalPadding: CGFloat = 12,
        action: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.tint = tint
        self.verticalPadding = verticalPadding
        self.action = action
        self.trailing = trailing()
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SettingsGlyphView(icon: icon, tint: tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(MagpieTheme.textPrimary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(MagpieTheme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                trailing
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MagpieTheme.textMuted.opacity(0.7))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, verticalPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - WebDAV 同步面板

private struct DavsyncSheet: View {
    let status: JSONValue?
    let onSave: (String, String, String) async -> Bool
    let onSync: () async -> Bool
    let onOff: () async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var working = false
    @State private var errorMessage: String?
    @State private var primed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "WebDAV 服务器 URL"), text: $url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField(String(localized: "用户名"), text: $user)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(String(localized: "密码"), text: $pass)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text(String(localized: "配置"))
                } footer: {
                    Text(String(localized: "保存后会立即同步一次；错误的地址或密码会立刻提示。"))
                }

                if let status {
                    Section(String(localized: "当前状态")) {
                        let rawLast = status.string("last") ?? status.string("error")
                        let displayLast = (rawLast?.isEmpty == false ? rawLast : nil) ?? "—"
                        LabeledContent(String(localized: "最近同步"), value: displayLast)
                        if let when = status.string("at"), !when.isEmpty {
                            LabeledContent(String(localized: "时间"), value: when)
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .navigationTitle(String(localized: "WebDAV 同步"))
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(MagpieAuroraBackground())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Menu {
                        Button(String(localized: "保存并同步")) {
                            save()
                        }
                        Button(String(localized: "立即同步")) {
                            sync()
                        }
                        Button(role: .destructive) {
                            off()
                        } label: {
                            Label(String(localized: "关闭同步"), systemImage: "xmark.circle")
                        }
                    } label: {
                        if working {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "同步")).fontWeight(.semibold)
                        }
                    }
                    .disabled(working)
                }
            }
            .onAppear {
                guard !primed else { return }
                primed = true
                url = status?.string("url") ?? ""
                user = status?.string("user") ?? ""
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        working = true
        errorMessage = nil
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty else {
            working = false
            errorMessage = String(localized: "需要填写服务器地址。")
            return
        }
        Task {
            let ok = await onSave(u, user.trimmingCharacters(in: .whitespacesAndNewlines), pass)
            working = false
            if ok { dismiss() } else { errorMessage = String(localized: "同步失败，请检查地址与凭据。") }
        }
    }

    private func sync() {
        working = true
        errorMessage = nil
        Task {
            let ok = await onSync()
            working = false
            if !ok { errorMessage = String(localized: "同步失败，请检查配置。") }
        }
    }

    private func off() {
        working = true
        errorMessage = nil
        Task {
            let ok = await onOff()
            working = false
            if ok { dismiss() } else { errorMessage = String(localized: "关闭失败。") }
        }
    }
}

// MARK: - 备份导出面板

struct BackupExportSheet: View {
    let onExport: (String, Bool, Bool, Bool) async -> BackupExportResultDTO?

    @Environment(\.dismiss) private var dismiss
    @State private var passphrase = ""
    @State private var includeKeys = true
    @State private var includeSignIns = false
    @State private var includeUsage = true
    @State private var working = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(String(localized: "口令（可选，用于加密）"), text: $passphrase)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text(String(localized: "设置口令后，恢复备份时需要同一个口令。"))
                }

                Section {
                    Toggle(String(localized: "包含提供方密钥"), isOn: $includeKeys)
                    Toggle(String(localized: "包含订阅登录状态"), isOn: $includeSignIns)
                    Toggle(String(localized: "包含用量历史"), isOn: $includeUsage)
                } footer: {
                    Text(String(localized: "备份写入服务器 Downloads 文件夹；完成后显示保存路径。"))
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.red)
                    }
                }
            }
            .navigationTitle(String(localized: "导出备份"))
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(MagpieAuroraBackground())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                        .disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        export()
                    } label: {
                        if working {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "导出")).fontWeight(.semibold)
                        }
                    }
                    .disabled(working)
                }
            }
        }
        .interactiveDismissDisabled(working)
        .presentationDetents([.height(430), .medium, .large])
    }

    private func export() {
        working = true
        errorMessage = nil
        Task {
            let result = await onExport(passphrase, includeKeys, includeSignIns, includeUsage)
            working = false
            if result != nil {
                dismiss()
            } else {
                errorMessage = String(localized: "导出失败，请稍后重试。")
            }
        }
    }
}

// MARK: - 推送告警通道面板（Telegram / Discord）

struct SettingsAlertChannelsSheet: View {
    @Bindable var viewModel: SettingsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var telegramToken = ""
    @State private var telegramChat = ""
    @State private var telegramAPI = ""
    @State private var discordWebhook = ""
    @State private var pushoverToken = ""
    @State private var pushoverUser = ""
    @State private var clearTelegramToken = false
    @State private var clearDiscordWebhook = false
    @State private var clearPushover = false
    @State private var primed = false
    @State private var statusMessage: String?

    private var current: SettingsDTO? { viewModel.settings ?? app.state?.settings }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if current?.telegramSet == true && !clearTelegramToken {
                        HStack {
                            Text(String(localized: "Bot Token 已配置"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.green)
                            Spacer()
                            Button(String(localized: "清除"), role: .destructive) {
                                clearTelegramToken = true
                                telegramToken = ""
                            }
                            .font(.caption)
                        }
                    }
                    SecureField(
                        current?.telegramSet == true && !clearTelegramToken
                            ? String(localized: "新 Bot Token（留空保持不变）")
                            : String(localized: "Telegram Bot Token"),
                        text: $telegramToken
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: telegramToken) { _, newValue in
                        if !newValue.isEmpty { clearTelegramToken = false }
                    }

                    TextField(String(localized: "Telegram Chat ID"), text: $telegramChat)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    TextField(String(localized: "Telegram API 服务器（可选，默认 api.telegram.org）"), text: $telegramAPI)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    Button(String(localized: "发送测试消息到 Telegram")) {
                        sendTest("telegram")
                    }
                    .disabled(viewModel.isSaving || !(current?.telegramSet == true))
                } header: {
                    Text("Telegram")
                }

                Section {
                    if current?.discordSet == true && !clearDiscordWebhook {
                        HStack {
                            Text(String(localized: "Webhook 已配置"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.green)
                            Spacer()
                            Button(String(localized: "清除"), role: .destructive) {
                                clearDiscordWebhook = true
                                discordWebhook = ""
                            }
                            .font(.caption)
                        }
                    }
                    SecureField(
                        current?.discordSet == true && !clearDiscordWebhook
                            ? String(localized: "新 Webhook URL（留空保持不变）")
                            : String(localized: "Discord Webhook URL"),
                        text: $discordWebhook
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: discordWebhook) { _, newValue in
                        if !newValue.isEmpty { clearDiscordWebhook = false }
                    }

                    Button(String(localized: "发送测试消息到 Discord")) {
                        sendTest("discord")
                    }
                    .disabled(viewModel.isSaving || !(current?.discordSet == true))
                } header: {
                    Text("Discord")
                }

                Section {
                    if current?.pushoverSet == true && !clearPushover {
                        HStack {
                            Text(String(localized: "Pushover 已配置"))
                                .font(.caption)
                                .foregroundStyle(MagpieTheme.green)
                            Spacer()
                            Button(String(localized: "清除"), role: .destructive) {
                                clearPushover = true
                                pushoverToken = ""
                                pushoverUser = ""
                            }
                            .font(.caption)
                        }
                    }
                    SecureField(
                        current?.pushoverSet == true && !clearPushover
                            ? String(localized: "新 API Token（留空保持不变）")
                            : String(localized: "Pushover API Token"),
                        text: $pushoverToken
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: pushoverToken) { _, newValue in
                        if !newValue.isEmpty { clearPushover = false }
                    }

                    SecureField(
                        current?.pushoverSet == true && !clearPushover
                            ? String(localized: "新 User Key（留空保持不变）")
                            : String(localized: "Pushover User Key"),
                        text: $pushoverUser
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: pushoverUser) { _, newValue in
                        if !newValue.isEmpty { clearPushover = false }
                    }

                    Button(String(localized: "发送测试消息到 Pushover")) {
                        sendTest("pushover")
                    }
                    .disabled(viewModel.isSaving || !(current?.pushoverSet == true))
                } header: {
                    Text("Pushover")
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(MagpieTheme.green)
                    }
                }
            }
            .navigationTitle(String(localized: "推送告警通道"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "关闭")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "保存")) {
                        save()
                    }
                    .disabled(viewModel.isSaving)
                }
            }
            .onAppear {
                guard !primed else { return }
                primed = true
                telegramChat = current?.telegramChat ?? ""
                telegramAPI = current?.telegramAPI ?? ""
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let client = app.client else { return }
        let tgTok: String? = clearTelegramToken ? "" : (telegramToken.isEmpty ? nil : telegramToken.trimmingCharacters(in: .whitespacesAndNewlines))
        let dcHook: String? = clearDiscordWebhook ? "" : (discordWebhook.isEmpty ? nil : discordWebhook.trimmingCharacters(in: .whitespacesAndNewlines))
        let chat = telegramChat.trimmingCharacters(in: .whitespacesAndNewlines)
        let tgAPI = telegramAPI.trimmingCharacters(in: .whitespacesAndNewlines)
        let poTok: String? = clearPushover ? "" : (pushoverToken.isEmpty ? nil : pushoverToken.trimmingCharacters(in: .whitespacesAndNewlines))
        let poUser: String? = clearPushover ? "" : (pushoverUser.isEmpty ? nil : pushoverUser.trimmingCharacters(in: .whitespacesAndNewlines))
        Task {
            if await viewModel.saveAlertChannels(
                client: client,
                telegramToken: tgTok,
                telegramChat: chat,
                telegramAPI: tgAPI,
                discordWebhook: dcHook,
                pushoverToken: poTok,
                pushoverUser: poUser
            ) {
                telegramToken = ""
                discordWebhook = ""
                pushoverToken = ""
                pushoverUser = ""
                clearTelegramToken = false
                clearDiscordWebhook = false
                clearPushover = false
                statusMessage = String(localized: "已保存告警通道配置")
            }
        }
    }

    private func sendTest(_ target: String) {
        guard let client = app.client else { return }
        Task {
            if await viewModel.testAlertChannel(client: client, to: target) {
                statusMessage = String(localized: "已向 \(target) 发送测试通知")
            }
        }
    }
}

// MARK: - Agent 与订阅高级调优面板

struct SettingsAgentTuningSheet: View {
    @Bindable var viewModel: SettingsViewModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var waysOutText = ""
    @State private var resetDaysLeast = 0
    @State private var resetDaysMost = 0
    @State private var resetWaitHours = 0
    @State private var compactPcts: [String: Int] = [:]
    @State private var primed = false

    private let compactAgents = ["codex", "claude", "grok", "qwen"]
    private var current: SettingsDTO? { viewModel.settings ?? app.state?.settings }

    static func clamped(_ value: Int?, in range: ClosedRange<Int>, fallback: Int = 0) -> Int {
        min(max(value ?? fallback, range.lowerBound), range.upperBound)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("US, 198.51.100.0/24", text: $waysOutText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(String(localized: "保存出口白名单")) {
                        guard let client = app.client else { return }
                        let items = waysOutText
                            .split(whereSeparator: { $0 == "," || $0 == "\n" })
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        Task { await viewModel.update(client: client, key: "claudeWaysOut", value: items) }
                    }
                    .disabled(viewModel.isSaving)
                } header: {
                    Text(String(localized: "Claude 允许的出口（国家码 / IP / CIDR）"))
                } footer: {
                    Text(String(localized: "逗号或换行分隔，例如 US。用于判断自定义代理/IP 是否视为合规出口。"))
                }

                Section {
                    Stepper(value: $resetDaysLeast, in: 0...365) {
                        Text(String(localized: "最少剩余天数：\(resetDaysLeast)（0 不限）"))
                    }
                    Stepper(value: $resetDaysMost, in: 0...365) {
                        Text(String(localized: "最多剩余天数：\(resetDaysMost)（0 不限）"))
                    }
                    Stepper(value: $resetWaitHours, in: 0...168) {
                        Text(String(localized: "周额度刷新前等待（小时）：\(resetWaitHours)"))
                    }
                    Button(String(localized: "保存 Codex 重置规则")) {
                        guard let client = app.client else { return }
                        Task {
                            await viewModel.setCodexResetDays(client: client, least: resetDaysLeast, most: resetDaysMost)
                            await viewModel.setCodexResetWait(client: client, hours: resetWaitHours)
                        }
                    }
                    .disabled(viewModel.isSaving)
                } header: {
                    Text(String(localized: "Codex 自动重置边界"))
                }

                Section {
                    ForEach(compactAgents, id: \.self) { agent in
                        let pct = Self.clamped(compactPcts[agent], in: 0...100)
                        Stepper(
                            value: Binding(
                                get: { Self.clamped(compactPcts[agent], in: 0...100) },
                                set: { newVal in
                                    let safeVal = Self.clamped(newVal, in: 0...100)
                                    compactPcts[agent] = safeVal
                                    guard let client = app.client else { return }
                                    Task { await viewModel.setAgentCompactPct(client: client, agent: agent, pct: safeVal) }
                                }
                            ),
                            in: 0...100,
                            step: 5
                        ) {
                            Text("\(agent): \(pct == 0 ? String(localized: "默认") : "\(pct)%")")
                        }
                    }
                } header: {
                    Text(String(localized: "各 Agent 压缩触发比例"))
                } footer: {
                    Text(String(localized: "设为 0 表示跟随 Agent 默认阈值，调整后立即写入服务端。"))
                }
            }
            .navigationTitle(String(localized: "Agent 与订阅调优"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .onAppear {
                guard !primed, let current else { return }
                primed = true
                waysOutText = (current.claudeWaysOut ?? []).joined(separator: ", ")
                resetDaysLeast = Self.clamped(current.codexResetDaysLeast, in: 0...365)
                resetDaysMost = Self.clamped(current.codexResetDaysMost, in: 0...365)
                resetWaitHours = Self.clamped(current.codexResetWait, in: 0...168)
                var safePcts: [String: Int] = [:]
                for (key, value) in current.agentCompactPcts ?? [:] {
                    safePcts[key] = Self.clamped(value, in: 0...100)
                }
                compactPcts = safePcts
            }
        }
        .presentationDetents([.medium, .large])
    }
}
