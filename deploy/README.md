# 生产部署

本目录用 Docker Compose 部署一套面向中文用户的完整站点：

| 服务 | 作用 | 访问地址 |
| --- | --- | --- |
| Caddy | 自动申请 HTTPS 证书，反向代理 | - |
| new-api | 控制台 + API 网关 + 计费 | `https://主站域名` |
| LobeChat | 普通用户的网页聊天 | `https://聊天域名` |
| PostgreSQL | 数据库 | 仅内网 |
| Redis | 缓存 | 仅内网 |

## 准备

- 一台香港 Linux 服务器（Ubuntu 22.04 / 24.04，2 核 4G 起步），线路建议 CN2 GIA 或 CMI
- 两个域名（例如 `api.example.com` 和 `chat.example.com`），A 记录都指向服务器公网 IP。用 Cloudflare 的话先关掉代理（灰色云朵）
- 服务器安全组放行 80 和 443 端口

## 一键部署

以 root 登录服务器后执行：

```bash
curl -fsSL https://raw.githubusercontent.com/DonkeyBoy001/new-api/main/deploy/install.sh | bash -s -- \
  --domain api.example.com \
  --chat-domain chat.example.com \
  --email 你的邮箱@example.com \
  --site-name "你的站点名称"
```

脚本会安装 Docker，把代码拉到 `/opt/new-api`，生成随机密钥，启动所有服务，再写入中文站点预设。

## 手动部署

```bash
git clone https://github.com/DonkeyBoy001/new-api.git
cd new-api/deploy
./init-env.sh api.example.com chat.example.com 你的邮箱@example.com
vi .env                 # 改站点名称、价格、客服联系方式；有易支付和 SMTP 的话也填上
docker compose up -d
./apply-presets.sh      # new-api 启动完成后再执行
```

## 上线后必做

1. 打开主站，按向导创建管理员账号，并在「安全与访问」里开启两步验证。
2. **系统设置 → 计费：阅读并确认合规条款。** 这一步必须由你本人在后台确认，确认前充值、兑换码和邀请奖励都不可用。
3. **渠道**：添加 GPT、Gemini、Claude 的上游 Key。分组勾选 `default`、`vip`、`svip`，否则这些分组的用户调不到模型。添加后点「测试」。
4. **系统设置 → 计费**：填写易支付的接口地址、商户 ID 和密钥（如果 `.env` 里已填，预设会自动写入）。
5. 用最小档位实测充值，确认额度自动到账；然后在「兑换码」里预先生成一批备用。
6. **安全加固**（见下文）：配好 SSH 密钥后运行 `ops/harden.sh`。
7. **异地备份**（见下文）：填好对象存储后运行一次 `ops/backup.sh`，并演练一次恢复。
8. **上游账号设消费上限**：在 OpenAI、Google Cloud、Anthropic 控制台给每个 Key 或项目设好月度预算，防止被盗刷时损失过大。
9. **充值巡检**：`ops/topup-audit.sh` 每天 9 点自动检查异常充值和额度（见 [PRICING.md](PRICING.md)），填了 `ALERT_WEBHOOK` 会推送到群里。

## 预设内容

`apply-presets.sh` 把 `presets/` 和 `.env` 里的内容写入后台配置，之后都可以在后台继续修改。

| 内容 | 来源 |
| --- | --- |
| 站点名称、服务器地址 | `.env` 的 `SITE_NAME`、`DOMAIN` |
| 首页、使用教程和常见问题（关于页）、公告 | `presets/home.md`、`about.md`、`notice.md` |
| 用户协议（含退款规则）、隐私政策（模板，上线前请修改） | `presets/user-agreement.md`、`privacy-policy.md` |
| 控制台「聊天」菜单：网页聊天（自动填入用户的 Key）、Cherry Studio、CC Switch | `presets/chats.json` |
| 人民币显示、充值价格、充值档位和大额折扣、只保留支付宝和微信 | `.env` 的 `TOPUP_*`、`MIN_TOPUP`，`presets/pay-methods.json` |
| GPT-6、Claude 5、Gemini 4 等新模型的官方价格（含长上下文和缓存价） | `presets/model-prices.json` |
| 加价倍数（分组倍率）：default 1.2、vip 1.1、svip 1.05；用户只能自选 default | `.env` 的 `GROUP_RATIO_*` |
| 新用户赠送、邀请奖励、每日签到 | `.env` 的 `*_QUOTA_USD`、`CHECKIN_*` |
| 按用户限流、请求预扣、违规内容拦截、每人最多 100 个 Key | `.env` 的 `RATE_LIMIT_GROUPS`，`presets/content-filter.txt` |
| 注册邮箱验证 + 只允许常见邮箱、禁止别名（只有填了 SMTP 才开启） | `.env` 的 `SMTP_*`、`EMAIL_DOMAIN_WHITELIST` |
| 失败重试 2 次，渠道自动禁用和恢复 | 脚本内置 |
| 顶部导航隐藏「文档」 | 脚本内置 |

