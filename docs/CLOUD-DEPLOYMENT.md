# 部署桌面与云端三件套

从仓库根目录操作。云端需要 Linux、systemd、OpenSSH、Python 3、带 stream 和 ssl_preread 模块的 Nginx，以及支持 `trust_pool file` 的 Caddy。Windows 收件端安装 Python 3.11。为每台机器分别生成密钥。仓库里的 `.invalid` 域名、文档 IP 和示例 pin 均需在私有部署副本替换。

## 1. 先确定端口与账户

`deploy/cloud/gateway/ports.json` 是端口契约。公网业务入口为 TCP 443，管理 SSH 使用单独受限的管理链路。以下后端端口全部位于 `127.0.0.1`。

| 用途 | 云端回环端口 | 谁能访问 |
| --- | --- | --- |
| Magpie 管理 HTTPS → Web/API | 9443 → 3426 | 持可信设备证书的管理端，另需 Magpie Web Key |
| Magpie 模型服务 | 3425 | 同机的授权工作台或私有链路 |
| DSH 原生 Web / Mobile Link | 18361 / 13081 | 宿主 / 手机端到端 TLS |
| T3 Code 原生 Web / Mobile Link | 18371 / 13082 | 宿主 / 手机端到端 TLS |
| 可选 DSH 任务通知 | 18081 | 本机签名发送方或经认证的私有隧道 |

创建 `magpie-cloud`、`t3-cloud`，按需创建 `dsh-push` 系统账户。DSH bootstrap 创建 `dsh-cloud`。进程无需 sudo。程序和配置模板归管理员，服务只写对应 `/var/lib` 状态目录。另为 SSH 工作节点创建受限的 `t3-codex` 账户。先保存本机配置和工作区备份，再对比模板，勿直接覆盖已有安装。

## 2. 安装 Magpie、DSH 和 T3

* **Magpie**。将与项目锁定版本兼容、支持 `web --gateway --no-open --addr` 的 Linux 可执行文件安装至 `/opt/magpie-cloud/bin/magpie`。创建 `/etc/magpie-cloud/magpie.env`，归 root，模式 `0600`。在主机本地设置独立的 `MAGPIE_WEB_KEY`，用密码管理器提供给相应手机连接。服务抑制可能含登录链接的启动输出。将 `deploy/cloud/magpie/magpie-cloud.service.example` 安装为 `/etc/systemd/system/magpie-cloud.service`。
* **DSH**。在新建的专用 Linux x86-64 主机上审阅并运行 `sh deploy/cloud/dsh/bootstrap.sh`。它安装固定版本运行时、DSH、配套 Python 同步模块与两份服务。安装时需要受信包源。将 `hosts/dsh-mobile-link` 打成插件包，以 `dsh-cloud` 身份通过 DSH 的 `plugin --profile web add` 安装。将 `deploy/cloud/dsh/plugin-config.example.json` 合并到 web profile 的 `cordis.patch.yml` 中 `id: mobile-link` 的 `config`。首次保持 actions、terminal、turnRelay 关闭，配对后根据任务启用。
* **T3 网关**。将与 `hosts/t3-mobile-link` 相匹配的 T3 宿主构建放入 `/opt/t3-cloud/dist`，Node 放入 `/opt/t3-cloud/bin`，创建归 `t3-cloud` 的 `/var/lib/t3-cloud/workspace`。在插件目录运行 `npm ci --ignore-scripts` 和 `npm run pack:plugin`，从宿主的插件管理功能安装产物。合并 `deploy/cloud/t3/plugin-config.example.json`，初次以只读模式配对。复制 `t3-cloud.service.example` 与 `t3-worker-ssh-mux.service.example` 至 systemd 单元目录并去掉 `.example`。
* **T3 工作节点**。将 `codex-ssh-wrapper.sh` 安装到网关 `/opt/t3-cloud/bin/codex` 和工作节点 `/opt/t3-codex/bin/ssh-dispatch`，权限 `0755`。目标 Codex 放在 `/opt/t3-codex/bin/codex`，对应项目位于 `/var/lib/t3-codex/workspace`。按 `ssh_config.example` 配置 `/etc/t3-cloud/ssh_config`，带外核验 SSH 主机公钥，用 `t3-cloud` 专用只读身份。工作节点为此公钥限定 `restrict,command="/opt/t3-codex/bin/ssh-dispatch"`。该入口只接受 Codex 桥接协议。两个工作树用核实过的同一修订初始化。

