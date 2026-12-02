#!/usr/bin/env bash
# 在主节点上运行：生成从节点需要的 .env 内容（含共用的数据库密码和会话密钥）。
# 用法：./make-node-env.sh <节点名称> > us-node.env
# 然后把 us-node.env 安全地传到从节点（例如 scp），不要通过聊天工具发送。
set -euo pipefail

cd "$(dirname "$0")"
name="${1:?用法: $0 <节点名称，例如 us-node>}"

set -a
# shellcheck disable=SC1091
. ./.env
set +a

: "${PRIVATE_IP:?主节点 .env 里缺少 PRIVATE_IP，请先完成多节点配置}"

cat <<ENV
# 从节点配置：由主节点 make-node-env.sh 生成于 $(date '+%F %T')
NODE_NAME=${name}
DOMAIN=${DOMAIN}
ACME_EMAIL=${ACME_EMAIL}
MASTER_PRIVATE_IP=${PRIVATE_IP}

# 与主节点共用（不要修改）
POSTGRES_PASSWORD=${POSTGRES_PASSWORD}
SESSION_SECRET=${SESSION_SECRET}
CRYPTO_SECRET=${CRYPTO_SECRET}
TENCENTCLOUD_SECRET_ID=${TENCENTCLOUD_SECRET_ID:-}
TENCENTCLOUD_SECRET_KEY=${TENCENTCLOUD_SECRET_KEY:-}
NEW_API_IMAGE=${NEW_API_IMAGE:-calciumion/new-api:latest}

# 本节点自己的
REDIS_PASSWORD=$(openssl rand -hex 24)
TZ=${TZ:-Asia/Shanghai}
STREAMING_TIMEOUT=${STREAMING_TIMEOUT:-300}
ENV
