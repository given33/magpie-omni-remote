# M1 foundation review

## Scope

`MagpieOmni/App` contains the entry point, workspace switcher, fleet panel, adaptive Magpie navigation and tab customization. `Core/Unified` contains `OmniDomain`, `FleetNode`, `OmniServiceAdapter`, `HandoffPolicy` and `UnifiedFleetStore`. Existing feature modules, models, resources and tests were imported from the locked Magpie Remote archive. This historical review covers the Magpie import. The integrated DSH and T3 Code workspaces are documented in the root README.

## Compatibility changes

| Source | API and behavior |
| --- | --- |
| `App/MainTabView.swift` | On iOS 26, `Tab` and `tabBarMinimizeBehavior` provide the floating, collapsing system tab bar. The overflow menu exposes the unpinned pages. The compact fallback uses tagged `TabView` pages and `tabItem`. Regular width uses `NavigationSplitView` on all supported versions. This replaces `TabSection` and `sidebarAdaptable` in the product. |
| `Core/Design/MagpieLiquidGlass.swift` | Availability-guarded `Glass`, `glassEffect` and `GlassEffectContainer`. Interactive capsules use regular Material on older OS versions. Other shapes use Material or grouped backgrounds. The two zoom helpers provide the native navigation transition on iOS 18 and ordinary navigation on iOS 17. |
| `Features/Agents/AgentsView.swift`, `Features/Groups/GroupsView.swift`, `Features/More/MoreView.swift`, `Features/Providers/ProvidersView.swift`, `Features/Sessions/SessionsView.swift` | Moved all matched transition sources and zoom destinations to the shared helpers. The complete destination list remains accessible after unpinning any tab. |
| `MagpieOmniTests/UpstreamNavigation/MagpieCompactShellController.swift`, `LiquidTabOverflowMenu.swift`, `MagpieOmniTests/TabShellTests.swift` | The original UIKit reference implementation and its controller test run on iOS 26. This covers `UITab`, tab selection APIs, the UIKit minimize behavior and `UIGlassEffect`. Production navigation uses SwiftUI. |

## Privacy changes

* Removed the domain-specific credential injection in `RootView` and `AppModel`, the prefilled credential in `ConnectionEditViewModel`, and the key-presence exception in `ConnectionListView`.
* Replaced endpoint/key fixtures in `ModelDecodingTests`, sample tokens, provider account addresses, private hosts and path examples across tests, UI and localization catalogs. Removed individual contact links from `AboutView`.
* Removed the plaintext user defaults fallback from `KeychainStore`. Client cookies are ephemeral and scoped to the connection. Redirects must keep the original origin. A configured SHA-256 certificate pin supplements normal TLS trust checks.
* Removed EXIF, free-form text and timestamp metadata from icons while preserving their rendering chunks. The privacy gate reports only file, line and rule.

## Reproduction

From the repository root with Node 22 or later, Git and Python 3 available:

```sh
node scripts/check-privacy.mjs
node scripts/check-ios-compat.mjs
node scripts/test-gates.mjs
python scripts/verify-import.py --check-heads
```

The gate self-test writes and removes temporary violations and checks the diagnostic classes and exit codes. The import verifier compares the locked archive in memory. It checks Swift source and original XCTest method coverage, exact vector and asset catalog bytes, PNG rendering chunks and localization counts. `--check-heads` separately compares live branch heads, which can advance after import.

The current XcodeGen graph, including both local Swift packages, is checked by `python scripts/check-omni-project.py`.

The Windows host could perform static verification. XcodeGen, Xcode, an iOS runtime and paired live gateways remain necessary for Apple SDK compilation, XCTest, interactive layout checks and real network handoff acceptance. See DEVELOPMENT.md for the Apple-side commands.