```sh
systemctl daemon-reload
systemctl enable --now magpie-cloud dsh-cloud t3-worker-ssh-mux t3-cloud
ss -lnt
```

先在回环确认两个宿主可用，且所有后端地址与端口契约一致。任一服务另开监听时，应先修复再开放入口。

## 3. 配置单 443 与手机双端身份

1. 独立准备 Magpie 管理站点证书、私钥、设备 CA 和每台受信设备的客户证书。按 `Caddyfile.omni.example` 配置 Caddy。该层只服务 Magpie，验证客户证书后，仅放行根路径、`/api/*` 和静态资源。保留应用的 Web Key 校验，关闭请求查询串记录。专用 Web Key 与模型网关凭据分别管理。
2. 在 Nginx 主配置顶层引入 `nginx-omni-sni.conf.example` 的 `stream` 块，确保没有其他服务占用 443。已有 stream 配置时合并其中 map 与 server。Caddy、其他 HTTPS 终端或外部 L4 入口也可按同一端口契约分层。DSH/T3 流量须直接抵达各自 Mobile Link，公网入口保持原始 TLS 字节。未知或空 SNI 关闭连接。
3. 在目标机执行 `caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile` 与 `nginx -t`，两者通过后重载。用未持客户证书的连接检查 Magpie 会拒绝握手。在管理侧导入当前设备的证书后，使用 Cloud Web Key 验证 `/api/state`。
4. 在受信通道中获取两个 Mobile Link 的配对邀请，分别核对手机显示的 P-256 SPKI 指纹和原宿主安全码。云端公开候选应使用 SNI 域名及 443。直接用 IP 的客户端缺少匹配 SNI。为桌面分别配对，再在原生「设备」面板绑定 Magpie family。

## 4. 配对任务同步与通知

**DSH**。桌面 `taskSync.role` 为 `desktop`，`sshHost` 填本机已验证的 SSH 目的地。云端角色为 `cloud`。先验证同会话历史，再在双方启用 `turnRelay` 及需要的源码/portableSteps 策略。SSH 同步 key 的服务器端强制命令为 `/usr/bin/python3 -I /opt/dsh-cloud/dsh-transfer-dispatch.py`，加 `restrict`。接收器按宿主固定命令及能力白名单调用 Python 模块，并以当前 `dsh-cloud` 身份运行。若选用服务账户 SSH 登录，设置可执行 shell，在 sshd 的 `Match User` 中限制公钥认证、禁用转发、固定 ForceCommand，并将授权公钥文件归管理员。确认这一限制生效后再允许密钥登录。无需给服务账户授予 sudo。

启动经授权的便携步骤时再执行 `systemctl enable --now dsh-portable-steps`。Windows 用 `deploy/windows/dsh-cloud-inbox.ps1 -SshHost dsh.example.invalid` 登记当前用户的计划任务。收件箱每分钟尝试收取结果，可用 `-Disable` 解除登记。原生应用重开后从同一会话查看回执。

