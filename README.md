# Magpie Omni Remote

iPhone 和 iPad 上的原生工程控制台。在同一个 SwiftUI 应用里管理 Magpie 网关、操作 T3 Code 工程线程，并让 DSH 宿主接手续跑长步骤。桌面和云端可以各部署一套，手机保留三个域各自的身份、权限和执行位置。

```mermaid
flowchart TB
    iOS[三合一 SwiftUI 客户端 · iPhone / iPad]
    iOS -->|管理 API| M[Magpie · 统一模型网关]
    iOS -->|固定证书的 HTTPS / WSS| T[T3 Mobile Link · T3 Code 工程总控台]
    iOS -->|固定证书的 HTTPS / WSS| D[DSH Mobile Link · 常驻容错执行器]
    T -->|已配置的 Agent 模型请求| M
    D -->|已配置的模型请求| M
    M --> P[模型提供商与备用路由]
```

## 手机上能做什么

- **原生界面**。产品界面 100% 纯 SwiftUI，零 WebView，支持 iOS / iPadOS 17.0+。iOS 26 使用 Liquid Glass，旧系统回退到 Material。iPad 可用分栏导航。
- **三域工作流**。在 Magpie 查提供商、路由组、用量和会话。在 T3 Code 查看工程线程、Diff 与终端。在 DSH 管理常驻会话、队列、定时任务和执行回执。
- **设备接力**。「设备」面板可统一切换到桌面或云端，也可逐域开启自动接力。手机先探测同一 family 的对端，逐域显示结果。进行中的 DSH 或 T3 任务须核对会话、检查点和接管回执。普通进程内存与 PTY 留在原执行端。[设备接力与故障处置](docs/DEVICE-HANDOFF.md)

## 快速开始

1. 准备一个可达的 Magpie，在「节点」用该实例自己的 URL 和 Web Key 添加连接。一个节点就可以开始管理网关。
2. 在需要手机控制的桌面或云端分别启用宿主插件，在本机面板完成配对，再从手机顶栏切换工作台。[DSH 宿主](hosts/dsh-mobile-link/README.md) · [T3 宿主](hosts/t3-mobile-link/README.md)
3. 需要接力时，将同域桌面与云端节点配成 family，各端分别授权并核对源码修订。先用一个可重复的小任务演练，再接手实际会话。[三域工作流](docs/ULTIMATE-WORKFLOW.md) · [云端三件套部署](docs/CLOUD-DEPLOYMENT.md)

## 从源码构建

在装有 Xcode 26 的 Mac 上，从仓库根目录运行以下命令。打开生成的项目，选择 `MagpieOmni` scheme 及可用 iPhone 或 iPad 模拟器。

```sh
brew install xcodegen
xcodegen generate
open MagpieOmni.xcodeproj
```

GitHub Actions 每周日 02:15 UTC 构建 IPA，也可手动运行 **iOS build and XCTest**。成功后下载 `MagpieOmni-unsigned` Artifact，解压并运行 `shasum -a 256 -c MagpieOmni.ipa.sha256`。其中 IPA 未签名，装入真机需要自行签名。推送 `v*` 标签会发布对应 Release，手动构建仅在勾选 `publish_release` 时发布。[本地测试和编译命令](DEVELOPMENT.md)

## 上游、隐私与许可

每日检查 Magpie 客户端、Magpie 网关、DeepSeek Harness 和 T3 Code fork 的默认分支与正式 Release。四个独立 PR 各有更新记忆，由 Codex 与 DSH 分工评审。云端主控按需滚动部署、回滚并自动修复，每日发送 Bark 简报。[自主循环与移动端只读 API](docs/AUTO-LOOP.md) · [上游同步与冲突处理](docs/UPSTREAM-SYNC.md)

设备凭据保存在 Keychain。请分别配置各端的凭据、证书和配对授权，公开 Issue 与测试样例只使用脱敏数据。隐私门禁扫描源码、资源和元数据，诊断只列文件、行号及规则。[开发门禁](DEVELOPMENT.md)

本项目采用 MIT 许可。感谢 Magpie Remote、Magpie、DeepSeek Harness、T3 Code 及两个 Mobile Link 项目的贡献者。再分发时请保留对应的原始声明与随附许可。[LICENSE](LICENSE) · [第三方归属](THIRD_PARTY_NOTICES.md) · [修订记录](upstream/LOCK.json)
