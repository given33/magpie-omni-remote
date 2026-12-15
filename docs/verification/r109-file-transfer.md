# R109 文件传输与预览交付记录

状态为 `blocked`。移动端、共享包、代理和本地 iOS 门禁有通过证据。服务端完整验证仍有两项 Windows 权限失败和四个范围外类型错误。未执行 Apple 构建、XCTest 或真机测试。

Repo A 为 T3 Code fork，HEAD `c154405019300636010c33390a557478e21c7bdf`。Repo B 为 MagpieOmni，HEAD `7867b4e86990676feee86931b0329834e07caab0`。以下位置均相对对应仓库根目录，行号取本次工作树。原有 R107 和 R108 工作树改动保留，未提交或推送。

## 功能与修改位置

### Repo A · 上传契约和服务端

| 文件与行号 | 行为或证据 |
|---|---|
| `packages/contracts/src/chatAttachment.ts:19,249` | 直传上界为 JS 安全整数上界。保留 Agent 50 MiB 和 `fullSizeBytes` 兼容编码，按普通文件发送的大图不计入内联图片预算。`assets.ts` 已共用该常量。 |
| `packages/contracts/src/chatAttachment.test.ts:19,40` | 图片预算、5 GiB 以上文件、旧编码兼容、Agent 限制及超出安全整数的拒绝。 |
| `packages/client-runtime/src/state/attachments.ts:244` | GB 和 TB 格式。 |
| `packages/client-runtime/src/state/attachments.test.ts:24` | 大文件大小显示回归。 |
| `apps/server/src/auth/utils.ts:194,202` | 单独判断是否允许大文件流式上传，保留原直连网络身份判定。 |
| `apps/server/src/auth/utils.test.ts:90` | 公网、局域网、Tailscale、回环和 Cloudflare 请求的区别。 |
| `apps/server/src/ws.ts:4826` | 按连接通告直传额度，保留 Tailscale 标志的原判定。 |
| `apps/server/src/http.ts:404,430,837` | 下载使用文件身份、大小和纳秒时间版本构造 ETag。强 If-Range 匹配时才返回分段。保留 cf-ray 50 MiB、实际长度、存储空间和闲置时间保护。 |
| `apps/server/src/http.test.ts:698` | HEAD 长度、强 ETag、206 分段内容、版本变更回退。 |
| `apps/server/src/assets/AssetAccess.ts:1205` | Windows 预览依赖跟踪键对齐签发时的正斜杠。未改变内部路径和网络路径防线。 |

### Repo A · 移动端与原生控件

