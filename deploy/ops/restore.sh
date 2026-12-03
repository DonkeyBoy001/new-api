#!/usr/bin/env bash
# 从备份恢复数据库（会覆盖当前数据库！）。
# 用法：ops/restore.sh backups/new-api-20261203-040000.tar.gz[.enc]
#   加密的备份需要 .env 里的 BACKUP_PASSPHRASE，或运行前 export BACKUP_PASSPHRASE=...
#   换新服务器恢复时：先用备份包里的 env 作为 .env 启动一次 postgres，再运行本脚本。
set -euo pipefail

file="${1:?用法: $0 <备份文件>}"
file="$(realpath "$file")"
cd "$(dirname "$0")/.."
set -a
# shellcheck disable=SC1091
. ./.env
set +a

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

case "$file" in
  *.enc)
    : "${BACKUP_PASSPHRASE:?需要 BACKUP_PASSPHRASE 才能解密}"
    openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -pass env:BACKUP_PASSPHRASE -in "$file" -out "$work/b.tar.gz"
    ;;
  *) cp "$file" "$work/b.tar.gz" ;;
esac
tar -xzf "$work/b.tar.gz" -C "$work"
[ -f "$work/new-api.dump" ] || { echo "备份文件里没有 new-api.dump" >&2; exit 1; }

if [ -f "$work/env" ]; then
  for k in SESSION_SECRET CRYPTO_SECRET; do
    old="$(grep "^$k=" "$work/env" | cut -d= -f2-)"
    if [ "$old" != "${!k:-}" ]; then
      echo "警告：备份里的 $k 和当前 .env 不同。恢复后请把 .env 的 $k 改成备份里的值（见下方文件），否则已加密的数据无法解密。" >&2
      cp "$work/env" "$PWD/env.from-backup"
      chmod 600 "$PWD/env.from-backup"
      echo "备份里的配置已保存到 $PWD/env.from-backup" >&2
    fi
  done
fi

echo "即将用 $(basename "$file") 覆盖当前数据库，现有数据会全部丢失。"
if [ "${RESTORE_YES:-}" != "1" ]; then
  read -r -p "确认请输入 yes：" answer
  [ "$answer" = "yes" ] || { echo "已取消"; exit 1; }
fi

docker compose stop new-api
docker compose exec -T postgres psql -q -v ON_ERROR_STOP=1 -U newapi -d postgres \
  -c 'DROP DATABASE IF EXISTS "new-api" WITH (FORCE);' -c 'CREATE DATABASE "new-api" OWNER newapi;'
docker compose exec -T postgres pg_restore -U newapi -d new-api --no-owner --exit-on-error < "$work/new-api.dump"
docker compose start new-api
echo "恢复完成。"
