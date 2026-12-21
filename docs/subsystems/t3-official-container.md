# T3 sessions: RN Brownfield host and native bridge

The sessions tab mounts the official `T3Sessions` React Native application inside the existing SwiftUI navigation hierarchy. The former external browser and cookie-session container have been removed. Magpie/DSH/Loop presentation, native four-tab defaults, five-slot configuration, SwiftData connections, Keychain pairing, TaskIsland and native RPC/failover/handoff remain separate responsibilities.

## Environment and host selection

The official mobile registry manages additional directly paired HTTPS/WSS environments in its own secure storage. Each verified Mobile Link host has an independent pinned session, generation and permission set. The bridge publishes the available hosts to the registry so the workspace can aggregate their threads and keep a reachable cloud session usable when the primary host goes offline. Direct connections and machine-to-machine links retain their separate authorization requirements.

The native sessions tab keeps a progress indicator visible until the mounted workspace reports its first frame. Pairing and recovery actions take precedence, including the eight-second first-paint timeout. The mobile workspace restores the last chosen environment and thread or an explicit return to the list. An environment finishing its connection later must not redirect the user. Revoking a secondary host removes its verified capabilities immediately, even when a settings probe discovers the change first.

Browser previews use the selected host's media ticket. Opening the floating preview or expanding it starts a read-only stream. Taking control requires an explicit action and the host's permission. Releasing control returns to the read-only stream.

On iOS the preview's Safari action starts a device visit to an eligible HTTPS page. It omits remote query parameters, fragments and challenge routes. Ordinary HTTPS links in embedded conversations open in the same system browser controller. Website verification and Password AutoFill take place there. Apple Passwords can sync saved credentials between devices configured for iCloud Keychain. The host's browser retains its own login state.

The native bridge and Mobile Link forward `peerLinks.mirroredCatalog`, `peerLinks.mirroredThread`, `peerLinks.subscribeThread`, `peerLinks.threadHistoryPage` and `peerLinks.threadItem` as read requests. The server enforces orchestration read access. Mobile clients cannot create or remove peer links through this bridge. Handoff options are readable, while start, cancel and adopt require actions.

On cold launch, a previously authenticated, pin-scoped read-only preview may remain visible after confirmed network loss. When the initial bridge snapshot is empty, the preview can mount a direct-only registry without a native registration, native requests, dictation or route callbacks. Revocation removes the preview. Recovery requires fresh native verification and a new generation.

Fleet, Settings and the connection screen let the user manually select an independently paired T3 host. Activation rechecks the pinned endpoint and opens the destination's own workspace. A reciprocal relay with a matching checkpoint takes precedence. Once handoff starts, a validated receipt is required. A family grant alone never authorizes an independent switch. The current shell keeps host selection manual. Within a host, the app can retry a connection and prefer a previously verified address.

On a device with multiple paired hosts the primary transport's cached route cannot select a chat. The workspace owns the cross-host choice. An unfinished draft, a removed chat or a preference read past the multi-host launch deadline opens the list. Single-host installations can still migrate their saved route.

## File transfers

The filename on a reply opens the current environment's attachment or workspace viewer. The separate arrow invokes the Files picker. Checksum text opens inline. Installers open their file information and an explicit save action.

The embedded feed keeps the first prompt accessible when the keyboard opens on a short conversation with a photo. Check this with a landscape tablet, both with and without the sidebar, and verify that opening the photo still displays the full image.

The pinned bridge uses a separate ephemeral session for file transfers. Explicit downloads of potentially large files use a HEAD probe to enable two to six parallel byte ranges for assets of at least 4 MiB. The workers validate the response range, length and available validators before accepting the file. A failed probe or incompatible range response falls back to a single download task. Uploads stream directly from an app-owned file. Each `transferProgress` event carries request, host and generation identifiers, direction, byte counts and bytes per second. Quick Look and the Files picker receive local URLs. This event requires no new initial property or RPC.