定价思路、成本和利润估算、各模型价格来源、风控措施和异常充值处理流程见 [PRICING.md](PRICING.md)。`model-prices.json` 里没有的模型使用 new-api 内置价格。

**重新应用预设**：默认只写入后台还没有的配置，不会覆盖你在后台改过的内容。想用预设整体覆盖，执行 `./apply-presets.sh --force`。

## 多节点部署（香港主节点 + 美国从节点）

国内用户访问香港节点，海外用户访问美国节点，两边共用一个域名、一个数据库，用户的账号、余额和 Key 在任何节点都能用。

```
国内用户 ──(DNSPod 境内线路)──> 香港主节点：Caddy + new-api(master) + LobeChat + PostgreSQL + Redis
海外用户 ──(DNSPod 境外线路)──> 美国从节点：Caddy + new-api(slave) + 本地 Redis
                                     └──── WireGuard 加密内网 ────> 香港 PostgreSQL
```

- **主节点**负责数据库迁移和定时任务；**从节点**只处理请求，配置和渠道变更约 3 秒内同步过来。
- 从节点用本地 Redis 和内存缓存，只有必要的读写才跨地区访问香港数据库。
- 数据库只在 WireGuard 内网地址上开放，公网访问不到。
- 证书改用 DNS 验证（多个节点共用一个域名时，HTTP 验证请求可能落到另一个节点上而失败），需要腾讯云 API 密钥。
- 网页聊天（LobeChat）只部署在主节点，聊天域名只解析到香港。

**限制**：数据库只在香港，香港整机故障时美国节点也无法服务。需要跨地区容灾时，再给美国加一个数据库只读副本。

### 步骤

1. **DNS 托管到腾讯云 DNSPod**（免费版就支持按「境内 / 境外」分线路解析），并在腾讯云「访问管理」里创建只有 DNSPod 权限的 API 密钥。
2. **香港主节点**：按上面的一键部署装好后，建立内网并切换为多节点模式：
   ```bash
   cd /opt/new-api/deploy
   ./wg-setup.sh init 10.66.0.1          # 记下打印出的公钥
   # 在 .env 末尾取消注释并填写「多节点部署」那几行：COMPOSE_FILE、NODE_NAME、PRIVATE_IP=10.66.0.1、TENCENTCLOUD_*
   docker compose up -d --build
   ```
3. **美国从节点**：新服务器上执行
   ```bash
   git clone --depth 1 https://github.com/DonkeyBoy001/new-api.git /opt/new-api
   /opt/new-api/deploy/wg-setup.sh init 10.66.0.2                       # 记下公钥
   /opt/new-api/deploy/wg-setup.sh add-peer <香港公钥> 10.66.0.1 <香港公网IP>
   ```
   回到香港：`./wg-setup.sh add-peer <美国公钥> 10.66.0.2`，然后在美国 `ping 10.66.0.1` 能通即可。
4. **生成并传送从节点配置**（在香港）：
   ```bash
   ./make-node-env.sh us-node > /root/us-node.env
   scp /root/us-node.env root@<美国IP>:/root/
   ```
   文件里有数据库密码和会话密钥，只用 scp 传，不要通过聊天工具发送。
5. **启动从节点**（在美国）：`bash /opt/new-api/deploy/install-node.sh --env-file /root/us-node.env`
6. **DNSPod 解析**：主站域名添加两条 A 记录：线路「境内」指向香港 IP，线路「境外」指向美国 IP；「默认」线路指向香港。聊天域名只指向香港。

**升级时**先升级主节点（它负责数据库迁移），再升级从节点，并保持两边 `NEW_API_IMAGE` 版本一致。

### 大陆入口节点（可选，需 ICP 备案）

> 默认部署不使用大陆入口：国内用户直连香港（CN2 GIA / CMI），无需备案。下面的内容留给以后完成备案、确实需要时再用。

