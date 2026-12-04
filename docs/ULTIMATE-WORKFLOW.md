# 三个工作台怎样协作

一个典型任务从 T3 Code 的工程线程开始，由 DSH 执行可交接的长步骤。Magpie 为两端提供模型路由、降级策略和脱敏。三者分别保有身份、任务记录和授权。手机顶栏切换工作台，「设备」面板显示当前管理网关、两个工作台选中的执行宿主以及最近一次探测延迟。

## 第一次接线

1. 桌面和云端各初始化一套 Magpie。在各自的提供商界面完成凭据录入，建立同名路由组，记下组引用和备用顺序。在两个 Magpie 中分别做一次小请求，核对路由记录与脱敏结果。
2. 在每个 DSH 宿主的模型提供商设置中，选择与该提供商协议相符的自定义网关入口。将 base URL 指向**该宿主**可达的 Magpie 模型入口，如同机 `http://127.0.0.1:3425/v1`。填入该端单独签发的网关凭据，选择已验证的模型或路由组引用。用一个新会话发出无敏感内容的短请求，在预期的网关核对用量。
3. T3 Code 的模型调用发生在所选 Agent 的运行位置。为支持自定义提供商的 Agent 配置对应 Magpie 的协议、base URL、模型及独立凭据。Codex 通过 SSH 在工作节点执行时，`127.0.0.1` 指向工作节点。应在工作节点提供经过认证的私人模型链路，或在该节点部署网关。单 443 中 `magpie.example.invalid` 只承载管理 Web/API。分别从桌面和云端 T3 线程验证实际供应方及模型记录。
4. 有些订阅或 OAuth 模式要求在执行节点直接登录厂商。在这一模式下，按 Agent 原生登录流程分别授权，核对提供商的授权和计费范围。只有确实经过 Magpie 的请求才会出现在其路由、脱敏和用量记录中。OAuth 刷新令牌、登录 cookie、SSH 身份与设备配对材料始终保存在签发端。

## 从工程线程交给常驻执行器

在 T3 线程记录目标、工作区、起始提交、验收命令及写入权限。需要 DSH 常驻执行时，操作者将这些约束和必要的已脱敏输入交给 DSH，并记下原生会话 ID。跨域面板负责选择设备，任务内容的跨域传递由操作者控制。

举例来说，T3 在一个分支完成修复后，将精确的修订、测试范围和预期产物交给 DSH。DSH 核对工作树、依赖与工作区绑定，运行测试并记录退出码、产物摘要及执行端。离开桌面前等待检查点与源码回执，在手机上切往云端。回到 T3 后按修订和产物核对结果，再决定下一步。若发布已经发出而回执丢失，先查询发布系统中的原操作。

## Session Carry 跨 Agent 继承

需要换 Agent 阅读同一段历史时，在 Magpie 的「会话」中选来源会话与目标 Agent，执行 Carry。原生界面向 `/api/sessions/carry` 提交来源 Agent、会话 ID、目标 Agent 和 `Open: false`。查看返回的命令或目标 ID，在预期的执行节点打开并核对上下文、目录及工具权限后再继续。工作区源码、正在运行的命令、支付或发布授权需分别核对。先检查历史是否含凭据、附件或不可共享的工具输出。

部署步骤见 `CLOUD-DEPLOYMENT.md`，断线时的逐域处置见 `DEVICE-HANDOFF.md`。

## 六档自动 Loop

| 角色 | 模型与推理强度，按故障转移顺序 | 路由 | 分工 |
|---|---|---|---|
| orchestration | gemini-4-neon high | T3 Code Gemini ACP | 架构、DAG 拆解、跨域高风险、双审分歧总裁决 |
| hard_deep | gpt-6.2-astra xhigh → gpt-6.2-sol xhigh → gpt-6-astra high | loop-hard-deep | 并发竞态、冲突、部署静默自愈、安全根因 |
| hard_coding | gpt-6.2-sol xhigh → gpt-6.1-sol xhigh → gpt-6-astra high | loop-hard-backend | 核心功能、多文件重构、深度代码审查 |
| medium_review | gpt-6.1-sol high → glm-5.4 high → gpt-6-astra medium | loop-medium-review | 标准工程、PR 独立复审、兼容性与合并判断 |
| medium_daily | glm-5.4 medium → glm-5.3 medium → deepseek-v4.1-flash default | loop-medium-daily | 文档、中文文案、常规单测与批量改造 |
| fast_triage | deepseek-v4.1-flash default → deepseek-v4.1-flash-1017 default → glm-5.3 low | loop-fast-triage | 四上游初筛、难度预判、记忆归档、Bark 摘要与复盘草稿 |

`hard` / `medium` / `fast` 及对应既有组名分别是 `hard_coding` / `medium_review` / `fast_triage` 的调用别名。五个 Magpie 组在 `deploy/cloud/magpie/loop-routing-groups.example.json` 中声明，`magpie-config-sync.py` 保留原五部分策略交换结构，所有 provider 地址均为 `.invalid` 占位符。各节点分别录入凭据，按 revision 预览同步。

所有 Gemini 调用强制采用 `host=t3code-gemini-acp`、`provider=t3code-antigravity`。编排不属于 Magpie 路由组；策略仅用 agent preference 标明 ACP 宿主。配置校验、自动路由成员校验和执行边界均拒绝 Gemini 误配到通用 NewAPI、Magpie 或其他中继。运行端通过专用的同机 `OMNI_T3CODE_GEMINI_ACP_URL` 对接 T3 Code Gemini ACP 适配器；该适配器负责调用 T3 Code ACP，返回既有 JSON 审查协议。此入口只接受回环地址，不复用 `OMNI_MAGPIE_URL` 或旧 Antigravity 中继变量，未部署适配器时停止并报告缺少依赖。

