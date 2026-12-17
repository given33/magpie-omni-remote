import Foundation
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import MagpieOmni

@MainActor
final class SettingsCrashTests: XCTestCase {
    func testDeviceAppearanceColorAndScheme() throws {
        XCTAssertNil(DeviceAppearance.scheme("system"))
        XCTAssertNil(DeviceAppearance.scheme("invalid"))
        XCTAssertEqual(DeviceAppearance.scheme("light"), .light)
        XCTAssertEqual(DeviceAppearance.scheme("dark"), .dark)
        XCTAssertNil(DeviceAppearance.rgb("#fff"))
        XCTAssertNil(DeviceAppearance.rgb("-12345"))
        XCTAssertEqual(DeviceAppearance.hex(DeviceAppearance.swatch("15DDAA", adjusted: false)), "15DDAA")
        for value in ["FFFFFF", "000000", "FFFF00", "1677E8", "009688", "29934F", "E87A18", "D7357A"] {
            let swatch = UIColor(DeviceAppearance.swatch(value))
            for style in [UIUserInterfaceStyle.light, .dark] {
                let resolved = swatch.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
                var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
                XCTAssertTrue(resolved.getRed(&red, green: &green, blue: &blue, alpha: nil))
                let channels = [red, green, blue].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
                let luminance = channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
                let ratio = style == .light ? 0.93 / (luminance + 0.05) : (luminance + 0.05) / 0.075
                XCTAssertGreaterThanOrEqual(ratio, 4.5, value)
            }
        }
    }

