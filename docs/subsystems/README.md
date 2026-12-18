# 子系统设计索引

| 边界 | 源码入口与职责 | 验证命令 |
|---|---|---|
| Magpie | `MagpieOmni/Features/`、`deploy/cloud/magpie/` 负责网关管理、路由与脱敏策略交换 | `python -m unittest discover -s deploy/tests -v` |
| DSH | `Packages/DSHCore/`、`hosts/dsh-mobile-link/` 负责任务、宿主身份与转移 | `npm --prefix hosts/dsh-mobile-link test` |
| T3 Code | `Features/T3Code/` 官方前端容器、`Packages/T3MobileCore/` 协议、`hosts/t3-mobile-link/` 宿主，详见 [容器边界](t3-official-container.md) 和 [原生文件传输](t3-official-container.md#file-transfers) | `npm --prefix hosts/t3-mobile-link test`、`T3RNBridgeTests` |
| Unified Fleet | `MagpieOmni/Core/`、`MagpieOmni/App/`、`Packages/` 组合域适配器、节点状态和设备选择 | `python scripts/check-omni-project.py`、`node scripts/check-ios-compat.mjs`，Apple 主机执行 XCTest |
| Cloud Deployment | `deploy/cloud/`、`automation/omni-loop/deployment.py` 负责隔离、滚动激活、冒烟和反向回滚 | `python deploy/cloud/verify-omni-stack.py --self-test`、`python -m unittest discover -s deploy/tests -v` |
| Auto-Loop | `automation/omni-loop/`、`.github/workflows/upstream-sync.yml` 负责独立候选、审查、状态镜像和夜间复盘 | `python -m unittest discover -s automation/tests -v`、`python scripts/check-workflows.py` |

PR 正文写明修改前后用户或调用方观察到的差别、输入和持久化格式、兼容边界、权限变化、受影响的兄弟节点与验证结果。对照入口逐条核对设计声明和实际行为。涉及两个以上子系统时分别列出影响。接口、路由、认证、状态或部署顺序发生语义变化时，同一 PR 更新此索引和所属运行手册。实现细节调整无需臆造语义变化。

### 通用工作流、Magpie 切换与移动投影

`automation/omni-loop/workflow_planner.py` 从独立授权的队列生成、验证并执行 DAG。`magpie_router.py` 负责管理会话、成员健康、精确推理路由与冷却。主控 journal 驱动 HK、SSE、每日摘要及 `MagpieOmni/Features/Loop/` 两个新分段。原 PR、部署和复盘共享状态服务。运行手册见 `docs/AUTO-LOOP.md`。协议与故障测试运行 `python -m unittest discover -s automation/tests -v`，移动端运行 LoopCenterTests。

三端 Library 绑定、DSH 托管回执、配额与 Token 暂停、设备听写和实时活动、主控协议金丝雀的接口与失败处理见 `docs/ULTIMATE-WORKFLOW.md`。离线回归入口为 `automation/tests/test_omni_synergy.py` 和 `MagpieOmniTests/LoopCenterTests.swift`。

### 连接恢复与只读预览

T3 内联媒体可通过 `getCachedMedia` 和 `downloadToTempFile` 的可选 `cacheKey` 复用本机文件。会话详情从已鉴权的本地代理读取同一宿主和证书指纹下的图片。语音浮层通过 `setVoiceOverlayVisible` 控制底栏透明度和触控。缓存上限、失效规则与键盘布局见 [原生文件传输](t3-official-container.md#file-transfers) 和 [容器生命周期](t3-official-container.md#lifecycle)。

T3 独立配对宿主的首次激活复用一次固定证书会话完成健康检查和桥接验证。相同宿主与环境的只读预览可延续首帧，授权撤销时清除预览。iPad 会话页默认收起 Magpie 侧栏，通过详情左侧的侧栏按钮切换。窗口几何、激活失败回退和代际边界见 [容器生命周期](t3-official-container.md#lifecycle)，由 `T3RNBridgeTests` 覆盖。

原生听写和内嵌详情按当前草稿或线程所属环境选择已验证的配对宿主。只读宿主可查看详情，不能听写。主宿主仍处于启动预览时，独立验证通过的副宿主可使用其自身权限。协议见[容器安全边界](t3-official-container.md#security-boundary)。

DSH、T3、Loop 的冷启动预览只保存记录类别、标识摘要和活动标记。实时名称、正文、权限与续传状态来自已认证的连接。缓存按域和节点隔离，最多 32 个文件，每文件 32 KiB、128 行。Loop 恢复同一内存投影时使用最后提交的 SSE 事件 ID。服务端投影由追加日志恢复，跨进程写入会使已编码的响应失效。运行 `python scripts/bench-omni.py --assert-budget` 测量真实快照、Diff 和 DAG 热路径。

T3 的 `orchestration.subscribeShell` 和 `orchestration.subscribeThread` 遵循锁定宿主 `b329243` 的 `packages/contracts/src/orchestrationV2.ts`。Shell 从 `snapshot.snapshotSequence` 建立游标，Thread 从帧顶层的 `snapshotSequence` 建立游标。客户端只在对应投影应用成功后推进 `sequence`，以 `afterSequence` 和 `requestCompletionMarker` 恢复订阅。缺少游标时重新读取快照。DSH 使用已验证的历史记录交集接回宿主分页。切换配对时分别清除旧节点的内存续传状态。

Auto-Loop 的难度契约采用六个角色，模型顺序和 Gemini ACP 边界见 `../ULTIMATE-WORKFLOW.md`。相邻边界为 Magpie 五组路由、T3 Code Gemini ACP 适配器及移动端 v2 快照；公开 tier 枚举保持四档，并新增 difficultyRole。验证同时覆盖 `automation/tests`、`deploy/tests` 与 `deploy/cloud/verify-omni-stack.py --self-test`。

当前移动端以 Magpie 原版壳为入口，默认底栏为 Agents / 用量 / 路由 / 会话（T3 Code）/ 更多；DSH 不再是独立前端域。会话页嵌入官方 T3 移动端。已配对宿主独立连接并聚合显示会话，一台离线时仍可访问其他在线宿主。切换主宿主由用户选择，只有接力条件满足时才继续原会话。官方移动端直连环境与原生配对分开管理。Magpie 与 Loop 继续使用原生 SwiftUI。Loop 和设备接力从“更多 → 设置中心”进入，共享当前域存储。

T3 容器通过 App 层预热和存储保活，首帧不显示图标占位；0.5.2 GPU 键盘 transform 同步抬升 composer、滚到底部按钮和悬浮子智能体胶囊，支持 Reduce Motion。手机照片/文件使用系统原生选择器，语音复用 DSH 设备端原生 bridge。已配对宿主自动下发 Magpie 连接到 Keychain；自动接力与局域网优先默认开启，并尊重用户已保存的开关。四条线程读取路由支持经过安全检查的编码子智能体 ID，RPC 权限与 Swift 严格对齐。详见 [容器边界](t3-official-container.md)。

Auto-Loop 由云端 T3 自动化任务触发一次性 runner；`omni-loop-mirror` 只承担主控与香港状态镜像，不承担调度。对应测试为 `automation/tests/test_scheduled_runner.py` 与 `deploy/tests/test_scheduled_loop.py`；完整执行、发布和回滚契约见 [Auto-Loop](../AUTO-LOOP.md)。