**T3**。按 `family-route.example.json` 填写真实双向角色 `local`/`cloud`、对端 ID、已核实的指纹和候选地址。两端各自准备该 family 的配对授权。路由文件只描述可达性。确认后分别开启插件的 `taskSync.enabled`，为实际需要的配对启用 actions。同步身份使用独立 SSH key，固定命令 `python3 -I /opt/t3-cloud/t3-sync-transfer.py /var/lib/t3-cloud/mobile-link`，同时加 `restrict`。将脚本安装至这一位置，将参数替换成宿主实际的插件状态目录。`sync-peer` 是仓库协议使用的固定 SSH config 条目，HostName 填经核验的对端。Windows 的 `deploy/windows/t3-cloud-inbox.ps1 -StateDir $state -SshConfig $config -Once` 泵送一次，持续模式省略 `-Once`。两个参数都填当前用户的实际位置。该脚本可由当前用户已有的后台任务调用。

**通知（可选）**。将 `dsh/task-push/relay.mjs` 安装到 `/opt/dsh-push/relay.mjs`，使用同目录 unit。配置 `/etc/dsh-push/relay.env` 的 `SECRET_FILE`、按需设置 `BARK_ORIGIN` 或 `APNS_ORIGIN` 及对应供给方配置。仅设置自己核验的通知服务 origin。签名材料由 dsh-push 可读，环境文件 root `0600`。与 DSH 发送方配同一签名材料，通过本机 `http://127.0.0.1:18081/v1/event` 收取签名事件。通知仅提示状态，执行权仍以原生会话回执为准。

## 5. 同步 Magpie 策略

交换格式见 `deploy/cloud/magpie/policy.example.json`。从已核对的策略整理五个区段，保持两边相同 provider 和模型引用。保留路由成员、备用顺序、脱敏规则标识与开关、Agent 模型顺序，以及安全的 HTTPS 基址。包含凭据的额外字段会被剥离。允许字段值出现用户信息、查询串、片段、转义路径或错误类型时拒绝整个交换。

`--policy` 应指向专用策略快照。每次保存使用独占锁、SHA-256 基线和同目录原子替换。完整配置、凭据库与活跃数据库各自留在本机。先用示例在专用目录验证。

```sh
sync=deploy/cloud/magpie/magpie-config-sync.py
python "$sync" sync --source deploy/cloud/magpie/policy.example.json --policy policy.json --expect absent --dry-run
python "$sync" sync --source deploy/cloud/magpie/policy.example.json --policy policy.json --expect absent
python "$sync" revision --policy policy.json
```

在云端为策略交换准备独立账户、私有目录和专用 SSH key，固定命令为 `python3 -I /opt/magpie-cloud/magpie-config-sync.py serve --policy /var/lib/magpie-policy/policy.json`，使用 `restrict`。私钥与已带外验证的 known_hosts 保存在调用端。在桌面执行下列命令，变量 `identity` 和 `known` 指向这两个文件，`baseline` 填上一次双方确认的目标 SHA-256，首次创建填 `absent`。

```sh
python "$sync" push --source policy.json --peer magpie-policy@magpie.example.invalid --known-hosts "$known" --identity "$identity" --expect "$baseline" --dry-run
python "$sync" push --source policy.json --peer magpie-policy@magpie.example.invalid --known-hosts "$known" --identity "$identity" --expect "$baseline"
python "$sync" pull --policy desktop-policy.json --peer magpie-policy@magpie.example.invalid --known-hosts "$known" --identity "$identity" --expect absent
```

出现冲突时保留两端快照，审阅新增/删除的规则并合并，再用已经审阅的目标修订提交。脚本成功表示策略快照交付。管理员需在各端 Magpie 的提供商、路由组、脱敏和 Agent 设置中应用并核对这些条目，随后用一个受控请求验证模型落点。该版本保留手动激活步骤。

## 6. 核验与恢复

仓库内运行 `python deploy/cloud/verify-omni-stack.py --self-test` 与 `python -m unittest discover -s deploy/tests -v`。实机依次核验本机监听、匿名拒绝、证书 pin、双端授权、源码修订和一次已确认的步骤接力，再测试单域离线。记录执行端、修订、回执和未完成步骤。模板自测覆盖静态契约，实机演练覆盖网络、服务运行状态和平台权限。回退时先停止新增服务，保留原生状态目录、回执账本及策略基线。
