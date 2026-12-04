#!/usr/bin/env bash
# 在大陆服务器上一键部署入口节点（只跑 Caddy，请求全部转发到香港主节点）。
# 前提：域名已完成 ICP 备案并接入这台服务器所在的云厂商，否则 80/443 会被云厂商拦截。
#
# 用法（root）：
#   bash install-edge.sh --env-file /root/cn-edge.env [--registry-mirror https://mirror.ccs.tencentyun.com]
#
#   --registry-mirror  Docker Hub 镜像加速地址。大陆访问 Docker Hub 很不稳定，
#                      腾讯云服务器用 https://mirror.ccs.tencentyun.com，阿里云用控制台里的专属加速地址。
set -euo pipefail

REPO="https://github.com/DonkeyBoy001/new-api.git"
BRANCH="main"
DIR="/opt/new-api"
ENV_FILE=""
MIRROR=""

while [ $# -gt 0 ]; do
  case "$1" in
    --env-file) ENV_FILE="$2"; shift 2 ;;
    --registry-mirror) MIRROR="$2"; shift 2 ;;
    --dir) DIR="$2"; shift 2 ;;
    --repo) REPO="$2"; shift 2 ;;
    --branch) BRANCH="$2"; shift 2 ;;
    *) echo "未知参数：$1" >&2; exit 1 ;;
  esac
done

[ -n "$ENV_FILE" ] && [ -f "$ENV_FILE" ] || { echo "请用 --env-file 指定主节点生成的配置文件" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || { echo "请用 root 运行。" >&2; exit 1; }

step() { printf '\n==> %s\n' "$1"; }
val() { grep "^$1=" "$ENV_FILE" | tail -1 | cut -d= -f2-; }

domain="$(val DOMAIN)"
origin="$(val ORIGIN_ADDR)"

step "安装依赖"
if command -v apt-get >/dev/null; then
  apt-get update -qq
  apt-get install -y -qq git curl ca-certificates >/dev/null
fi

step "检查到香港主节点的回源（$origin）"
if curl -fsS -o /dev/null -m 10 --resolve "$domain:${origin##*:}:${origin%:*}" "https://$domain:${origin##*:}/api/status"; then
  echo "回源正常"
else
  echo "无法通过 HTTPS 访问香港主节点 $origin（域名 $domain）。请确认主节点已启动、证书已签发，且香港防火墙放行了本机。" >&2
  exit 1
fi

if ! command -v docker >/dev/null; then
  echo "安装 Docker（使用阿里云软件源）..."
  curl -fsSL https://get.docker.com | sh -s -- --mirror Aliyun
fi
if [ -n "$MIRROR" ]; then
  mkdir -p /etc/docker
  if [ -f /etc/docker/daemon.json ] && [ -s /etc/docker/daemon.json ]; then
    echo "/etc/docker/daemon.json 已存在，请手动加入 \"registry-mirrors\": [\"$MIRROR\"]" >&2
  else
    printf '{\n  "registry-mirrors": ["%s"]\n}\n' "$MIRROR" > /etc/docker/daemon.json
    systemctl restart docker
  fi
fi
docker compose version >/dev/null

if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
  ufw allow 80/tcp >/dev/null
  ufw allow 443 >/dev/null
fi

step "获取部署文件到 $DIR"
if [ -d "$DIR/.git" ]; then
  git -C "$DIR" fetch --depth 1 origin "$BRANCH"
  git -C "$DIR" checkout -q -B "$BRANCH" "origin/$BRANCH"
elif [ -d "$DIR/deploy/edge" ]; then
  echo "使用已有的 $DIR/deploy/edge（从主节点 scp 过来的）"
else
  git clone --depth 1 --branch "$BRANCH" "$REPO" "$DIR" || {
    echo "从 GitHub 拉取失败。请在主节点的 deploy 目录执行：scp -r edge caddy install-edge.sh root@<本机IP>:$DIR/deploy/ 后重新运行本脚本。" >&2
    exit 1
  }
fi
cd "$DIR/deploy/edge"

if [ -f .env ]; then
  echo ".env 已存在，保留不动。"
else
  install -m 600 "$ENV_FILE" .env
fi

step "构建并启动（首次构建 Caddy 需要几分钟）"
docker compose build -q
docker compose up -d

step "等待证书签发和回源"
for _ in $(seq 1 36); do
  if curl -fsS -o /dev/null -m 10 --resolve "$domain:443:127.0.0.1" "https://$domain/api/status"; then
    ok=1
    break
  fi
  sleep 5
done
if [ -z "${ok:-}" ]; then
  echo "3 分钟内没有就绪，请查看日志：docker compose -f $DIR/deploy/edge/docker-compose.yml logs caddy" >&2
  exit 1
fi

cat <<MSG

入口节点已启动。接下来：
  1. 香港主节点的 .env 里加上 EDGE_IPS=<本机公网 IP>，然后在香港执行 docker compose up -d，让主节点识别用户真实 IP
  2. 在 DNSPod 把主站域名「境内」线路的 A 记录改为本机公网 IP
MSG
