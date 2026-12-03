#!/usr/bin/env bash
# 一键部署：在一台全新的 Ubuntu / Debian 服务器上安装 Docker，拉取代码，生成密钥，
# 启动 Caddy + new-api + LobeChat + PostgreSQL + Redis，并写入中文站点预设。
#
# 用法（以 root 运行）：
#   curl -fsSL https://raw.githubusercontent.com/DonkeyBoy001/new-api/main/deploy/install.sh | bash -s -- \
#     --domain api.example.com --chat-domain chat.example.com --email admin@example.com --site-name "我的 AI 站"
#
# 运行前请先把两个域名的 A 记录指向这台服务器，并放行 80 和 443 端口。
set -euo pipefail

REPO="https://github.com/DonkeyBoy001/new-api.git"
BRANCH="main"
DIR="/opt/new-api"
DOMAIN=""
CHAT_DOMAIN=""
EMAIL=""
SITE_NAME=""

usage() {
  sed -n '2,9p' "$0" 2>/dev/null || true
  echo "参数：--domain 主站域名  --chat-domain 聊天域名  --email 证书邮箱  [--site-name 站点名称] [--dir 安装目录] [--repo 仓库] [--branch 分支]"
  exit 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    --domain) DOMAIN="$2"; shift 2 ;;
    --chat-domain) CHAT_DOMAIN="$2"; shift 2 ;;
    --email) EMAIL="$2"; shift 2 ;;
    --site-name) SITE_NAME="$2"; shift 2 ;;
    --dir) DIR="$2"; shift 2 ;;
    --repo) REPO="$2"; shift 2 ;;
    --branch) BRANCH="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "未知参数：$1" >&2; usage ;;
  esac
done

[ -n "$DOMAIN" ] && [ -n "$CHAT_DOMAIN" ] && [ -n "$EMAIL" ] || usage

if [ "$(id -u)" -ne 0 ]; then
  echo "请用 root 运行（或在命令前加 sudo）。" >&2
  exit 1
fi

step() { printf '\n==> %s\n' "$1"; }

step "检查域名解析"
for d in "$DOMAIN" "$CHAT_DOMAIN"; do
  ips="$( (getent ahostsv4 "$d" || true) | awk '{print $1}' | sort -u | tr '\n' ' ')"
  echo "$d -> ${ips:-未解析}"
  if [ -z "$ips" ]; then
    echo "警告：$d 还没有解析到任何 IP，HTTPS 证书会申请失败。请先配置 DNS。" >&2
  fi
done

step "安装依赖"
if command -v apt-get >/dev/null; then
  apt-get update -qq
  apt-get install -y -qq git openssl curl ca-certificates >/dev/null
fi
if ! command -v docker >/dev/null; then
  echo "安装 Docker..."
  curl -fsSL https://get.docker.com | sh
fi
docker compose version >/dev/null

if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
  step "防火墙放行 80 / 443"
  ufw allow 80/tcp >/dev/null
  ufw allow 443 >/dev/null
fi

step "获取代码到 $DIR"
if [ -d "$DIR/.git" ]; then
  git -C "$DIR" fetch --depth 1 origin "$BRANCH"
  git -C "$DIR" checkout -q -B "$BRANCH" "origin/$BRANCH"
else
  git clone --depth 1 --branch "$BRANCH" "$REPO" "$DIR"
fi
cd "$DIR/deploy"

step "生成 .env"
if [ -f .env ]; then
  echo ".env 已存在，保留原有密钥和配置。"
else
  ./init-env.sh "$DOMAIN" "$CHAT_DOMAIN" "$EMAIL"
  if [ -n "$SITE_NAME" ]; then
    escaped="$(printf '%s' "$SITE_NAME" | sed -e 's/[&|\\"]/\\&/g')"
    sed -i "s|^SITE_NAME=.*|SITE_NAME=\"$escaped\"|" .env
  fi
fi

step "拉取镜像并启动"
docker compose pull -q
docker compose up -d

step "等待 new-api 就绪"
for _ in $(seq 1 60); do
  status="$(docker inspect -f '{{.State.Health.Status}}' new-api 2>/dev/null || true)"
  [ "$status" = "healthy" ] && break
  sleep 5
done
if [ "${status:-}" != "healthy" ]; then
  echo "new-api 5 分钟内没有就绪，请查看日志：docker compose -f $DIR/deploy/docker-compose.yml logs new-api" >&2
  exit 1
fi

step "写入中文站点预设"
./apply-presets.sh

step "设置每日备份和日志清理"
./ops/install-cron.sh

cat <<EOF

部署完成！接下来：
  1. 打开 https://$DOMAIN ，按向导创建管理员账号（请用强密码，并在「安全与访问」里开启两步验证）
  2. 系统设置 → 计费：阅读并确认合规条款（不确认的话，充值、兑换码、邀请奖励都不可用）
  3. 渠道：添加 GPT / Gemini / Claude 的上游 Key，渠道分组勾选 default、vip、svip，然后点「测试」
  4. 系统设置 → 计费：填写易支付的接口地址、商户 ID 和密钥（也可以先在 .env 填好再运行 ./apply-presets.sh）
  5. 用 1 元实测充值，确认额度自动到账
  6. 安全加固：先在自己电脑上 ssh-copy-id root@服务器IP，确认密钥能登录后运行 $DIR/deploy/ops/harden.sh
  7. 异地备份：在 .env 填写 BACKUP_PASSPHRASE 和 BACKUP_S3_*，然后运行 $DIR/deploy/ops/backup.sh 测试一次

配置文件：$DIR/deploy/.env （含密钥，请备份，不要泄露）
EOF
