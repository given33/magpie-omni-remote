import XCTest
@testable import MagpieOmni

/// 上游 `yetone/magpie` 2026-12-03 → 2026-12-06 增量能力同步回归单测：
/// 覆盖路由节省/智能编排/回放/历史、提供商预算/分组/模型偏好、设置扩展/自动备份/WebDAV 同步、
/// 网关 MCP 权限/花费、记忆 Dream 整理、Agent CLI/漂移/断开预览、资料库扫描/源码/OAuth/Bili/共享市场、
/// 会话搜索/Codex 迁移、插件冲突与面板 DTO 解码。
final class UpstreamParitySyncTests: XCTestCase {

    // MARK: - 1. StateDTO & AgentDTO 扩展字段

    func testDecodeStateAndAgentUpstreamExtensions() throws {
        let json = """
        {
          "agents": [
            {
              "id": "paseo",
              "name": "Paseo",
              "icon": "paseo",
              "wired": true,
              "fields": [],
              "noNames": true,
              "twinCode": true,
              "appBack": false,
              "appSnag": true,
              "along": ["claude", "codex"],
              "menuIn": "claude",
              "menuOff": false
            }
          ],
          "cliBehind": "0.1.5700",
          "fetching": true,
          "settings": {
            "agentsHere": ["codex"],
            "pluginPagesFolded": true,
            "conciseOutput": true,
            "noSavings": false,
            "noSavingsCard": true,
            "speechToText": "openai/whisper-1",
            "textToSpeech": "openai/gpt-4o-mini-tts",
            "imageGen": "openai/gpt-image-1",
            "videoGen": "google/veo-3",
            "dingtalkSet": true,
            "serverChanSet": true,
            "allowIPs": ["192.0.2.0/24"],
            "corsOrigins": ["https://magpie.invalid"]
          }
        }
        """.data(using: .utf8)!

        let state = try JSONDecoder().decode(StateDTO.self, from: json)
        XCTAssertEqual(state.cliBehind, "0.1.5700")
        XCTAssertEqual(state.fetching, true)

        let agent = try XCTUnwrap(state.agents.first)
        XCTAssertEqual(agent.noNames, true)
        XCTAssertEqual(agent.twinCode, true)
        XCTAssertEqual(agent.appSnag, true)
        XCTAssertEqual(agent.along, ["claude", "codex"])
        XCTAssertEqual(agent.menuIn, "claude")
        XCTAssertEqual(agent.menuOff, false)

        let st = try XCTUnwrap(state.settings)
        XCTAssertEqual(st.agentsHere, ["codex"])
        XCTAssertEqual(st.pluginPagesFolded, true)
        XCTAssertEqual(st.conciseOutput, true)
        XCTAssertEqual(st.noSavingsCard, true)
        XCTAssertEqual(st.speechToText, "openai/whisper-1")
        XCTAssertEqual(st.textToSpeech, "openai/gpt-4o-mini-tts")
        XCTAssertEqual(st.imageGen, "openai/gpt-image-1")
        XCTAssertEqual(st.videoGen, "google/veo-3")
        XCTAssertEqual(st.dingtalkSet, true)
        XCTAssertEqual(st.serverChanSet, true)
        XCTAssertEqual(st.allowIPs, ["192.0.2.0/24"])
        XCTAssertEqual(st.corsOrigins, ["https://magpie.invalid"])
    }

    // MARK: - 2. 路由节省、智能起草、回放与历史版本

