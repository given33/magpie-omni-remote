import XCTest
@testable import MagpieOmni

final class ModelDecodingTests: XCTestCase {
    func testDecodeProviders() throws {
        let json = """
        {
          "providers": [
            {
              "id": "deepseek",
              "name": "DeepSeek",
              "host": "api.deepseek.com",
              "off": false,
              "models": ["deepseek-chat", "deepseek-coder"],
              "keyList": [
                {"id": "k1", "masked": "sk-abc...xyz", "active": true, "on": true}
              ]
            }
          ],
          "presets": [
            {"id": "kimi", "name": "Kimi Code", "kind": "partner", "added": false}
          ]
        }
        """.data(using: .utf8)!

        let res = try JSONDecoder().decode(ProvidersResponseDTO.self, from: json)
        XCTAssertEqual(res.providers.count, 1)
        XCTAssertEqual(res.providers[0].name, "DeepSeek")
        XCTAssertFalse(res.providers[0].isOff)
        XCTAssertEqual(res.providers[0].models?.count, 2)
        XCTAssertEqual(res.providers[0].models?[0].id, "deepseek-chat")
        XCTAssertEqual(res.providers[0].keyList?.count, 1)
        XCTAssertEqual(res.presets?.count, 1)
    }

    func testDecodeProvidersWithObjectModels() throws {
        let json = """
        {
          "providers": [
            {
              "id": "grok",
              "name": "xAI Grok",
              "models": [
                {"id": "grok-4", "name": "Grok 4 (Reasoning)", "on": true},
                {"id": "grok-code", "name": "grok-code", "on": false}
              ]
            }
          ]
        }
        """.data(using: .utf8)!

        let res = try JSONDecoder().decode(ProvidersResponseDTO.self, from: json)
        XCTAssertEqual(res.providers.count, 1)
        let models = res.providers[0].models ?? []
        XCTAssertEqual(models.count, 2)
        XCTAssertEqual(models[0].id, "grok-4")
        XCTAssertEqual(models[0].name, "Grok 4 (Reasoning)")
        XCTAssertEqual(models[0].displayName, "Grok 4 (Reasoning) (grok-4)")
        XCTAssertEqual(models[1].displayName, "grok-code")
    }

    func testDecodeGroups() throws {
        let json = """
        {
          "groups": [
            {
              "id": "g1",
              "ref": "auto/deepseek-v4",
              "name": "DeepSeek V4",
              "routing": "smart",
              "ready": true,
              "members": ["provider1/modelA", "provider2/modelB"]
            },
            {
              "id": "g2",
              "ref": "group/g2",
              "name": "Custom",
              "members": ["provider1/modelA", "provider2/modelB"],
              "unlists": true,
              "off": ["provider1/modelA"],
              "disabled": true
            }
          ],
          "found": true
        }
        """.data(using: .utf8)!

        let res = try JSONDecoder().decode(GroupsResponseDTO.self, from: json)
        XCTAssertEqual(res.groups.count, 2)
        XCTAssertEqual(res.groups[0].name, "DeepSeek V4")
        XCTAssertTrue(res.groups[0].isAuto)
        XCTAssertEqual(res.groups[0].members?.count, 2)
        XCTAssertEqual(res.groups[1].unlists, true)
        XCTAssertEqual(res.groups[1].off, ["provider1/modelA"])
        XCTAssertEqual(res.groups[1].disabled, true)
    }