大陆入口节点只做「就近接入」：国内用户连到大陆服务器，请求经 HTTPS 原样转发到香港主节点处理。入口节点只跑一个 Caddy，不运行 new-api，不保存数据库、用户数据和上游 Key。

```
国内用户 ──(DNSPod 境内)──> 大陆入口：Caddy ──(HTTPS 回源)──> 香港主节点
海外用户 ──(DNSPod 境外)──> 美国从节点
```

**前提（必须先完成，否则无法上线）**

- **ICP 备案**：主站域名（如果聊天也走入口，聊天域名也要）在入口服务器所在的云厂商完成备案，一般需要 1 到 3 周。未备案的域名访问大陆服务器的 80/443 会被云厂商直接拦截。
- **经营许可**：网站收费属于经营性服务，通常还需要以公司主体办理 ICP 经营许可证（增值电信业务），个人备案不覆盖。
- **生成式 AI 服务备案**：面向大陆公众提供生成式 AI 服务，需要按《生成式人工智能服务管理暂行办法》完成备案或登记。
- **风险**：OpenAI、Anthropic、Google 不向中国大陆提供服务；云厂商发现服务器转发境外 AI 流量，可能要求整改或关停。入口节点出问题时，把 DNSPod「境内」线路改回香港 IP 即可恢复。

**线路**：入口到香港走普通 HTTPS 公网回源，速度取决于大陆服务器的国际出口，建议选腾讯云或阿里云的广州、深圳机房。需要更稳定时，用云厂商合规的跨境专线产品（如腾讯云云联网跨境），不要自建 WireGuard 等隧道跨境。

**步骤**

1. 在腾讯云购买大陆服务器，并完成上面的备案。
2. **在香港**生成入口配置，并把部署文件和配置一起传过去（大陆访问 GitHub 不稳定，所以直接从香港传）：
   ```bash
   cd /opt/new-api/deploy
   ./make-edge-env.sh <香港公网IP> > /root/cn-edge.env
   ssh root@<大陆IP> mkdir -p /opt/new-api/deploy
   # 只传入口节点需要的文件，不要把整个 deploy 目录（含香港的 .env 密钥）传过去
   scp -r edge caddy install-edge.sh root@<大陆IP>:/opt/new-api/deploy/
   scp /root/cn-edge.env root@<大陆IP>:/root/
   ```
   配置文件里只有域名和腾讯云 DNS 密钥，不含数据库密码和会话密钥。如果聊天域名没有备案，把文件里的 `CHAT_DOMAIN=` 那行删掉。
3. **在大陆**启动入口节点（脚本会用国内源安装 Docker、用 goproxy.cn 构建 Caddy）：
   ```bash
   bash /opt/new-api/deploy/install-edge.sh --env-file /root/cn-edge.env \
     --registry-mirror https://mirror.ccs.tencentyun.com
   ```
4. **在香港** `.env` 里加上 `EDGE_IPS=<大陆IP>`，再执行 `docker compose up -d`。这样香港才会信任入口转发来的用户真实 IP，否则所有国内用户在限流和日志里都会显示成同一个入口 IP。
5. **DNSPod**：把主站域名「境内」线路的 A 记录改为大陆 IP；聊天域名也走入口的话同样修改。「境外」和「默认」保持不变。

## 高并发与故障切换

整体思路：**应用层可以随时加机器、坏了随时换；数据都在一个 PostgreSQL 里。**

```
                ┌──────── 境内 ────────┐          ┌──────── 境外 ────────┐
DNSPod 分线路 →  香港主节点   香港节点 2 …           美国节点 1   美国节点 2 …
                 Caddy 负载均衡                     Caddy 负载均衡
                 ├ new-api 主实例（1 个）            └ new-api 实例 × APP_REPLICAS
                 └ new-api 工作实例 × APP_WORKERS
                 PostgreSQL + Redis  ←──── WireGuard 内网 ────┘
                 节点监控 dns-watch（故障节点自动摘除解析 + 告警）
```

### 单台机器内：多实例 + 不停服升级

- 每台机器跑多个 new-api 实例，Caddy 按连接数分配请求；某个实例重启、升级或崩溃时，新请求在 10 秒内自动换到其他实例。
- 主节点：1 个主实例（负责数据库迁移和定时任务）+ `APP_WORKERS` 个工作实例（默认 1）。从节点：`APP_REPLICAS` 个实例（默认 2）。
- **升级或改了 new-api 相关配置时，用 `ops/rolling-update.sh`（从节点加 `--node`），不要直接 `docker compose up -d`**：脚本先启动新实例、确认健康后再让旧实例退出，正在进行的流式对话有 120 秒收尾。本地压测（100 并发流式）中升级，失败数为 0。
- 实例进程崩溃时，只有它手上正在进行的请求会失败，新请求立刻转到其他实例，Docker 会自动把它拉起来。
- new-api 自带过载保护：机器 CPU 或内存超过 90% 时直接返回 503，避免整机卡死。看到这个错误就该加机器了。

