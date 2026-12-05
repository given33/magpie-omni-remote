# 自主维护与移动端状态接口

## 从候选到上线

1. 上游矩阵每天为各项目生成独立记忆 PR。云端 `loop_runner.py` 读取同仓同源、目标为 `main`、匹配约定标签和标题的候选。每个 PR 独占临时 detached worktree，在进程退出时清理。可信 git 缓存和运行状态放在服务用户的数据目录。
2. 主控先对候选和上游 Git 对象做 Look for Harm 检查，命中时在派发 CI 之前阻断。通过后用 git 对准确基线做合并预检，对照候选 SHA 查询指定 workflow 的结论。缺失检查则派发，排队时等待。CI 在 GitHub 隔离 runner 执行工作树里的测试。冲突和红色检查连同脱敏诊断进入 Codex 修复，补丁推进保留分支后重新跑 CI 和评审。
3. 安全候选在 `suite.lock` 下对实际 HEAD 做本地完整性检查、反向补丁验证和故意破坏检查。四个下游账本分别核验云部署意图并反转布尔值做反例。fork 候选实测祖先关系，再反转方向确认退出码为 1。通过后，fast 与 medium/hard 并行审查，跨子系统高风险或意见不一致交 orchestration 裁决。成功的审查评论在精确 SHA 合并之前发布，记录审查 base/head、结论、实跑、反例和未跑项。
4. 主控按账本选择服务与上游 SHA。先检查阿里云，激活新版本，再通过 HTTP 冒烟。第一台成功后才切换 HK。每次切换前持久化原版本和回滚意图。滚动中断时先恢复原版本。正常返回和重启恢复都沿反向顺序回滚，并再次做冒烟。
5. 部署失败只生成状态事件和复盘。Codex 读取脱敏诊断并创建后续修复 PR，在同一组门禁和双模型裁决通过后重新构建部署。后续 PR 继承修复与部署计数。默认上限各为 3 次，暂时性错误冷却 900 秒。达到上限标为 `circuit-open`，保留诊断和未完成的回滚意图。相同错误跨 3 个 UTC 日期复现，生成结构化晋升记录，夜间投影规则到状态目录的 `docs/code-standards.md`，修复 PR 经同样审查后写回仓库。运行时将复盘投影到状态目录，修复 PR 携带投影写回仓库根文件；熔断而未发出修复 PR 时仍可读 API。

## 节点安装与权限

将同一份发行版本安装在两台 Linux 主机的 `/opt/omni`。运行器与状态服务使用无 sudo 的 `omni-loop` 账户，数据目录为 `/var/lib/omni-loop`。安装 `deploy/cloud/loop/` 中去掉 `.example` 后缀的 systemd 单元。主控启用 `omni-loop-once` / `omni-loop-mirror`、`omni-loop-state` 和 `omni-bark-digest.timer`。镜像只启用 `omni-loop-state`，并安装 SSH 强制接收命令。Python 运行时代码只依赖标准库。Git、GitHub CLI 和 OpenSSH 来自系统。

分别为各 unit 提供权限为 0600 的 `/etc/omni-loop/<unit>.env`。环境变量名及用途如下。

| 变量 | 所属服务与含义 |
|---|---|
| `OMNI_REPOSITORY`、`GH_TOKEN` | runner，下游 `owner/repo` 与受限 GitHub 服务凭据 |
| `OMNI_FORK_CI_WORKFLOW` | runner，fork 实际启用且支持 `workflow_dispatch` 的全套门禁文件名 |
| `OMNI_CODEX_URL`、`OMNI_CODEX_KEY` | runner，支持指定模型与 reasoning effort 的 Responses API 完整入口 |
| `OMNI_DSH_URL`、`OMNI_DSH_KEY` | runner/digest，DSH 的 chat completions 完整入口与服务凭据 |
| `OMNI_T3CODE_GEMINI_ACP_URL`、`OMNI_T3CODE_GEMINI_ACP_KEY` | 同机 T3 Code Gemini ACP 适配器入口；只接受回环地址，适配器负责原生 ACP 执行并返回 JSON 审查结果 |
| `OMNI_MAGPIE_URL`、`OMNI_MAGPIE_KEY` | Magpie chat completions 完整入口，使用 `group/<id>`。五个非 Gemini 档可通过 `OMNI_<大写角色名>_TRANSPORT=direct` 或 `magpie` 显式覆盖；旧 HARD/MEDIUM/FAST 变量仍接受。orchestration 仅接受 `t3code-gemini-acp`，误配 direct/magpie 立即拒绝 |
| `OMNI_SUITE_LOCK` | 同机有多套状态目录时指向公共 `suite.lock`，缺省为服务状态目录下的文件 |
| `OMNI_MIRROR_PEER`、`OMNI_DEPLOY_PRIMARY`、`OMNI_DEPLOY_MIRROR` | runner，SSH 的 `user@host`；镜像与发布使用各自的强制命令账户 |
| `OMNI_SSH_IDENTITY`、`OMNI_KNOWN_HOSTS` | runner，专用私钥文件及经独立渠道核对的主机公钥文件 |
| `OMNI_STATE_TOKEN` | state，两节点提供给移动端的只读 Bearer 凭据，至少 16 个 ASCII 字符 |
| `OMNI_BARK_URL`、`OMNI_BARK_KEY` | digest 定时器对应的 service，自建 Bark 的 HTTPS 基址和设备键 |

