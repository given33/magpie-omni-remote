import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import MagpieOmni

@MainActor
final class EnvAndParityTests: XCTestCase {
    // MARK: - 1. 环境变量校验器与 `.env` 解析测试

    func testLibraryEnvValidatorNameAndValueRules() {
        XCTAssertTrue(LibraryEnvValidator.isValidName("OPENAI_ORG_ID"))
        XCTAssertTrue(LibraryEnvValidator.isValidName("_PRIVATE_FLAG_2"))
        XCTAssertTrue(LibraryEnvValidator.isValidName("a"))

        XCTAssertFalse(LibraryEnvValidator.isValidName(""))
        XCTAssertFalse(LibraryEnvValidator.isValidName("1INVALID_START"))
        XCTAssertFalse(LibraryEnvValidator.isValidName("HAS-HYPHEN"))
        XCTAssertFalse(LibraryEnvValidator.isValidName("HAS SPACE"))
        XCTAssertFalse(LibraryEnvValidator.isValidName(String(repeating: "A", count: 129)))

        XCTAssertTrue(LibraryEnvValidator.isValidValue(""))
        XCTAssertTrue(LibraryEnvValidator.isValidValue("https://example.example.invalid/v1"))
        XCTAssertFalse(LibraryEnvValidator.isValidValue("bad\0nul"))
        XCTAssertFalse(LibraryEnvValidator.isValidValue(String(repeating: "x", count: 8193)))
    }

    func testParseDotEnvLinesSupportsExportQuotesCommentsAndDedupes() {
        let raw = """
        # Comment line
        OPENAI_ORG_ID=org-demo-1
        export ANTHROPIC_CUSTOM_HEADERS="x-team: core"
        SINGLE_QUOTED='hello world # keep hash'
        UNQUOTED_WITH_COMMENT=value_123 # trailing comment
        123_INVALID=ignored
        OPENAI_ORG_ID=org-demo-override
        EMPTY_VAL=
        """

        let pairs = LibraryEnvValidator.parseEnvLines(raw)
        let dict = Dictionary(pairs.map { ($0.key, $0.value) }, uniquingKeysWith: { _, latest in latest })
        XCTAssertEqual(dict.count, pairs.count)

        XCTAssertEqual(pairs.count, 5)
        XCTAssertEqual(dict["OPENAI_ORG_ID"], "org-demo-override")
        XCTAssertEqual(dict["ANTHROPIC_CUSTOM_HEADERS"], "x-team: core")
        XCTAssertEqual(dict["SINGLE_QUOTED"], "hello world # keep hash")
        XCTAssertEqual(dict["UNQUOTED_WITH_COMMENT"], "value_123")
        XCTAssertEqual(dict["EMPTY_VAL"], "")
        XCTAssertNil(dict["123_INVALID"])
    }

