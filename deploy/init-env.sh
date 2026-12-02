#!/usr/bin/env sh
# 生成 deploy/.env，并填入随机密码和密钥。
# 用法：./init-env.sh <主站域名> <聊天域名> <证书邮箱>
# 例如：./init-env.sh api.example.com chat.example.com admin@example.com
set -eu

cd "$(dirname "$0")"

if [ -f .env ]; then
  echo ".env 已存在，为避免覆盖密钥已退出。" >&2
  exit 1
fi

if [ $# -lt 3 ]; then
  echo "用法: $0 <主站域名> <聊天域名> <证书邮箱>" >&2
  exit 1
fi

sed -e "s|__DOMAIN__|$1|" \
    -e "s|__CHAT_DOMAIN__|$2|" \
    -e "s|__ACME_EMAIL__|$3|" \
    -e "s|__RANDOM24__|$(openssl rand -hex 24)|" \
    -e "s|__RANDOM24B__|$(openssl rand -hex 24)|" \
    -e "s|__RANDOM32__|$(openssl rand -hex 32)|" \
    -e "s|__RANDOM32B__|$(openssl rand -hex 32)|" \
    env.template > .env
chmod 600 .env
echo "已生成 $(pwd)/.env：请按需修改站点名称、价格、客服联系方式，并妥善备份。"