模型端点只允许 HTTPS 或本机回环 HTTP。模型返回 JSON，包含 `approved`、`summary` 和按职责命名的 `findings`。修复返回 git unified diff。模型接口不会取得本机 shell 或部署凭据。API 和 SSH 错误输出经过过滤。

为镜像账户的 `authorized_keys` 安装 `restrict,command="/usr/bin/python3 /opt/omni/automation/omni-loop/state_server.py mirror-receive --state /var/lib/omni-loop/state"` 限制。主控每两秒读取镜像确认的连续事件号与字节偏移，按批发送后续事件。镜像用相同的投影函数、文件锁与原子替换更新快照。网络恢复后续传。两端从同一版本的初始账本启动。主控和镜像角色固定，切换手机读取节点不会启动第二个部署器。

发布账户单独绑定 `restrict,command="/usr/bin/python3 /opt/omni/automation/omni-loop/deployment.py --config /etc/omni-loop/receiver.json --root /var/lib/omni-releases"`。启动前按 `receiver.example.json` 配置实际下游仓库、构建、重启和健康命令。命令按 argv 执行，环境只包含构建所需的基础变量。接收端检出审过的下游和上游提交，运行本仓库 `build_release.py`，原子切换 `current` 符号链接，并校验实际运行修订。每个服务先预置 `releases/<40位基线SHA>` 及 `current`。把受限服务的启动入口对准 `current/magpie` 或 `current/app`，并使用该服务账户可管理的 user unit。按主机安装 Go、make、Node、pnpm 等上游构建工具，镜像与主控使用相同版本。实际冒烟应覆盖该服务的业务就绪端点。既有系统级单元的原始启动路径保留，可在 M6 切入 release 目录。

## T3 Code 自动化与受限触发

主控使用官方自动化任务 `Omni Loop · 上游同步与发布`，周期 30 分钟（`everyMs: 1800000`），绑定专用 `Omni Loop` 线程并使用 `threadMode: fresh_session`。选择云端已可用的低成本模型、低推理强度及无需人工审批的 runtime。在专用空工作区只执行固定触发命令，等待完成后返回一行结论与最多五条摘要要点。通过官方认证的 `scheduledTasks.upsert` / `scheduledTasks.runNow` 创建和运行，禁止直接写数据库。官方 CLI `t3 auth session issue` 可签发短期 scoped Bearer，RPC 使用 `/ws?orchestrationProtocol=2` 的 Effect JSON 协议；token 只在进程内使用，结束后撤销。

HK 执行账户持有独立 Ed25519 私钥和专用 known_hosts；例如别名 `omni-loop-trigger` 指向 `omni-trigger@loop.example.invalid`。固定命令为 `ssh -T -o BatchMode=yes omni-loop-trigger omni-loop-tick-v1`。网关公钥使用 `restrict,command="/usr/bin/sudo -n /usr/local/sbin/omni-loop-trigger"`，拒绝转发与 PTY。sudoers 仅准许 root 所有且不可写的 helper 无参数执行，并保留 sshd 设置的 `SSH_ORIGINAL_COMMAND`。helper 拒绝其它命令，串行调用唯一的 `systemctl start omni-loop-once.service`。不安装可选 polkit 样例，不给 agent 通用 sudo、Loop 凭据或原始 journal。