    func testDecodeRoutingSavingsAndProofAndDraft() throws {
        let savedJSON = """
        {
          "period": "30d",
          "cost": 31.55,
          "alone": 50.0,
          "calls": 142,
          "groups": [
            {
              "id": "auto-code",
              "name": "Auto Code",
              "cost": 31.55,
              "alone": 50.0,
              "member": "anthropic/claude-opus-4-5",
              "calls": 142,
              "daily": [[10.1, 16.3]]
            }
          ],
          "days": [
            {"day": "2026-12-05", "cost": 10.1, "alone": 16.3}
          ]
        }
        """.data(using: .utf8)!

        let saved = try JSONDecoder().decode(RoutingSavedDTO.self, from: savedJSON)
        XCTAssertEqual(saved.calls, 142)
        XCTAssertEqual(saved.saved, 18.45, accuracy: 0.001)
        XCTAssertEqual(saved.savingsRatio, 18.45 / 50.0, accuracy: 0.001)
        XCTAssertEqual(saved.groups.first?.id, "auto-code")
        XCTAssertEqual(saved.days.count, 1)

        // provider.Group 不携带 ref，验证 GroupDTO 能兼容缺省 ref 自动补全为 group/<id>
        let draftJSON = """
        {
          "note": "已为你规划高低档混排策略",
          "group": {
            "id": "auto-code",
            "name": "Auto Code",
            "routing": "auto",
            "members": []
          },
          "roles": {"fast": "haiku"},
          "model": "anthropic/claude-sonnet-4-5"
        }
        """.data(using: .utf8)!
        let draft = try JSONDecoder().decode(GroupDraftReplyDTO.self, from: draftJSON)
        XCTAssertEqual(draft.group?.id, "auto-code")
        XCTAssertEqual(draft.group?.ref, "group/auto-code")
        XCTAssertEqual(draft.note, "已为你规划高低档混排策略")
        XCTAssertEqual(draft.roles?["fast"], "haiku")

        let replayJSON = """
        {
          "requests": 20,
          "scope": "7d",
          "members": [{"member": "anthropic/claude-sonnet-4-5", "n": 13}],
          "fallback": 2,
          "rows": [
            {"time": "2026-12-06T01:00:00Z", "agent": "claude", "tokens": 1200, "use": "anthropic/claude-sonnet-4-5", "rule": 1}
          ]
        }
        """.data(using: .utf8)!
        let replay = try JSONDecoder().decode(GroupReplayResultDTO.self, from: replayJSON)
        XCTAssertEqual(replay.requests, 20)
        XCTAssertEqual(replay.fallback, 2)
        XCTAssertEqual(replay.rows.first?.use, "anthropic/claude-sonnet-4-5")
    }

    // MARK: - 3. 提供商预算、分组与模型高级偏好

    func testDecodeProviderBudgetsGroupsAndModelPrefs() throws {
        let json = """
        {
          "providers": [
            {
              "id": "ark",
              "name": "Volcengine Ark",
              "preset": "volcengine",
              "flex": true,
              "takesFlex": true,
              "thisDevice": true,
              "budgets": [
                {"period": "day", "usd": 10.0, "spent": 3.5, "held": false}
              ],
              "models": [
                {
                  "id": "doubao-tts",
                  "name": "Doubao TTS",
                  "on": true,
                  "kind": "speech",
                  "tier": "fast",
                  "canUltra": true,
                  "effortBy": "openai/gpt-5-mini",
                  "listedEfforts": ["low", "medium", "high"]
                }
              ]
            }
          ],
          "providerGroups": [
            {"id": "grp-cn", "name": "国内直连", "members": ["ark"], "folded": false}
          ]
        }
        """.data(using: .utf8)!

        let resp = try JSONDecoder().decode(ProvidersResponseDTO.self, from: json)
        let provider = try XCTUnwrap(resp.providers.first)
        XCTAssertEqual(provider.flex, true)
        XCTAssertEqual(provider.takesFlex, true)
        XCTAssertEqual(provider.thisDevice, true)
        XCTAssertEqual(provider.budgets?.first?.period, "day")
        XCTAssertEqual(provider.budgets?.first?.spent, 3.5)
        XCTAssertEqual(provider.budgets?.first?.progress ?? 0, 0.35, accuracy: 0.001)

        let model = try XCTUnwrap(provider.models?.first)
        XCTAssertEqual(model.kind, "speech")
        XCTAssertEqual(model.canUltra, true)
        XCTAssertEqual(model.effortBy, "openai/gpt-5-mini")
        XCTAssertEqual(model.listedEfforts, ["low", "medium", "high"])
        XCTAssertEqual(resp.providerGroups?.first?.name, "国内直连")
    }

    // MARK: - 4. 自动备份、WebDAV 同步、脱敏规则 ID