    func testSettingsRejectIgnoredWritesAndSurfaceFailedReads() async throws {
        let client = MagpieAPIClient(baseURL: try XCTUnwrap(URL(string: "https://settings.invalid/")), key: "") { configuration, delegate in
            configuration.protocolClasses = [RNBridgeURLProtocol.self]
            return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        }
        RNBridgeURLProtocol.install { request in
            if request.request.url?.path == "/api/settings" {
                request.reply(#"{"quotaLeft":true,"dayStart":6,"currency":"usd"}"#)
            } else {
                request.reply("{}", status: 403)
            }
        }
        let model = SettingsViewModel()
        await model.load(client: client)
        XCTAssertEqual(model.settings?.quotaLeft, true)
        await model.update(client: client, key: "quotaLeft", value: false)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.settings?.quotaLeft, true)
        await model.update(client: client, key: "dayStart", value: 8)
        XCTAssertNotNil(model.errorMessage)
        await model.update(client: client, key: "currency", value: "eur")
        XCTAssertNotNil(model.errorMessage)
        await model.update(client: client, key: "name", value: "Test device")
        XCTAssertNotNil(model.errorMessage)
        await model.update(client: client, key: "claudeAttribution", value: "off")
        XCTAssertNotNil(model.errorMessage)
        await model.update(client: client, key: "timeZone", value: "Asia/Tokyo")
        XCTAssertNotNil(model.errorMessage)
        await model.update(client: client, key: "dayStart", value: 6)
        XCTAssertNil(model.errorMessage)
        let backup = await model.loadAutoBackup(client: client)
        XCTAssertNil(backup)
        XCTAssertEqual(model.errorMessage, APIError.forbidden.errorDescription)
        model.errorMessage = nil
        let sync = await model.loadDavSyncStatus(client: client)
        XCTAssertNil(sync)
        XCTAssertEqual(model.errorMessage, APIError.forbidden.errorDescription)
        RNBridgeURLProtocol.install { request in
            switch request.request.url?.path {
            case "/api/config/repair", "/api/backup/import": request.reply("{}")
            case "/api/settings": request.reply(#"{"quotaLeft":false,"dayStart":9}"#)
            default: request.reply("{}", status: 403)
            }
        }
        let repaired = await model.repairConfig(client: client)
        XCTAssertTrue(repaired)
        XCTAssertEqual(model.settings?.quotaLeft, false)
        model.settings = nil
        let restored = await model.importBackup(client: client, base64Data: "e30=", passphrase: "",
            agents: false, library: false, skills: false, mcp: false, memory: false, usage: true,
            signIns: false, agentFiles: false)
        XCTAssertTrue(restored)
        XCTAssertEqual(model.settings?.dayStart, 9)
        XCTAssertFalse(model.isSaving)
        XCTAssertFalse(model.isLoading)
    }

    private func makeSampleState() throws -> StateDTO {
        let json = """
        {
          "agents": [
            {
              "id": "claude",
              "name": "Claude Code",
              "icon": "claudecode-color",
              "wired": true,
              "fields": []
            }
          ],
          "served": 12,
          "settings": {
            "name": "Local Mac",
            "theme": "system",
            "lang": "zh-CN",
            "currency": "usd",
            "textSize": 100,
            "dayStart": 8,
            "contrast": "high",
            "version": "0.1.5079",
            "gateway": "http://127.0.0.1:3425",
            "dir": "~/.config/magpie",
            "claudeCache": [
              {"knob": "cache_ttl"},
              {"knob": "subagent_cache_ttl"}
            ],
            "claudeAttribution": "off",
            "visionAuto": "codex/gpt-6-luna",
            "otel": {}
          }
        }
        """.data(using: .utf8)!
        return try JSONDecoder().decode(StateDTO.self, from: json)
    }

    func testSettingsPageContentFootprintStaysWellWithinMainThreadStackBudget() throws {
        // 修复前：SettingsView 将 9 大分区与全部行内联进单一泛型 TupleView + 16 层修饰符链，
        // 单层视图值类型体积达 ~38.8 KB，进入 NavigationStack 初始化时单栈帧分配约 677 KB 导致真机 1 MB 主线程栈溢出。
        // 修复后：各分区与行均为独立轻量子视图结构体，主体视图与 Body 值体积必须保持在数 KB 以内。
        let rootSize = MemoryLayout<SettingsView>.size
        let rootBodySize = MemoryLayout<SettingsView.Body>.size
        let contentBodySize = MemoryLayout<SettingsPageContent.Body>.size
        XCTAssertLessThan(rootSize, 512, "SettingsView 根结构体体积异常膨胀: \(rootSize) B")
        XCTAssertLessThan(rootBodySize, 1024, "SettingsView.Body 泛型值体积过大: \(rootBodySize) B")
        XCTAssertLessThan(contentBodySize, 4096, "SettingsPageContent.Body 泛型值体积过大 (\(contentBodySize) B)，存在真机主线程栈溢出风险")

        let app = AppModel()
        app.apply(try makeSampleState())

        var outerMarker = 0
        let outerSP = withUnsafePointer(to: &outerMarker) { Int(bitPattern: $0) }
        var innerSP: Int?

        let host = UIHostingController(
            rootView: SettingsView()
                .environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync())
                .background(
                    StackPointerProbe { sp in
                        if innerSP == nil { innerSP = sp }
                    }
                )
        )
        host.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        // 同时覆盖嵌入导航栈模式（MoreView 推入路径）
        let embeddedHost = UIHostingController(
            rootView: NavigationStack {
                SettingsView()
                    .environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync())
                    .environment(\.magpieEmbeddedNavigation, true)
            }
        )
        embeddedHost.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        embeddedHost.view.setNeedsLayout()
        embeddedHost.view.layoutIfNeeded()

        if let innerSP {
            let delta = abs(outerSP - innerSP)
            XCTAssertLessThan(delta, 256 * 1024, "SettingsView 渲染栈深过大: \(delta) B")
        }