    func testGroupSaveRequestEncodesUpstreamKeys() throws {
        let request = GroupSaveRequest(
            id: "g2",
            name: "Custom",
            members: ["provider1/modelA"],
            routing: "smart",
            affinity: "",
            unlists: true,
            sink: false,
            keys: nil,
            accounts: nil,
            classifier: nil,
            rules: nil,
            from: nil
        )
        let data = try JSONEncoder().encode(request)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["unlists"] as? Bool, true)
        XCTAssertNil(object["unlisted"])
    }

    func testDecodeUsageAndQuotas() throws {
        let json = """
        {
          "period": "30d",
          "calls": 12050,
          "input": 50000000,
          "output": 1000000,
          "cache_read": 20000000,
          "cost": 15.65
        }
        """.data(using: .utf8)!

        let usage = try JSONDecoder().decode(UsageDTO.self, from: json)
        XCTAssertEqual(usage.calls, 12050)
        XCTAssertEqual(usage.formattedCost, "$15.65")
        XCTAssertEqual(UsageDTO.formatTokens(usage.input ?? 0), "50.00 M")

        let quotaJson = """
        [
          {
            "provider": "codex",
            "name": "Codex",
            "balance": "$20.00",
            "windows": [
              {"name": "30 days", "used": 45.5, "remaining": 54.5}
            ]
          }
        ]
        """.data(using: .utf8)!

        let quotas = try JSONDecoder().decode([QuotaItemDTO].self, from: quotaJson)
        XCTAssertEqual(quotas.count, 1)
        XCTAssertEqual(quotas[0].windows?.first?.percentUsed, 45.5)
    }

    func testDecodeSessions() throws {
        let json = """
        {
          "sessions": [
            {
              "id": "sess-123",
              "agent": "claude",
              "name": "Claude Code",
              "title": "Fix login bug",
              "cost": 0.0521,
              "input": 15000,
              "output": 800,
              "last": "2026-11-14T06:00:00Z"
            }
          ]
        }
        """.data(using: .utf8)!

        let res = try JSONDecoder().decode(SessionsResponseDTO.self, from: json)
        XCTAssertEqual(res.sessions.count, 1)
        XCTAssertEqual(res.sessions[0].displayTitle, "Fix login bug")
        XCTAssertEqual(res.sessions[0].displayAgent, "Claude Code")
    }

    func testDecodeGatewayKeys() throws {
        let json = """
        {
          "keys": [
            {
              "id": "key_abc",
              "name": "Work Laptop",
              "masked": "sk-magpie...99",
              "off": false,
              "admin": "local"
            }
          ]
        }
        """.data(using: .utf8)!

        let res = try JSONDecoder().decode(GatewayKeysResponseDTO.self, from: json)
        XCTAssertEqual(res.keys.count, 1)
        XCTAssertEqual(res.keys[0].displayName, "Work Laptop")
        XCTAssertTrue(res.keys[0].isAdmin)
        XCTAssertFalse(res.keys[0].isOff)
    }

    func testDecodeGatewayKeyLimitUsage() throws {
        let json = """
        {
          "keys": [
            {
              "id": "key_abc",
              "name": "Work Laptop",
              "limit": {"period": "day", "tokens": 2000000},
              "moreLimits": [{"period": "week", "cost": 1.5}],
              "usedAll": [
                {
                  "period": "day",
                  "tokenLimit": 2000000,
                  "tokens": 1200000,
                  "tokensLeft": 800000,
                  "cost": 0.42,
                  "reset": "2026-11-16T00:00:00+08:00",
                  "spent": false
                },
                {
                  "period": "week",
                  "costLimit": 1.5,
                  "cost": 0.3,
                  "costLeft": 1.2,
                  "reset": "2026-11-17T00:00:00+08:00",
                  "spent": false
                }
              ]
            }
          ]
        }
        """.data(using: .utf8)!

        let res = try JSONDecoder().decode(GatewayKeysResponseDTO.self, from: json)
        let key = try XCTUnwrap(res.keys.first)
        XCTAssertEqual(key.limits.count, 2)
        XCTAssertEqual(key.limitUsages.count, 2)
        XCTAssertEqual(key.limitUsages[0].tokensLeftDescription, "800.0 K / 2.00 M")
        XCTAssertEqual(key.limitUsages[1].costLeftDescription, "$1.20 / $1.50")
        XCTAssertFalse(key.limitUsages[0].isSpent)
        XCTAssertNotNil(key.limitUsages[0].resetDate)
    }

    func testQuotaItemsForDifferentAccountsHaveUniqueIDs() throws {
        let json = """
        [
          {"provider": "codex", "name": "Codex", "user": "alice", "windows": []},
          {"provider": "codex", "name": "Codex", "user": "bob", "windows": []},
          {"provider": "mistral", "name": "Mistral", "windows": []}
        ]
        """.data(using: .utf8)!

        let quotas = try JSONDecoder().decode([QuotaItemDTO].self, from: json)
        XCTAssertEqual(quotas.count, 3)
        XCTAssertEqual(quotas[0].user, "alice")
        XCTAssertEqual(Set(quotas.map(\.id)).count, quotas.count)
    }

    func testExtractCleanURLAndKey() {
        let input = "https://magpie.example.invalid/?k=test-web-key-placeholder"
        let (clean, key) = ConnectionEditViewModel.extractCleanURLAndKey(from: input)
        XCTAssertEqual(clean, "https://magpie.example.invalid/")
        XCTAssertEqual(key, "test-web-key-placeholder")

        let cleanOnly = "http://192.0.2.50:3426"
        let (resURL, resKey) = ConnectionEditViewModel.extractCleanURLAndKey(from: cleanOnly)
        XCTAssertEqual(resURL, "http://192.0.2.50:3426")
        XCTAssertNil(resKey)
    }

    // MARK: - 上游同步契约测试

    func testDecodeUnservedGroupsAndEffortOrdering() throws {
        let json = """
        {
          "key": "model",
          "label": "Model",
          "value": "claude/claude-sonnet-4-6",
          "unserved": [
            {
              "value": "group/fast-code",
              "label": "Fast Code",
              "icons": ["claude"],
              "ref": "group/fast-code",
              "why": "Hidden from this agent's model list",
              "pick": true
            },
            {
              "value": "group/offline",
              "label": "Offline Group",
              "ref": "group/offline",
              "why": "No ready provider"
            }
          ]
        }
        """.data(using: .utf8)!

        let field = try JSONDecoder().decode(FieldDTO.self, from: json)
        XCTAssertEqual(field.unserved?.count, 2)
        XCTAssertTrue(field.unserved?[0].isPickable == true)
        XCTAssertFalse(field.unserved?[1].isPickable == true)

        // 对齐 upstream commit 7b5ca963：推理档从低到高排列，已持有的非候选值插入其对应位置
        let options = [
            ModelOption(value: "", label: "Default"),
            ModelOption(value: "high", label: "High"),
            ModelOption(value: "low", label: "Low")
        ]
        let ordered = ModelPickerView.orderedEffortOptions(options, currentValue: "max")
        XCTAssertEqual(ordered.map(\.value), ["", "low", "high", "max"])

        let orderedMiddle = ModelPickerView.orderedEffortOptions(options, currentValue: "medium")
        XCTAssertEqual(orderedMiddle.map(\.value), ["", "low", "medium", "high"])
    }

    func testDecodeRoutingStrategiesAndTraceExtensions() throws {
        XCTAssertTrue(GroupRouting.editable.contains(where: { $0.id == "fit" }))
        XCTAssertTrue(GroupRouting.editable.contains(where: { $0.id == "expiring" }))
        XCTAssertTrue(GroupRouting.editable.contains(where: { $0.id == "drain" }))
        XCTAssertFalse(GroupRouting.keyOverrides.contains(where: { $0.id == "manual" }))

        let routeJSON = """
        {
          "id": 42,
          "model": "group/main",
          "provider": "openai",
          "done": true,
          "status": 200,
          "tries": [
            {"id": "seat-1", "model": "gpt-5", "wire": "gpt-5-2026-11", "ms": 420, "ttft": 110}
          ],
          "order": [
            {
              "id": "seat-1",
              "provider": "openai",
              "model": "gpt-5",
              "fast": true,
              "ultra": true,
              "context": 200000,
              "lateTtft": 320.5,
              "lateTps": 85.4
            }
          ]
        }
        """.data(using: .utf8)!

        let route = try JSONDecoder().decode(GatewayRouteDTO.self, from: routeJSON)
        XCTAssertEqual(route.effectiveWireModel, "gpt-5-2026-11")
        XCTAssertEqual(route.tries?.first?.id, "seat-1")
        XCTAssertEqual(route.tries?.first?.millis, 420)
        XCTAssertEqual(route.tries?.first?.ttft, 110)
        let seat = try XCTUnwrap(route.order?.first)
        XCTAssertEqual(seat.ultra, true)
        XCTAssertEqual(seat.context, 200000)
        XCTAssertEqual(seat.lateTps, 85.4)
    }

    func testDecodeGatewayAccountWindowLimitAndKeyOverrides() throws {
        let keysJSON = """
        {
          "keys": [
            {
              "id": "k_mem",
              "name": "Remote Agent",
              "memory": true,
              "routing": "fit",
              "limit": {
                "period": "account",
                "account": "claude:alice",
                "accountWindow": "5h",
                "tokens": 500000
              }
            }
          ]
        }
        """.data(using: .utf8)!

        let keys = try JSONDecoder().decode(GatewayKeysResponseDTO.self, from: keysJSON)
        let key = try XCTUnwrap(keys.keys.first)
        XCTAssertEqual(key.memory, true)
        XCTAssertEqual(key.routing, "fit")
        XCTAssertEqual(key.limit?.period, "account")
        XCTAssertEqual(key.limit?.account, "claude:alice")
        XCTAssertEqual(key.limit?.accountWindow, "5h")

        let winJSON = """
        {
          "windows": [
            {"account": "claude:alice", "window": "5h", "provider": "claude", "user": "alice@example.invalid"}
          ]
        }
        """.data(using: .utf8)!
        let wins = try JSONDecoder().decode(GatewayAccountWindowsResponseDTO.self, from: winJSON)
        XCTAssertEqual(wins.windows.count, 1)
        XCTAssertEqual(wins.windows[0].id, "claude:alice|5h")
    }

    func testDecodeProviderEgressRelayCheckAndWithdrawn() throws {
        let provJSON = """
        {
          "providers": [
            {
              "id": "claude",
              "name": "Claude",
              "egress": {"state": "unsupported", "loc": "HK", "via": "direct"},
              "proxyGone": "old-vps",
              "topUpRate": 7.2,
              "embedIds": ["text-embedding-3-small"],
              "rerankIds": ["rerank-v3"],
              "models": [
                {"id": "claude-sonnet-4-6", "disabled": "*sonnet*"}
              ],
              "keyList": [
                {"id": "k1", "masked": "sk-...", "rest": {"why": "rate limit", "notice": true}}
              ]
            }
          ],
          "withdrawn": [
            {"id": "old-agy", "name": "Old Antigravity", "instead": "agy-cli"}
          ]
        }
        """.data(using: .utf8)!

        let res = try JSONDecoder().decode(ProvidersResponseDTO.self, from: provJSON)
        let p = try XCTUnwrap(res.providers.first)
        XCTAssertTrue(p.egress?.isUnsupported == true)
        XCTAssertEqual(p.egress?.loc, "HK")
        XCTAssertEqual(p.proxyGone, "old-vps")
        XCTAssertEqual(p.topUpRate, 7.2)
        XCTAssertEqual(p.embedIds?.count, 1)
        XCTAssertEqual(p.rerankIds?.count, 1)
        XCTAssertEqual(p.models?.first?.disabled, "*sonnet*")
        XCTAssertEqual(p.keyList?.first?.rest?.notice, true)
        XCTAssertEqual(res.withdrawn?.first?.instead, "agy-cli")

        let relayJSON = """
        {
          "provider": "relay1",
          "model": "claude-sonnet-4-6",
          "parts": [
            {"kind": "chat", "ok": true, "match": true, "ms": 820, "ttft_ms": 210, "tps": 64.5, "served": "claude-sonnet-4-6"}
          ]
        }
        """.data(using: .utf8)!
        let relay = try JSONDecoder().decode(RelayCheckResultDTO.self, from: relayJSON)
        XCTAssertEqual(relay.passedCount, 1)
        XCTAssertEqual(relay.parts.first?.ttftMs, 210)
    }

    func testDecodeUsageSpeedsSessionsSaidMaskingSearchAndSettingsSSHProxy() throws {
        let ledgerJSON = """
        {
          "total": 1,
          "rows": [
            {"id": 1, "model": "sonnet", "wire": "claude-sonnet-4-6-2026", "ttft_ms": 180, "ms": 950, "in": 100, "out": 50}
          ],
          "provider_speeds": [
            {"model": "sonnet", "name": "Sonnet", "provider": "anthropic", "provider_name": "Anthropic", "tries": 10, "failed": 1, "tps": 72.3, "ttft_ms": 220}
          ]
        }
        """.data(using: .utf8)!
        let ledger = try JSONDecoder().decode(UsageLedgerDTO.self, from: ledgerJSON)
        XCTAssertEqual(ledger.rows?.first?.wire, "claude-sonnet-4-6-2026")
        XCTAssertEqual(ledger.rows?.first?.ttft, 180)
        XCTAssertEqual(ledger.providerSpeeds?.first?.tries, 10)
        XCTAssertEqual(ledger.providerSpeeds?.first?.failed, 1)

        let saidJSON = """
        {
          "hits": [
            {
              "agent": "codex",
              "id": "s-1",
              "title": "Refactor auth",
              "hit": {"role": "user", "before": "please check ", "match": "mTLS", "after": " cert"}
            }
          ],
          "indexed": 10,
          "total": 10
        }
        """.data(using: .utf8)!
        let said = try JSONDecoder().decode(SessionSaidResponseDTO.self, from: saidJSON)
        XCTAssertEqual(said.hits.count, 1)
        XCTAssertEqual(said.hits[0].hit.match, "mTLS")

        let maskJSON = """
        {
          "records": [
            {"key": "101", "n": 2, "hits": ["[SECRET_1]"]}
          ],
          "more": false,
          "unknown": true
        }
        """.data(using: .utf8)!
        let mask = try JSONDecoder().decode(MaskingRecordsResponseDTO.self, from: maskJSON)
        XCTAssertEqual(mask.unknown, true)
        XCTAssertEqual(mask.records.first?.hits, ["[SECRET_1]"])

        let settingsJSON = """
        {
          "name": "Home Studio",
          "nameEnv": "STUDIO_ENV",
          "claudeRegionHold": true,
          "claudeNoExtraUsage": true,
          "imageResolution": "2K",
          "codexSuggestions": "openai/gpt-5-mini",
          "routerNoCode": true,
          "redactWordsAnyCase": true,
          "proxies": [
            {
              "id": "p1",
              "name": "Tokyo SSH",
              "url": "ssh://203.0.113.5:22",
              "user": "root",
              "hasKey": true,
              "hostKey": "ssh-ed25519 AAA",
              "uses": [
                {"where": "global"},
                {"provider": "claude", "account": "alice@example.invalid"}
              ],
              "check": {"ok": true, "ms": 48, "ip": "203.0.113.5", "loc": "JP"}
            }
          ]
        }
        """.data(using: .utf8)!
        let settings = try JSONDecoder().decode(SettingsDTO.self, from: settingsJSON)
        XCTAssertEqual(settings.name, "Home Studio")
        XCTAssertEqual(settings.claudeRegionHold, true)
        XCTAssertEqual(settings.imageResolution, "2K")
        XCTAssertEqual(settings.routerNoCode, true)
        let proxy = try XCTUnwrap(settings.proxies?.first)
        XCTAssertEqual(proxy.isSSH, true)
        XCTAssertEqual(proxy.hasKey, true)
        XCTAssertEqual(proxy.test?.ok, true)
        XCTAssertEqual(proxy.test?.loc, "JP")
        XCTAssertEqual(proxy.uses?.count, 2)
        XCTAssertEqual(proxy.uses?[1].displayLabel, "claude (alice@example.invalid)")

        // 验证 Settings 安全合并：保留兄弟字段、剥离只读 proxies、正确覆盖目标键
        let merged = try MagpieAPIClient.mergedSettingsBody(
            baseJSON: settingsJSON,
            key: "claudeRegionHold",
            value: false
        )
        let mergedObj = try XCTUnwrap(JSONSerialization.jsonObject(with: merged) as? [String: Any])
        XCTAssertEqual(mergedObj["claudeRegionHold"] as? Bool, false)
        XCTAssertEqual(mergedObj["name"] as? String, "Home Studio")
        XCTAssertEqual(mergedObj["imageResolution"] as? String, "2K")
        XCTAssertNil(mergedObj["proxies"])

        // 验证 UsageGroupDTO 中位速度计算（对齐 upstream speedHist.median）
        let groupHistJSON = """
        {"id": "m1", "model": "sonnet", "decode_n": 3, "rates": {"s": {"632": 3}}}
        """.data(using: .utf8)!
        let groupHist = try JSONDecoder().decode(UsageGroupDTO.self, from: groupHistJSON)
        let medianTPS = try XCTUnwrap(groupHist.effectiveTPS)
        XCTAssertGreaterThan(medianTPS, 95.0)
        XCTAssertLessThan(medianTPS, 105.0)

        let groupSingleJSON = """
        {"id": "m2", "model": "opus", "decode_n": 1, "decode_out": 500, "decode_ms": 5000}
        """.data(using: .utf8)!
        let groupSingle = try JSONDecoder().decode(UsageGroupDTO.self, from: groupSingleJSON)
        XCTAssertEqual(try XCTUnwrap(groupSingle.effectiveTPS), 100.0, accuracy: 0.01)

        let updateJSON = """
        {"state": "found", "current": "0.2.0", "latest": "0.2.1", "channel": "stable", "run": 1700000000}
        """.data(using: .utf8)!
        let upd = try JSONDecoder().decode(UpdateStatusDTO.self, from: updateJSON)
        XCTAssertEqual(upd.current, "0.2.0")
        XCTAssertEqual(upd.latest, "0.2.1")
        XCTAssertTrue(upd.hasUpdate)
    }

    // MARK: - 上游 bf211773 新增字段覆盖测试

    func testUpstreamAgentModelsAndCountsDecoding() throws {
        // 1. AgentDTO.models (shown / listed / names / menu)
        let agentJSON = """
        {
          "id": "claude",
          "name": "Claude Code",
          "icon": "claude",
          "fields": [],
          "models": {
            "shown": 24,
            "listed": 30,
            "names": ["claude-opus-4-5", "claude-sonnet-4-5"],
            "menu": 20
          }
        }
        """.data(using: .utf8)!
        let agent = try JSONDecoder().decode(AgentDTO.self, from: agentJSON)
        XCTAssertEqual(agent.models?.shown, 24)
        XCTAssertEqual(agent.models?.listed, 30)
        XCTAssertEqual(agent.models?.menu, 20)
        XCTAssertEqual(agent.models?.names?.count, 2)

        // 2. AgentModelsResponseDTO: Bool `ordered`, `joins`, `left`, `own`, AgentModelDTO `isKept`/`off`
        let resJSON = """
        {
          "ordered": true,
          "joins": false,
          "own": ["openai/gpt-5"],
          "left": [
            {"id": "openrouter", "name": "OpenRouter", "via": ["smart"], "models": ["claude-opus-4-5"]}
          ],
          "models": [
            {"id": "claude-opus-4-5", "maker": "Anthropic", "released": "2026-02", "kept": true, "off": true}
          ]
        }
        """.data(using: .utf8)!
        let res = try JSONDecoder().decode(AgentModelsResponseDTO.self, from: resJSON)
        XCTAssertTrue(res.isOrdered)
        XCTAssertFalse(res.joins)
        XCTAssertEqual(res.own, ["openai/gpt-5"])
        XCTAssertEqual(res.left.first?.id, "openrouter")
        XCTAssertEqual(res.left.first?.name, "OpenRouter")
        XCTAssertEqual(res.models.first?.maker, "Anthropic")
        XCTAssertEqual(res.models.first?.released, "2026-02")
        XCTAssertEqual(res.models.first?.isKept, true)
        XCTAssertTrue(res.models.first?.isOff == true)

        // 3. Legacy compatibility: [String] `ordered` and [String] `kept`
        let legacyJSON = """
        {
          "ordered": ["m1", "m2"],
          "models": [
            {"id": "m1", "kept": ["claude"]}
          ]
        }
        """.data(using: .utf8)!
        let legacy = try JSONDecoder().decode(AgentModelsResponseDTO.self, from: legacyJSON)
        XCTAssertTrue(legacy.isOrdered)
        XCTAssertEqual(legacy.ordered, ["m1", "m2"])
        XCTAssertEqual(legacy.models.first?.kept, ["claude"])
        XCTAssertEqual(legacy.models.first?.isKept, true)
    }

    func testUpstreamSettingsAndMergedSettingsBody() throws {
        let json = """
        {
          "contrast": "high",
          "inUncached": true,
          "timeZone": "Asia/Shanghai",
          "hideRequestText": true,
          "claudeWaysOut": ["US", "JP"],
          "codexResetDaysLeast": 2,
          "codexResetDaysMost": 6,
          "codexResetWait": 12,
          "agentCompactPcts": {"claude": 75, "codex": 80},
          "picksJoin": ["openai"],
          "barkKeySet": true,
          "telegramChat": "123456",
          "telegramSet": true,
          "discordSet": false,
          "gpuRendering": true,
          "inContainer": true
        }
        """.data(using: .utf8)!
        let s = try JSONDecoder().decode(SettingsDTO.self, from: json)
        XCTAssertEqual(s.contrast, "high")
        XCTAssertEqual(s.inUncached, true)
        XCTAssertEqual(s.timeZone, "Asia/Shanghai")
        XCTAssertEqual(s.hideRequestText, true)
        XCTAssertEqual(s.claudeWaysOut, ["US", "JP"])
        XCTAssertEqual(s.codexResetDaysLeast, 2)
        XCTAssertEqual(s.codexResetDaysMost, 6)
        XCTAssertEqual(s.codexResetWait, 12)
        XCTAssertEqual(s.agentCompactPcts?["claude"], 75)
        XCTAssertEqual(s.picksJoin, ["openai"])
        XCTAssertEqual(s.telegramChat, "123456")
        XCTAssertEqual(s.telegramSet, true)
        XCTAssertEqual(s.discordSet, false)
        XCTAssertEqual(s.barkKeySet, true)
        XCTAssertEqual(s.gpuRendering, true)
        XCTAssertEqual(s.inContainer, true)

        // mergedSettingsBody strips read-only `proxies` and `gpu`
        let rawBase = """
        {"contrast": "normal", "proxies": ["p1"], "gpu": true, "hideRequestText": false}
        """.data(using: .utf8)!
        let merged = try MagpieAPIClient.mergedSettingsBody(
            baseJSON: rawBase,
            key: "hideRequestText",
            value: true
        )
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: merged) as? [String: Any])
        XCTAssertNil(obj["proxies"])
        XCTAssertNil(obj["gpu"])
        XCTAssertEqual(obj["contrast"] as? String, "normal")
        XCTAssertEqual(obj["hideRequestText"] as? Bool, true)
    }

    func testUpstreamUsageSessionsGatewayMemoryAndLibraryDTOs() throws {
        // Usage: tools ranking + periodLabel
        let ledgerJSON = """
        {
          "tools": [
            {"server": "magpie", "tool": "magpie_search", "calls": 18, "per_day": 2.5}
          ]
        }
        """.data(using: .utf8)!
        let ledger = try JSONDecoder().decode(UsageLedgerDTO.self, from: ledgerJSON)
        XCTAssertEqual(ledger.tools?.first?.server, "magpie")
        XCTAssertEqual(ledger.tools?.first?.tool, "magpie_search")
        XCTAssertEqual(ledger.tools?.first?.calls, 18)
        XCTAssertEqual(try XCTUnwrap(ledger.tools?.first?.perDay), 2.5, accuracy: 0.01)

        let windowJSON = """
        {"name": "5h", "used": 42, "period": 18000, "startsAt": "2026-11-28T00:00:00Z"}
        """.data(using: .utf8)!
        let win = try JSONDecoder().decode(QuotaItemDTO.QuotaWindowDTO.self, from: windowJSON)
        XCTAssertEqual(win.period, 18000)
        XCTAssertEqual(win.periodLabel, "5h")
        XCTAssertEqual(win.startsAt, "2026-11-28T00:00:00Z")

        // Gateway: /api/agents-off
        let agentsOffJSON = """
        {"off": ["model-a"], "keep": {"model-b": "claude"}}
        """.data(using: .utf8)!
        let offDTO = try JSONDecoder().decode(AgentsOffDTO.self, from: agentsOffJSON)
        XCTAssertEqual(offDTO.off, ["model-a"])
        XCTAssertEqual(offDTO.keep?["model-b"], "claude")

        // Session transcript pagination
        let transcriptJSON = """
        {"from": 10, "captured": 30, "turns": 40, "turnsBefore": 10, "parts": []}
        """.data(using: .utf8)!
        let transcript = try JSONDecoder().decode(TranscriptDTO.self, from: transcriptJSON)
        XCTAssertEqual(transcript.from, 10)
        XCTAssertEqual(transcript.captured, 30)
        XCTAssertEqual(transcript.turns, 40)
        XCTAssertEqual(transcript.turnsBefore, 10)

        // Memory stats & digestOmitWhy
        let memJSON = """
        {"digestOmitWhy": true}
        """.data(using: .utf8)!
        let mem = try JSONDecoder().decode(MemoryResponseDTO.self, from: memJSON)
        XCTAssertEqual(mem.digestOmitWhy, true)

        let statsJSON = """
        {
          "since": "2026-11-22",
          "active": 12,
          "candidates": 4,
          "used": 9,
          "days": [
            {"day": "2026-11-28", "created": {"fact": 2, "rule": 1}, "cleaned": {"fact": 1}, "recalled": 5}
          ]
        }
        """.data(using: .utf8)!
        let stats = try JSONDecoder().decode(MemoryStatsDTO.self, from: statsJSON)
        XCTAssertEqual(stats.days.count, 1)
        XCTAssertEqual(stats.totalCreated, 3)
        XCTAssertEqual(stats.totalCleaned, 1)
        XCTAssertEqual(stats.totalRecalled, 5)

        // Library MCP hub & Artifacts remote URL resolution
        let srvJSON = """
        {"name": "fs", "transport": "stdio", "hub": "direct"}
        """.data(using: .utf8)!
        let srv = try JSONDecoder().decode(LibraryServerDTO.self, from: srvJSON)
        XCTAssertTrue(srv.isDirect)

        let artJSON = """
        {
          "agents": ["claude"],
          "artifacts": [
            {
              "id": "demo-chart",
              "title": "Demo",
              "url": "http://127.0.0.1:4321/a/demo-chart/",
              "versions": [{"n": 2, "files": 4, "size": 2048, "url": "http://127.0.0.1:4321/a/demo-chart/v/2/"}]
            }
          ]
        }
        """.data(using: .utf8)!
        let arts = try JSONDecoder().decode(ArtifactsResponseDTO.self, from: artJSON)
        XCTAssertEqual(arts.agents, ["claude"])
        let item = try XCTUnwrap(arts.artifacts.first)
        XCTAssertEqual(item.versions.first?.files, 4)
        let resolved = ArtifactDTO.remoteURL(from: item.url, serverBaseURL: URL(string: "https://magpie.example.invalid:8443")!)
        XCTAssertEqual(resolved?.absoluteString, "https://magpie.example.invalid:8443/a/demo-chart/")
    }

    func testUpstreamProvidersAndGroupsDTOs() throws {
        // State / Plugins jsRoutings
        let stateJSON = """
        {"jsRoutings": [{"id": "custom/smart", "name": "Smart Route", "plugin": "demo"}]}
        """.data(using: .utf8)!
        let state = try JSONDecoder().decode(StateDTO.self, from: stateJSON)
        XCTAssertEqual(state.jsRoutings?.first?.displayName, "Smart Route")

        // ProviderListResponseDTO embed/rerank/retrievalCount + ProviderDTO extras
        let listJSON = """
        {"models": [{"id": "chat-1"}], "embedIds": ["embed-1"], "rerankIds": ["rerank-1"]}
        """.data(using: .utf8)!
        let list = try JSONDecoder().decode(ProviderListResponseDTO.self, from: listJSON)
        XCTAssertEqual(list.embedIds, ["embed-1"])
        XCTAssertEqual(list.rerankIds, ["rerank-1"])
        XCTAssertEqual(list.retrievalCount, 2)

        let provJSON = """
        {
          "id": "openrouter",
          "name": "OpenRouter",
          "addresses": ["https://b.example.invalid"],
          "mediaURL": "https://media.example.invalid",
          "mediaAPI": "ark",
          "firstToken": 15,
          "freeOnly": true,
          "rateReadHours": 12,
          "autoSwitch": true,
          "accessKey": {"id": "AKID***", "tokenSet": true},
          "egress": {"state": "ok", "ip": "192.0.2.4", "mine": true}
        }
        """.data(using: .utf8)!
        let prov = try JSONDecoder().decode(ProviderDTO.self, from: provJSON)
        XCTAssertEqual(prov.addresses, ["https://b.example.invalid"])
        XCTAssertEqual(prov.mediaURL, "https://media.example.invalid")
        XCTAssertEqual(prov.mediaAPI, "ark")
        XCTAssertEqual(prov.firstToken, 15)
        XCTAssertEqual(prov.freeOnly, true)
        XCTAssertEqual(prov.rateReadHours, 12)
        XCTAssertEqual(prov.autoSwitch, true)
        XCTAssertEqual(prov.accessKey?.tokenSet, true)
        XCTAssertEqual(prov.egress?.ip, "192.0.2.4")
        XCTAssertEqual(prov.egress?.mine, true)

        // Groups: ofOne, classifierMore, classifyPrompt, jsRoutings, links, from
        let groupsJSON = """
        {
          "ofOne": true,
          "jsRoutings": [{"id": "js/rank", "name": "Ranker"}],
          "links": {"smart": {"id": "sh1", "url": "https://magpie.example.invalid/s/abc", "public": true}},
          "from": {"smart": {"id": "orig", "title": "Orig Pack", "version": 3}},
          "groups": [
            {
              "id": "smart",
              "ref": "group/smart",
              "name": "Smart",
              "classifierMore": ["haiku"],
              "classifyPrompt": "route fast",
              "members": ["p/m"],
              "memberInfo": [{"id": "p/m", "provider": "openrouter", "released": "2026-03"}]
            }
          ]
        }
        """.data(using: .utf8)!
        let groups = try JSONDecoder().decode(GroupsResponseDTO.self, from: groupsJSON)
        XCTAssertEqual(groups.ofOne, true)
        XCTAssertEqual(groups.jsRoutings?.first?.id, "js/rank")
        XCTAssertEqual(groups.links?["smart"]?.url, "https://magpie.example.invalid/s/abc")
        XCTAssertEqual(groups.from?["smart"]?.version, 3)
        XCTAssertEqual(groups.groups.first?.classifierMore, ["haiku"])
        XCTAssertEqual(groups.groups.first?.classifyPrompt, "route fast")
        XCTAssertEqual(groups.groups.first?.memberInfo?.first?.released, "2026-03")
        XCTAssertTrue(groups.groups.first?.memberInfo?.first?.canTestIndividually == true)
    }

    func testUpstreamSync20261201() throws {
        // GroupRouting: free-cheap
        XCTAssertTrue(GroupRouting.editable.contains(where: { $0.id == "free-cheap" }))
        XCTAssertFalse(GroupRouting.shortName("free-cheap").isEmpty)

        // GroupDTO: deciding, corrections & GroupSavingDTO
        let groupJSON = """
        {
          "id": "smart",
          "ref": "group/smart",
          "name": "Smart",
          "deciding": {"turns": 12, "median": 480, "p95": 1900},
          "corrections": [{"member": "a/m", "turns": 9, "corrected": 3}]
        }
        """.data(using: .utf8)!
        let group = try JSONDecoder().decode(GroupDTO.self, from: groupJSON)
        XCTAssertEqual(group.deciding?.turns, 12)
        XCTAssertEqual(group.deciding?.median, 480)
        XCTAssertEqual(group.deciding?.p95, 1900)
        XCTAssertEqual(group.corrections?.first?.member, "a/m")
        XCTAssertEqual(group.corrections?.first?.corrected, 3)

        let savingJSON = """
        {"smart": {"cost": 1.95, "alone": 8.25, "member": "B/dear", "calls": 40, "unpriced": 2}}
        """.data(using: .utf8)!
        let savings = try JSONDecoder().decode([String: GroupSavingDTO].self, from: savingJSON)
        XCTAssertEqual(savings["smart"]?.member, "B/dear")
        XCTAssertEqual(savings["smart"]?.saved ?? 0, 6.30, accuracy: 0.001)

        // ProviderDTO: audio models, takesHTTP1, agyOn/agyPicked
        let provJSON = """
        {
          "id": "agy-cli",
          "name": "Antigravity CLI",
          "transcribeIds": ["whisper-1"],
          "speechIds": ["tts-1"],
          "audioNames": {"tts-1": "My voice"},
          "apiModels": true,
          "takesHTTP1": true,
          "account": {"user": "fixture00@example.invalid", "agyOn": "fixture03@example.invalid", "agyPicked": "fixture00@example.invalid"}
        }
        """.data(using: .utf8)!
        let prov = try JSONDecoder().decode(ProviderDTO.self, from: provJSON)
        XCTAssertEqual(prov.transcribeIds, ["whisper-1"])
        XCTAssertEqual(prov.speechIds, ["tts-1"])
        XCTAssertEqual(prov.audioNames?["tts-1"], "My voice")
        XCTAssertEqual(prov.apiModels, true)
        XCTAssertEqual(prov.takesHTTP1, true)
        XCTAssertEqual(prov.agyOn, "fixture03@example.invalid")
        XCTAssertEqual(prov.agyPicked, "fixture00@example.invalid")

        // OpenRouterEndpointDTO
        let epJSON = """
        [{"slug": "deepinfra/fp4", "name": "DeepInfra", "quant": "fp4", "context": 131072, "input": 0.2, "output": 0.6}]
        """.data(using: .utf8)!
        let eps = try JSONDecoder().decode([OpenRouterEndpointDTO].self, from: epJSON)
        XCTAssertEqual(eps.first?.slug, "deepinfra/fp4")
        XCTAssertEqual(eps.first?.context, 131072)

        // QuotaItemDTO: actions, runsOut, runsOutAt
        let quotaJSON = """
        [{
          "provider": "codearts",
          "name": "CodeArts",
          "user": "fixture09@example.invalid",
          "actions": [{"id": "use-reset", "label": "Use reset", "confirm": "Spend 1 reset?"}],
          "windows": [{"name": "总积分", "used": 20, "runsOut": 232.4, "runsOutAt": "2026-12-03", "unit": "credits"}]
        }]
        """.data(using: .utf8)!
        let quotas = try JSONDecoder().decode([QuotaItemDTO].self, from: quotaJSON)
        XCTAssertEqual(quotas.first?.actions?.first?.id, "use-reset")
        XCTAssertEqual(quotas.first?.windows?.first?.runsOut, 232.4)
        XCTAssertEqual(quotas.first?.windows?.first?.runsOutAt, "2026-12-03")

        // SettingsDTO: pushoverSet, telegramAPI, maskingPrint, modelUpstreams
        let settingsJSON = """
        {
          "pushoverSet": true,
          "telegramAPI": "https://tg.example.invalid/bot",
          "maskingPrint": "abcd1234",
          "maskingSet": {"kind": "magpie-masking", "version": 1},
          "modelUpstreams": {"openrouter/deepseek-v3": "deepinfra"}
        }
        """.data(using: .utf8)!
        let st = try JSONDecoder().decode(SettingsDTO.self, from: settingsJSON)
        XCTAssertEqual(st.pushoverSet, true)
        XCTAssertEqual(st.telegramAPI, "https://tg.example.invalid/bot")
        XCTAssertEqual(st.maskingPrint, "abcd1234")
        XCTAssertEqual(st.maskingSet?.string("kind"), "magpie-masking")
        XCTAssertEqual(st.modelUpstreams?["openrouter/deepseek-v3"], "deepinfra")

        // PluginChangesResponseDTO
        let changesJSON = """
        {"changes": {"@magpie-community/opencode-agy-cli-auth": [{"version": "0.1.176", "date": "2026-11-30", "text": "keep session dir"}]}}
        """.data(using: .utf8)!
        let changes = try JSONDecoder().decode(PluginChangesResponseDTO.self, from: changesJSON)
        XCTAssertEqual(changes.changes["@magpie-community/opencode-agy-cli-auth"]?.first?.version, "0.1.176")
    }

    func testGroupReorderAndSavePreservesUpstreamFieldsAndPlacedOrder() throws {
        // 1. 含模式匹配与扩展上游字段的路由组调序：members 排除 matched，placed 携带完整新顺序，其余字段无损保留
        let matchedGroupJSON = """
        {
          "id": "free-pool",
          "ref": "group/free-pool",
          "name": "Free Pool",
          "note": "Primary free sources",
          "members": ["anthropic/claude-opus-4-6", "openrouter/a:free", "openrouter/b:free"],
          "match": ["openrouter/*:free"],
          "matched": ["openrouter/a:free", "openrouter/b:free"],
          "placed": ["anthropic/claude-opus-4-6", "openrouter/a:free", "openrouter/b:free"],
          "routing": "order",
          "affinity": "session",
          "unlists": true,
          "sink": false,
          "noSink": true,
          "firstToken": 30,
          "patience": 90,
          "off": ["openrouter/a:free"],
          "pick": "openrouter/b:free",
          "review": "anthropic/claude-opus-4-6",
          "intentSure": 0.6,
          "effort": "auto",
          "context": 200000,
          "compact": 150000,
          "levels": ["low", "high"],
          "fast": ["anthropic/claude-opus-4-6"],
          "ultra": ["anthropic/claude-opus-4-6"],
          "weights": {"anthropic/claude-opus-4-6": 3, "openrouter/b:free": 2},
          "effortMaps": {"anthropic/claude-opus-4-6": {"high": "xhigh"}},
          "family": "claude",
          "redact": "on",
          "former": ["legacy-free"],
          "keys": ["k1"],
          "accounts": ["anthropic/acc-1"],
          "template": "steady"
        }
        """.data(using: .utf8)!

        let matchedGroup = try JSONDecoder().decode(GroupDTO.self, from: matchedGroupJSON)
        XCTAssertEqual(matchedGroup.note, "Primary free sources")
        XCTAssertEqual(matchedGroup.match, ["openrouter/*:free"])
        XCTAssertEqual(matchedGroup.matched, ["openrouter/a:free", "openrouter/b:free"])
        XCTAssertEqual(matchedGroup.weights?["anthropic/claude-opus-4-6"], 3)

        let reordered = ["openrouter/b:free", "anthropic/claude-opus-4-6", "openrouter/a:free"]
        let reorderReq = GroupSaveRequest.reordering(group: matchedGroup, members: reordered)
        let reorderData = try JSONEncoder().encode(reorderReq)
        let reorderObj = try XCTUnwrap(JSONSerialization.jsonObject(with: reorderData) as? [String: Any])

        XCTAssertEqual(reorderObj["id"] as? String, "free-pool")
        XCTAssertEqual(reorderObj["from"] as? String, "free-pool")
        XCTAssertEqual(reorderObj["members"] as? [String], ["anthropic/claude-opus-4-6"])
        XCTAssertEqual(reorderObj["placed"] as? [String], reordered)
        XCTAssertEqual(reorderObj["match"] as? [String], ["openrouter/*:free"])
        XCTAssertEqual(reorderObj["note"] as? String, "Primary free sources")
        XCTAssertEqual(reorderObj["noSink"] as? Bool, true)
        XCTAssertEqual(reorderObj["firstToken"] as? Int, 30)
        XCTAssertEqual(reorderObj["patience"] as? Int, 90)
        XCTAssertEqual(reorderObj["off"] as? [String], ["openrouter/a:free"])
        XCTAssertEqual(reorderObj["pick"] as? String, "openrouter/b:free")
        XCTAssertEqual(reorderObj["review"] as? String, "anthropic/claude-opus-4-6")
        XCTAssertEqual(reorderObj["fast"] as? [String], ["anthropic/claude-opus-4-6"])
        XCTAssertEqual(reorderObj["ultra"] as? [String], ["anthropic/claude-opus-4-6"])
        XCTAssertEqual((reorderObj["weights"] as? [String: Int])?["anthropic/claude-opus-4-6"], 3)
        XCTAssertEqual((reorderObj["effortMaps"] as? [String: [String: String]])?["anthropic/claude-opus-4-6"]?["high"], "xhigh")
        XCTAssertEqual(reorderObj["levels"] as? [String], ["low", "high"])
        XCTAssertEqual(reorderObj["redact"] as? String, "on")
        XCTAssertEqual(reorderObj["template"] as? String, "steady")

        // 2. 自动发现组原地调序：保留原 auto-* ID 与 from，不强制新建副本
        let autoGroupJSON = """
        {
          "id": "auto-claude-opus-4-6",
          "ref": "auto/claude-opus-4-6",
          "name": "Claude Opus 4.6",
          "auto": true,
          "members": ["anthropic/claude-opus-4-6", "openrouter/claude-opus-4-6"]
        }
        """.data(using: .utf8)!
        let autoGroup = try JSONDecoder().decode(GroupDTO.self, from: autoGroupJSON)
        let autoReordered = ["openrouter/claude-opus-4-6", "anthropic/claude-opus-4-6"]
        let autoReq = GroupSaveRequest.reordering(group: autoGroup, members: autoReordered)
        let autoObj = try XCTUnwrap(JSONSerialization.jsonObject(with: try JSONEncoder().encode(autoReq)) as? [String: Any])

        XCTAssertEqual(autoObj["id"] as? String, "auto-claude-opus-4-6")
        XCTAssertEqual(autoObj["from"] as? String, "auto-claude-opus-4-6")
        XCTAssertEqual(autoObj["members"] as? [String], autoReordered)
        XCTAssertEqual(autoObj["placed"] as? [String], autoReordered)

        // 3. 编辑页保存时：移除失效成员关联配置，并将 "smart" 策略规范化为空字符串
        var draft = matchedGroup.draft
        draft.routing = "smart"
        draft.sink = true
        draft.members = ["openrouter/b:free", "openrouter/a:free"]
        let saveReq = GroupSaveRequest.saving(draft: draft, editing: matchedGroup, from: matchedGroup.id)
        let saveObj = try XCTUnwrap(JSONSerialization.jsonObject(with: try JSONEncoder().encode(saveReq)) as? [String: Any])

        XCTAssertEqual(saveObj["routing"] as? String, "")
        XCTAssertEqual(saveObj["members"] as? [String], [])
        XCTAssertEqual(saveObj["placed"] as? [String], ["openrouter/b:free", "openrouter/a:free"])
        XCTAssertNil(saveObj["noSink"])
        XCTAssertEqual(saveObj["fast"] as? [String], [])
        XCTAssertEqual(saveObj["ultra"] as? [String], [])
        XCTAssertNil(saveObj["review"])
        XCTAssertEqual((saveObj["weights"] as? [String: Int])?.count, 1)
        XCTAssertEqual((saveObj["weights"] as? [String: Int])?["openrouter/b:free"], 2)
    }

    func testAgentArrangeRequestPreservesHiddenAndShownSettings() throws {
        let settingsJSON = """
        {
          "agentOrder": ["claude", "codex"],
          "agentsHidden": ["cursor", "windsurf"],
          "agentsShown": ["pi"],
          "usageOrder": ["kimi", "codex"]
        }
        """.data(using: .utf8)!
        let settings = try JSONDecoder().decode(SettingsDTO.self, from: settingsJSON)
        XCTAssertEqual(settings.agentOrder, ["claude", "codex"])
        XCTAssertEqual(settings.agentsHidden, ["cursor", "windsurf"])
        XCTAssertEqual(settings.agentsShown, ["pi"])
        XCTAssertEqual(settings.usageOrder, ["kimi", "codex"])

        let request = AgentArrangeRequest(order: ["codex", "claude"], preserving: settings)
        let data = try JSONEncoder().encode(request)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(obj["order"] as? [String], ["codex", "claude"])
        XCTAssertEqual(obj["hidden"] as? [String], ["cursor", "windsurf"])
        XCTAssertEqual(obj["shown"] as? [String], ["pi"])
    }

    func testProviderAccountLoginItemsAndGatewayKeyOrderPlannerAndUsageQuotaOrder() throws {
        // 1. ProviderDTO.accountLoginItems 准确解析 active / on / plan 与 canBeFirst
        let provJSON = """
        {
          "id": "codex",
          "name": "Codex",
          "account": {
            "user": "fixture01@example.invalid",
            "logins": [
              {"agent": "codex", "user": "fixture01@example.invalid", "plan": "pro", "active": true, "on": true},
              {"agent": "codex", "user": "fixture04@example.invalid", "plan": "plus", "active": false, "on": true},
              {"agent": "codex", "user": "fixture05@example.invalid", "plan": "free", "active": false, "on": false}
            ]
          }
        }
        """.data(using: .utf8)!
        let provider = try JSONDecoder().decode(ProviderDTO.self, from: provJSON)
        let logins = provider.accountLoginItems
        XCTAssertEqual(logins.map(\.user), ["fixture01@example.invalid", "fixture04@example.invalid", "fixture05@example.invalid"])
        XCTAssertTrue(logins[0].canBeFirst)
        XCTAssertTrue(logins[1].canBeFirst)
        XCTAssertFalse(logins[2].canBeFirst)
        XCTAssertEqual(logins[1].plan, "plus")

        // 2. GatewayKeyOrderPlanner 规划 move-key 序列并回放验证完全一致
        let current = ["k1", "k2", "k3", "k4"]
        let singleMove = GatewayKeyOrderPlanner.moves(from: current, to: ["k4", "k1", "k2", "k3"])
        XCTAssertEqual(singleMove, [GatewayKeyOrderPlanner.Move(key: "k4", index: 0)])

        let reversedTarget = ["k4", "k3", "k2", "k1"]
        let reverseMoves = GatewayKeyOrderPlanner.moves(from: current, to: reversedTarget)
        var simulated = current
        for step in reverseMoves {
            let fromIdx = try XCTUnwrap(simulated.firstIndex(of: step.key))
            simulated.remove(at: fromIdx)
            simulated.insert(step.key, at: step.index)
        }
        XCTAssertEqual(simulated, reversedTarget)
        XCTAssertTrue(GatewayKeyOrderPlanner.moves(from: current, to: current).isEmpty)

        // 3. UsageViewModel.orderedQuotas 按 usageOrder 分组排序，保留同提供方多账号顺序与未列出提供方
        let quotas = [
            QuotaItemDTO(provider: "codex", name: "Codex", user: "fixture01@example.invalid"),
            QuotaItemDTO(provider: "codex", name: "Codex", user: "fixture04@example.invalid"),
            QuotaItemDTO(provider: "claude", name: "Claude", user: "fixture05@example.invalid"),
            QuotaItemDTO(provider: "kimi", name: "Kimi", user: "fixture06@example.invalid"),
            QuotaItemDTO(provider: "zai", name: "Z.ai", user: "fixture10@example.invalid")
        ]
        let sorted = UsageViewModel.orderedQuotas(quotas, by: ["kimi", "codex"])
        XCTAssertEqual(sorted.map(\.provider), ["kimi", "codex", "codex", "claude", "zai"])
        XCTAssertEqual(sorted.filter { $0.provider == "codex" }.compactMap(\.user), ["fixture01@example.invalid", "fixture04@example.invalid"])

        let grouped = UsageViewModel.uniqueQuotaProviders(sorted)
        XCTAssertEqual(grouped.map(\.provider), ["kimi", "codex", "claude", "zai"])
        XCTAssertEqual(grouped.first(where: { $0.provider == "codex" })?.count, 2)
    }

    func testAgyModelsAndSwitchMessages() throws {
        let providersJSON = """
        {
          "providers": [
            {
              "id": "agy-cli",
              "name": "Antigravity CLI",
              "switchOnly": true,
              "autoSwitch": true,
              "agyWait": {
                "from": "fixture00@example.invalid",
                "to": "fixture03@example.invalid",
                "app": true,
                "pids": [101, 202],
                "plugin": [303],
                "picked": true,
                "turn": false,
                "quits": true
              }
            }
          ],
          "agyMove": ["fixture07@example.invalid", "fixture08@example.invalid"],
          "agyMoved": [
            {"user": "fixture07@example.invalid", "status": "added", "plan": "pro"},
            {"user": "fixture08@example.invalid", "status": "failed", "error": "invalid grant"}
          ],
          "agyPick": {
            "to": "fixture03@example.invalid",
            "restarted": true,
            "reopened": true,
            "waiting": false,
            "app": true,
            "pids": [],
            "plugin": [],
            "turn": false,
            "stillOpen": false,
            "quits": true
          }
        }
        """.data(using: .utf8)!

        let res = try JSONDecoder().decode(ProvidersResponseDTO.self, from: providersJSON)
        XCTAssertEqual(res.agyMove, ["fixture07@example.invalid", "fixture08@example.invalid"])
        XCTAssertEqual(res.agyMoved?.count, 2)
        XCTAssertEqual(res.agyMoved?.last?.status, "failed")
        XCTAssertEqual(res.agyMoved?.last?.error, "invalid grant")

        let pick = try XCTUnwrap(res.agyPick)
        XCTAssertEqual(pick.to, "fixture03@example.invalid")
        XCTAssertEqual(pick.restarted, true)
        XCTAssertEqual(pick.reopened, true)
        XCTAssertTrue(AgySwitchMessage.describe(pick: pick).contains("fixture03@example.invalid"))

        let wait = try XCTUnwrap(res.providers.first?.agyWait)
        XCTAssertEqual(wait.app, true)
        XCTAssertEqual(wait.pids, [101, 202])
        XCTAssertEqual(wait.plugin, [303])
        XCTAssertEqual(wait.picked, true)
        XCTAssertEqual(wait.quits, true)
        XCTAssertTrue(AgySwitchMessage.describe(wait: wait).contains("fixture03@example.invalid"))
    }

    func testUpstreamParityModelsDecoding() throws {
        // 1. ModelSpeedDTO & ModelLoadsSnapshot
        let speedJSON = #"{"openai/gpt-5": {"ttft": 420, "tps": 85.4, "n": 12}}"#.data(using: .utf8)!
        let speeds = try JSONDecoder().decode([String: ModelSpeedDTO].self, from: speedJSON)
        XCTAssertEqual(speeds["openai/gpt-5"]?.ttft, 420)
        XCTAssertEqual(speeds["openai/gpt-5"]?.compactSummary, "85 tok/s · 420ms")

        let loadsJSON = #"{"provider/m1": 45, "provider/m2": [20, 80], "@tags": {"provider/m1": "fast"}}"#.data(using: .utf8)!
        let rawLoads = try JSONDecoder().decode([String: JSONValue].self, from: loadsJSON)
        let loadsSnap = ModelLoadsSnapshot.parse(from: rawLoads)
        XCTAssertEqual(loadsSnap.loadLabel(for: "provider/m1"), "45%")
        XCTAssertEqual(loadsSnap.loadLabel(for: "provider/m2"), "20–80%")
        XCTAssertEqual(loadsSnap.tagLabel(for: "provider/m1"), "fast")

        // 2. ModelPriceResponseDTO & OpenRouterEndpointDTO
        let priceJSON = """
        {"model":"claude-sonnet-4","price":{"input":3,"output":15,"cache_read":0.3,"cache_write":3.75},"maker":{"input":3,"output":15,"cache_read":0.3,"cache_write":3.75}}
        """.data(using: .utf8)!
        let priceRes = try JSONDecoder().decode(ModelPriceResponseDTO.self, from: priceJSON)
        XCTAssertEqual(priceRes.price?.cacheWrite, 3.75)

        let orJSON = #"[{"slug":"deepinfra/fp4","name":"DeepInfra","quant":"fp4","context":131072,"input":0.5,"output":1.5}]"#.data(using: .utf8)!
        let endpoints = try JSONDecoder().decode([OpenRouterEndpointDTO].self, from: orJSON)
        XCTAssertEqual(endpoints.first?.slug, "deepinfra/fp4")

        // 3. GatewayFixDTO & ClaudeRelocationResultDTO
        let fixJSON = #"{"ok":false,"reason":"other","version":"0.9.0","port":"3425"}"#.data(using: .utf8)!
        let fix = try JSONDecoder().decode(GatewayFixDTO.self, from: fixJSON)
        XCTAssertFalse(fix.ok)
        XCTAssertTrue(fix.summaryMessage.contains("0.9.0"))

        let relocJSON = #"{"from":"/old","to":"/new","sessions":4,"files":8,"bytes":4096,"token":"test-relocation-token-placeholder","backup":"/bak"}"#.data(using: .utf8)!
        let reloc = try JSONDecoder().decode(ClaudeRelocationResultDTO.self, from: relocJSON)
        XCTAssertEqual(reloc.sessions, 4)
        XCTAssertEqual(reloc.token, "test-relocation-token-placeholder")

        // 4. ClaudeMemStatusDTO, LibraryBrowserStateDTO, BuiltinPluginDTO, PluginPageDTO
        let cmJSON = #"{"found":true,"new":7}"#.data(using: .utf8)!
        let cm = try JSONDecoder().decode(ClaudeMemStatusDTO.self, from: cmJSON)
        XCTAssertEqual(cm.found, true)
        XCTAssertEqual(cm.newCount, 7)

        let browserJSON = #"{"dir":"~/ext","written":true,"version":"1.2.0","connected":true,"browser":"Chrome","outdated":false}"#.data(using: .utf8)!
        let br = try JSONDecoder().decode(LibraryBrowserStateDTO.self, from: browserJSON)
        XCTAssertEqual(br.connected, true)

        let builtinJSON = #"[{"id":"memory","name":"Memory","sub":"Shared memory","on":true,"inUse":2,"use":"2 memories"}]"#.data(using: .utf8)!
        let builtins = try JSONDecoder().decode([BuiltinPluginDTO].self, from: builtinJSON)
        XCTAssertEqual(builtins.first?.inUse, 2)

        let pageJSON = #"[{"spec":"pkg-a","name":"Pkg A","key":"pkg-a","title":"Dashboard","titles":{"zh":"仪表盘"},"url":"/p/pkg-a"}]"#.data(using: .utf8)!
        let pages = try JSONDecoder().decode([PluginPageDTO].self, from: pageJSON)
        XCTAssertEqual(pages.first?.displayTitle, "仪表盘")

        // 5. HTTPSStateDTO, PrivacyModelStateDTO, ServerWhatsNewDTO
        let httpsJSON = #"{"on":true,"served":true,"ca":"abcdef","cert":{"from":"magpie","subject":"localhost"}}"#.data(using: .utf8)!
        let hs = try JSONDecoder().decode(HTTPSStateDTO.self, from: httpsJSON)
        XCTAssertEqual(hs.served, true)
        XCTAssertEqual(hs.cert?.from, "magpie")

        let pmJSON = #"{"on":true,"id":"gliner","minScore":0.6,"defaultScore":0.5,"models":[{"id":"gliner","name":"GLiNER","installed":true}]}"#.data(using: .utf8)!
        let pm = try JSONDecoder().decode(PrivacyModelStateDTO.self, from: pmJSON)
        XCTAssertEqual(pm.models?.first?.installed, true)

        let wnJSON = #"{"show":true,"current":"1.2.3","releases":[{"version":"1.2.3","body":"Highlights"}]}"#.data(using: .utf8)!
        let wn = try JSONDecoder().decode(ServerWhatsNewDTO.self, from: wnJSON)
        XCTAssertEqual(wn.releases?.first?.version, "1.2.3")
    }
}
