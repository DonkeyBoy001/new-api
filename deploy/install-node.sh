#!/usr/bin/env bash
# 在从节点服务器上一键部署（例如美国）。需要先完成：
#   1. 主节点和本机都运行过 wg-setup.sh，本机能 ping 通主节点内网 IP
#   2. 在主节点运行 ./make-node-env.sh us-node > us-node.env，并把文件传到本机
#
# 用法（root）：
#   bash install-node.sh --env-file /root/us-node.env
set -euo pipefail

REPO="https://github.com/DonkeyBoy001/new-api.git"
BRANCH="main"
DIR="/opt/new-api"
ENV_FILE=""

while [ $# -gt 0 ]; do
  case "$1" in
    --env-file) ENV_FILE="$2"; shift 2 ;;
    --dir) DIR="$2"; shift 2 ;;
    --repo) REPO="$2"; shift 2 ;;
    --branch) BRANCH="$2"; shift 2 ;;
    *) echo "未知参数：$1" >&2; exit 1 ;;
  esac
done

[ -n "$ENV_FILE" ] && [ -f "$ENV_FILE" ] || { echo "请用 --env-file 指定主节点生成的配置文件" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || { echo "请用 root 运行。" >&2; exit 1; }

step() { printf '\n==> %s\n' "$1"; }

master_ip="$(grep '^MASTER_PRIVATE_IP=' "$ENV_FILE" | cut -d= -f2)"
step "检查到主节点数据库（$master_ip:5432）的内网连接"
if ! timeout 5 bash -c "exec 3<>/dev/tcp/$master_ip/5432" 2>/dev/null; then
  echo "连不上 $master_ip:5432。请确认两台机器都运行了 wg-setup.sh，并且主节点已按多节点配置启动。" >&2
  exit 1
fi
echo "连接正常"

step "安装依赖"
if command -v apt-get >/dev/null; then
  apt-get update -qq
  apt-get install -y -qq git openssl curl ca-certificates >/dev/null
fi
command -v docker >/dev/null || curl -fsSL https://get.docker.com | sh
docker compose version >/dev/null

if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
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
cd "$DIR/deploy/node"

if [ -f .env ]; then
  echo ".env 已存在，保留不动。"
else
  install -m 600 "$ENV_FILE" .env
fi

step "构建并启动"
docker compose build -q
docker compose pull -q new-api redis
docker compose up -d

step "等待 new-api 就绪"
want="$(docker compose ps -q new-api | wc -l)"
for _ in $(seq 1 60); do
  healthy="$(docker compose ps new-api --format '{{.Health}}' | grep -c '^healthy$' || true)"
  [ "$healthy" -ge "$want" ] && [ "$want" -gt 0 ] && break
  sleep 5
done
if [ "${healthy:-0}" -lt "$want" ] || [ "$want" -eq 0 ]; then
  echo "new-api 5 分钟内没有就绪，请查看日志：docker compose -f $DIR/deploy/node/docker-compose.yml logs new-api" >&2
  exit 1
fi

cat <<MSG

从节点已启动。接下来在 DNSPod 给主站域名添加一条「境外」线路的 A 记录，指向本机公网 IP。
生效后，海外用户会自动访问本节点，国内用户仍访问主节点。
MSG