        // 同时验证全部设置子面板（代理、告警通道、Agent 调优）独立挂载布局不崩溃
        let vm = SettingsViewModel()
        vm.settings = app.state?.settings
        for sheetView in [
            AnyView(ProxiesSheet(viewModel: vm).environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync())),
            AnyView(SettingsAlertChannelsSheet(viewModel: vm).environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync())),
            AnyView(SettingsAgentTuningSheet(viewModel: vm).environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync())),
            AnyView(BackupExportSheet { _, _, _, _ in nil })
        ] {
            let sheetHost = UIHostingController(rootView: sheetView)
            sheetHost.view.frame = CGRect(x: 0, y: 0, width: 402, height: 700)
            sheetHost.view.setNeedsLayout()
            sheetHost.view.layoutIfNeeded()
        }
    }

    func testSettingsEntryFromCompactShellAndPinnedTabDoesNotCrash() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Connection.self, configurations: config)
        let app = AppModel()
        app.apply(try makeSampleState())

        let suite = "app.magpie.tests.settings-tabs.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TabStore(defaults: defaults)
        let overflow = try XCTUnwrap(store.unpinnedTabs.first { $0 == .settings })
        let morePage = try XCTUnwrap(MorePage(rawValue: overflow.rawValue))
        let embedded = NavigationStack {
            morePage.destination.environment(\.magpieEmbeddedNavigation, true)
        }
        store.unpinTab(.routing)
        store.pinTab(.settings)
        let pinned = try XCTUnwrap(store.pinnedTabs.first { $0 == .settings })
        XCTAssertFalse(store.unpinnedTabs.contains(.settings))

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        for route in [AnyView(embedded), AnyView(pinned.destination)] {
            let host = UIHostingController(rootView: route.environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()).modelContainer(container))
            window.rootViewController = host
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            XCTAssertTrue(host.view.window === window)
        }

        // The upstream UIKit reference shell only exists on iOS 26 and later.
        guard #available(iOS 26.0, *) else { return }
        let controller = MagpieCompactShellController(app: app, modelContainer: container)
        controller.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)

        // 1. 默认底栏下从「更多」溢出菜单切换到 Settings
        controller.update(
            selection: .agents,
            pinnedTabs: TabStore.defaultPinned,
            unpinnedTabs: TabStore.shared.unpinnedTabs,
            openMoreOnAppear: false
        )
        controller.view.layoutIfNeeded()

        controller.update(
            selection: .settings,
            pinnedTabs: TabStore.defaultPinned,
            unpinnedTabs: TabStore.shared.unpinnedTabs,
            openMoreOnAppear: false
        )
        controller.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(controller.barController.systemBar.selectedTab?.identifier, "magpie.tab.more")

        // 2. 将 Settings 固定到底部 TabBar 后直接切换
        let pinnedWithSettings: [AppPage] = [.agents, .sessions, .providers, .settings]
        let unpinnedWithoutSettings = AppPage.allCases.filter { $0 != .more && !pinnedWithSettings.contains($0) }
        controller.update(
            selection: .settings,
            pinnedTabs: pinnedWithSettings,
            unpinnedTabs: unpinnedWithoutSettings,
            openMoreOnAppear: false
        )
        controller.view.layoutIfNeeded()
        XCTAssertEqual(controller.barController.systemBar.selectedTab?.identifier, "magpie.tab.settings")
    }

    func testSettingsControlsDefensiveClampingPickerOptionsAndMagpie5079Payload() throws {
        // 模拟 magpie 0.1.5079 `/api/settings` 真实返回结构（含 builtins、claudeCache 数组、空 otel、null proxies 等）
        let liveShapedJSON = """
        {
          "theme": "auto",
          "lang": "zh-CN",
          "tray": "panel",
          "currency": "usd",
          "dockSettled": true,
          "otel": {},
          "sessionReads": {"asked": true, "all": true, "agents": {"claude": true}},
          "codexAutoReset": ["user@example.invalid"],
          "codexAutoResetOnly": {"user@example.invalid": "expiring"},
          "codexNoCredits": ["user@example.invalid"],
          "updateEvery": 360,
          "trayUsageEvery": 3,
          "textSize": 95,
          "dayStart": 8,
          "contrast": "high",
          "window": [1113, 849],
          "windowAt": [346, 33],
          "version": "0.1.5079",
          "dir": "~/.config/magpie",
          "gateway": "http://127.0.0.1:3425",
          "builtins": [{"id": "otel", "name": "Observability", "on": true}],
          "proxies": null,
          "claudeCache": [{"knob": "cache_ttl"}, {"knob": "subagent_cache_ttl"}],
          "claudeAttribution": "off",
          "keepAwake": true,
          "codexResetDaysLeast": -5,
          "codexResetDaysMost": 999,
          "codexResetWait": 500,
          "agentCompactPcts": {"claude": 150, "codex": -10},
          "fx": {"rate": 6.67, "stale": true}
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(SettingsDTO.self, from: liveShapedJSON)
        XCTAssertEqual(decoded.version, "0.1.5079")
        XCTAssertEqual(decoded.claudeCacheEnabled, true)
        XCTAssertEqual(decoded.claudeCacheKnobs?.count, 2)
        XCTAssertEqual(decoded.claudeAttributionRaw, "off")
        XCTAssertEqual(decoded.claudeAttributionOff, false)
        XCTAssertEqual(decoded.awake, true)
        XCTAssertEqual(decoded.boolValue(for: "keepAwake"), true)
        XCTAssertEqual(decoded.value(for: "lang"), "zh-CN")
        XCTAssertEqual(decoded.intValue(for: "textSize"), 95)
        XCTAssertEqual(decoded.intValue(for: "dayStart"), 8)

        // 分段主题选择器对未知值兜底为 system
        XCTAssertEqual(SettingsThemeRowView.normalizedTheme(decoded.theme ?? ""), "system")
        XCTAssertEqual(SettingsThemeRowView.normalizedTheme("dark"), "dark")

        // 字符串与整数 Picker 在服务端返回非常规候选值时自动追加唯一 Tag
        let langOptions = SettingsStringPickerRowView.resolvedOptions(
            [("system", "System"), ("zh", "中文"), ("en", "English")],
            current: "zh-CN"
        )
        XCTAssertEqual(langOptions.map(\.0), ["system", "zh", "en", "zh-CN"])

        let sizeOptions = SettingsIntPickerRowView.resolvedOptions(
            [(90, "Compact"), (100, "Standard")],
            current: 95
        )
        XCTAssertEqual(sizeOptions.map(\.0), [90, 100, 95])

        // Stepper 越界保护
        XCTAssertEqual(SettingsAgentTuningSheet.clamped(decoded.codexResetDaysLeast, in: 0...365), 0)
        XCTAssertEqual(SettingsAgentTuningSheet.clamped(decoded.codexResetDaysMost, in: 0...365), 365)
        XCTAssertEqual(SettingsAgentTuningSheet.clamped(decoded.codexResetWait, in: 0...168), 168)
        XCTAssertEqual(SettingsAgentTuningSheet.clamped(decoded.agentCompactPcts?["claude"], in: 0...100), 100)
        XCTAssertEqual(SettingsAgentTuningSheet.clamped(decoded.agentCompactPcts?["codex"], in: 0...100), 0)

        // 命名代理缺失字段容错解码
        let partialProxiesJSON = """
        {
          "proxies": [
            {"url": "socks5://127.0.0.1:1080"},
            {"id": "ssh-1", "name": "", "url": "ssh://203.0.113.10:22"}
          ]
        }
        """.data(using: .utf8)!
        let partialSettings = try JSONDecoder().decode(SettingsDTO.self, from: partialProxiesJSON)
        XCTAssertEqual(partialSettings.proxies?.count, 2)
        XCTAssertEqual(partialSettings.proxies?[0].id, "socks5://127.0.0.1:1080")
        XCTAssertEqual(partialSettings.proxies?[1].name, "ssh-1")
        XCTAssertEqual(partialSettings.proxies?[1].isSSH, true)
    }

    func testBackupExportModalStateHandlesNormalAndEarlyDismissCompletion() {
        // 1. 常规流程：导出完成时 Sheet 仍处于展示状态，先暂存到 pendingBackupPath，待 onDismiss 再触发 backupPath 弹窗
        var normalState = SettingsModalState()
        normalState.openBackupSheet()
        XCTAssertTrue(normalState.showingBackupSheet)
        normalState.handleBackupExported(path: "/tmp/magpie-backup-1.zip")
        XCTAssertEqual(normalState.pendingBackupPath, "/tmp/magpie-backup-1.zip")
        XCTAssertNil(normalState.backupPath)

        normalState.showingBackupSheet = false
        normalState.handleBackupSheetDismissed()
        XCTAssertNil(normalState.pendingBackupPath)
        XCTAssertEqual(normalState.backupPath, "/tmp/magpie-backup-1.zip")

        // 2. 边界流程：若导出完成前 Sheet 已被关闭（showingBackupSheet == false），应立即直接设置 backupPath 弹窗，绝不滞留在 pendingBackupPath
        var earlyDismissState = SettingsModalState()
        earlyDismissState.openBackupSheet()
        earlyDismissState.showingBackupSheet = false
        earlyDismissState.handleBackupSheetDismissed()
        XCTAssertNil(earlyDismissState.backupPath)

        earlyDismissState.handleBackupExported(path: "/tmp/magpie-backup-2.zip")
        XCTAssertNil(earlyDismissState.pendingBackupPath)
        XCTAssertEqual(earlyDismissState.backupPath, "/tmp/magpie-backup-2.zip")

        // 用户关闭弹窗后，再次打开并取消备份面板时不应误弹旧路径
        earlyDismissState.backupPath = nil
        earlyDismissState.openBackupSheet()
        earlyDismissState.showingBackupSheet = false
        earlyDismissState.handleBackupSheetDismissed()
        XCTAssertNil(earlyDismissState.backupPath)
    }

    func testAllFeatureRootAndHeavyViewsStayWithinStackSafeBodyBudget() throws {
        let existingSizes: [(String, Int)] = [
            ("SettingsView.Body", MemoryLayout<SettingsView.Body>.size),
            ("SettingsPageContent.Body", MemoryLayout<SettingsPageContent.Body>.size),
            ("AgentsView.Body", MemoryLayout<AgentsView.Body>.size),
            ("SessionsView.Body", MemoryLayout<SessionsView.Body>.size),
            ("LibraryView.Body", MemoryLayout<LibraryView.Body>.size),
            ("ProvidersView.Body", MemoryLayout<ProvidersView.Body>.size),
            ("ProviderDetailView.Body", MemoryLayout<ProviderDetailView.Body>.size),
            ("AddProviderView.Body", MemoryLayout<AddProviderView.Body>.size),
            ("RoutingView.Body", MemoryLayout<RoutingView.Body>.size),
            ("GroupsView.Body", MemoryLayout<GroupsView.Body>.size),
            ("GatewayView.Body", MemoryLayout<GatewayView.Body>.size),
            ("UsageView.Body", MemoryLayout<UsageView.Body>.size),
            ("MaskingView.Body", MemoryLayout<MaskingView.Body>.size),
            ("PluginsView.Body", MemoryLayout<PluginsView.Body>.size),
            ("AboutView.Body", MemoryLayout<AboutView.Body>.size),
            ("MoreView.Body", MemoryLayout<MoreView.Body>.size)
        ]
        for (name, bytes) in existingSizes {
            print("[BodyFootprint] \(name) = \(bytes) B")
            XCTAssertLessThan(bytes, 16_384, "\(name) 泛型值类型体积过大 (\(bytes) B)，存在 1MB 主线程栈溢出风险")
        }

        // 新增与重构的全部核心视图严格限制在 < 8.3 KB (8,499 B) 栈安全预算内
        let strictNewAndModifiedSizes: [(String, Int)] = [
            ("LibraryView.Body", MemoryLayout<LibraryView.Body>.size),
            ("LibraryPageContent.Body", MemoryLayout<LibraryPageContent.Body>.size),
            ("LibrarySkillsSection.Body", MemoryLayout<LibrarySkillsSection.Body>.size),
            ("LibraryServersSection.Body", MemoryLayout<LibraryServersSection.Body>.size),
            ("LibraryInstructionsSection.Body", MemoryLayout<LibraryInstructionsSection.Body>.size),
            ("LibraryEnvSection.Body", MemoryLayout<LibraryEnvSection.Body>.size),
            ("LibraryEnvVarRowCard.Body", MemoryLayout<LibraryEnvVarRowCard.Body>.size),
            ("LibraryEnvEditorSheet.Body", MemoryLayout<LibraryEnvEditorSheet.Body>.size),
            ("LibraryEnvBulkImportSheet.Body", MemoryLayout<LibraryEnvBulkImportSheet.Body>.size),
            ("MagpieMaskedKeyValueCard.Body", MemoryLayout<MagpieMaskedKeyValueCard.Body>.size),
            ("ProviderMaskedHeadersEditor.Body", MemoryLayout<ProviderMaskedHeadersEditor.Body>.size),
            ("LibraryRulesSection.Body", MemoryLayout<LibraryRulesSection.Body>.size),
            ("LibraryCommandsSection.Body", MemoryLayout<LibraryCommandsSection.Body>.size),
            ("LibrarySubagentsSection.Body", MemoryLayout<LibrarySubagentsSection.Body>.size),
            ("LibrarySubagentEditorSheet.Body", MemoryLayout<LibrarySubagentEditorSheet.Body>.size),
            ("LibraryHooksSection.Body", MemoryLayout<LibraryHooksSection.Body>.size),
            ("LibraryServerEditorSheet.Body", MemoryLayout<LibraryServerEditorSheet.Body>.size),
            ("AgentDetailView.Body", MemoryLayout<AgentDetailView.Body>.size),
            ("AgentEnvSectionView.Body", MemoryLayout<AgentEnvSectionView.Body>.size),
            ("AgentRuntimeSwitchesCard.Body", MemoryLayout<AgentRuntimeSwitchesCard.Body>.size),
            ("AgentPluginSettingRow.Body", MemoryLayout<AgentPluginSettingRow.Body>.size)
        ]
        for (name, bytes) in strictNewAndModifiedSizes {
            print("[Strict8.3KB] \(name) = \(bytes) B")
            XCTAssertLessThan(bytes, 8_300, "\(name) 超出 8,300 B 栈安全红线 (\(bytes) B)")
        }

        // 巡检所有业务主页面与新增详情/分区视图的真实布局栈深，确保均远低于 1MB 主线程栈上限
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Connection.self, configurations: config)
        let app = AppModel()
        app.apply(try makeSampleState())

        let libVM = LibraryViewModel()
        let sampleLibJSON = """
        {
          "agents": [{"id": "claude", "name": "Claude Code", "icon": "claudecode-color"}],
          "env": [{"name": "DEMO_ENV", "value": "secret-val", "agents": ["claude"]}],
          "envAgents": [{"id": "claude", "file": "~/.claude/settings.json"}],
          "rules": [{"name": "swift-style", "paths": ["**/*.swift"], "body": "Use @MainActor", "agents": ["claude"]}],
          "ruleAgents": [{"id": "claude", "paths": true}],
          "commands": [{"name": "review", "description": "Code review", "prompt": "Review diff", "agents": ["claude"]}],
          "commandAgents": [{"id": "claude", "args": true}],
          "subagents": [{"name": "auditor", "description": "Audit code", "prompt": "Check safety", "agents": ["claude"]}],
          "subagentAgents": [{"id": "claude", "skills": true, "mcp": true}],
          "hooks": [{"name": "bell", "event": "turn-end", "command": "echo done", "agents": ["claude"]}],
          "hookAgents": [{"id": "claude", "events": ["turn-end"]}],
          "servers": [{"name": "github", "transport": "stdio", "command": "npx", "args": ["-y", "mcp"], "env": {"GH_TOKEN": "${DEMO_ENV}"}, "agents": ["claude"]}],
          "skills": [{"name": "swift", "description": "Swift rules", "agents": ["claude"]}]
        }
        """.data(using: .utf8)!
        libVM.library = try JSONDecoder().decode(LibraryDTO.self, from: sampleLibJSON)

        var renderTargets: [(String, AnyView)] = AppPage.allCases.map { page in
            ("AppPage.\(page.rawValue)", AnyView(page.destination.environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()).modelContainer(container)))
        }
        renderTargets.append(("ProviderDetailView", AnyView(NavigationStack { ProviderDetailView(providerID: "claude").environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()) })))
        renderTargets.append(("AddProviderView", AnyView(AddProviderView().environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()).environment(ProvidersViewModel()))))
        renderTargets.append(("AgentModelsView", AnyView(NavigationStack { AgentModelsView(agentID: "claude").environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()) })))
        renderTargets.append(("AgentDetailView", AnyView(NavigationStack { AgentDetailView(agentID: "claude").environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()) })))
        renderTargets.append(("LibraryEnvSection", AnyView(ScrollView { LibraryEnvSection(viewModel: libVM, searchText: "").environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()) })))
        renderTargets.append(("LibraryRulesSection", AnyView(ScrollView { LibraryRulesSection(viewModel: libVM, searchText: "").environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()) })))
        renderTargets.append(("LibraryCommandsSection", AnyView(ScrollView { LibraryCommandsSection(viewModel: libVM, searchText: "").environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()) })))
        renderTargets.append(("LibrarySubagentsSection", AnyView(ScrollView { LibrarySubagentsSection(viewModel: libVM, searchText: "").environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()) })))
        renderTargets.append(("LibraryHooksSection", AnyView(ScrollView { LibraryHooksSection(viewModel: libVM, searchText: "").environment(app)
                .environment(T3DomainStore(loadPairs: { [] }, loadGrants: { [:] }))
                .environment(UnifiedFleetStore())
                .environment(DSHDomainStore(defaults: .standard, devices: [], familyOwners: [:]))
                .environment(MagpieHostSync()) })))
        renderTargets.append((
            "LibraryEnvEditorSheet",
            AnyView(
                LibraryEnvEditorSheet(
                    existing: libVM.library?.env?.first,
                    envAgents: libVM.resolvedEnvAgents,
                    displayName: { $0 },
                    displayIcon: { _ in nil },
                    shortPath: { $0 },
                    onSave: { _, _, _, _ in (true, nil) },
                    onDelete: { _ in true }
                )
            )
        ))
        renderTargets.append((
            "LibraryServerEditorSheet",
            AnyView(
                LibraryServerEditorSheet(
                    existing: libVM.library?.servers?.first,
                    agents: libVM.activeAgents,
                    availableEnvNames: ["DEMO_ENV"],
                    onSave: { _, _, _, _, _, _, _, _, _, _ in (true, nil) }
                )
            )
        ))

        let probeWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        probeWindow.isHidden = false
        defer {
            probeWindow.rootViewController = nil
            probeWindow.isHidden = true
        }

        for (label, targetView) in renderTargets {
            var outerMarker = 0
            let outerSP = withUnsafePointer(to: &outerMarker) { Int(bitPattern: $0) }
            var deepestDelta = 0
            let host = UIHostingController(
                rootView: targetView.overlay(
                    StackPointerProbe { sp in
                        deepestDelta = max(deepestDelta, abs(outerSP - sp))
                    }
                )
            )
            probeWindow.rootViewController = host
            host.view.frame = probeWindow.bounds
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            XCTAssertGreaterThan(deepestDelta, 0, "\(label) 未触发真实视图挂载采样")
            print("[StackDelta] \(label) = \(deepestDelta) B")
            XCTAssertLessThan(deepestDelta, 384 * 1024, "\(label) 布局栈深过大 (\(deepestDelta) B)，存在真机 1MB 栈溢出风险")
        }
    }
}

private struct StackPointerProbe: UIViewRepresentable {
    let onSample: (Int) -> Void

    func makeUIView(context: Context) -> UIView {
        var marker = 0
        let sp = withUnsafePointer(to: &marker) { Int(bitPattern: $0) }
        onSample(sp)
        return UIView()
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        var marker = 0
        let sp = withUnsafePointer(to: &marker) { Int(bitPattern: $0) }
        onSample(sp)
    }
}
