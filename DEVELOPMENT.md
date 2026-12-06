# Development and verification

Run from the repository root with Node.js 22+, Python 3.10+, PyYAML 6.0.3, npm and Git. On Windows use `python` and `npm.cmd`. Install Python tooling in a repository-external virtual environment. Never read or copy real credentials into fixtures.

```sh
node scripts/check-privacy.mjs
node scripts/check-ios-compat.mjs
node scripts/test-gates.mjs
python scripts/check-omni-project.py
python deploy/cloud/verify-omni-stack.py --self-test
python -m unittest discover -s deploy/tests -v
python -m unittest discover -s automation/tests -v
python scripts/check-workflows.py
npm --prefix hosts/dsh-mobile-link ci --ignore-scripts
npm --prefix hosts/dsh-mobile-link test
npm --prefix hosts/t3-mobile-link ci --ignore-scripts
npm --prefix hosts/t3-mobile-link test
```

Privacy and compatibility gates scan untracked source too. `.dev/`, `Pods/`, `build/`, `DerivedData/`, `node_modules/` and compiler caches are generated inputs, excluded from repository traversal. `test-gates.mjs` copies auditable files to an OS temporary directory and runs each mutation there, then removes the directory even after a failed assertion. `OMNI_AUDIT_ROOT` is only an explicit fixture-root override; normal checks use this repository.

The T3 tab is an RN Brownfield surface. Read [the boundary contract](docs/subsystems/t3-official-container.md) before changing its module inventory or native transport. There is no outer browser fallback. Magpie, DSH and Loop remain SwiftUI. The minimum application OS is iOS 18.0; the independent local core packages retain their existing supported platforms.

## Apple host

Use stable Xcode 26, XcodeGen and the Ruby/Bundler versions pinned in CI. Prepare the mobile source at the exact SHA in `scripts/t3-rn-lock.json`; do not substitute an unreviewed head. `T3_RN_MOBILE_DIR` may point at an already prepared external mobile checkout. Preparation uses the isolated embedded configuration and must not read `.env` files.

```sh
node scripts/prepare-t3-rn.mjs
xcodegen generate
bundle install
bundle exec pod install
swift test --package-path Packages/DSHCore
swift test --package-path Packages/T3MobileCore
xcodebuild -workspace MagpieOmni.xcworkspace -scheme MagpieOmni -destination 'generic/platform=iOS Simulator' ARCHS=arm64 ONLY_ACTIVE_ARCH=YES IPHONEOS_DEPLOYMENT_TARGET=18.0 CODE_SIGNING_ALLOWED=NO build-for-testing
udid=$(xcrun simctl list devices available --json | python scripts/select-apple-ci.py simulator)
xcodebuild test -workspace MagpieOmni.xcworkspace -scheme MagpieOmni -destination "platform=iOS Simulator,id=$udid" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES IPHONEOS_DEPLOYMENT_TARGET=18.0 CODE_SIGNING_ALLOWED=NO
```

Build the CocoaPods workspace; building the standalone Xcode project does not link Expo. `TaskIsland` stays independent of RN/Expo. CI archives the app, checks Hermes bytecode, the resource inventory and the extension, and only publishes through the existing opt-in/tag release policy.

XCTest must validate RN store activation, route/paint callbacks, stale handles, teardown, native pinning and proxy permissions. On iOS 18 and 26, exercise compact/regular layouts, pairing, offline retry, host switch, first paint, keyboard/tab insets, modal presentation, Dynamic Type, Reduce Motion and foreground/background reuse. Confirm `requireOptionalNativeModule("MagpieOmniBridge")` resolves in the embedded Hermes runtime and the autolinked module set remains present. Windows static audits do not prove Xcode compilation or runtime behavior.

Before delivery, compare the actual modified files against the task scope and report command exit codes. Do not commit, push or publish without explicit authorization. A review handoff is `ready_for_review`, not final acceptance.