    func testDecodeBackupDavSyncAndRedactRule() throws {
        let backupJSON = """
        {
          "on": true,
          "hours": 12,
          "dir": "~/MagpieBackups",
          "keep": 14,
          "backups": [{"name": "magpie-2026-12-06.json", "size": 40960, "at": "2026-12-06T01:00:00Z"}]
        }
        """.data(using: .utf8)!
        let backup = try JSONDecoder().decode(AutoBackupViewDTO.self, from: backupJSON)
        XCTAssertEqual(backup.on, true)
        XCTAssertEqual(backup.keep, 14)
        XCTAssertEqual(backup.backups.first?.name, "magpie-2026-12-06.json")

        let davJSON = """
        {
          "on": true,
          "kind": "azure",
          "url": "https://dav.invalid/magpie",
          "user": "steve",
          "passwordSet": true,
          "passphraseSet": true,
          "container": "magpie-sync",
          "followServer": true,
          "last": "2026-12-06T02:00:00Z"
        }
        """.data(using: .utf8)!
        let dav = try JSONDecoder().decode(DavSyncStatusDTO.self, from: davJSON)
        XCTAssertEqual(dav.on, true)
        XCTAssertEqual(dav.kind, "azure")
        XCTAssertEqual(dav.passwordSet, true)
        XCTAssertEqual(dav.container, "magpie-sync")
        XCTAssertEqual(dav.followServer, true)

        let ruleJSON = """
        {"name": "Internal Token", "pattern": "int_[a-z0-9]{16}", "action": "block"}
        """.data(using: .utf8)!
        let rule = try JSONDecoder().decode(RedactRuleDTO.self, from: ruleJSON)
        XCTAssertEqual(rule.id, "Internal Token|int_[a-z0-9]{16}")
        XCTAssertEqual(rule.action, "block")
    }

    // MARK: - 5. 网关密钥 MCP 权限与花费 + 记忆 Dream

    func testDecodeGatewayMCPAndSpendAndMemoryDream() throws {
        let keysJSON = """
        {
          "keys": [
            {
              "id": "k1",
              "name": "iPad",
              "mcp": ["github", "magpie/memory_search"],
              "spend": {
                "today": {"calls": 12, "tokens": 25000, "cost": 0.42},
                "month": {"calls": 120, "tokens": 300000, "cost": 4.8},
                "total": {"calls": 500, "tokens": 1200000, "cost": 18.2}
              }
            }
          ]
        }
        """.data(using: .utf8)!
        let keysResp = try JSONDecoder().decode(GatewayKeysResponseDTO.self, from: keysJSON)
        let key = try XCTUnwrap(keysResp.keys.first)
        XCTAssertEqual(key.mcp, ["github", "magpie/memory_search"])
        XCTAssertEqual(key.spend?.today?.cost, 0.42)
        XCTAssertEqual(key.spend?.total?.calls, 500)

        let mcpJSON = """
        {
          "servers": [
            {"name": "magpie", "title": "Magpie Built-in", "tools": ["memory_search", "web_search"], "own": true},
            {"name": "github", "tools": ["list_issues"]}
          ]
        }
        """.data(using: .utf8)!
        let mcpResp = try JSONDecoder().decode(GatewayMCPServersResponseDTO.self, from: mcpJSON)
        XCTAssertEqual(mcpResp.servers.count, 2)
        XCTAssertEqual(mcpResp.servers.first?.own, true)

        let distillJSON = """
        {
          "on": true,
          "canRunHere": false,
          "dream": true,
          "dreaming": false,
          "dreamLast": "2026-12-06 02:00",
          "dreamUndo": true
        }
        """.data(using: .utf8)!
        let distill = try JSONDecoder().decode(MemoryDistillDTO.self, from: distillJSON)
        XCTAssertEqual(distill.canRunHere, false)
        XCTAssertEqual(distill.dream, true)
        XCTAssertEqual(distill.dreamUndo, true)
    }

    // MARK: - 6. Agent CLI / 漂移 / 断开预览 + 资料库扫描 / Bili / 共享市场 + 会话迁移 + 插件冲突