`omni-loop-once` 运行 `loop_runner.py --once --summary`。实际单元须保留既有 `--state` / `--config` 绝对路径，并使用 Python 3.10+。stdout 只有一行 JSON：`result`、`candidates`、`ci`、`merged`、`deployed`、`circuitOpen`、`circuitOpenCount`、`errorCategories`。成功和无变更返回 0，捕获的错误返回 1；错误仅为固定类别，不含异常正文、URL、主机或路径。CI 按本轮候选去重，合并按候选/修订去重，部署按候选/节点/服务/修订去重；路由维护事件不算业务变更。helper 删除旧摘要后启动 oneshot，再限长读取、校验 schema，失败不得重放旧成功结果。摘要保存在受保护的 runtime 目录。

独立 `omni-loop-mirror` 每 2 秒同步，`--mirror-only` 在创建 Loop、GitHub、模型客户端及获取 `runner.lock` 之前分流，不执行 tick。其 `/etc/omni-loop/omni-loop-mirror.env` 仅保留镜像 SSH 所需变量。tick 锁只覆盖单轮，迁移期间两种入口串行，旧 runner 睡眠时可执行单次任务。

安装前带时间戳备份 unit、配置、发布目录/软链与触发账户配置到主机受保护目录。Loop 为标准库 Python 包，暂存代码并校验 hash 后，原子切换 `automation/omni-loop` 发布目录，保留旧版本。`build_release.py` 仍只构建被维护的 Magpie、DSH、T3 上游。部署后重启旧 runner 加载逐 tick 锁；状态服务保持运行。

先以 HK 实际账户验证真实 tick、退出码和其它命令拒绝，再执行 T3 `runNow` 并确认专用线程产出合规结果。只有成功后切换：

```sh
systemctl disable --now omni-loop-runner
systemctl enable --now omni-loop-mirror
systemctl is-active omni-loop-mirror omni-loop-state omni-bark-digest.timer
```

比较主控与 HK 快照事件号/偏移，并追加无业务影响的运维事件，验证镜像持续推进。回滚先在 T3 自动化页停用任务（或 `scheduledTasks.setEnabled` 设置 `enabled: false`），等待进行中的 oneshot 结束，然后执行：

```sh
systemctl disable --now omni-loop-mirror && systemctl enable --now omni-loop-runner
systemctl is-active omni-loop-runner omni-loop-state omni-bark-digest.timer
```

如需回滚代码，先停 runner/oneshot，根据备份记录恢复原软链或目录与 unit，执行 `systemctl daemon-reload`，再启动旧 runner。保留状态 journal，不回退业务状态。`omni-loop-state` 与 digest timer 保持运行，本机 T3 不在切换范围。


## M5C 读取契约 v1

两节点均经已有 443 SNI 入口访问 `loop.example.invalid`。Nginx 透传至回环 18443 的 Caddy TLS，Caddy 转发到 `127.0.0.1:18401`。全部路径要求 `Authorization: Bearer <device credential>`。凭据缺失或错误返回 401。仓库内的主机名仅为占位符。

| GET 路径（前缀 `/api/v1/loop/`） | 内容 |
|---|---|
| `snapshot` | `schemaVersion`、`eventId`、`updatedAt`、`nextIpaAt`（UTC ISO 8601）、`upstreams`、`prs`、`reviews`、`deployments`、`lessons`、`digests`、`routing`、`decisions`、`promotionCandidates` |
| `events` | `text/event-stream`。`id` 连续递增，命名事件 `pr`、`review`、`deploy`、`upstream`、`lesson`、`digest`、`decision`。`data` 为 `{id, at, type, key, data}`。心跳是 SSE 注释 |
| `prs` | 以 `owner/repo#number` 为键的对象。包含 base/head、更新记忆、CI/冲突状态、步骤轨迹、熔断计数，以及合并或修复 PR 的关联 |
| `lessons` | 按根因分组的 `detail`、UTC `days` 和 `promote` 标记 |
| `digests` | 以 UTC 日期为键的日报摘要与 `sent`、`unconfigured` 状态 |

