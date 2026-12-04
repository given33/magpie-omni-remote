# T3 Code 官方前端容器

## 来源与变更

来源为 `given33/t3code-mobile-open` 的 `main`，本次通过 `gh api` 读取并固定；完整修订见 `upstream/LOCK.json` 的 `importedSources`。保留 MIT 许可于 `upstream/licenses/t3code-mobile-open-MIT.txt`。这里的“官方前端”指宿主提供的 T3 Code 页面，客户端不复制或重写其列表、线程、工作流、子代理或右侧面板。

| 上游文件 | 本地实现 | 必要适配 |
|---|---|---|
| `ios/T3Mobile/App/OfficialWebView.swift` | `MagpieOmni/Features/T3Code/Views/OfficialWebView.swift` | 使用现有 observable `T3DomainStore`、共享 `T3PinPolicy` 和系统背景色；去除独立 App 的截图缓存；补全 `openRoute` 和 `voiceEvent` 原生调用 |
| `ios/T3Mobile/Connection/BrowserSession.swift` | `MagpieOmni/Features/T3Code/Connection/BrowserSession.swift` | 消除 `Endpoint`、错误类型命名冲突；保留完整 Cookie 校验、宿主加公钥的数据仓隔离以及撤销配对时的数据清理 |
| `ios/T3Mobile/App/VoiceDictation.swift` | `MagpieOmni/Features/T3Code/Views/VoiceDictation.swift` | 增加 T3 命名前缀；接入当前会话 ID 检查、后台停止与 bridge 语音事件 |
| `ios/T3Mobile/Connection/PinnedTransport.swift` | `Connection/T3PinnedTransport.swift`、`T3APIClient.swift` | 复用已存在的连接池、原生 RPC 和叶证书 P-256 SPKI 策略；新增官方 `webSession` 请求 |
| `ios/T3Mobile/App/PairingView.swift`、`QRCapture.swift` | 保留 `Views/T3PairingView.swift` 与共享 `QRCapture` | 沿用扫码、手电筒、粘贴、显示安全码及原生 Keychain 配对流程，避免重复相机实现 |

上游 `ios/Core` 与本地 `Packages/T3MobileCore` 已逐文件比较：`Pairing.swift`、`FailoverPolicy.swift` 及协议测试/多数 fixtures 一致；本地保留证书有效期检查、Apple 原生 CryptoKit、原生 RPC 模型、线程路由和既有兼容测试。没有引入上游 Linux 的 COpenSSL 系统模块，也没有增加 App 第三方依赖。

## 运行与安全边界

`RootView → MainTabView → sessions → T3RootView` 不依赖 Magpie 已连接。未配对时显示单一原生引导，扫码或粘贴由 `T3PairingView` 完成。已配对时，Fleet 提供当前宿主的已固定地址和健康状态，原生 `POST /mobile/v1/web-session` 使用 Keychain 中的 bearer 授权，仅将服务器的短期 Cookie 注入独立数据仓。

Cookie 必须只有一个、宿主限定、路径 `/`、Secure、HttpOnly、SameSite Strict，Max-Age 在 1 至 3600 秒内且未过期。数据仓键包含宿主 ID 和固定公钥；换公钥不继承旧网页数据；撤销配对时清理相关路由和浏览数据，独立配对的兄弟宿主不受影响。原生请求、网页 TLS challenge、下载均使用同一个 `T3PinPolicy`；叶证书算法、公钥、有效期及 P-256 SPKI 由现有 Core 验证。

保留官方子资源内容规则：只允许当前 HTTPS/WSS authority。导航和消息要求当前会话、可信主框、HTTPS、相同主机与端口，并拒绝子框导航；仅用户明确点开的外部 HTTPS 链接交给系统浏览器。下载禁止重定向，临时文件受完整文件保护并在预览结束后清除。`t3Mobile` 消息经过 32 KiB 限制和 `BridgeEvent` 解码，支持 ready、route、theme、ui、ws、authExpired。页面主题仍由官方前端管理。