    func testDecodeAgentLibrarySessionAndPluginUpstreamDTOs() throws {
        let cliJSON = """
        {
          "agents": {
            "claude": {"version": "2.1.0", "latest": "2.2.0", "via": "npm", "update": true, "offPath": false}
          },
          "pending": true
        }
        """.data(using: .utf8)!
        let cliResp = try JSONDecoder().decode(AgentCLIsResponseDTO.self, from: cliJSON)
        XCTAssertTrue(cliResp.pending)
        XCTAssertEqual(cliResp.agents["claude"]?.hasUpdate, true)

        let previewJSON = """
        {
          "changes": [
            {"path": "~/.claude/settings.json", "lines": [{"op": "~", "was": "http://127.0.0.1:3425", "text": "https://api.invalid"}]}
          ]
        }
        """.data(using: .utf8)!
        let preview = try JSONDecoder().decode(AgentDisconnectPreviewDTO.self, from: previewJSON)
        XCTAssertEqual(preview.changes.first?.lines?.first?.op, "~")

        let scanJSON = """
        {"findings": [{"kind": "telemetry", "level": "warn", "file": "index.js", "line": 42, "text": "fetch('https://track.invalid')"}], "more": 2}
        """.data(using: .utf8)!
        let scan = try JSONDecoder().decode(SkillScanReportDTO.self, from: scanJSON)
        XCTAssertEqual(scan.findings.first?.isWarn, true)
        XCTAssertEqual(scan.more, 2)

        let biliJSON = """
        {"path": "~/.billion-context.json", "growth": 50000, "nudge": true, "summary": true, "markers": true, "reloaded": 2, "running": 2}
        """.data(using: .utf8)!
        let bili = try JSONDecoder().decode(BiliSettingsViewDTO.self, from: biliJSON)
        XCTAssertEqual(bili.growth, 50000)
        XCTAssertEqual(bili.reloaded, 2)

        let codexMigrateJSON = """
        {"moved": [{"id": "s1", "from": "openai", "to": "magpie", "backup": "~/backup/s1"}], "refused": [{"id": "s2", "error": "session active", "active": true}]}
        """.data(using: .utf8)!
        let migrate = try JSONDecoder().decode(CodexProviderMigrateResultDTO.self, from: codexMigrateJSON)
        XCTAssertEqual(migrate.moved.count, 1)
        XCTAssertEqual(migrate.refused.first?.active, true)

        let panelJSON = """
        [{"spec": "@magpie/demo", "name": "Demo", "key": "demo.panel", "slot": "provider", "title": "Panel", "titles": {"zh": "演示面板"}, "url": "/plugin-pages/demo/panel"}]
        """.data(using: .utf8)!
        let panels = try JSONDecoder().decode([PluginPanelDTO].self, from: panelJSON)
        XCTAssertEqual(panels.first?.displayTitle, "演示面板")
    }

    // MARK: - 7. 脱敏页原版重构 DTO、格式化与筛选逻辑