| 文件与行号 | 行为或证据 |
|---|---|
| `packages/client-runtime/src/native/magpieBridgeTypes.ts:73,79` | 传输计数、速率和有作用域的事件类型。 |
| `apps/mobile/src/connection/magpieNativeTransport.ts:94,279,381,411` | 可选进度、条件头、请求与 host/generation 过滤、取消和监听清理。 |
| `apps/mobile/src/connection/magpieNativeTransport.test.ts:97,113` | 显式 Range、If-Range、建议文件名、双向进度、过期事件与取消。 |
| `apps/mobile/src/connection/magpieSession.ts:9,28` | 判断原生预览地址，传递信号、建议文件名和进度。 |
| `apps/mobile/src/state/assets.ts:167` | 重新签发时把预览下载参数传到原生层。 |
| `apps/mobile/src/lib/composerImages.ts:212,391,583` | 选择器缓存优先移动，保留副本回退，文件和视频尊重连接上限。 |
| `apps/mobile/src/lib/composerAttachmentUploadQueue.ts:75` | 入队检查尊重通告。 |
| `apps/mobile/src/state/thread-outbox-model.ts:233` | 发件箱发送检查尊重通告。 |
| `apps/mobile/src/state/use-composer-attachment-actions.ts:164,199` | 添加文件的相关操作尊重通告。 |
| `apps/mobile/src/features/threads/ThreadComposer.tsx:1154` | 输入区文件大小判断，保留双行布局。问题附件沿用现有的额度转发。 |
| `apps/mobile/src/lib/attachmentUpload.ts:259` | 原生上传进度到达时重置停滞检查。文件从文件 URI 直传。 |
| `apps/mobile/src/lib/attachmentDownload.ts:87,292,359,379,396,412` | 新下载文件同卷移动，用户草稿和跨卷保留复制回退。支持本地和远端保存、分享、进度、取消。 |
| `apps/mobile/src/lib/fileTransfer.test.ts:8,30,39,59` | 保存、取消、分享回退、类型分流和多 GB 入队。 |
| `apps/mobile/src/lib/filePreview.ts:3` | 内置预览、系统预览和下载分类。 |
| `apps/mobile/src/lib/attachmentDocument.ts:96,119` | 下载专用和原生预览页跳过后台预取。 |
| `apps/mobile/src/components/ui/FilePreviewSession.tsx:75,150,165` | 受固定证书保护的 URI 和图库先本地化，避免将待处理的远端 URI 传入原生预览。 |
| `apps/mobile/src/components/ui/FilePreviewModal.tsx:118` | 接入下载进度视图。 |
| `apps/mobile/src/components/MediaVideoPlayer.tsx:74` | 本地视频播放复用已下载文件。 |
| `apps/mobile/src/state/mediaActions.ts:180` | 媒体菜单增加 iOS 保存到文件。 |
| `apps/mobile/src/features/files/FileTransfer.tsx:18,102,134` | 统一保存、分享、进度条、已传和总量、MB/s、取消及资源切换清理。 |
| `apps/mobile/src/features/files/AttachmentFileScreen.tsx:68,140,293` | 会话与草稿附件菜单、原生预览和下载详情。 |
| `apps/mobile/src/features/files/ThreadFilesRouteScreen.tsx:719,727,737,892,1256,1302` | 工作区、草稿、绝对路径文件的元数据、签发、预览和下载面板。 |
| `apps/mobile/src/features/files/ZipArchiveView.tsx:369,383,599` | ZIP 浏览器保留保存与分享。 |
| `apps/mobile/src/lib/markdownMedia.ts:110` | 未知文件和文档引用按附件签发，拦截网络路径。 |
| `apps/mobile/src/lib/markdownMedia.test.ts:15` | Windows 文件 URI、百分号编码空格、安装包、Office、PDF、网络路径。 |
| `apps/mobile/src/features/threads/ThreadFeed.tsx:833,852,924,1075,3830` | 大图文件、快捷保存与取消、助手消息文件链接导航。 |
| `apps/mobile/modules/t3-native-controls/ios/T3NativeControlsModule.swift:9,182` | UIDocumentPicker 导出副本，成功和取消分别返回布尔值，完成后清理临时重命名目录。 |
| `apps/mobile/modules/t3-native-controls/ios/T3NativeFilePresentation.swift:14,222` | Quick Look 导出入口和本地硬链接复用。 |
| `apps/mobile/modules/t3-native-controls/ios/T3NativeImageViewer.swift:502` | 图片原件的文件导出入口，保留相册和分享。 |

### Repo B · 宿主、桥接与原生传输

| 文件与行号 | 行为或证据 |
|---|---|
| `hosts/t3-mobile-link/lib/link-server.mjs:157,290` | 10 秒请求头保护，上传和资产流使用 60 秒闲置超时，其余路由 30 秒总时限。 |
| `hosts/t3-mobile-link/lib/t3-proxy.mjs:7,120,132,350,449,480` | 长度、范围、条件头、版本与 Cloudflare 标志透传，断开清理和连接池。 |
| `hosts/t3-mobile-link/test/file-transfer.test.mjs:35,72` | 真实 HTTPS 回环、六并发分段、条件请求、只读隔离和双向长传输。 |
| `MagpieOmni/Features/T3Code/RNBridge/MagpieBridgeContract.swift:60` | 增加 `MagpieBridgeTransferProgress`，未增删初始属性。 |
| `MagpieOmni/Features/T3Code/RNBridge/MagpieOmniBridgeCoordinator.swift:135` | 注册 `transferProgress`，沿用 host 和 generation 校验。 |
| `MagpieOmni/Features/T3Code/RNBridge/MagpieNativeSessionAdapter.swift:8,66,104,289,635,674,706,737,747,791` | 固定证书的独立 ephemeral 会话，24 连接、60 秒请求闲置、86400 秒资源上限。文件上传显式长度，约 100 ms 节流并发送完成事件。HEAD 达到 4 MiB 且支持 bytes 时开 2 至 6 个连续区间，各自按偏移写入，校验响应、长度及版本，失败退回单流。取消和切换会话时清理未完成文件。 |
| `MagpieOmniTests/T3RNBridgeTests.swift:119,155,197,217` | 4 组 XCTest 源码，覆盖 129 MiB 稀疏上传、5 GiB 以上下载元数据、并发偏移、进度和速率、回退、取消清理。 |
| `docs/subsystems/README.md:7`、`docs/subsystems/t3-official-container.md:13` | 更新容器边界和验证入口。 |
| `docs/verification/r109-file-transfer.md:1` | 本交付记录。 |