首次读取 `snapshot`，随后以 `Last-Event-ID: <eventId>` 订阅。断线携带最后完整事件号续读。切换节点时先取得该节点快照。如果游标超前，服务返回 400，客户端重新取得快照。评审列表保留近期 200 个事件，各 PR 保留近期 100 步，完整轨迹在 NDJSON。移动端可用 `nextIpaAt` 减去当前时间显示倒计时。

## IPA 与日报

每周日 02:15 UTC、推送 `v*` 标签、手动派发均构建并运行 XCTest。未签名 `MagpieOmni.ipa` 与 `MagpieOmni.ipa.sha256` 放入同一 Artifact。标签和显式勾选 `publish_release` 的手动构建发布 Release。可选 GitHub Secrets `BARK_BASE_URL`、`BARK_DEVICE_KEY` 用于 IPA 就绪 HTTPS POST，附 Release 或 Run 链接。日常 `main` 推送和普通 PR 只跑 Linux CI。

主控每天 23:55 UTC 汇总四个账本、当天合并和成功部署，通过 Bark 发送中文日报。已发送日期去重，缺少配置留存原因。回滚、自愈和复盘在状态 API 查看。首次公开发布 M6 需验证真实模型端点、分支保护、SSH 主机密钥、两节点滚动部署和回滚，以及 GitHub macOS runner、XCTest、真机重签安装和两种 Bark 通知。

## M5C 状态投影契约

`schemaVersion=2`。原有只读集合保留。`routing` 按六档规范角色和四个旧名称索引，每项含 provider、host、model、reasoningEffort、magpieRouteGroup、failoverGroup，及 `calls`（已开始）、`completed`、`averageMs`、`status`、`lastRouteGroup`（最近实际请求的网关组，直连时可以为 null）。服务端同时记录请求档与实际 servedModel / servedReasoningEffort，网关记录可核对备用成员。

`decisions` 按事件号保留最近 200 条。每次调用有同一 `callId` 的 started 和 approved/rejected/error 事件，字段为 `id`、`at`、`pr`、`project`、`head`、`taskType`、`role`、`tier`、`host`、`executionHost`、模型配置及 `durationMs`。开始时耗时为 null。日报是全局任务，pr/project/head 为 null。六档名称放在新增的 `difficultyRole` 中；`tier` 与 `difficultyTier` 始终投影为 v2 Swift 支持的 orchestration/hard/medium/fast，快照及 SSE 使用相同投影。`host=magpie` 表示走网关，`executionHost` 是配置中的执行宿主。SSE 的 `decision` 用外层 `id/at` 和内层 `data` 组成同一行。

每条 PR 有 `difficultyTier`、`harmCheck`（状态、审查 SHA 与发现）、`evidenceSummary`（两条 SHA、路由结论、实跑、反例、未跑及 `commentId`）、`worktreeStatus`（unknown/opening/detached/released/error）、`orchestrationSteps`（最近 100 个路由事件）。新候选尚无证据时字段为 null 或 unknown。`promotionCandidates` 以根因为键，含 `rootCause/firstQualifiedOn/dates/target/rule`。新增集合也可单独 GET。镜像从相同事件重放，累计计数不受列表截断影响。

## M5D 工作流与自动路由

向主控 `POST /api/v1/loop/workflows` 提交 JSON。`kind` 支持 `general_task`、`upstream_pr`、`incident_repair` 和 `scheduled_goal`。必填字段为 `title`（1–120 字符）、`goal`（1–2000 字符）和 `kind`。可选 `targetRepo` 是管理员配置的仓库别名，默认 `default`。`constraints` 是最多 12 项的字符串数组。接口拒绝控制字符、凭据模式、越界字段和路径输入，201 返回已写入日志的任务。计划目标可由外部定时器使用同一入口提交。

读取仍使用 `OMNI_STATE_TOKEN`。仅在主控状态服务环境中设置独立的 `OMNI_WORKFLOW_WRITE_TOKEN`，镜像保持只读。未配置写凭据或使用读凭据提交返回 403，已启用写入时缺少或错用凭据返回 401。移动端节点设置分别保存两种设备钥匙串项，更改地址需要重新输入凭据。提交成功后，主控与镜像的列表经相同的事件游标收敛。

