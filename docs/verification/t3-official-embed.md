# T3-OFFICIAL-EMBED 本地交付记录

状态：ready_for_review；供规划者审查，不代表最终 UI 验收。基线 `ced4e48`，来源 `given33/t3code-mobile-open/main` 的锁定版本见 `upstream/LOCK.json`。未推送、未触发 Actions、未执行 IPA 打包。所有文件操作限定在本仓库。

架构、导入文件对应关系、五个底栏、顶栏、设置中心与后续 Apple UI 检查清单见 [官方容器设计](../subsystems/t3-official-container.md)。

## 已执行的本地检查

| 命令 | 退出码 | 关键结果 |
|---|---|---|
| `node scripts/check-privacy.mjs` | 0 | 0 findings |
| `node scripts/check-ios-compat.mjs` | 0 | 0 findings |
| `node scripts/test-gates.mjs` | 0 | 未授权目录与删除安全检查的反例均按预期失败；正常输入通过 |
| `python scripts/check-omni-project.py` | 0 | 原版五槽、官方容器、48 RPC 权限、DSH/T3 pin、Loop 与四个记忆隔离拒绝用例通过 |
| `python scripts/check-workflows.py` | 0 | 仅静态解析与离线自测，没有执行远端工作流 |
| `python -m unittest discover -s deploy/tests` | 0 | 11 tests OK |
| `python -m unittest discover -s automation/tests` | 0 | 72 tests OK |
| `npm.cmd --prefix hosts/t3-mobile-link test` | 0 | 24 pass, 0 fail |
| `npm.cmd --prefix hosts/dsh-mobile-link test` | 0 | 188 pass, 0 fail |
| `python scripts/bench-omni.py --assert-budget` | 0 | 性能预算通过 |
| `python deploy/cloud/verify-omni-stack.py --self-test` | 0 | 11 ports / 9 sandboxed units / 8 contracts / 4 SNI routes 自测通过，未部署 |
| `git diff --check` | 0 | 无差异空白错误 |

原始命令、退出码和完整输出保存在本仓库 `.git/t3-official-embed/checks/`，`results.json` 是逐命令索引。最终复核在 `.git/t3-official-embed/final-checks/`。本地提交后执行 `python scripts/verify-loop-archive.py`，独立解包的完整输出与真实退出码分别记录为 `.git/t3-official-embed/archive.txt` 和 `archive-result.json`，由交付消息报告。

## Swift 与 UI 限制

当前 Windows 主机未安装 Swift/Xcode，因此没有执行 Apple 编译、Swift Package tests、XCTest、iOS 17/26 紧凑/常规布局、实际网页联调与截图。新增 `T3BrowserSessionTests` 覆盖 Cookie 属性拒绝及宿主/公钥数据仓隔离；这些 XCTest 仅做了语法审查，尚未运行。

补充语法工具仅安装在 `.git/t3-official-embed/parser/`，没有新增产品依赖：tree-sitter 0.25.2 / tree-sitter-swift 0.7.4。全仓首次扫描退出码 1，有 39 条诊断；对应文件与基线正文（仅正规化换行/BOM）一致，涉及解析器不支持的 await/raw string 等现有语法。差分检查 `python .git/t3-official-embed/parse-swift.py` 退出码 0：39 条均为未改动基线诊断，新增/修改 Swift 文件 0 条诊断。该结果不等价于 Swift 编译器或类型检查通过，未将基线诊断伪报为全仓语法无误。

## 已有工作保留

任务开始时记录了全部改动文件的 SHA-256。UI-1 的十个壳层文件保持逐字节一致，只有设置中心的 T3 分区按规划者确认进行必要适配：真实网页状态/权限、移除失效的原生默认值、从唯一设置入口进入宿主与 Family 详情。取消的 UI-3 修改按任务指令恢复，取消的 UI-2/UI-3 未跟踪视图及源映射已清理。DSH 与 T3 Core 协议、安全实现、测试和宿主程序继续保留；仅删除退役的 T3 SwiftUI 前端页面。

已保留一次额外 DSH 宿主复跑失败：`npm.cmd --prefix hosts/dsh-mobile-link test` 退出码 1（187 pass / 1 fail），发生于生产插件用例结束后的临时目录清理，错误为 Windows `EBUSY`。基线 `plugin/host.mjs` 的 effect disposer 未返回 `ready.then(...close...)`，清理等待不到异步关闭；原文件未修改。定向用例重跑退出码 0（1 pass）。规划者已确认不扩范围修改该宿主文件；完整复跑和独立归档的实际结果另存，不覆盖失败日志。