## 最终验证

在 Repo A 根目录执行。PowerShell 中的 `@paths` 共 36 个 TS 或 TSX 文件，`@tests` 共 34 个测试文件。命令中的目录选择保留原有 R107、R108 工作树范围。

```powershell
$paths = @(git diff --name-only -- packages apps/server apps/mobile/src | Where-Object { $_ -match '(^packages|^apps/server|magpieNativeTransport|magpieSession\.ts|FilePreviewSession\.tsx|FilePreviewModal\.tsx|MediaVideoPlayer\.tsx|features/files/|ThreadFeed\.tsx|ThreadComposer\.tsx|/lib/(attachment|composerAttachmentUploadQueue|composerImages|filePreview|markdownMedia)|state/(assets|mediaActions|thread-outbox-model|use-composer-attachment-actions)\.)' })
$paths += 'apps/mobile/src/features/files/FileTransfer.tsx','apps/mobile/src/lib/fileTransfer.test.ts'
$tests = @(git ls-files 'apps/mobile/src/*test*' | Where-Object { $_ -match '(attachment|composerFiles|composerImages|markdownMedia|filePreview|filePath|thread-outbox|magpieNativeTransport|MagpieSessionsRoot|asset-url-state|/assets\.test|ZipArchiveView|mediaActions|fileChipMenu|useMediaVideoPlayback)' })
$tests += 'apps/mobile/src/lib/fileTransfer.test.ts'
$tests += @(git ls-files 'packages/contracts/src/*test*' 'packages/client-runtime/src/*test*' | Where-Object { $_ -match '(attachment|filePreview|/assets\.test)' })
```

| 命令 | 退出码 | 结果 |
|---|---|---|
| `.\node_modules\.bin\vp.cmd test run @tests --maxWorkers=2` | 0 | 34 文件，204 通过，32.15 秒。 |
| `.\node_modules\.bin\vp.cmd test run apps/server/src/assets/AssetAccess.test.ts apps/server/src/assets/AttachmentUpload.test.ts apps/server/src/http.test.ts apps/server/src/ws.test.ts apps/server/src/environment/ServerEnvironment.test.ts apps/server/src/auth/utils.test.ts apps/server/src/attachmentStore.test.ts apps/server/src/httpResponseErrorGuard.test.ts apps/server/src/orchestration-v2/AttachmentClaims.test.ts --maxWorkers=1` | 1 | 9 文件，154 通过，2 失败，7 跳过。两个失败均为 `FileSystem.symlink` 返回 Windows `EPERM`。 |
| `.\node_modules\.bin\vp.cmd test run apps/server/src/assets/AssetAccess.test.ts apps/server/src/assets/AttachmentUpload.test.ts apps/server/src/http.test.ts apps/server/src/auth/utils.test.ts apps/server/src/attachmentStore.test.ts apps/server/src/httpResponseErrorGuard.test.ts apps/server/src/orchestration-v2/AttachmentClaims.test.ts --maxWorkers=1` | 0 | 独立的 7 个传输相关套件，87 通过，7 跳过。该结果已包含在上行统计中。 |
| `.\node_modules\.bin\vp.cmd fmt --check @paths` | 0 | 36 文件格式通过。 |
| `.\node_modules\.bin\effect-tsgo.cmd vp lint @paths` | 0 | 按仓库规范加载 Effect 插件，36 文件零错误。 |
| `.\node_modules\.bin\effect-tsgo.cmd tsc --noEmit -p packages/contracts/tsconfig.json` | 0 | 零错误。 |
| `.\node_modules\.bin\effect-tsgo.cmd tsc --noEmit -p packages/client-runtime/tsconfig.json` | 0 | 零错误。 |
| `.\node_modules\.bin\effect-tsgo.cmd tsc --noEmit -p apps/mobile/tsconfig.json` | 0 | 零错误。 |
| `.\node_modules\.bin\effect-tsgo.cmd tsc --noEmit --singleThreaded -p apps/server/tsconfig.json` | 1 | `GOMAXPROCS=2`、`GOMEMLIMIT=3500MiB`，4 个类型错误，位置见下文。 |
| `git diff --check` | 0 | 无空白错误。 |
| `git diff --exit-code -- apps/server/src/workflows/WorkflowStore.ts packages/source-control-tanstack-source/src/server/TanStackSourcePullRequestProvider.ts packages/source-control-tanstack-source/src/server/tanStackSourceJson.ts` | 0 | 三处报错文件无工作树差异。 |