强档耗尽后进入 `degraded-waiting`，不会借用弱档。`fast_triage` 与 `medium_daily` 耗尽时可向健康的 `medium_review` 借用；借用事件记录实际服务档与模型。成员恢复需冷却到期并重新健康探测；每个成员的推理强度随实际模型切换。成员引用支持 `provider/model:effort`；后缀可省略，但出现时必须与该档的模型策略完全一致，默认强度无需后缀。

## M5D 通用任务链

主控提交队列 → T3 Code / Antigravity `gemini-4-neon high` 读取仓库规范并生成 DAG → 确定性分档和路径校验 → 独立 worktree 执行 → 同机门禁 → 编排器独立总验收。DAG 按标题、描述、路径风险、规模、子系统数量和冲突信号计算难度下限，再与计划声明的档位取较强者。架构规划、核心实现、独立复审、文档和初筛分别派发；重试只升级，保留原有强档。失败节点按预算升级，前置未完成的节点等待。验收后的本地 Git 引用供后续交付，已有 PR 的合并和双机回滚继续使用专用审查流程。

网关模式在组内精确指定当前健康成员，优先级由同档 `fallbackPolicies` 确定。移动端「编排任务」展示每一层的任务、依赖、模型与证据，「自动路由」展示主备成员、冷却和切换原因。设备提交、节点分权、隔离验收和相关环境变量见 `docs/AUTO-LOOP.md`。

## 三端协同运行契约

T3 Code、Codex、DSH 均按 `deploy/cloud/magpie/brain-bindings.example.json` 接入 Magpie Library 的 `magpie-mcp`、`magpie-skills`、`magpie-memory` 路由。部署前用 `verify-omni-stack.py --self-test` 核对三端绑定。显式导出调用 `sync_shared_memory_entries(entries, authorize=..., project=...)`。`authorize` 对照操作员批准的完整内容，`project` 将通过整批预检的记录交给 Library 的共享记忆适配器。自动 Loop 的 `LESSONS.md`、lesson、promotionCandidate、retrospective 只留在仓库与复盘账本。即使有批准，导出仍会抛出 `MemoryIsolationError`，审计日志只记录拒绝原因。

在 DAG 节点指定 `delegateEngine: "dsh"`、`permissionMode` 和 `expectedArtifacts` 文件名。主控保留合并前置工件后的 Git ref `refs/omni/handoffs/<workflowId>/<subTaskId>`，在状态流和 `state/dsh-outbox/<ticketId>.json` 发布同一张票。DSH 的桌面或云端传输适配器按票取该修订，在声明的权限下运行仓库配置的 `handoffCommand`（默认别名 `workflow-verify`）。该别名由执行端映射到操作员批准的构建或巡检，不接受规划模型给出的 shell 命令。委派产物是报告或构建工件。源代码变更走原有受审查的 patch 路径。

执行端传输适配器先把完整工件交到主控 `state/dsh-artifacts/<ticketId>/`，再原子投递回执到 `state/dsh-inbox/desktop/` 或 `state/dsh-inbox/cloud/` 下的 `<ticketId>.json`。操作员须让两个入口分别仅接受对应已认证执行端，限制工件目录写权限。回执包含 `ticketId`、`gitSha`、整数 `exitCode`、脱敏 `summary`、`executionNode` 和文件名到 SHA-256 的 `artifacts` 字典。轮询自动验收，也可由受信接收器通过 `loop_runner.py --state STATE --config CONFIG --accept-dsh-receipt cloud` 把回执写到标准输入以立即唤醒 DAG。重复回执不重复执行。非零退出按既有重试上限交 hard 修复。

`OMNI_QUOTA_WATERMARK` 默认 0.85，同组备用成员健康且水位低于 0.75 时提前切换。主控 journal 记录 `proactive_quota_watermark`。`loop_guard.tokenBudget` 默认 200000。规划、并行执行和验收共用工作流额度，每个 PR 独立累计。达到预算会投影 `budget-paused`，已在途调用仍计费。设备从快照与 SSE 查看消耗。DSH、T3、Loop 提交框共用设备端听写，松手确认或上滑丢弃。Loop 灵动岛在设备观察主控或镜像期间更新，点按可直达编排详情；PR 深链的键须按单个 URL path segment 编码。

主控激活后先检查进程就绪，再读取 Magpie 管理态与四组健康成员，或在 DSH Link 上执行 `$events` 只读握手，或在 T3 Link 上执行 sync 与受限 `server.probe`。按本次服务清单执行。receiver 使用本机回环地址，Magpie 的 `OMNI_MAGPIE_ADMIN_KEY` 及各 Link 的 `OMNI_CANARY_DSH_TOKEN` / `OMNI_CANARY_T3_TOKEN` 仅在接收器进程中提供。各 Link 还须配置对应的 `OMNI_CANARY_DSH_CERT_SHA256` / `OMNI_CANARY_T3_CERT_SHA256`（TLS 叶证书 DER 的 SHA-256）。构建进程不继承这些值。缺少配置或协议校验失败会回滚主控，记录服务、阶段与错误类别，并静默进入 hard 自愈；只有主控检查全部成功才会推进 HK。