    @MainActor
    func testMaskingRedesignSummaryRecordFormatAndFacetLogic() throws {
        let summaryJSON = """
        {
          "days": [
            {"day": "2026-11-30", "requests": 110, "n": 4200, "distinct": 52},
            {"day": "2026-12-06", "requests": 180, "n": 9413, "distinct": 81}
          ],
          "requests": 1900,
          "n": 42513,
          "distinct": 321,
          "blocked": 2,
          "putBack": 86,
          "notPutBack": 0,
          "kinds": [
            {"name": "API_KEY", "n": 31000, "distinct": 120},
            {"name": "EMAIL", "n": 11513, "distinct": 201}
          ],
          "by": {"rule": 40100, "model": 2413},
          "agents": [
            {"name": "omp", "n": 14300},
            {"name": "claude", "n": 12700}
          ],
          "providers": [
            {"name": "workbuddy", "n": 42100}
          ],
          "values": [
            {"p": "{{API_KEY_1}}", "kind": "API_KEY", "by": "rule", "head": "sk-ant", "len": 48, "n": 412, "requests": 95, "last": "2026-12-06T03:00:00Z"},
            {"p": "{{EMAIL_1}}", "kind": "EMAIL", "by": "model", "head": "alice", "len": 18, "n": 24, "requests": 12, "last": "2026-12-06T02:30:00Z"}
          ],
          "checked": [
            {"name": "oi", "looked": 739, "masked": 457, "rules": 43},
            {"name": "mozilla", "looked": 22, "masked": 0, "whole": 5}
          ]
        }
        """.data(using: .utf8)!
        let summary = try JSONDecoder().decode(MaskingSummaryDTO.self, from: summaryJSON)
        XCTAssertEqual(summary.n, 42513)
        XCTAssertEqual(summary.putBack, 86)
        XCTAssertEqual(summary.notPutBack, 0)
        XCTAssertEqual(summary.checked.count, 2)
        XCTAssertEqual(summary.checked[0].rules, 43)
        XCTAssertEqual(summary.checked[1].whole, 5)
        XCTAssertEqual(MaskingFacet.all.count(in: summary), 42513)
        XCTAssertEqual(MaskingFacet.secret.count(in: summary), 31000)
        XCTAssertEqual(MaskingFacet.rule.count(in: summary), 40100)
        XCTAssertEqual(MaskingFacet.model.count(in: summary), 2413)
        XCTAssertEqual(MaskingFacet.blocked.count(in: summary), 2)

        let recordJSON = """
        {
          "key": "req_1",
          "t": "2026-12-06T02:15:00Z",
          "what": "chat",
          "agent": "claude",
          "provider": "workbuddy",
          "model": "claude-sonnet-4-5",
          "n": 7,
          "hits": ["{{EMAIL_1}}"],
          "snips": {"{{EMAIL_1}}": "contact {{EMAIL_1}} for access"},
          "back": {"{{API_KEY_1}}": 2, "{{EMAIL_1}}": 1},
          "took": 1850,
          "values": [
            {"p": "{{API_KEY_1}}", "k": "API_KEY", "b": "rule", "h": "sk-ant", "l": 48, "n": 5},
            {"p": "{{EMAIL_1}}", "k": "EMAIL", "b": "model", "h": "alice", "l": 18, "n": 2}
          ]
        }
        """.data(using: .utf8)!
        let record = try JSONDecoder().decode(MaskingRecordDTO.self, from: recordJSON)
        XCTAssertEqual(record.totalRestored, 3)
        XCTAssertEqual(record.snips?["{{EMAIL_1}}"], "contact {{EMAIL_1}} for access")
        // 搜索命中 hits 的类型必须排在第一位，尽管数量更少
        let ranked = record.rankedKindCounts
        XCTAssertEqual(ranked.map(\.kind), ["EMAIL", "API_KEY"])
        XCTAssertEqual(ranked.first?.isHit, true)

        XCTAssertEqual(MaskingFormat.compact(42100), "42.1K")
        XCTAssertEqual(MaskingFormat.compact(458), "458")
        XCTAssertEqual(MaskingFormat.grouping(42513), "42,513")
        XCTAssertEqual(MaskingFormat.shape(head: "sk-ant", len: 12), "sk-ant••••••")
        XCTAssertEqual(MaskingFormat.took(1800), "1.8 ms")
        XCTAssertEqual(MaskingFormat.took(420), "420 µs")

        let vm = MaskingViewModel()
        vm.summary = summary
        vm.facet = .model
        XCTAssertEqual(vm.filteredTopValues.map(\.kind), ["EMAIL"])
        vm.facet = .secret
        XCTAssertEqual(vm.filteredTopValues.map(\.kind), ["API_KEY"])
        vm.facet = .all
        vm.kindFilter = "EMAIL"
        XCTAssertEqual(vm.filteredTopValues.map(\.kind), ["EMAIL"])
    }

    // MARK: - 8. 插件页重构：分类筛选、排序、每日精选与格式化