### 加机器、换机器：一条命令

在主节点执行（新服务器先 `ssh-copy-id root@新IP`）：

```bash
cd /opt/new-api/deploy
./add-node.sh --name us-node-2 --ip <新服务器IP> --line 境外     # 加一台美国节点
./add-node.sh --name hk-node-2 --ip <新服务器IP> --line 境内     # 香港再加一台，分担国内流量
```

脚本自动完成：WireGuard 内网（自动分配内网 IP，热加载不影响其他节点）→ 生成配置 → 远程安装启动 → 检查 HTTPS → DNSPod 添加解析。新服务器从开机到接入一般 5 到 10 分钟。

**某个节点坏了**：先用 `add-node.sh` 补一台新的，再删除坏节点的解析：
`docker compose --profile watch run --rm dns-watch remove <坏节点IP>`

### 节点故障自动摘除和告警

在主节点 `.env` 里加上 `COMPOSE_PROFILES=watch`（再填 `ALERT_WEBHOOK`，支持企业微信、飞书、钉钉群机器人），然后 `docker compose up -d dns-watch`。它每 20 秒按域名检查每个节点的 `/api/status`：

- 连续 3 次失败：暂停这个节点在 DNSPod 的解析并告警，用户会逐步切到同线路的其他节点；恢复后自动重新启用。
- 同一线路只剩这一个节点时不会暂停（否则这条线路的用户就完全打不开了），只告警，需要人工处理。
- 所有节点同时失败时，多半是监控本身的网络问题，只告警不改解析。
- 你在 DNSPod 手动暂停的记录，它不会去启用。

**切换速度取决于 DNS 的 TTL**：DNSPod 免费版 TTL 最低 600 秒，用户最长要 10 分钟才会切走；专业版可以设到 60 秒以内。真正要求秒级切换时，同一线路至少放两个节点。

### 数据库：连接数和单点

- 每个 new-api 实例最多占用 `SQL_MAX_OPEN_CONNS` 个数据库连接（主实例默认 60，工作实例 `WORKER_SQL_MAX_OPEN_CONNS` 默认 40，从节点每个实例默认 30）。**所有节点所有实例加起来要小于 `POSTGRES_MAX_CONNECTIONS`（默认 300）**。例如：主实例 60 + 工作实例 1×40 + 两台从节点各 2×30 = 220，没问题。
- PostgreSQL 参数按 4G 内存设置（`POSTGRES_SHARED_BUFFERS=512MB`）。主节点换成 8G、16G 时，把它调到内存的 1/4，`POSTGRES_EFFECTIVE_CACHE_SIZE` 调到 1/2 到 3/4。
- **数据库仍是单点**：香港主节点整机故障时，所有节点都无法服务（应用节点再多也没用）。上千活跃用户或者不能接受这个风险时，换成腾讯云 PostgreSQL 的双节点高可用版（香港地域，自动主备切换），把 `.env` 的数据库地址指向它即可，其余不变。

### 压测

上线前用 `loadtest/` 压一次，确认机器能扛住目标并发：

```bash
# 1. 在任意一台机器上启动模拟上游（不消耗真实 AI 额度）
python3 loadtest/mock-upstream.py 9999
# 2. 后台添加 OpenAI 渠道：Base URL http://<那台机器IP>:9999，模型 gpt-4o-mini；新建一个压测用令牌
# 3. 在另一台机器上压测（RESOLVE 可以指定压某个节点）
docker run --rm -i -e BASE_URL=https://api.example.com -e API_KEY=sk-压测令牌 -e VUS=300 -e DURATION=2m \
  grafana/k6:1.3.0 run - < loadtest/chat.js
```

压测结束后删除模拟渠道和压测令牌。参考数据（4 核 16G 的测试机，压测工具和模拟上游也在同一台机器上，所以实际服务器会更好）：

| 并发流式请求 | 失败率 | 首字节 p95 |
| --- | --- | --- |
| 100 | 0% | 99 ms |
| 300 | 0% | 244 ms |
| 500 | CPU 超过 90%，过载保护开始返回 503 | - |

