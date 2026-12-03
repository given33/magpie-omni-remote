# 自动维护复盘

每日 UTC 复核根因、发生日期、回滚结果和防再发措施。相同根因在三个不同 UTC 日期出现时，生成 promotionCandidate，将永久规则投影至 docs/code-standards.md，并随独立修复 PR 审核入库。

四个上游分别使用各自的候选分支。只把本次负责的上游记忆加入候选，避免另一个上游的提交进入同一 PR。

<!-- omni-loop generated -->
