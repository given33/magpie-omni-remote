# Project conventions

Product UI is pure SwiftUI. WebKit and WKWebView are prohibited.

Use only Apple frameworks and repository-local code. Keep Magpie, DSH and T3 Code behind the unified domain and adapter contracts. Use `@Observable` main-actor stores, `MagpieTheme` colors and `MagpieLiquidGlass` surfaces. Keep network work off the rendering path. Preserve keyboard navigation, Dynamic Type and the system Reduce Motion preference.

Build from `project.yml` with XcodeGen. The minimum OS is iOS 17. Guard newer APIs at their introduction version, providing working Material, navigation and transition fallbacks. Generated Xcode projects and build products stay local.

Store device-scoped credentials only in Keychain. Use synthetic `.invalid` hostnames and documentation IP ranges for fixtures. Keep secrets, personal endpoints, user paths, identifying image metadata and logs outside the repository. Do not print credentials even on check failures. Keep imported revisions distinct from the four tracked heads in `upstream/LOCK.json`.

Run the repository gates and both host suites documented in DEVELOPMENT.md before staging. Run the Xcode build and XCTest suite on an Apple host. Exercise compact and regular layouts on iOS 17 and 26 for navigation changes.

## Subsystem design and review

Start with `docs/subsystems/README.md`. Name the subsystem, previous behavior, new behavior, siblings and verification in the change description. Update the reference in the same change when its contract moves.

## Code standards and community PRs

Use `docs/code-standards.md` before writing, executing a candidate or merging. Publish evidence on the reviewed head. Isolate each upstream candidate and inspect the full upstream source range as well as its local ledger.

## Lessons

Read `LESSONS.md` before work. The nightly UTC digest projects recurrence. Three distinct UTC dates produce a rule for `docs/code-standards.md` and a regression obligation in the reviewed repair.
