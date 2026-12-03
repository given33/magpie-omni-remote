# 四个上游的独立候选

GitHub Actions 每日 04:23 UTC 执行一次矩阵巡检，也可手动触发。同一个项目同一时刻只有一个候选。已有 PR 保留当前修复，后续上游变化在合入后的下一次巡检中累计比较。

| 项目 | 仓库与跟踪分支 | 候选分支及同名标签 | 部署服务 |
|---|---|---|---|
| t3code | `given33/t3code` `main` | `upstream/t3code` | `t3` |
| magpie | `yetone/magpie` `main` | `upstream/magpie` | `magpie` |
| dsh | `deepseek-ai/deepseek-harness` `master` | `upstream/dsh` | `dsh` |
| magpie-remote | `zxfccmm4/magpie-remote` `main` | `upstream/magpie-remote` | 仅移动端 |

每个 `[upstream:<project>]` PR 只更新自己的 `upstream/memory/<project>.json`。PR 正文附同一份 JSON。`oldSha`、`newSha` 可用于在上游打开 `/compare/<oldSha>...<newSha>`。`release` 是最新正式版本，`commits` 是最近至多 12 条经脱敏的提交首行。`modules`、`requiresCloudDeploy` 和 `services` 供模型与部署器核对。纯文档、仅换 Release 和单纯 fork 巡检跳过部署。对变更文件不全的 compare 采取保守部署策略。

`conflictPreflight` 先标记上游历史关系。Loop 再对本仓库 PR 的实际基线和候选 SHA 做 Git 合并预检。`forkHealth` 另记官方 `pingdotgg/t3code` 最新 Release 对应的提交、fork `main` 相对该提交的关系，以及 `update/stable-candidate` 的 SHA、冲突状态和 PR 编号。若已落后或纳入 `main`，保持 `integrated`。待合入时，主控可在 fork 打开或接手同仓同分支 PR，执行 fork 自己的 CI 和双模型审查。

`upstream/LOCK.json` 保留四项初始跟踪基线、导入与部署来源。各项目当前游标以已合并的记忆文件为准。新增上游源码到产品时，仍应保留来源与许可。上游记忆 PR 与整个移动端源码的移植是不同操作。

```sh
python3 scripts/check-upstream-sync.py --offline-self-test
python3 scripts/check-upstream-sync.py --check-only
python3 scripts/check-upstream-sync.py --project magpie --check-only
```

Actions 需允许创建 PR，写入保留候选分支和标签，并派发 `ci.yml`。Loop 服务身份需要读检查、在两个受管仓库创建及合并 PR、向保留分支写入修复的权限。当 Actions 创建 PR 受限时，矩阵作业保留同项目候选分支与跟踪 Issue。云端身份根据该 Issue 打开候选、附回项目标签并关闭 Issue。为 `main` 配置严格的最新基线与必需检查，给自动化身份常规合并权限。部署与移动状态接口见 [AUTO-LOOP.md](AUTO-LOOP.md)。
