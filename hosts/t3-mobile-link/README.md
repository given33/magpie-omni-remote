# T3 Mobile Link

Imported from `given33/t3code-mobile-open` at `34bfad8e9909e5781d2e545d569211324043eb51` (MIT). The plugin runs on the T3 computer or cloud host. Pair from its Mobile Link panel. The native iOS client authenticates `/ws` with the device Bearer over pinned TLS. Browser compatibility resources remain on the host.

Run `npm ci --ignore-scripts` and `npm test` in this directory. The contract suite shares the repository-local Swift package fixtures. `npm run pack:plugin` packages the host and its bundled dependencies.

## Mobile shell 0.5.2

Native phone containers use a static viewport with GPU composer translation, the Miqi drawer frame, navigation-only drawer dismissal, and the DSH hold/tap speech UI. Speech requires both `data-t3m-native-nav` and `globalThis.__T3_NATIVE_VOICE__ === 1`. The existing `t3Mobile` handler carries unchanged `voice-start`, `voice-stop`, `voice-cancel` and `haptic` payloads; native responses enter through `voiceEvent(payload)`. Each document posts `painted` once when the sidebar wrapper mounts, with a five-second fallback after DOM readiness.

Fixed anchors: `data-sidebar-topbar="true"`, `data-sidebar-draft-kind="terminal"`, `data-chat-composer-speech="true"`, `data-chat-composer-actions="right"`, `data-chat-composer-overlay="true"`, `data-scroll-to-end`, `data-sidebar-control` and `data-sidebar="trigger"`. Composer discovery uses T3's `data-chat-composer-form`, including hero and subagent forms, and remounts after React replaces them. Speech results reuse the T3 draft insertion transaction. HUD geometry, transcript, 25-bar waveform, wings, green inline indicator, thresholds and native message fields are ported from DSH. Host adaptations are the anchors, prefix, theme tokens, button sizing and asynchronous draft insertion. A 60-second recording ceiling retains the 65-second native-response watchdog.

### Page permission audit

| Page / operation | Mobile proxy policy |
| --- | --- |
| Automations | `scheduledTasks.subscribe` for paired devices; `upsert`, `setEnabled`, `delete`, `runNow` require actions |
| Webhook credentials / deliveries | `rotateWebhookToken`, `listWebhookDeliveries`, `getWebhookDelivery` denied even with actions |
| Usage | `server.getUsageSummary` allowed; rate refresh denied |
| Settings: version, runtime limits, storage/database reports and resource telemetry | Explicit read methods allowed; cleanup, reclaim, updates, process signals and settings writes denied |
| Linked environments | `peerLinks.list`, `names`, `mirroredCatalog`, `mirroredThread`, `subscribeThread`, `threadHistoryPage` and `threadItem` are reads. Pairing, linking and unlinking remain denied. `threadHandoff.options` is a read. Starting, cancelling or adopting a handoff requires actions. |
| Workflows | Subscribe/counts/get/about/definition reads allowed; answer/resume/cancel and definition writes denied |
| Pull requests / issues | Explicit list/detail/comments/checks/history/subscription reads allowed; external writes and credential connection denied |
| Voice settings | Exact GET/HEAD `/api/voice/status`, `/api/voice/models`, `/api/voice/cloud/keys` (configured-status only), `/api/voice/cloud/openrouter/models` allowed; downloads and key writes denied |
| Plugin settings / panels | `/api/plugins` denied because upstream includes full plugin configuration; `/api/plugin-ext/**`, install/enable/disable/config/remove denied |
| Provider sign-in / installation; sensitive diagnostics | Auth flows, installation streams, trace/process diagnostics, secret-source checks and secret answers denied |

Unknown RPCs fail closed. File/terminal policy and pairing authentication retain their existing boundaries. A read method may still be rejected by upstream permission checks; the mobile proxy never grants desktop management scopes.

### Magpie provisioning

Configure the host outside this repository:

```json
{
  "magpie": {
    "url": "https://magpie.example.invalid/",
    "keyFile": "/etc/t3-cloud/magpie-web-key",
    "name": "云端 Magpie"
  }
}
```

Paired devices with actions GET `/mobile/v1/magpie` receive JSON with `Cache-Control: no-store`, version 1, desktop/cloud role, name, URL and `webKey`. Missing provisioning returns `404 magpie-not-configured`. The file is read anew with a 4096-byte limit; raw single-line keys and `MAGPIE_WEB_KEY=...` env assignments (including quoted values) are supported. Empty, unreadable or oversized files return `503 magpie-key-unavailable` without file contents or path. Provisioning is excluded from panel state. The route uses existing bearer/cookie auth, origin checking and a per-device limiter.

### Browser regression fixture

Run `npm run test:browser` with `T3M_PLAYWRIGHT_MODULE` pointing to an already installed `playwright-core` ESM entry and Chromium runtime. No production dependency is added. Optional `T3M_BROWSER_EVIDENCE` writes synthetic screenshots and a JSON report outside the repository. Checks cover every drawer dismissal exclusion, light/dark geometry, GPU keyboard bounds and layout count, viewport deduction, speech gestures/final insertion/remounting, installation gates and first-paint fallback. `node test/browser-fixture.mjs` serves the same fixture for manual inspection; press Enter to stop it.