`GET /api/v1/loop/workflows` 返回按 ID 索引的集合。v2 快照增加可选的 `workflows` 与 `magpieAutoRouting`。`GET /api/v1/loop/routing` 保留四个旧档统计并增加六档角色统计，为各档附加 `autoGroup` 与 `switches`。`routing?view=auto` 返回和快照一致的 `{groups,switches}`。`workflow` 事件替换一个任务，`route_health` 更新一个组，`route_switch` 同时记录旧成员、新成员和原因。最近 100 次切换保存在快照中，完整历史按原有 SSH 镜像协议复制。

主控在 `config.example.json` 的 `workflowRepositories` 中为每个别名指定可信本地 Git 仓库和可改路径。运行账户需要能在这些仓库创建 worktree 和本地引用。工作流固定提交时的基线，读取该基线的三份规范。每个 DAG 最多 24 项，最多四个独立 worktree 同时执行。依赖任务先叠加已验证的前置改动，再读取任务文件。所有端点只提交数据，仓库路径、允许范围和验证命令由主控配置。中断后根据日志恢复，沿用已完成节点及其 Git revision。

每项改动先检查完整 patch 与实际 staged tree，再在 `OMNI_SUITE_LOCK` 或状态目录 `suite.lock` 下执行检查。内置 `workflow_checks.py` 解析候选文件和检查语法。需要项目测试、设备、运维或发布回执的任务，应在对应仓库配置 `verifier`（可信的绝对命令及参数数组）。适配器在候选目录运行，从标准输入接收验收条件，从 `OMNI_WORKFLOW_BASE` 获得基线，在隔离环境运行所需测试并以退出码报告；子进程只继承基础运行环境。内置静态检查本身不能证明上线或设备行为。修复遵循 `loop_guard.maxRepairs`，命中安全阻断时保留证据。最终编排审查输入包含组合后的 tree、任务实跑证据和约束。通过后产物位于目标仓库 `refs/omni/results/<workflow-id>`，当日 Bark 摘要包含完成数和简报。

模型推理端点使用 `OMNI_MAGPIE_URL`，管理端设置 `OMNI_MAGPIE_ADMIN_URL`（仅源地址，端口通常与推理不同），Web Key 仅通过 `OMNI_MAGPIE_ADMIN_KEY` 注入 runner。管理会话使用内存 Cookie，仅访问同源 HTTPS 或本地回环 HTTP，拒绝跟随跳转。通过可选的 `OMNI_MAGPIE_ROUTE_POLICY` 指定已脱敏的策略交换文件，缺省使用仓库策略模板。在 `/api/groups` 启用与策略匹配的成员；Loop 按 `fallbackPolicies.order` 选择成员，并在推理请求的 `model` 字段指定精确成员。状态、路由、用量和可用的原生 quota 窗口与请求反馈共同决定健康。发生 429、配额耗尽、连续两次传输/服务错误或连续两次延迟超过 15 秒时开始冷却；冷却秒数来自 `loop_guard.cooldownSeconds`。冷却到期后重新查询管理端，只有探测健康才恢复。fast_triage 与 medium_daily 组耗尽时可以临时使用健康的 medium_review 成员。强档或其余可用成员耗尽时进入 `degraded-waiting`，下一轮继续探测。非 Gemini 档保留显式直连配置。Gemini orchestration 强制走 T3 Code Gemini ACP，绝不使用 Magpie 或第三方中继。

## Yetone 六档与确定性派发

完整模型顺序及角色分工见 `ULTIMATE-WORKFLOW.md` 的六档表。`router.py` 先判断架构或跨子系统高风险，再判断冲突、并发、部署自愈、安全根因，随后按初筛/摘要、变更规模、文档/单测路径、核心代码路径、日常文案信号与标准工程依次分类。128000 字节或至少 20 个文件的改动至少使用 hard_coding；核心范围中的真实风险不会被低档文案声明覆盖。DAG 为每个子任务独立计算下限，并保留计划声明的较强档位。重试不得降低既有强档。

`contracts.py` 定义六个规范角色、旧调用别名和五组模型顺序。配置中的 Gemini 模型必须使用 T3 Code Gemini ACP 契约，策略不允许出现 Gemini Magpie 组。`magpie_router.py` 验证每组三名成员及精确顺序，组内故障转移使用实际成员对应的 reasoningEffort。旧别名调用、事件重放、镜像以及 schemaVersion=2 的快照继续兼容；Swift 源码无需改变。
