import Foundation
import SwiftUI
import XCTest
@testable import MagpieOmni

@MainActor
final class WalkthroughPolishTests: XCTestCase {
    func testISO8601ParsingSupportsBothFractionalAndPlainSeconds() throws {
        let plain = MagpieDateFormat.parseISO8601("2026-12-01T00:03:41Z")
        let fractional = MagpieDateFormat.parseISO8601("2026-12-01T00:03:41.289Z")
        let withOffset = MagpieDateFormat.parseISO8601("2026-12-07T17:32:47+08:00")

        XCTAssertNotNil(plain)
        XCTAssertNotNil(fractional)
        XCTAssertNotNil(withOffset)

        var shanghai = Calendar(identifier: .gregorian)
        shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = MagpieDateFormat.parseISO8601("2026-12-01T10:00:00+08:00")!

        // UTC 00:03:41Z 在东八区应转换为当天 08:03，不再裸露 UTC 00:03
        let sessionLabel = MagpieDateFormat.friendlySessionTime("2026-12-01T00:03:41Z", now: now, calendar: shanghai)
        XCTAssertTrue(sessionLabel.contains("08:03"), "期望东八区时间 08:03，实际: \(sessionLabel)")

        let ledgerLabel = MagpieDateFormat.ledgerTimestamp("2026-12-01T00:03:41Z", now: now, calendar: shanghai)
        XCTAssertEqual(ledgerLabel, "08:03:41")
    }

    func testQuotaResetDescriptionReplacesRawISO8601WithReadableLocalTime() {
        var shanghai = Calendar(identifier: .gregorian)
        shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = MagpieDateFormat.parseISO8601("2026-12-01T09:00:00+08:00")!

        let text = MagpieDateFormat.quotaResetDescription(
            "2026-12-07T17:32:47+08:00",
            now: now,
            calendar: shanghai,
            locale: Locale(identifier: "zh_Hans_CN")
        )
        XCTAssertFalse(text.contains("T17:32:47+08:00"), "不应再泄漏原始 ISO-8601 字符串: \(text)")
        XCTAssertTrue(text.contains("12月7日 17:32"), "应包含本地月日时分: \(text)")
        XCTAssertTrue(text.contains("6"), "应包含相对剩余天数: \(text)")
    }

    func testQuotaWindowDeduplicatesRedundantPeriodBadgeAndLocalizesLabels() {
        let weekly = MagpieQuotaFormat.localizedWindow(name: "7 days", periodLabel: "7d")
        XCTAssertEqual(weekly.title, String(localized: "7 天额度"))
        XCTAssertNil(weekly.badge, "7 days 与 7d 表达同一周期时应省略重复胶囊")

        let fiveHour = MagpieQuotaFormat.localizedWindow(name: "5 hours", periodLabel: "5h")
        XCTAssertEqual(fiveHour.title, String(localized: "5 小时额度"))
        XCTAssertNil(fiveHour.badge)

        let imageGen = MagpieQuotaFormat.localizedWindow(name: "Image generation", periodLabel: "7d")
        XCTAssertEqual(imageGen.title, String(localized: "图像生成"))
        XCTAssertEqual(imageGen.badge, "7d", "非时长窗口名称应保留周期胶囊")

        XCTAssertEqual(MagpieQuotaFormat.localizedLedgerSource("log"), String(localized: "本地日志"))
        XCTAssertEqual(MagpieQuotaFormat.localizedLedgerSource("proxy"), String(localized: "网关代理"))
        XCTAssertEqual(MagpieQuotaFormat.localizedContextTag("cache-friendly"), String(localized: "高缓存复用"))
        XCTAssertEqual(MagpieQuotaFormat.displayAgentName("pi"), "Pi")
        XCTAssertEqual(MagpieQuotaFormat.displayAgentName("antigravity"), "Antigravity CLI")
    }

    func testPrivacyMaskOnlyRedactsPersonalAccountsAndSecrets() {
        XCTAssertEqual(
            MagpiePrivacyMask.maskCompositeSubline("ChatGPT · alice@example.invalid", isMasked: true),
            "ChatGPT · al•••@example.invalid"
        )
        XCTAssertEqual(
            MagpiePrivacyMask.maskCompositeSubline("OpenAI · sk-" + "test-key-placeholder", isMasked: true),
            "OpenAI · sk•••er"
        )
        // 公开品牌与模型名不应在开启隐私打码时被误伤
        XCTAssertEqual(
            MagpiePrivacyMask.maskCompositeSubline("OpenAI · gpt-6.1-sol", isMasked: true),
            "OpenAI · gpt-6.1-sol"
        )

        let maskedURL = MagpiePrivacyMask.maskSensitiveURL(
            "https://mcp.example.invalid/sse/a1b2c3d4e5f6g7h8i9j0k1l2m3n4/private?api_key=test-query-key-placeholder"
        )
        XCTAssertFalse(maskedURL.contains("a1b2c3d4e5f6g7h8i9j0k1l2m3n4"))
        XCTAssertFalse(maskedURL.contains("test-query-key-placeholder"))
        XCTAssertFalse(maskedURL.contains("%E2%80%A2"))
        XCTAssertTrue(maskedURL.contains("mcp.example.invalid"))
    }