原生桥接包含 `toggleSidebar`、`openRoute`、`insertDraft`、`setKeyboard`、`reconnect`、`voiceEvent`。语音只在设备上识别，只插入当前会话的草稿，不自动发送。宿主切换或退到后台停止识别。

Family 仍由 `T3DomainStore` / `T3FleetAdapter` 负责：双向身份验证、健康检查、checkpoint、目标 claim 及目标环境路由校验。切换成功后将目标路由写入目标宿主加公钥对应的路由槽；新容器在首次页面脚本执行前恢复该路由。没有把 DSH 增加为独立会话 Tab；DSH 功能以其实际接入的 T3 宿主前端为准。DSH Core、宿主协议与安全实现保留，供已有传输和 Live Activity 兼容使用。

## 页面结构审查清单

| 底栏 / 页面 | 内容与入口 | 顶栏 |
|---|---|---|
| Agents | 原版 Agent 列表、运行与模型管理；未连接 Magpie 时进入连接管理 | 原有操作、右上 Fleet |
| 用量 | 原版使用量、消耗与配额视图；未连接时进入连接管理 | 原有操作、右上 Fleet |
| 路由 | 原版实时路由、决策链与备选 | 原有操作、右上 Fleet |
| 会话 | 未配对：T3 配对引导；已配对：宿主 T3 全页面，侧栏、线程、工作流、子代理及 Diff/文件/终端/PR 由该前端提供 | 左：T3 侧栏；右：Loop、设备听写、Fleet。使用系统工具栏，不增加外层顶部 inset |
| 更多 | 原版服务器摘要与全部功能网格；统一进入“设置中心” | 右上 Fleet |
| 更多 → 设置中心 | Magpie 服务器管理、T3 配对、桌面/云端 Fleet、Loop 主控与镜像、两个自动接力开关；Magpie 设置、T3 状态、关于与隐私 | 保留原版系统导航；Magpie 断开仅禁用其服务器偏好 |
| T3 → Loop | 原生 Loop 中心：工作流、路由层级、PR、审查、部署、Lessons 与 digests，含详情深链 | 系统 Sheet 关闭/完成；不使用网页容器 |
| Fleet | Magpie 与 T3 独立宿主、Family、全量切桌面/云端、Loop 状态和入口 | 原生 Sheet，支持跨 Sheet 配对 |

所有页面结构来自源码接线审查，不是模拟器截图或真机运行证明。官方前端实际功能受已部署宿主版本和权限控制。

## 门禁与验证

`check-privacy.mjs` 和 `check-ios-compat.mjs` 只放行上述两个确切容器路径，且共享 `t3-web-container.mjs` 验证证书策略、数据仓、Cookie、主框与来源检查及 bridge。其他目录或 T3 目录内新增文件仍拒绝网页 UI。`test-gates.mjs` 包含其他目录、同目录未授权文件及删除 pin/origin/frame/resource 检查的反例。

`check-omni-project.py` 保留 XcodeGen、iOS 17、ATS、零远程依赖、DSH/T3 传输固定与重定向检查、48 个 RPC 权限对照、Loop Keychain/元数据约束及 `LESSONS.md` 不进入跨项目记忆的拒绝用例；前端断言更新为原版五槽与官方容器。

本地执行记录见 `docs/verification/t3-official-embed.md`。Apple 主机仍需编译、XCTest，并在 iOS 17/26、紧凑/常规布局下检查配对、侧栏、键盘、草稿、附件、系统下载预览、Family 接力和 Loop。此任务仅本地验证，不触发发布工作流或 IPA。

UI-1 的十个壳层文件逐字节保留；规划者确认的唯一必要适配是设置中心的 T3 偏好分区：移除不再生效的原生工作流/终端默认值，显示真实网页会话与能力，并由该唯一设置中心进入宿主/Family/撤销配对详情。
