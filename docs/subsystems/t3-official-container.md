# T3 Code 官方前端容器

## 来源与职责

来源为 `given33/t3code-mobile-open`，修订与导入记录见 `upstream/LOCK.json`，许可证见 `upstream/licenses/t3code-mobile-open-MIT.txt`。官方页面由 T3 宿主提供；客户端不复制线程、工作流、子智能体与侧栏业务。唯一浏览器边界是 `OfficialWebView.swift` 与 `BrowserSession.swift`，Magpie 和 Loop 界面继续使用 SwiftUI。

`RootView → MainTabView → sessions → T3RootView` 不依赖 Magpie 已连接。未配对时保留原生 `T3PairingView`；已配对时显示官方容器。原生顶栏已移除侧栏、Loop、麦克风和 Fleet 按钮，侧栏由页面自身提供，Loop 和设备接力从“更多 → 设置中心”进入。

## 会话、安全和手机附件

原生 `POST /mobile/v1/web-session` 使用 Keychain bearer 授权，只把宿主的短期 Cookie 注入按宿主 ID 与固定公钥隔离的数据仓。Cookie 必须唯一、host-only、路径 `/`、Secure、HttpOnly、SameSite Strict，Max-Age 为 1–3600 秒且未过期。撤销配对清除对应数据和路由；兄弟宿主互不影响。

原生请求、网页 TLS challenge 和下载共用 `T3PinPolicy`，校验有效期与叶证书 P-256 SPKI。子资源只放行当前 HTTPS/WSS authority；同域不同端口仍被阻止。页面导航和 bridge 只接受当前已认证会话的同源主框架，拒绝子框架导航。只有用户点击的外部 HTTPS 链接交给系统。下载拒绝重定向，临时预览启用文件保护并在结束后清理。bridge 限制 32 KiB，按 `BridgeEvent` 解码。

HTML `<input type="file" multiple>` 使用系统原生选择器提供拍照、照片图库与文件选择，无自定义 open panel 覆盖。同源 `/api/attachments/upload/...` POST 按设备 actions 权限转发；网络内容规则不匹配本地 `blob:` 与 `data:` 缩略图。它们不能绕过导航、来源和下载检查。相机用途覆盖配对扫码与拍摄附件；图库用途为选择图片或视频上传，两项说明在 `project.yml` 与 `MagpieOmni/Resources/Info.plist` 保持一致。

`t3-proxy.mjs` 仅对四条线程读取路由 `/api/orchestration/threads/:id` 及其 `/transcript`、`/bounded`、`/history` 后缀保留安全编码的线程 ID，兼容含编码冒号的子智能体标识；编码斜线、反斜线、点段、控制字符、查询/片段分隔符与更多百分号层仍拒绝。其他路径继续执行原有规范检查。Swift `T3Method` 与代理 read/write/terminal 三组严格集合相等，权限分别为 `true`、`actions`、`actions && terminal`，未审计方法默认拒绝。

## 键盘、容器保活与原生语音

App 层 `OmniShell` 提前调用 `observeBrowser()`，已建立的容器保存在域存储内，切换底栏复用会话和网页。首帧使用容器背景遮罩并等待 painted，不显示图标占位。切换宿主后按新的绑定重建，后台停止语音。

监听键盘 willShow、willChangeFrame、willHide，将系统持续时间传给 `setKeyboard(px, ms)`；外层滚动偏移固定为零，内部消息列表正常滚动。`t3-mobile-link` 0.5.2 对 composer、滚到底部按钮与 `[data-floating-subagents]` 胶囊使用同一 `translate3d`，曲线为 `cubic-bezier(0.38, 0.70, 0.125, 1)`。键盘动画不改变容器高度、不使用 height transition；消息尾部 padding 只在边界更新，关闭后延迟收回。Reduce Motion 关闭过渡。浏览器回归检查逐帧同步和 CDP 动画区间 LayoutCount 增量为 0。

语音使用与 DSH 相同的设备端 `LocalDictation`，页面麦克风通过原生 bridge 启动，不使用网页录音上传。校验主框架、会话、actions 权限、近期真实触摸与触摸位置；权限首次授权后要求新的手势。松手将识别结果插入当前线程草稿，不自动发送；切线程、换宿主或进入后台取消。

## Magpie、接力与 Auto-Loop

T3 已配对宿主通过经认证且固定公钥的 `/mobile/v1/magpie` 自动下发对应 Magpie 连接；设备将凭据写入 Keychain，元数据按宿主身份关联，保留用户手动连接。缺失或无效配置不会覆盖现有连接。手动添加仍在设置中心。Magpie/T3 自动接力和局域网优先默认开启，尊重已保存的关闭状态；设置中心和 Fleet 使用相同存储及域适配器。

Auto-Loop 的执行入口改为云端 T3 scheduled tasks，调用一次性 runner；`omni-loop-mirror` 只同步主控 journal 和香港状态投影，不运行调度循环。镜像不代替主控提交入口。角色、独立候选、审查、回滚与记忆隔离契约见 `docs/AUTO-LOOP.md`，与网页容器和接力分别管理。

## 验证

运行 `node scripts/check-privacy.mjs`、`node scripts/check-ios-compat.mjs`、`node scripts/test-gates.mjs`、`python scripts/check-omni-project.py`、`npm --prefix hosts/t3-mobile-link test`；显式调用 `scripts/t3-web-container.mjs` 的 `auditOfficialContainer()` 必须得到 `[]`。浏览器回归为宿主目录 `npm run test:browser`，外部提供 Playwright 和证据目录，不增加生产依赖。

Apple 主机运行 DSHCore/T3MobileCore SwiftPM、Swift 6 iOS 17 build-for-testing、XCTest 与无签名 IPA archive。真实 iOS 17/26 的拍照、图库、文件选择、交互式键盘和紧凑/常规布局仍需设备验收，桌面浏览器不能替代系统选择器验证。

## WebView 恢复与归档边界

0.2.1 恢复 RN 迁移前的官方 WebView、会话 Cookie 更新、路由恢复和容器保活。现有崩溃报告包含 RN 的 `RCTKeyWindow` / `RCTStatusBarManager` 未识别选择器异常，以及 React 依赖的 Hermes `CDPDebugAPI::addConsoleMessage` 动态符号缺失。应用不再启动或打包 RN、Expo 和 Hermes；构建只使用 XcodeGen 生成的 Apple 原生工程。CI 归档必须拒绝 `React.framework`、`hermesvm.framework` 和 `main.jsbundle`。这次恢复不回退 Magpie 新版原生功能、宿主探测合并和快速路由缓存。