    func testAgentFieldDisplayTitleLocalizesLowercaseKeysWhilePreservingCustomTitles() throws {
        let rawModel = try JSONDecoder().decode(
            FieldDTO.self,
            from: Data(#"{"key":"model","label":"model","value":""}"#.utf8)
        )
        XCTAssertEqual(MagpieFieldFormat.displayTitle(for: rawModel), String(localized: "默认模型"))

        let customModel = try JSONDecoder().decode(
            FieldDTO.self,
            from: Data(#"{"key":"model","label":"Model","value":""}"#.utf8)
        )
        XCTAssertEqual(MagpieFieldFormat.displayTitle(for: customModel), "Model")

        let ultracode = try JSONDecoder().decode(
            FieldDTO.self,
            from: Data(#"{"key":"ultracode","label":"ultracode","value":""}"#.utf8)
        )
        let title = MagpieFieldFormat.displayTitle(for: ultracode)
        XCTAssertEqual(title, String(localized: "Ultracode 模型"))
        XCTAssertFalse(MagpieFieldFormat.shouldShowKeySubtitle(title: "ultracode", key: "ultracode"))
        XCTAssertTrue(MagpieFieldFormat.shouldShowKeySubtitle(title: String(localized: "默认模型"), key: "model"))
    }

    func testTranscriptRichTextParsesFencedCodeBlocksCleanly() {
        let sample = """
        请执行以下命令检查环境：

        ```bash
        xcodegen generate
        xcodebuild -scheme MagpieOmni build
        ```

        完成后回报结果。
        """
        let blocks = TranscriptRichTextView.parseBlocks(sample)
        XCTAssertEqual(blocks.count, 3)
        XCTAssertFalse(blocks[0].isCode)
        XCTAssertTrue(blocks[0].content.contains("请执行以下命令"))
        XCTAssertTrue(blocks[1].isCode)
        XCTAssertEqual(blocks[1].language, "bash")
        XCTAssertTrue(blocks[1].content.contains("xcodegen generate"))
        XCTAssertFalse(blocks[2].isCode)
    }

    func testGatewayCostParserAcceptsBothUSDAndCNYSymbols() {
        XCTAssertEqual(GatewayLimitEditorSheet.parseCost("$12.5"), 12.5)
        XCTAssertEqual(GatewayLimitEditorSheet.parseCost("¥88.8"), 88.8)
        XCTAssertEqual(GatewayLimitEditorSheet.parseCost("￥100"), 100)
        XCTAssertEqual(GatewayLimitEditorSheet.parseCost(""), 0)
    }

    func testAllPolishedViewsStayUnderOneMegabyteMainThreadStackBudget() {
        let budget = 8_300
        let footprints: [(String, Int)] = [
            ("MainTabView.Body", MemoryLayout<MainTabView.Body>.size),
            ("AgentsView.Body", MemoryLayout<AgentsView.Body>.size),
            ("AgentDetailView.Body", MemoryLayout<AgentDetailView.Body>.size),
            ("SessionsView.Body", MemoryLayout<SessionsView.Body>.size),
            ("TranscriptRichTextView.Body", MemoryLayout<TranscriptRichTextView.Body>.size),
            ("LibraryView.Body", MemoryLayout<LibraryView.Body>.size),
            ("LibraryPageContent.Body", MemoryLayout<LibraryPageContent.Body>.size),
            ("ProvidersView.Body", MemoryLayout<ProvidersView.Body>.size),
            ("ProviderDetailView.Body", MemoryLayout<ProviderDetailView.Body>.size),
            ("RoutingView.Body", MemoryLayout<RoutingView.Body>.size),
            ("GroupsView.Body", MemoryLayout<GroupsView.Body>.size),
            ("GatewayView.Body", MemoryLayout<GatewayView.Body>.size),
            ("GatewayLimitEditorSheet.Body", MemoryLayout<GatewayLimitEditorSheet.Body>.size),
            ("UsageView.Body", MemoryLayout<UsageView.Body>.size),
            ("MaskingView.Body", MemoryLayout<MaskingView.Body>.size),
            ("PluginsView.Body", MemoryLayout<PluginsView.Body>.size),
            ("SettingsView.Body", MemoryLayout<SettingsView.Body>.size),
            ("SettingsPageContent.Body", MemoryLayout<SettingsPageContent.Body>.size),
            ("AboutView.Body", MemoryLayout<AboutView.Body>.size),
            ("WhatsNewView.Body", MemoryLayout<WhatsNewView.Body>.size)
        ]

        for (name, size) in footprints {
            XCTAssertLessThan(size, budget, "\(name) 值体积 \(size) B 超过 8,300 B 红线，存在真机 1MB 主线程栈溢出风险")
        }
    }
}