`getCachedMedia({hostId, generation, cacheKey})` returns `{fileUri, mimeType?, byteLength}` or null without network access. `downloadToTempFile` accepts an optional stable `cacheKey`. Keyed misses and recognized image filenames skip HEAD. Concurrent requests for one key share a GET. The caller must change the key when the resource changes. The cache hashes the host ID, pinned fingerprint and key, keeps protected files and metadata under `Library/Caches/MagpieMediaCache`, and evicts least recently used entries within 512 MiB. Files above 32 MiB and writes that cannot be persisted retain temporary-file semantics. Teardown clears the temporary directory. Cached URLs can expire through eviction or OS cleanup.

The link host forwards lengths and validators. Active asset downloads and attachment uploads have a 60-second inactivity timeout. Other routes retain a 30-second deadline. Run `npm --prefix hosts/t3-mobile-link test` for proxy coverage and `T3RNBridgeTests` on Apple hardware for the native session.

## Integration status for R99

Live provider registration now uses the Podfile-generated `MagpieAutolinkedModulesProvider` and the host's `ExpoModulesProvider` subclass. `OmniShell` observes the React Native store, and Settings reads its permission and first-paint state. The lifecycle below describes the integrated contract. Windows repository gates do not prove CocoaPods generation, Xcode compilation or runtime module registration; those still require the pinned Apple-host workflow and device verification.

## Lifecycle

`MagpieOmniApp` installs `MagpieExpoAppDelegate` while retaining `OmniShell` and its SwiftData model container. `OmniShell` starts `T3DomainStore.observeReactNative()` at user-initiated priority. On cold start the independently paired host verifies hello, descriptor and sync concurrently in one pinned session. The store applies that health result before publishing live state. Fleet checks join the same request. A failed preferred address falls back to the address race. A 401 clears the preview and stops automatic attempts. Family-only grants still require reciprocal validation. Teardown is serialized before replacement activation.

The loading indicator is confined to the period without a mounted surface. A preview upgraded in place on the same host and environment carries its first paint into the live generation. If the preview has yet to report, its first paint can arrive once during the first second of that upgrade. Live paint or teardown closes the window. Routes, transport events and all privileged calls retain their generation checks. On regular-width devices the sessions detail starts with the Magpie sidebar collapsed and provides a leading-edge toggle. The surface measures actual bottom overlap whenever its container or safe area changes.

`T3ReactNativeHost` retains one Expo factory, delegate and root surface. `T3ReactNativeTabView` attaches that surface to a retained modal presenter, measures the bottom safe-area/tab inset, and forwards appearance changes. Keyboard transitions retain the stable inset for the current window size. `setVoiceOverlayVisible(Bool)` fades the bottom bar and disables hit testing without changing the surface layout. Host changes, detachment and leaving the foreground restore the bar. Detaching a tab does not create a second runtime. Host properties and events contain identifiers, permissions and presentation data only.

On background entry the coordinator advances the details lifecycle counter. The next request on each paired host retires its previous details listener and cookie. A delayed request from an older cycle cannot replace the new listener. Picture in Picture uses a separate preview listener. A hidden details document can warm the active thread, and known machine labels stay disabled until the host responds to the handoff check.

## Expo 58 registration

The real API is `ModulesProvider.getModuleClasses() -> [ExpoModuleTupleType]`, where each tuple is `(module: AnyModule.Type, name: String?)`. `ExpoReactNativeFactoryDelegate` has no modules-provider override. Expo's Objective-C factory creates a private `AppContext` in `host:didInitializeRuntime:` and invokes `registerNativeModules()`. That calls `AppContext.modulesProvider()` and registers the generated `ExpoModulesProvider` through `moduleRegistry.register(fromProvider:)`.

The native bridge must therefore enter that generated provider while preserving every autolinked module. A separate, unused `AppContext` or delegate method with an invented signature cannot register the live Hermes runtime. No swizzle, KVC or modification of installed Expo sources is permitted. The CocoaPods integration and its local provider must be verified against the pinned Expo 58 sources before a workspace build.

## Security boundary

`RNBridge/MagpieNativeSessionAdapter.swift` owns ephemeral URLSession instances and the generation-scoped request/socket/file registries. It reuses `T3PinPolicy` and leaf P-256 SPKI fingerprint verification. It disables cookies, credentials and response caches, rejects HTTP redirects and 3xx responses, validates environment/host identity, restricts URLs to the active HTTPS/WSS authority and path prefix, rejects encoded traversal, and checks RPC/media permissions. Sockets use short-lived scoped tickets; persistent paired credentials stay in Keychain and native request headers. Deactivation cancels in-flight work and removes owned temporary files.