`git diff --unified=0 -- @paths` 的新增行和新建的 `apps/mobile/src/lib/fileTransfer.test.ts` 分别用 PowerShell `Select-String` 检查，新增 `vi.mock` 共 0 处，检查命令退出 0。没有修改豁免文件。

在 Repo B 根目录串行执行。

| 命令 | 退出码 | 结果 |
|---|---|---|
| `npm.cmd --prefix hosts/t3-mobile-link test` | 0 | 两轮均通过 68 项，0 失败，0 跳过。复跑耗时 31.70 秒，64 MiB 上传与 64 MiB 下载同时持续 31.28 秒，普通慢请求被断开。六并发 Range 和权限隔离通过。 |
| `node scripts/check-privacy.mjs` | 0 | 零发现。 |
| `node scripts/check-ios-compat.mjs` | 0 | 270 个 Swift 文件，24 处可用性检查，零发现。 |
| `node scripts/test-gates.mjs` | 0 | 59 项独立检查，零失败，测试夹具已清理。 |
| `python scripts/check-omni-project.py` | 0 | 144 个 RPC 和权限一致，固定证书与重定向门禁通过。 |
| `git diff --check` | 0 | 仅有工作树 CRLF 转 LF 提示，无空白错误。 |
| `git diff --exit-code -- scripts/t3-rn-lock.json` | 0 | 锁文件无改动。 |

## 迭代期间的检查与复测