    func testParseDotEnvQuotedValuesWithTrailingCommentsAndEscapes() {
        let raw = #"""
        API_KEY="test-env-key-placeholder" # comment
        HASH_IN_DOUBLE="sec#ret" # comment
        SINGLE_WITH_NOTE='val#1' # note
        PLAIN=abc # comment
        PLAIN_TAB=abc	# tab comment
        URL_WITH_ANCHOR=https://example.invalid/docs#section # trailing comment
        ESCAPED_DOUBLE="line1\nline2\t\"quoted\"\\tail" # inline comment
        LITERAL_SINGLE='keep \n and \" verbatim' # inline comment
        EMPTY_AFTER_SPACE= # only comment
        EMPTY_IMMEDIATE_HASH=# only comment
        export	TAB_EXPORT="exported-ok"#tight-comment
        UNCLOSED_DOUBLE="missing-end
        UNCLOSED_SINGLE='missing-end
        TRAILING_JUNK="test-env-key-placeholder" unexpected_token
        """#

        let pairs = LibraryEnvValidator.parseEnvLines(raw)
        let dict = Dictionary(pairs.map { ($0.key, $0.value) }, uniquingKeysWith: { _, latest in latest })
        XCTAssertEqual(dict.count, pairs.count)

        XCTAssertEqual(dict["API_KEY"], "test-env-key-placeholder")
        XCTAssertEqual(dict["HASH_IN_DOUBLE"], "sec#ret")
        XCTAssertEqual(dict["SINGLE_WITH_NOTE"], "val#1")
        XCTAssertEqual(dict["PLAIN"], "abc")
        XCTAssertEqual(dict["PLAIN_TAB"], "abc")
        XCTAssertEqual(dict["URL_WITH_ANCHOR"], "https://example.invalid/docs#section")
        XCTAssertEqual(dict["ESCAPED_DOUBLE"], "line1\nline2\t\"quoted\"\\tail")
        XCTAssertEqual(dict["LITERAL_SINGLE"], #"keep \n and \" verbatim"#)
        XCTAssertEqual(dict["EMPTY_AFTER_SPACE"], "")
        XCTAssertEqual(dict["EMPTY_IMMEDIATE_HASH"], "")
        XCTAssertEqual(dict["TAB_EXPORT"], "exported-ok")
        XCTAssertNil(dict["UNCLOSED_DOUBLE"])
        XCTAssertNil(dict["UNCLOSED_SINGLE"])
        XCTAssertNil(dict["TRAILING_JUNK"])
    }

    func testAgentsHeterogeneousRoutesAndModelPickerOwnFieldResolution() async throws {
        var path = NavigationPath()
        path.append(AgentRoute(id: "claude"))
        path.append(PickerRoute(agentID: "claude", fieldKey: "model"))
        path.append(AgentModelsRoute(agentID: "claude"))
        XCTAssertEqual(path.count, 3)

        let stateJSON = """
        {
          "agents": [
            {
              "id": "claude",
              "name": "Claude Code",
              "icon": "claudecode-color",
              "fields": [
                {
                  "key": "model",
                  "label": "Model",
                  "value": "claude-sonnet-4-6",
                  "options": [
                    {"value": "claude-opus-4-6", "label": "Claude Opus 4.6"},
                    {"value": "claude-sonnet-4-6", "label": "Claude Sonnet 4.6"}
                  ]
                }
              ],
              "own": [
                {"key": "subagent_model", "label": "Subagent Model", "value": "claude-haiku-4-5"}
              ]
            }
          ]
        }
        """.data(using: .utf8)!
        let app = AppModel()
        app.apply(try JSONDecoder().decode(StateDTO.self, from: stateJSON))
        XCTAssertEqual(app.state?.agents.first?.own?.first?.label, "Subagent Model")

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.isHidden = false
        defer {
            unsetenv("MAGPIE_DEV_AGENT_ID")
            unsetenv("MAGPIE_DEV_PICKER_FIELD")
            window.rootViewController = nil
            window.isHidden = true
        }

        // 1. 验证 AgentsView 真实异构 NavigationStack：推入 AgentDetailView -> ModelPickerView 并正常返回
        setenv("MAGPIE_DEV_AGENT_ID", "claude", 1)
        setenv("MAGPIE_DEV_PICKER_FIELD", "model", 1)
        let agentsHost = UIHostingController(rootView: AgentsView().environment(app))
        window.rootViewController = agentsHost
        agentsHost.view.frame = window.bounds
        agentsHost.view.setNeedsLayout()
        agentsHost.view.layoutIfNeeded()

        try await Task.sleep(for: .milliseconds(700))
        agentsHost.view.layoutIfNeeded()

        let agentsNav = try XCTUnwrap(Self.findNavigationController(in: agentsHost))
        XCTAssertEqual(agentsNav.viewControllers.count, 3)
        XCTAssertEqual(agentsNav.topViewController?.navigationItem.title, "Model")

        _ = agentsNav.popViewController(animated: false)
        try await Task.sleep(for: .milliseconds(100))
        agentsHost.view.layoutIfNeeded()
        XCTAssertEqual(agentsNav.viewControllers.count, 2)
        XCTAssertEqual(agentsNav.topViewController?.navigationItem.title, "Claude Code")

        // 2. 验证 own 高级字段在 ModelPickerView 中可正常匹配标题
        let host = UIHostingController(
            rootView: NavigationStack {
                ModelPickerView(agentID: "claude", fieldKey: "subagent_model")
            }
            .environment(app)
        )
        window.rootViewController = host
        host.view.frame = window.bounds
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        XCTAssertEqual(Self.findNavigationController(in: host)?.topViewController?.navigationItem.title, "Subagent Model")

        // 3. 验证新建 Subagent 面板（初始空绑定）挂载正常且支持自由展开折叠组
        let subagentHost = UIHostingController(
            rootView: LibrarySubagentEditorSheet(
                existing: nil,
                subagentAgents: [LibrarySubagentAgentDTO(id: "claude", dir: "~/.claude/agents")],
                subagentModels: [LibrarySubagentModelDTO(id: "claude-opus-4-6", name: "Claude Opus 4.6")],
                availableSkills: ["swift-concurrency"],
                availableMCPs: ["github"],
                displayName: { $0 },
                displayIcon: { _ in nil },
                onSave: { _, _, _, _, _, _, _, _, _, _, _, _ in (true, nil) },
                onDelete: { _ in true }
            )
        )
        window.rootViewController = subagentHost
        subagentHost.view.frame = window.bounds
        subagentHost.view.setNeedsLayout()
        subagentHost.view.layoutIfNeeded()
    }

    private static func findNavigationController(in vc: UIViewController) -> UINavigationController? {
        if let nav = vc as? UINavigationController { return nav }
        for child in vc.children {
            if let found = findNavigationController(in: child) { return found }
        }
        return nil
    }

    func testEditableKeyValuePairRoundTrip() {
        let source = ["B_KEY": "val2", "A_KEY": "val1"]
        var pairs = EditableKeyValuePair.fromDictionary(source)
        XCTAssertEqual(pairs.map(\.key), ["A_KEY", "B_KEY"])
        XCTAssertFalse(pairs[0].isRevealed)

        pairs.append(EditableKeyValuePair(key: "   ", value: "ignored"))
        pairs.append(EditableKeyValuePair(key: "C_KEY", value: "${SHARED_VAR}"))

        let rebuilt = EditableKeyValuePair.toDictionary(pairs)
        XCTAssertEqual(rebuilt.count, 3)
        XCTAssertEqual(rebuilt["C_KEY"], "${SHARED_VAR}")
    }

    func testMCPArgumentSerializerPreservesBoundariesAcrossRoundTrip() {
        let complexArgs = [
            "-y",
            "@modelcontextprotocol/server-filesystem",
            "/workspace/Project Files",
            "",
            #"arg "with" quotes"#,
            #"C:\Program Files\MCP\server.js"#,
            "multi\nline\targ"
        ]
        let encoded = MCPArgumentSerializer.format(complexArgs)
        XCTAssertEqual(MCPArgumentSerializer.parse(encoded), complexArgs)

        // 手输单引号与反斜杠转义空格同样支持
        let manual = #"-y '/workspace/My Vault' /workspace/Other\ Folder"#
        XCTAssertEqual(
            MCPArgumentSerializer.parse(manual),
            ["-y", "/workspace/My Vault", "/workspace/Other Folder"]
        )
    }

    func testInstructionsDraftSurvivesLibraryTabChangesAndUnrelatedRevisions() throws {
        let json = """
        {
          "instructions": {
            "shared": "Initial server instructions",
            "agents": [{"agent": "claude", "name": "Claude Code", "on": true}]
          }
        }
        """.data(using: .utf8)!
        let vm = LibraryViewModel()
        vm.library = try JSONDecoder().decode(LibraryDTO.self, from: json)
        vm.revision = 1
        vm.primeInstructionsIfNeeded()
        XCTAssertEqual(vm.instructionsDraft, "Initial server instructions")
        XCTAssertEqual(vm.instructionAgentsDraft, ["claude"])

        // 用户修改草稿后切换到其他分区再切回（甚至期间其他分区触发了无关 revision 递增）
        vm.instructionsDraft = "Edited draft before saving"
        vm.primeInstructionsIfNeeded()
        XCTAssertEqual(vm.instructionsDraft, "Edited draft before saving")

        vm.revision = 2
        vm.primeInstructionsIfNeeded()
        XCTAssertEqual(vm.instructionsDraft, "Edited draft before saving")

        // 当服务端 instructions 真正发生外部变更时，正常同步最新内容
        let updatedJSON = """
        {
          "instructions": {
            "shared": "Externally updated instructions",
            "agents": [{"agent": "claude", "name": "Claude Code", "on": true}]
          }
        }
        """.data(using: .utf8)!
        vm.library = try JSONDecoder().decode(LibraryDTO.self, from: updatedJSON)
        vm.revision = 3
        vm.primeInstructionsIfNeeded()
        XCTAssertEqual(vm.instructionsDraft, "Externally updated instructions")
    }

    // MARK: - 2. Library v0.1.5202+ 全量模型解码与旧版向后兼容

    func testDecodeLatestUpstreamLibraryPayload() throws {
        let json = """
        {
          "agents": [
            {"id": "claude", "name": "Claude Code", "icon": "claudecode-color"},
            {"id": "codex", "name": "Codex", "icon": "codex"},
            {"id": "cursor", "name": "Cursor", "noEnvRefs": true}
          ],
          "env": [
            {
              "name": "MAGPIE_DEMO_FLAG",
              "value": "enabled",
              "agents": ["claude", "codex"],
              "problems": {"pi": "permission denied"}
            }
          ],
          "envAgents": [
            {"id": "claude", "file": "~/.claude/settings.json"},
            {"id": "codex", "file": "~/.codex/config.toml"},
            {"id": "cursor", "no": "Agent config does not support env"}
          ],
          "rules": [
            {
              "name": "swift-concurrency",
              "paths": ["**/*.swift", "Tests/**"],
              "body": "Always annotate UI models with @MainActor.",
              "agents": ["claude", "cursor"]
            }
          ],
          "ruleAgents": [
            {"id": "claude", "dir": "~/.claude/rules", "paths": true},
            {"id": "codex", "no": "Single AGENTS.md only"}
          ],
          "commands": [
            {
              "name": "ship",
              "description": "Run tests and prepare PR",
              "prompt": "Run xcodebuild test for $ARGUMENTS",
              "agents": ["claude"]
            }
          ],
          "commandAgents": [
            {"id": "claude", "dir": "~/.claude/commands", "args": true}
          ],
          "subagents": [
            {
              "name": "reviewer",
              "description": "Strict code reviewer",
              "prompt": "Check stack footprint and concurrency.",
              "model": "claude-opus-4-6",
              "effort": "high",
              "skills": ["swift-concurrency"],
              "mcp": ["github"],
              "agents": ["claude", "codex"],
              "shape": "claude",
              "front": [
                {"key": "maxTurns", "yaml": "maxTurns: 12"},
                {"key": "permissionMode", "yaml": "permissionMode: plan"}
              ],
              "frontLeft": ["codex"]
            }
          ],
          "subagentAgents": [
            {"id": "claude", "models": true, "efforts": ["low", "medium", "high"], "skills": true, "mcp": true}
          ],
          "subagentModels": [
            {"id": "claude-opus-4-6", "label": "Claude Opus 4.6"}
          ],
          "hooks": [
            {
              "name": "notify-done",
              "description": "Play bell when turn finishes",
              "event": "turn-end",
              "matcher": "",
              "command": "afplay /System/Library/Sounds/Glass.aiff",
              "timeout": 10,
              "agents": ["claude"]
            }
          ],
          "hookAgents": [
            {"id": "claude", "events": ["session-start", "before-tool", "after-tool", "turn-end"]}
          ],
          "foundHooks": [
            {
              "key": "claude:turn-end:0",
              "agent": "claude",
              "event": "turn-end",
              "commands": ["echo ok"],
              "file": "~/.claude/settings.json",
              "hook": {
                "name": "echo-ok",
                "event": "turn-end",
                "command": "echo ok",
                "agents": ["claude"]
              }
            }
          ],
          "servers": [
            {
              "name": "github",
              "transport": "stdio",
              "command": "npx",
              "args": ["-y", "@modelcontextprotocol/server-github"],
              "env": {"GITHUB_TOKEN": "${GH_PAT}"},
              "off": true,
              "local": true,
              "startupTimeout": 15,
              "callTimeout": 60,
              "agents": ["claude"]
            },
            {
              "name": "remote-docs",
              "transport": "http",
              "url": "https://mcp.example.invalid/sse",
              "headers": {"Authorization": "Bearer ${DOCS_TOKEN}"},
              "agents": ["claude", "codex"]
            }
          ],
          "foundServers": [
            {
              "server": {"name": "sqlite", "transport": "stdio", "command": "uvx", "args": ["mcp-server-sqlite"]},
              "own": false
            }
          ],
          "skills": [
            {
              "name": "orca-cli",
              "description": "Orca CLI operations",
              "router": "direct",
              "behind": ["main"],
              "agents": ["claude"]
            }
          ],
          "newFoundSkills": ["brandkit", "minimalist-ui"],
          "foundSkills": [
            {"name": "brandkit", "description": "Brand guidelines", "agents": ["claude"]},
            {"name": "legacy-skill", "description": "External skill", "agents": ["codex"]}
          ],
          "mcpHub": true,
          "hubAllTools": false,
          "hubCode": true,
          "skillRouter": true,
          "autoUpdateSkills": true
        }
        """.data(using: .utf8)!

        let dto = try JSONDecoder().decode(LibraryDTO.self, from: json)
        XCTAssertEqual(dto.env?.count, 1)
        XCTAssertEqual(dto.env?.first?.name, "MAGPIE_DEMO_FLAG")
        XCTAssertEqual(dto.env?.first?.agents, ["claude", "codex"])
        XCTAssertEqual(dto.envAgents?.filter(\.isSupported).map(\.id), ["claude", "codex"])

        XCTAssertEqual(dto.rules?.first?.paths, ["**/*.swift", "Tests/**"])
        XCTAssertEqual(dto.commands?.first?.name, "ship")

        let sub = try XCTUnwrap(dto.subagents?.first)
        XCTAssertEqual(sub.shape, "claude")
        XCTAssertEqual(sub.front?.count, 2)
        XCTAssertEqual(sub.frontText, "maxTurns: 12\npermissionMode: plan")
        XCTAssertEqual(sub.frontLeft, ["codex"])

        XCTAssertEqual(dto.hooks?.first?.event, "turn-end")
        XCTAssertTrue(dto.foundHooks?.first?.canImport == true)

        let stdioServer = try XCTUnwrap(dto.servers?.first)
        XCTAssertTrue(stdioServer.isPaused)
        XCTAssertEqual(stdioServer.local, true)
        XCTAssertEqual(stdioServer.envCount, 1)
        XCTAssertEqual(stdioServer.env?["GITHUB_TOKEN"], "${GH_PAT}")

        let httpServer = try XCTUnwrap(dto.servers?.last)
        XCTAssertEqual(httpServer.headerCount, 1)
        XCTAssertTrue(httpServer.isRemote)

        XCTAssertTrue(dto.skills?.first?.isDirectRouter == true)
        XCTAssertEqual(dto.newFoundSkills, ["brandkit", "minimalist-ui"])
        XCTAssertEqual(dto.autoUpdateSkills, true)
    }

    func testDecodeLegacyLibraryPayloadGracefullyDegrades() throws {
        // 模拟旧版 0.1.4989 返回（无 env / rules / commands / subagents / hooks）
        let legacyJSON = """
        {
          "agents": [{"id": "claude", "name": "Claude Code"}, {"id": "codex", "name": "Codex"}],
          "servers": [{"name": "fs", "transport": "stdio", "command": "npx", "args": ["mcp-fs"]}],
          "skills": [{"name": "demo", "description": "Demo skill"}]
        }
        """.data(using: .utf8)!

        let dto = try JSONDecoder().decode(LibraryDTO.self, from: legacyJSON)
        XCTAssertNil(dto.env)
        XCTAssertNil(dto.rules)
        XCTAssertNil(dto.commands)
        XCTAssertNil(dto.subagents)
        XCTAssertNil(dto.hooks)

        let vm = LibraryViewModel()
        vm.library = dto
        // 旧版未返回 envAgents 时平滑回退到已知支持列表
        XCTAssertEqual(vm.resolvedEnvAgents.map(\.id), ["claude", "codex"])
    }

    // MARK: - 3. Agent 插件自定义设置、遥测与会话子代理汇总测试

    func testDecodeAgentPluginSettingsTelemetryAndIsolation() throws {
        let json = """
        {
          "id": "custom-plug",
          "name": "Custom Agent",
          "icon": "terminal",
          "through": "failover",
          "telemetry": {
            "off": true,
            "keys": ["DISABLE_TELEMETRY", "DO_NOT_TRACK"],
            "file": "~/.custom/config.json"
          },
          "isolated": {
            "on": true,
            "claude": true,
            "claudeDir": "~/Library/Application Support/Claude Magpie"
          },
          "fields": [
            {
              "key": "auto_approve",
              "label": "Auto Approve",
              "value": "true",
              "setting": {
                "type": "toggle",
                "label": "Auto Approve",
                "labels": {"zh": "自动批准", "en": "Auto Approve"},
                "default": "false"
              }
            },
            {
              "key": "approval_policy",
              "label": "Policy",
              "value": "",
              "setting": {
                "type": "choice",
                "label": "Approval Policy",
                "default": "on-request",
                "advanced": true,
                "options": [
                  {"value": "on-request", "label": "On Request", "labels": {"zh": "按需询问"}},
                  {"value": "never", "label": "Never"}
                ]
              }
            }
          ]
        }
        """.data(using: .utf8)!

        let agent = try JSONDecoder().decode(AgentDTO.self, from: json)
        XCTAssertEqual(agent.through, "failover")
        XCTAssertEqual(agent.telemetry?.off, true)
        XCTAssertEqual(agent.telemetry?.keys?.count, 2)
        XCTAssertEqual(agent.isolated?.on, true)
        XCTAssertEqual(agent.isolated?.claude, true)

        let toggleField = try XCTUnwrap(agent.fields.first)
        XCTAssertTrue(toggleField.setting?.isToggle == true)
        XCTAssertTrue(toggleField.boolValue)

        let choiceField = try XCTUnwrap(agent.fields.last)
        XCTAssertTrue(choiceField.setting?.isChoice == true)
        XCTAssertEqual(choiceField.effectiveValue, "on-request")
        XCTAssertEqual(choiceField.setting?.advanced, true)
    }

    func testFieldSettingAndOptionLocalizedLabelsRespectPreferredLanguage() {
        let setting = FieldSettingDTO(
            type: "choice",
            label: "Fallback Approval",
            labels: [
                "zh-Hant": "自動批准",
                "zh": "自动批准",
                "ja": "自動承認",
                "en": "Auto Approve"
            ],
            defaultValue: "on-request",
            advanced: false,
            options: nil
        )

        XCTAssertEqual(setting.localizedLabel(preferredLanguage: "zh-Hant-TW"), "自動批准")
        XCTAssertEqual(setting.localizedLabel(preferredLanguage: "zh_HK"), "自動批准")
        XCTAssertEqual(setting.localizedLabel(preferredLanguage: "zh-Hans-CN"), "自动批准")
        XCTAssertEqual(setting.localizedLabel(preferredLanguage: "ja-JP"), "自動承認")
        XCTAssertEqual(setting.localizedLabel(preferredLanguage: "en-US"), "Auto Approve")
        XCTAssertEqual(setting.localizedLabel(preferredLanguage: "fr-FR"), "Fallback Approval")

        // 当插件仅提供中文翻译但默认 label 为英文时，英文系统回退到 label 而非强制展示中文
        let partialOption = FieldSettingOptionDTO(
            value: "on-request",
            label: "On Request",
            labels: ["zh": "按需询问"]
        )
        XCTAssertEqual(partialOption.localizedLabel(preferredLanguage: "en-US"), "On Request")
        XCTAssertEqual(partialOption.localizedLabel(preferredLanguage: "ja-JP"), "On Request")
        XCTAssertEqual(partialOption.localizedLabel(preferredLanguage: "zh-Hans-CN"), "按需询问")
        XCTAssertEqual(partialOption.localizedLabel(preferredLanguage: "zh-Hant-TW"), "按需询问")

        let bareOption = FieldSettingOptionDTO(value: "never", label: nil, labels: nil)
        XCTAssertEqual(bareOption.localizedLabel(preferredLanguage: "en-US"), "never")
    }

    func testDecodeSessionSubagentWholeRollupAndFallback() throws {
        let rollupJSON = """
        {
          "id": "codex-parent-1",
          "agent": "codex",
          "name": "Codex",
          "icon": "codex",
          "title": "Implement full-chain env parity",
          "cwd": "/workspace/project",
          "resume": "codex resume codex-parent-1",
          "input": 10000,
          "output": 2000,
          "cost": 0.15,
          "subagents": [
            {"id": "sub-a", "title": "Audit Go handlers", "kind": "explorer"},
            {"id": "sub-b", "title": "Run XCTest", "kind": "worker"}
          ],
          "whole": {
            "input": 45000,
            "output": 8000,
            "cache_read": 12000,
            "cache_write": 3000,
            "cost": 0.68,
            "subagents": 3,
            "models": [
              {"model": "gpt-5.4", "input": 45000, "output": 8000, "cost": 0.68, "priced": true}
            ]
          }
        }
        """.data(using: .utf8)!

        let session = try JSONDecoder().decode(SessionDTO.self, from: rollupJSON)
        XCTAssertEqual(session.effectiveCost, 0.68, accuracy: 0.0001)
        XCTAssertEqual(session.totalTokens, 68_000)
        XCTAssertEqual(session.subagentCount, 3)
        XCTAssertEqual(session.subagents?.count, 2)
        XCTAssertEqual(session.resume, "codex resume codex-parent-1")
        XCTAssertEqual(session.cwd, "/workspace/project")

        // 旧版无 `whole` 字段时回退到自身 input/output/cost
        let plainJSON = """
        {
          "id": "claude-1",
          "agent": "claude",
          "input": 4000,
          "output": 1000,
          "cost": 0.04
        }
        """.data(using: .utf8)!
        let plain = try JSONDecoder().decode(SessionDTO.self, from: plainJSON)
        XCTAssertEqual(plain.effectiveCost, 0.04, accuracy: 0.0001)
        XCTAssertEqual(plain.totalTokens, 5000)
        XCTAssertEqual(plain.subagentCount, 0)
    }

    func testBiliUpdateDetectionAndProbeDecoding() throws {
        let biliJSON = """
        {
          "path": "/opt/homebrew/bin/bili",
          "version": "0.4.1",
          "latest": "0.4.3"
        }
        """.data(using: .utf8)!
        let bili = try JSONDecoder().decode(BiliViewDTO.self, from: biliJSON)
        XCTAssertTrue(bili.hasUpdate)

        let upToDateJSON = """
        {"path": "/opt/homebrew/bin/bili", "version": "0.4.3", "latest": "0.4.3"}
        """.data(using: .utf8)!
        let upToDate = try JSONDecoder().decode(BiliViewDTO.self, from: upToDateJSON)
        XCTAssertFalse(upToDate.hasUpdate)

        let mcpCheckJSON = """
        {
          "servers": {
            "github": {"ok": true, "tools": ["create_pull_request", "get_issue"]}
          }
        }
        """.data(using: .utf8)!
        let check = try JSONDecoder().decode(LibraryMCPCheckEnvelopeDTO.self, from: mcpCheckJSON)
        XCTAssertEqual(check.servers?["github"]?.ok, true)
        XCTAssertEqual(check.servers?["github"]?.tools?.count, 2)
    }

    func testMCPServerEnvVarReferenceExtractionAndRTKDualSchema() throws {
        let serverJSON = """
        {
          "name": "custom-http",
          "transport": "http",
          "url": "https://mcp.example.invalid/v1",
          "headers": {
            "Authorization": "Bearer ${API_TOKEN}",
            "X-Org": "${ORG_ID}-prod"
          },
          "env": {
            "FALLBACK_KEY": "${API_TOKEN}"
          }
        }
        """.data(using: .utf8)!
        let server = try JSONDecoder().decode(LibraryServerDTO.self, from: serverJSON)
        XCTAssertEqual(server.referencedEnvNames, ["API_TOKEN", "ORG_ID"])

        // 0.1.5079+ RTK 返回 `{ id, name, icon, on }`
        let modernRTKJSON = """
        {
          "install": "brew install rtk",
          "url": "https://registry.example.invalid/rtk",
          "agents": [{"id": "claude", "name": "Claude Code", "icon": "claudecode-color", "on": false}]
        }
        """.data(using: .utf8)!
        let modernRTK = try JSONDecoder().decode(RTKViewDTO.self, from: modernRTKJSON)
        XCTAssertNil(modernRTK.path)
        XCTAssertEqual(modernRTK.agents?.first?.agent, "claude")
        XCTAssertEqual(modernRTK.agents?.first?.displayName, "Claude Code")
        XCTAssertEqual(modernRTK.agents?.first?.displayIcon, "claudecode-color")

        // 旧版 RTK 返回 `{ agent, on }`
        let legacyRTKJSON = """
        {"path": "/opt/homebrew/bin/rtk", "agents": [{"agent": "codex", "on": true}]}
        """.data(using: .utf8)!
        let legacyRTK = try JSONDecoder().decode(RTKViewDTO.self, from: legacyRTKJSON)
        XCTAssertEqual(legacyRTK.agents?.first?.agent, "codex")
        XCTAssertEqual(legacyRTK.agents?.first?.displayName, "codex")
        XCTAssertEqual(legacyRTK.agents?.first?.on, true)
    }

    // MARK: - 4. 全局计价货币（USD / CNY + fx.rate）与响应式状态流测试

    func testGlobalCurrencyConversionSymbolIconsAndReactiveStateSync() throws {
        let suiteName = "app.magpie.tests.currency.\(UUID().uuidString)"
        let isolatedDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }

        let app = AppModel(defaults: isolatedDefaults)

        // 1. 默认未加载时使用 USD 兜底
        XCTAssertFalse(app.currency.isCNY)
        XCTAssertEqual(app.currency.symbol, "$")
        XCTAssertEqual(app.currency.signIcon, "dollarsign")
        XCTAssertEqual(app.currency.circleIcon, "dollarsign.circle")
        XCTAssertEqual(app.currency.circleFillIcon, "dollarsign.circle.fill")

        let usage = UsageDTO(cost: 14.75)
        XCTAssertEqual(usage.formattedCost(in: app.currency), "$14.75")

        // 2. 当设置为 CNY（含大小写空白兼容）且 state 携带 fx.rate 时，自动换算人民币并切换 ¥ 图标
        let cnyStateJSON = """
        {
          "agents": [],
          "fx": {"rate": 6.6639, "at": "2026-12-01T00:00:00Z", "stale": false},
          "settings": {"currency": " CNY "}
        }
        """.data(using: .utf8)!
        app.apply(try JSONDecoder().decode(StateDTO.self, from: cnyStateJSON))

        XCTAssertTrue(app.currency.isCNY)
        XCTAssertEqual(app.currency.symbol, "¥")
        XCTAssertEqual(app.currency.signIcon, "yensign")
        XCTAssertEqual(app.currency.circleIcon, "yensign.circle")
        XCTAssertEqual(app.currency.circleFillIcon, "yensign.circle.fill")
        // 14.75 * 6.6639 = 98.292525 -> ¥98.29
        XCTAssertEqual(usage.formattedCost(in: app.currency), "¥98.29")

        // 单条会话（含 whole 子代理汇总费用）与网关预算同步换算
        let sessionJSON = """
        {
          "id": "s-1",
          "agent": "claude",
          "cost": 0.10,
          "whole": {"input": 1000, "output": 500, "cost": 1.50, "subagents": 2}
        }
        """.data(using: .utf8)!
        let session = try JSONDecoder().decode(SessionDTO.self, from: sessionJSON)
        XCTAssertEqual(session.formattedCost(in: app.currency), "¥10.00")
        XCTAssertEqual(session.formattedCost(in: .usd), "$1.50")

        let limit = GatewayLimitDTO(period: "day", tokens: 100_000, cost: 1.50)
        XCTAssertEqual(limit.capDescription(in: app.currency), "100.0 K + ¥10.00")

        let limitUsage = GatewayLimitUsageDTO(
            period: "day",
            cost: 0.30,
            costLimit: 1.50,
            costLeft: 1.20
        )
        XCTAssertEqual(limitUsage.compactDescription(in: app.currency), "¥2.00 / ¥10.00")
        XCTAssertEqual(limitUsage.costLeftDescription(in: app.currency), "¥8.00 / ¥10.00")
        XCTAssertEqual(RoutingFormat.cost(0.05, in: app.currency), "¥0.333")

        // 原生账户余额字符串（如 DeepSeek 人民币余额）保持原样，不二次乘以汇率
        let nativeQuota = QuotaItemDTO(provider: "deepseek", name: "DeepSeek", balance: "¥1341.80")
        XCTAssertEqual(nativeQuota.balance, "¥1341.80")

        // 3. 在设置页将货币切回 USD 时，syncSettings 立即驱动全局状态切回美元
        let usdSettingsJSON = """
        {"currency": "usd", "fx": {"rate": 6.80, "stale": false}}
        """.data(using: .utf8)!
        let usdSettings = try JSONDecoder().decode(SettingsDTO.self, from: usdSettingsJSON)
        app.syncSettings(usdSettings)
        XCTAssertFalse(app.currency.isCNY)
        XCTAssertEqual(usage.formattedCost(in: app.currency), "$14.75")
        XCTAssertEqual(app.cachedFXRate, 6.80)

        // 4. 再次切回 cny（即使某次局部 state 未带 fx，也能命中 cachedFXRate = 6.80）
        let partialCNYState = StateDTO(agents: [], settings: SettingsDTO(currency: "cny"), fx: nil)
        app.apply(partialCNYState)
        XCTAssertTrue(app.currency.isCNY)
        XCTAssertEqual(usage.formattedCost(in: app.currency), "¥100.30")

        // 5. 若全新实例既无服务端 fx.rate 也无缓存汇率（rate <= 0），安全回退显示美元而非错误符号
        let coldCurrency = MagpieCurrency(currencyCode: "cny", fxRate: 0)
        XCTAssertFalse(coldCurrency.isCNY)
        XCTAssertEqual(coldCurrency.formatSummary(14.75), "$14.75")
    }

    func testGroupMemberOrderSheetMountsCleanly() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.isHidden = false
        defer {
            window.rootViewController = nil
            window.isHidden = true
        }

        let members = [
            GroupMemberDTO(id: "anthropic/claude-opus-4-6", ready: true, provider: "anthropic", name: "Anthropic", icon: "anthropic", model: "claude-opus-4-6"),
            GroupMemberDTO(id: "openrouter/claude-opus-4-6", ready: true, provider: "openrouter", name: "OpenRouter", icon: "openrouter", model: "claude-opus-4-6")
        ]
        let sheet = GroupMemberOrderSheet(
            groupName: "Claude Opus 4.6",
            initialMembers: members.map(\.id),
            memberInfo: members,
            modelCatalog: [],
            matchedIDs: ["openrouter/claude-opus-4-6"],
            offIDs: [],
            weights: ["anthropic/claude-opus-4-6": 2],
            isAutoOrigin: true,
            mode: .draft { _ in }
        )
        let host = UIHostingController(rootView: sheet)
        window.rootViewController = host
        host.view.frame = window.bounds
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        XCTAssertGreaterThan(host.view.bounds.height, 0)
    }

    func testAgentModelsFilteredSubsetMoveAndAppModelApplyAgentOrderAndMagpieOrderSheet() throws {
        // 1. AgentModelsViewModel 搜索子集拖动：仅调整匹配槽位，非匹配模型位置保持不动
        let vm = AgentModelsViewModel()
        let modelsJSON = """
        [
          {"id": "anthropic/claude-opus", "name": "Claude Opus", "provider": "anthropic"},
          {"id": "openai/gpt-5", "name": "GPT-5", "provider": "openai"},
          {"id": "anthropic/claude-sonnet", "name": "Claude Sonnet", "provider": "anthropic"},
          {"id": "deepseek/v4", "name": "DeepSeek V4", "provider": "deepseek"},
          {"id": "anthropic/claude-haiku", "name": "Claude Haiku", "provider": "anthropic"}
        ]
        """.data(using: .utf8)!
        vm.models = try JSONDecoder().decode([AgentModelDTO].self, from: modelsJSON)
        vm.ordered = vm.models.map(\.id)

        // 搜索 "claude" 时的可见子集：idx 0=opus, 1=sonnet, 2=haiku；将 idx 2 (haiku) 拖到 idx 0
        let visible = ["anthropic/claude-opus", "anthropic/claude-sonnet", "anthropic/claude-haiku"]
        vm.moveOrder(from: IndexSet(integer: 2), to: 0, visibleIDs: visible)
        XCTAssertEqual(vm.ordered, [
            "anthropic/claude-haiku",
            "openai/gpt-5",
            "anthropic/claude-opus",
            "deepseek/v4",
            "anthropic/claude-sonnet"
        ])

        // 2. AppModel.applyAgentOrder 即时重排 state.agents 并保留未列出项
        let stateJSON = """
        {
          "agents": [
            {"id": "claude", "name": "Claude Code", "icon": "claudecode-color", "fields": []},
            {"id": "codex", "name": "Codex", "icon": "codex", "fields": []},
            {"id": "cursor", "name": "Cursor", "icon": "cursor", "fields": []}
          ]
        }
        """.data(using: .utf8)!
        let app = AppModel()
        app.apply(try JSONDecoder().decode(StateDTO.self, from: stateJSON))
        app.applyAgentOrder(["codex", "claude"])
        XCTAssertEqual(app.state?.agents.map(\.id), ["codex", "claude", "cursor"])

        // 3. MagpieOrderSheet 真实挂载（含禁用首位警告态）
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.isHidden = false
        defer {
            window.rootViewController = nil
            window.isHidden = true
        }
        let sheet = MagpieOrderSheet(
            title: "调整密钥顺序",
            sectionHeader: "OpenAI",
            footerText: "拖动调整顺序",
            firstItemInvalidMessage: "首位必须启用",
            items: [
                MagpieOrderItem(id: "k-off", title: "备用密钥", subtitle: "sk-***1", systemIcon: "key.fill", isDimmed: true, canBeFirst: false),
                MagpieOrderItem(id: "k-on", title: "主密钥", subtitle: "sk-***2", systemIcon: "key.fill", canBeFirst: true)
            ],
            onSave: { _ in nil }
        )
        let host = UIHostingController(rootView: sheet)
        window.rootViewController = host
        host.view.frame = window.bounds
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        XCTAssertGreaterThan(host.view.bounds.height, 0)
    }
}