The internal details WebUI uses a generation-scoped loopback entry and HttpOnly cookie. Every upstream HTTP request, including immutable hashed assets, requires native device authentication to the paired authority. After authorization, full image GETs under `/api/assets/`, `/api/attachments/` and `/attachments/` can reuse the host-scoped media cache for one hour. The link proxy requires a validator for private image caching. Range requests, cookie-bearing responses, documents and control APIs stay outside this cache. The immutable bundle cache retains its separate policy. Credentials and upstream cookies never enter the document or RN props.

For an explicitly enabled diagnostic run, `MAGPIE_WEB_DIAGNOSTICS=1` records only typed route class, phase, cache source, HTTP status, generation and a fresh random request UUID to the `web-surface` OSLog category. It is off by default. HTTP success and WebSocket upgrade are not DOM readiness or proof of live Agents authentication; those must be correlated with the renderer's actual ready/deadline result, without logging its route or content.

The coordinator rejects old-generation events and calls except for the single preview paint described under Lifecycle. Thread details use the selected environment's verified native session, including read-only peers. Each WebView uses a nonpersistent store so loopback cookies cannot replace those of another host. A draft has no details document until its first message creates a thread.

`dictationStart`, `dictationStop` and `dictationCancel` take `{requestId, hostId, environmentId, generation}` with optional `locale` on start. Each call requires actions on that exact verified session. Changing drafts, replacing the owner or revoking the pairing cancels its recording. A primary launch preview cannot authorize dictation or a details document. Independently verified peers keep their own capabilities when that preview upgrades. Direct registry connections never borrow a paired host's native session. Bridge errors do not include endpoint credentials or server payloads. Neither initialProps nor the embedded resolver may introduce Clerk or other unapproved authentication/native modules.

`scripts/t3-web-container.mjs` retains its historical filename but now audits only this RN boundary, its native transport and core fingerprint dependency. The iOS gate grants exact Expo/React imports to the named boundary files and one UIKit representable to the tab surface; sibling pages retain pure SwiftUI and repository-local dependency rules. No outer web presentation is permitted. The pinned official app may retain approved internal RN renderer modules, as recorded in `scripts/t3-rn-lock.json`.

## Verification and siblings

The app owns one T3 domain store for the lifetime of the native bridge. Recreating a SwiftUI shell must not replace the bridge's route or paint callbacks. A rejected first-frame delivery retries only while the transport and generation still match. When returning to the foreground, timing out or retrying, the store checks for an accepted paint from the same host and generation. Neither a timer nor a successful network probe counts as a frame.

Session controls reserve their own hit area above the composer. The agents control opens the registered agents sheet in the embedded workspace. The tablet voice overlay uses the conversation column for both rendering and gestures. Keyboard changes consume unused space below a short conversation before moving messages. On reattachment the host measures the bottom bar again, retaining the last valid measurement for the same window geometry.

Details reconnect through a ready loopback listener and a completed upstream WebSocket handshake. File actions resolve fresh URLs for attachments and permitted workspace files, never from arbitrary paths. Inline previews retain authorized local media across URL renewal, separate from remote playback and scoped to the current pairing. Verify these paths on a short thread with a completed subagent, an image and a downloadable reply after cold launch and after backgrounding.

Run the complete command set in [DEVELOPMENT.md](../../DEVELOPMENT.md). Isolated negative gate tests cover bad pins, redirect acceptance, cross-prefix access, stale generation, credential props, unapproved modules, Clerk and outer-browser regressions. XCTest covers native adapter behavior and store/host/coordinator wiring. Windows can audit Swift syntax and the actual Expo API signatures; Xcode 26 compilation, CocoaPods generation, runtime module lookup and device presentation still require an Apple host.

Sibling contracts: native T3 RPC and failover in `Connection/`, paired credentials in `T3SecretStore`, SwiftUI fleet/settings, the DSH host protocol, and the independent `TaskIsland` extension. Changing this surface does not grant permission to alter those contracts.