以下 `vp`、`effect-tsgo` 使用 Repo A 的 `.\node_modules\.bin\` 下同名 `.cmd`。重复的同一命令按运行先后合并。所有测试统计互有重叠，不累加。

- `vp test run packages/contracts/src/chatAttachment.test.ts packages/client-runtime/src/state/attachments.test.ts apps/server/src/http.test.ts apps/server/src/auth/utils.test.ts --maxWorkers=3` 退出 0，4 文件 43 通过。
- `vp test run apps/mobile/src/lib/markdownMedia.test.ts apps/mobile/src/connection/magpieNativeTransport.test.ts apps/mobile/src/lib/attachmentDownload.test.ts apps/mobile/src/components/ui/FilePreviewSession.test.tsx apps/mobile/src/lib/composerFiles.test.ts apps/mobile/src/lib/composerImages.test.ts apps/mobile/src/lib/filePreview.test.ts apps/mobile/src/features/files/ZipArchiveView.test.tsx apps/mobile/src/state/thread-outbox-model.test.ts --maxWorkers=3` 退出 1，85 通过、4 失败。修复选择器移动条件及 ZIP 确认路径。
- `vp test run apps/mobile/src/lib/composerImages.test.ts apps/mobile/src/features/files/ZipArchiveView.test.tsx apps/mobile/src/lib/fileTransfer.test.ts --maxWorkers=3` 退出 1，前两套 6 项已恢复，新套件加载 Expo 时缺少 `__DEV__`。将缓存用的 UUID 延后加载。
- `vp test run @tests --maxWorkers=2` 的最初 31 文件集未包含 `mediaActions`、`fileChipMenu` 和 `useMediaVideoPlayback`，退出 0，192 通过。加入前两项后首次退出 1，199 通过、1 失败，ZIP 视图测试缺少导航钩子。改为视图回调清理取消请求。
- `vp test run apps/mobile/src/lib/attachmentDownload.test.ts apps/mobile/src/features/files/ZipArchiveView.test.tsx apps/mobile/src/lib/mediaActions.test.ts apps/mobile/src/lib/fileTransfer.test.ts --maxWorkers=2` 退出 0，17 通过。33 文件复跑退出 0，201 通过。
- 给聊天卡片加入进度后，33 文件复跑退出 1，已执行的 192 项通过，另有 1 个套件因提前加载 SwiftUI 而失败。`vp test run apps/mobile/src/lib/filePreview.test.ts --maxWorkers=1` 首次退出 1，改为按需加载进度视图后退出 0，9 通过。33 文件复跑退出 0，201 通过。增加显式范围用例后退出 0，202 通过。加入播放器后最终 34 文件 204 通过。
- 服务端 9 文件命令首次使用 `--maxWorkers=2`，退出 1，128 通过、3 失败、7 跳过，HTTP worker 内存不足退出 134。改 `--maxWorkers=1` 后退出 1，153 通过、3 失败、7 跳过。修复 Windows HTML 依赖跟踪键后两次串行复测均为 154 通过、2 失败、7 跳过。
- `vp fmt --check @paths` 首轮退出 1，33 文件中 23 个待格式化。`vp fmt @paths` 及随后对修改文件执行 `vp fmt` 均退出 0。`vp lint @paths` 直接运行退出 1，缺少 `effecttsgo` 插件。改用仓库包装器后首轮退出 1，修复钩子依赖、文案和 Schema 编译位置，复跑退出 0。后续视图引用类型和卡片子元素数量错误各导致一次 lint 和移动端 tsc 退出 1，修复后均为 0。早期移动端 tsc 也曾因保存返回值类型退出 1，已修复。
- `effect-tsgo tsc --noEmit -p apps/server/tsconfig.json` 首次与测试并发时 Windows 虚拟内存不足，截断输出的管道返回 -1。串行设置 `GOMAXPROCS=3`、`GOMEMLIMIT=2100MiB` 后仍内存不足，退出 2。改用单线程后稳定报告下列 4 个范围外错误，退出 1。

## 阻塞、边界与复核入口

- `apps/server/src/ws.test.ts:5377` 的 worktree 别名用例和 `apps/server/src/environment/ServerEnvironment.test.ts:80` 的安装所有权用例均在创建符号链接时遇到 `EPERM`。需要具备符号链接权限的环境复跑。未改权限、删除断言或跳过这两项。
- `apps/server/src/workflows/WorkflowStore.ts:1128` 出现 TS2769，`packages/source-control-tanstack-source/src/server/TanStackSourcePullRequestProvider.ts:391,428` 出现 TS2322 和 TS2375，`packages/source-control-tanstack-source/src/server/tanStackSourceJson.ts:288` 出现 TS2375。涉及 SQL Effect 分支和 PR 类型，均在本次授权范围外。未做干净基线构建，无法独立确认报错首次出现的版本。
- Windows 未运行 Swift 编译、XCTest、Quick Look、Files 导出或真机 UI。需在后续获授权的 Apple 环境复核 Swift 6、各预览格式尤其 EPUB 和 ZIP、系统工具栏、取消/撤销、数 GB 文件字节一致性、峰值内存和实测速率。代理测试验证了活跃传输越过 30 秒和并发分段，未测得真实设备的带宽上限。
- 保留 Cloudflare 连接的 50 MiB 保护、Agent 50 MiB 保护、磁盘预留、JS 数值精度边界及原生 24 小时资源超时。未修改初始属性、RPC 数量、锁文件或全局配置。未运行 Xcode、云构建、Windows 可执行文件构建或 Cargo 构建。未触碰任务指定的两个受保护进程和 R100 未跟踪证据文件。
