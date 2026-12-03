# M5G 前端打磨待办

M5G 从 `20a8c7d4` 接入 87 个已有 Swift 文件变更，含 86 个修改和 1 个删除。下表记录这批文件，后续稳定化新增的门禁、测试和本文单独计数。M6 可以据此继续发布准备与 Apple 平台编译。视觉与交互验收仍需在 iOS 17 和 26 的紧凑、常规宽度下进行。

## 已落盘范围

| 子系统 | 已落盘的工作 |
|---|---|
| App、Core | Fleet 面板与配对跳转、标签导航、玻璃材质与回退、语义色与字形、预览汇总、历史窗口、渲染缓存、设备端听写反馈。移除旧占位视图文件。 |
| DSH | 会话列表与对话、气泡布局、输入区、Markdown、处理状态与管理 Sheet。终端页面已有局部修改，缓冲与刷新策略见待办。 |
| T3 Code | 连接状态、搜索与侧栏、线程详情、请求反馈、配对、Diff、终端与项目文件界面。 |
| Loop | 中心入口、决策窗口、PR 和编排详情、部署与自动路由展示。 |
| Magpie 业务页 | Agents、Connection、Groups、Library、Masking、More、Routing、Sessions 的卡片、排版或交互。路由舞台热态策略与运维目录仍有后续工作。 |

### 文件清单

目录相对于 `MagpieOmni/`，各项均为 `.swift` 文件。

| 目录 | 数量 | 文件名 |
|---|---:|---|
| `App/` | 3 | `FleetPanel`、`MainTabView`、`OmniShell` |
| `Core/Design/` | 6 | `MagpieIconView`、`MagpieLiquidGlass`、`MagpieOrderSheet`、`MagpieTheme`、`MagpieVisuals`、`PlaceholderView`（删除） |
| `Core/Unified/` | 5 | `FleetNode`、`OmniRenderCache`、`OmniSnapshotCache`、`OmniVoiceDictation`、`WindowedHistorySlice` |
| `Features/Agents/` | 5 | `AgentDetailView`、`AgentEnvSection`、`AgentModelsView`、`AgentsView`、`ModelPickerView` |
| `Features/Connection/` | 2 | `ConnectionListView`、`ServerSwitcherSheet` |
| `Features/DSH/Views/` | 30 | `AgentPresetsSheet`、`BackgroundJobs`、`Composer`、`ConversationView`、`DSHBatchSessions`、`DSHProvidersView`、`DSHRootView`、`DSHSettingsView`、`DesktopBrowserSheets`、`DetailSheets`、`GoalSheet`、`HostSettings`、`ImageAttachmentSheet`、`InteractionSheet`、`MarkdownView`、`NativePluginPanels`、`PairingView`、`PluginManagerView`、`Primitives`、`ProcessViews`、`QueueSheet`、`ScheduleRuleFields`、`SchedulesSheet`、`SessionActions`、`SessionListView`、`SubagentsSheet`、`TaskPushSettings`、`TerminalsSheet`、`Theme`、`WorkspaceFiles` |
| `Features/Groups/` | 4 | `GroupDetailView`、`GroupEditView`、`GroupMemberOrderSheet`、`GroupsView` |
| `Features/Library/` | 7 | `ArtifactsSection`、`LibraryAutomationSections`、`LibraryEnvSection`、`LibraryMarketSheet`、`LibraryPiRTKSections`、`LibraryView`、`MemorySection` |
| `Features/Loop/Views/` | 7 | `LoopAutoRoutingSection`、`LoopCenterView`、`LoopDecisionsList`、`LoopDeploymentsSection`、`LoopPRDetailView`、`LoopPRList`、`LoopWorkflowDetailView` |
| `Features/Masking/` | 1 | `MaskingView` |
| `Features/More/` | 1 | `MoreView` |
| `Features/Routing/` | 2 | `RoutingStageView`、`RoutingView` |
| `Features/Sessions/` | 2 | `SessionsManageSheet`、`SessionsView` |
| `Features/T3Code/Connection/` | 1 | `T3DomainStore` |
| `Features/T3Code/Views/` | 11 | `T3ComposerView`、`T3DiffSheet`、`T3HandoffSheet`、`T3LaunchThreadSheet`、`T3PairingView`、`T3ProjectFilesSheet`、`T3RootView`、`T3SettingsView`、`T3SidebarView`、`T3TerminalSheet`、`T3ThreadDetailView` |

## 待实施与复核

下列事项保留给后续前端迭代。每项完成后记录候选提交、系统版本、布局以及实测结果。

| 项目 | 文件或目录 | 后续工作与验收场景 |
|---|---|---|
| P1-21 灵动岛 | `SharedTaskUI/`、`TaskIsland/` | 统一 `OmniIslandPalette`，为长标题与状态指定 `lineLimit`，核对进度条起止值、未知进度与完成态。为 `OmniLoopIsland` 校准 `keylineTint` 与 minimal 图标。检查两类活动创建和更新都使用 300 秒 `staleDate`，在锁屏及 expanded、compact、minimal 展示下复核。 |
| P1-15、P2-6 指示器与舞台 | `MagpieLogoView.swift`、`RoutingStageView.swift` | 根据热态调整刷新频率，核对 Reduce Motion 与恢复正常热态后的动画，盘点固定 hex 并映射到合适的语义色。复核明暗模式、前后台切换与运行中状态。 |
| Loop 尾部视图 | `LoopWorkflowStageCard.swift`、`LoopWorkflowsSection.swift`、`LoopLessonsAndDigestsSection.swift`、`LoopEndpointSheet.swift` | 分别复核阶段状态与动画、工作流列表与输入、复盘与摘要空态、节点编辑与错误反馈。覆盖长文本、大字号和窄屏操作。 |
| P1-23 DSH 听写 | `DictationSheet.swift`、`VoiceDictationSheet.swift` | 复核两条入口的权限、录音、转写、取消和插入草稿。覆盖拒绝权限、中断、设备端识别不可用及大字号。 |
| 终端缓冲、P2-24 | `TerminalTextBuffer`、`TerminalsSheet.swift` | 引入 `TerminalTextBuffer.lines` 与稳定行 ID。沿用已有 `LazyVStack`，直接消费行缓冲，将视图刷新节流到 30 Hz。用分片跨行、连续输出、尾行更新和裁剪历史验证顺序、滚动位置和最终输出。 |
| Magpie 运维界面 | `Gateway/`、`Plugins/`、`Providers/`、`Settings/`、`Usage/` | 逐目录复核 P1-3 的 8pt 网格卡片、P1-5 Dynamic Type、P1-6 正文或可操作说明的 `textMuted` → `textSecondary`、P1-12 的 44pt 热区及 P1-26 错误语义。每个目录分别跟踪 P2-2、P2-10 的原评审项和验证结果。 |
| 连接删除操作 | `ConnectionEditView.swift` | 核查删除卡的 tint、破坏性操作语义与确认反馈，在明暗模式及旧版材质回退路径各验证一次。 |

`LESSONS.md` 的工程复盘继续走仓库流程。此待办仅供工程迭代使用，保留与 Magpie Shared Memory 的隔离边界。
