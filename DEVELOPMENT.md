# 开发与验证

从仓库根目录运行。代码门禁需要 Node.js 22+、Python 3.10+ 和 PyYAML。宿主协议测试还需要 npm 与 Git。首次安装 Python 依赖时可在仓库外的虚拟环境执行 `python3 -m pip install PyYAML==6.0.3`。Windows 可把 `python3` 换成 `python`，把 `npm` 换成 `npm.cmd`。

```sh
node scripts/check-privacy.mjs
node scripts/check-ios-compat.mjs
node scripts/test-gates.mjs
python3 scripts/check-omni-project.py
python3 deploy/cloud/verify-omni-stack.py --self-test
python3 -m unittest discover -s deploy/tests -v
python3 -m unittest discover -s automation/tests -v
python3 scripts/check-workflows.py
npm --prefix hosts/dsh-mobile-link ci --ignore-scripts
npm --prefix hosts/dsh-mobile-link test
npm --prefix hosts/t3-mobile-link ci --ignore-scripts
npm --prefix hosts/t3-mobile-link test
```

隐私和 iOS 门禁也检查未跟踪的源文件；`test-gates.mjs` 在系统临时目录的副本中执行正反例，不修改工作树。工作流检查解析 YAML，并运行四上游的离线自测。发布审计请从 `git archive HEAD` 解到独立空目录，在副本中执行上述命令，保留退出码，以发现漏提交的文件和对外部工作树的意外依赖。对外推送前还应单独审核拟公开分支的历史文件、提交说明、作者和提交者邮箱。

## Apple 构建

使用 Xcode 26 和 XcodeGen。选择与所用 Xcode 匹配的 iOS 模拟器，按需要在 iOS 18、26 及紧凑、常规布局上分别验证。上游 UIKit 导航参考控制器仅用于 iOS 26 的测试 target。真网关联调需要单独配置受控实例，凭据保存在仓库外。

```sh
xcodegen generate
swift test --package-path Packages/DSHCore
swift test --package-path Packages/T3MobileCore
xcodebuild -project MagpieOmni.xcodeproj -scheme MagpieOmni -destination 'generic/platform=iOS Simulator' IPHONEOS_DEPLOYMENT_TARGET=18.0 CODE_SIGNING_ALLOWED=NO build-for-testing
udid=$(xcrun simctl list devices available --json | python3 scripts/select-apple-ci.py simulator)
xcodebuild test -project MagpieOmni.xcodeproj -scheme MagpieOmni -destination "platform=iOS Simulator,id=$udid" IPHONEOS_DEPLOYMENT_TARGET=18.0 CODE_SIGNING_ALLOWED=NO
```

GitHub Actions 在 `macos-26` 上执行同样的构建和测试，再用真机 SDK 归档。IPA 顶层是 `Payload/MagpieOmni.app`，包含 `TaskIsland.appex`。[产物与发布入口](README.md#从源码构建)

会话页使用 WebView，只需 XcodeGen 和 Apple SDK，不安装 CocoaPods、Expo 或 Hermes。归档检查必须确认包内没有 `React.framework`、`hermesvm.framework` 或 `main.jsbundle`，防止重新引入 RN 运行时及其启动崩溃。
