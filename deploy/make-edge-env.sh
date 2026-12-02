#!/usr/bin/env bash
# 在香港主节点上运行：生成大陆入口节点的 .env。
# 用法：./make-edge-env.sh <香港主节点公网 IP> > cn-edge.env
# 入口节点只拿到域名和 DNS 验证用的腾讯云密钥，不包含数据库密码和会话密钥。
set -euo pipefail

cd "$(dirname "$0")"
origin_ip="${1:?用法: $0 <香港主节点公网 IP>}"

set -a
# shellcheck disable=SC1091
. ./.env
set +a

: "${TENCENTCLOUD_SECRET_ID:?主节点 .env 里缺少 TENCENTCLOUD_SECRET_ID，请先完成多节点配置}"

cat <<ENV
# 大陆入口节点配置：由主节点 make-edge-env.sh 生成于 $(date '+%F %T')
DOMAIN=${DOMAIN}
# 聊天域名也要经入口节点加速时保留这一行（该域名同样需要备案）；否则删掉
CHAT_DOMAIN=${CHAT_DOMAIN:-}
ACME_EMAIL=${ACME_EMAIL}
ORIGIN_ADDR=${origin_ip}:443
TENCENTCLOUD_SECRET_ID=${TENCENTCLOUD_SECRET_ID}
TENCENTCLOUD_SECRET_KEY=${TENCENTCLOUD_SECRET_KEY:-}
ENV
