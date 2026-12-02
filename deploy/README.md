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
5. 用 1 元实测充值，确认额度自动到账；然后在「兑换码」里预先生成一批备用。

## 预设内容

`apply-presets.sh` 把 `presets/` 和 `.env` 里的内容写入后台配置，之后都可以在后台继续修改。

| 内容 | 来源 |
| --- | --- |
| 站点名称、服务器地址 | `.env` 的 `SITE_NAME`、`DOMAIN` |
| 首页、关于页、公告 | `presets/home.md`、`about.md`、`notice.md` |
| 用户协议、隐私政策（模板，上线前请修改） | `presets/user-agreement.md`、`privacy-policy.md` |
| 控制台「聊天」菜单：网页聊天（自动填入用户的 Key）、Cherry Studio、CC Switch | `presets/chats.json` |
| 人民币显示、充值价格、最低充值、只保留支付宝和微信 | `.env` 的 `TOPUP_PRICE`、`MIN_TOPUP`，`presets/pay-methods.json` |
| 新用户赠送、邀请奖励、每日签到 | `.env` 的 `*_QUOTA_USD`、`CHECKIN_*` |
| 注册邮箱验证（只有填了 SMTP 才开启） | `.env` 的 `SMTP_*` |
| 分组倍率：default 1、vip 0.9、svip 0.8；用户只能自选 default | 脚本内置 |
| 失败重试 2 次，渠道自动禁用和恢复 | 脚本内置 |
| 顶部导航隐藏「文档」 | 脚本内置 |

模型价格使用 new-api 内置的官方价格，没有改动。

**重新应用预设**：默认只写入后台还没有的配置，不会覆盖你在后台改过的内容。想用预设整体覆盖，执行 `./apply-presets.sh --force`。

## 升级

```bash
cd /opt/new-api/deploy
docker compose pull
docker compose up -d
```

升级前请先备份数据库，并阅读 [上游发布说明](https://github.com/QuantumNous/new-api/releases)。建议在 `.env` 里把 `NEW_API_IMAGE` 和 `LOBECHAT_IMAGE` 固定到具体版本，确认没问题后再改版本号升级。

## 备份

```bash
# 导出数据库（可放进 crontab 每天执行）
docker exec postgres pg_dump -U newapi new-api | gzip > backup-$(date +%F).sql.gz
```

`.env` 里的 `SESSION_SECRET` 和 `CRYPTO_SECRET` 也要一起备份，丢失后已加密的数据无法解密。

## 使用自己 fork 构建的镜像

改了代码以后，在仓库根目录构建镜像，再把 `.env` 里的 `NEW_API_IMAGE` 改成新镜像名：

```bash
docker build -t ghcr.io/donkeyboy001/new-api:custom .
```

## 许可证

new-api 使用 AGPL-3.0，并在 `NOTICE` 中附加了条款：

- 界面的页脚或「关于」页必须保留 “Frontend design and development by New API contributors.” 以及指向 https://github.com/QuantumNous/new-api 的链接。new-api 的页脚会自动显示这段署名，不要用自定义代码去掉它。
- 修改代码后对外提供服务，必须向用户提供修改后的完整源码。预设的「关于」页已经放了本仓库的链接。