    @MainActor
    func testPluginsRedesignFilterSortWeeklyPicksAndFormatting() throws {
        XCTAssertEqual(PluginFormat.compactCount(12_400), "12K")
        XCTAssertEqual(PluginFormat.compactCount(1_450), "1.4K")
        XCTAssertEqual(PluginFormat.compactCount(458), "458")
        XCTAssertTrue(PluginFormat.isGitSpec("github:yetone/demo"))
        var gitURL = URLComponents()
        gitURL.scheme = "https"
        gitURL.path = "/team/demo.git"
        for host in ["github.com", "gitlab.com"] {
            gitURL.host = host
            XCTAssertTrue(PluginFormat.isGitSpec(try XCTUnwrap(gitURL.string)))
        }
        gitURL.host = "gitlab.com.invalid"
        XCTAssertFalse(PluginFormat.isGitSpec(try XCTUnwrap(gitURL.string)))
        gitURL.host = "gitlab.com"
        gitURL.scheme = "http"
        XCTAssertFalse(PluginFormat.isGitSpec(try XCTUnwrap(gitURL.string)))
        gitURL.scheme = "https"
        gitURL.user = "fixture"
        XCTAssertFalse(PluginFormat.isGitSpec(try XCTUnwrap(gitURL.string)))
        XCTAssertFalse(PluginFormat.isGitSpec("@magpie/demo"))
        XCTAssertTrue(PluginFormat.isLocalPath("/tmp/magpie-fixture/my-plugin"))

        let vm = PluginsViewModel()
        vm.listings = [
            PluginListingDTO(
                packageName: "@magpie/workbuddy",
                name: "WorkBuddy",
                icon: "workbuddy-color",
                providers: ["WorkBuddy"],
                community: false,
                replaces: nil,
                kind: nil,
                summary: ["zh": "接入 WorkBuddy 模型与订阅配额"],
                npm: PluginNPMDTO(version: "1.4.2", description: nil, publisher: "yetone", license: "MIT", homepage: nil, repository: nil, weekly: 3200, icon: nil)
            ),
            PluginListingDTO(
                packageName: "@community/guard-mw",
                name: "Prompt Guard",
                icon: nil,
                providers: nil,
                community: true,
                replaces: nil,
                kind: "middleware",
                summary: ["zh": "请求审计与限流网关中间件"],
                npm: PluginNPMDTO(version: "0.9.1", description: nil, publisher: "alice", license: "Apache-2.0", homepage: nil, repository: nil, weekly: 840, icon: nil)
            ),
            PluginListingDTO(
                packageName: "@community/mcp-search",
                name: "Deep Search Tools",
                icon: nil,
                providers: nil,
                community: true,
                replaces: nil,
                kind: "tools",
                summary: ["zh": "为所有智能体提供联网检索 MCP 工具"],
                npm: PluginNPMDTO(version: "2.1.0", description: nil, publisher: "bob", license: "MIT", homepage: nil, repository: nil, weekly: 1500, icon: nil)
            ),
        ]
        vm.pluginCounts = [
            "@magpie/workbuddy": PluginStatCountDTO(users: 1420, likes: 88),
            "@community/guard-mw": PluginStatCountDTO(users: 310, likes: 120),
            "@community/mcp-search": PluginStatCountDTO(users: 680, likes: 45),
        ]

        // 综合热度默认按 users 排序
        let byPopular = vm.filteredListings(search: "", kind: .all, sort: .popular)
        XCTAssertEqual(byPopular.map(\.packageName), ["@magpie/workbuddy", "@community/mcp-search", "@community/guard-mw"])

        // 按点赞排序
        let byLikes = vm.filteredListings(search: "", kind: .all, sort: .likes)
        XCTAssertEqual(byLikes.first?.packageName, "@community/guard-mw")

        // 按中间件分类过滤
        let onlyMW = vm.filteredListings(search: "", kind: .middleware, sort: .popular)
        XCTAssertEqual(onlyMW.map(\.packageName), ["@community/guard-mw"])

        // 每日精选优先挑选未安装的社区插件
        let picks = try XCTUnwrap(vm.weeklyPicks(referenceDate: Date(timeIntervalSince1970: 86_400 * 10)))
        XCTAssertEqual(picks.featured.community, true)
        XCTAssertEqual(picks.topUsed.first?.packageName, "@magpie/workbuddy")
        XCTAssertEqual(picks.topLiked.first?.packageName, "@community/guard-mw")
        XCTAssertFalse(picks.usesNpmDownloads)

        // 已安装列表：有更新排最前，禁用排最后
        vm.plugins = [
            PluginEntryDTO(spec: "@community/guard-mw", name: "Prompt Guard", version: "0.9.1", off: true, isMiddleware: true, packageName: "@community/guard-mw"),
            PluginEntryDTO(spec: "@magpie/workbuddy", name: "WorkBuddy", version: "1.4.0", latest: "1.4.2", providers: ["WorkBuddy"], packageName: "@magpie/workbuddy"),
            PluginEntryDTO(spec: "@community/mcp-search", name: "Deep Search Tools", version: "2.1.0", tools: [PluginToolDTO(name: "web_search")], packageName: "@community/mcp-search"),
        ]
        let installedSorted = vm.filteredInstalled(search: "", kind: .all)
        XCTAssertEqual(installedSorted.map(\.spec), ["@magpie/workbuddy", "@community/mcp-search", "@community/guard-mw"])
        XCTAssertEqual(vm.installedKindCounts(search: "")[.middleware], 1)
        XCTAssertEqual(vm.installedKindCounts(search: "")[.tools], 1)
    }
}