真实 AI 请求的耗时主要在上游（几秒到几十秒），网关本身的开销是几十毫秒；同时在线的长对话越多，越需要按上表加机器。

## 升级

```bash
cd /opt/new-api/deploy
ops/backup.sh
ops/rolling-update.sh          # 从节点：ops/rolling-update.sh --node
```

Caddy、PostgreSQL、Redis、LobeChat 的升级会有几秒中断，放在凌晨用 `docker compose pull && docker compose up -d` 进行。多节点时先升级主节点（它负责数据库迁移），再升级从节点，并保持各节点 `NEW_API_IMAGE` 一致。

升级前请阅读 [上游发布说明](https://github.com/QuantumNous/new-api/releases)。建议在 `.env` 里把 `NEW_API_IMAGE` 和 `LOBECHAT_IMAGE` 固定到具体版本，确认没问题后再改版本号升级。

## 备份与恢复

一键部署已经设置好定时任务（`/etc/cron.d/new-api`，日志在 `/var/log/new-api-ops.log`）：

| 时间 | 任务 |
| --- | --- |
| 每天 04:00 | `ops/backup.sh`：导出数据库和 `.env`，本机保留 `BACKUP_KEEP_DAYS` 天（默认 14） |
| 每周日 05:00 | `ops/cleanup-logs.sh`：删除 `LOG_KEEP_DAYS` 天（默认 90）以前的调用日志，余额、订单不受影响 |
| 每天 09:00 | `ops/topup-audit.sh`：检查最近 24 小时的异常充值和额度，有异常推送到 `ALERT_WEBHOOK` |

手动部署的话执行一次 `ops/install-cron.sh` 即可。

**异地备份**（强烈建议）：服务器整台丢失时，本机备份也一起没了。在 `.env` 里填写：

- `BACKUP_PASSPHRASE`：加密口令。备份里有用户数据和解密密钥，只有加密后才会上传。**口令丢了就无法恢复**，请另外保存。
- `BACKUP_S3_*`：对象存储的服务商、地址、密钥和存储桶。腾讯云 COS 填 `TencentCOS` 和 `https://cos.ap-hongkong.myqcloud.com` 这样的地址；Cloudflare R2 填 `Cloudflare`。建议给备份单独建一个只能写这个存储桶的子账号密钥。

填好后运行 `ops/backup.sh`，看到「异地备份完成」即可。

**恢复**（会覆盖当前数据库）：

```bash
cd /opt/new-api/deploy
ops/restore.sh backups/new-api-20261203-040000.tar.gz.enc
```

换新服务器恢复时：先解密备份，把里面的 `env` 作为新服务器的 `.env`（改一下域名等），`docker compose up -d postgres` 后再运行 `ops/restore.sh`，最后 `docker compose up -d`。建议上线前在本机演练一次。

`.env` 里的 `SESSION_SECRET` 和 `CRYPTO_SECRET` 已经包含在备份里，丢失后已加密的数据无法解密。

## 安全加固

`ops/harden.sh` 做四件事：SSH 只允许密钥登录、fail2ban 自动封禁暴力破解的 IP、自动安装系统安全更新、ufw 防火墙只放行 SSH、80、443（检测到 WireGuard 时再放行 51820/udp）。

```bash
# 1. 在自己的电脑上把公钥传到服务器，并用新窗口确认能免密登录
ssh-copy-id root@服务器IP
# 2. 在服务器上运行
/opt/new-api/deploy/ops/harden.sh
```

没有找到 SSH 公钥时脚本不会关闭密码登录，避免把自己锁在外面。运行后先别关闭当前窗口，开新窗口确认能登录。云服务器控制台的安全组也只放行同样的端口。

## 使用自己 fork 构建的镜像

改了代码以后，在仓库根目录构建镜像，再把 `.env` 里的 `NEW_API_IMAGE` 改成新镜像名：

```bash
docker build -t ghcr.io/donkeyboy001/new-api:custom .
```

## 许可证

new-api 使用 AGPL-3.0，并在 `NOTICE` 中附加了条款：

- 界面的页脚或「关于」页必须保留 “Frontend design and development by New API contributors.” 以及指向 https://github.com/QuantumNous/new-api 的链接。new-api 的页脚会自动显示这段署名，不要用自定义代码去掉它。
- 修改代码后对外提供服务，必须向用户提供修改后的完整源码。预设的「关于」页已经放了本仓库的链接。
