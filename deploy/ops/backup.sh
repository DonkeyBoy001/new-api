#!/usr/bin/env bash
# 备份数据库和 .env。每天由 cron 执行（见 ops/install-cron.sh），也可以手动运行。
#
#   本机：deploy/backups/new-api-<时间>.tar.gz（或加密后的 .tar.gz.enc），保留 BACKUP_KEEP_DAYS 天
#   异地：设置了 BACKUP_PASSPHRASE 和 BACKUP_S3_* 时，加密后上传到对象存储，保留 BACKUP_REMOTE_KEEP_DAYS 天
#
# .env 里有 CRYPTO_SECRET（数据库里加密字段的密钥），没有它备份无法完整恢复，所以一起打包。
# 未加密的备份只留在本机，不会上传。
set -euo pipefail

cd "$(dirname "$0")/.."
set -a
# shellcheck disable=SC1091
. ./.env
set +a

KEEP_DAYS="${BACKUP_KEEP_DAYS:-14}"
REMOTE_KEEP_DAYS="${BACKUP_REMOTE_KEEP_DAYS:-30}"
BACKUP_DIR="$PWD/backups"
stamp="$(date +%Y%m%d-%H%M%S)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

echo "[$(date '+%F %T')] 导出数据库..."
docker compose exec -T postgres pg_dump -U newapi -d new-api -Fc > "$work/new-api.dump"
# 确认导出文件完整可读
docker compose exec -T postgres pg_restore --list < "$work/new-api.dump" > /dev/null
cp .env "$work/env"

name="new-api-$stamp.tar.gz"
tar -czf "$work/$name" -C "$work" new-api.dump env

if [ -n "${BACKUP_PASSPHRASE:-}" ]; then
  openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -pass env:BACKUP_PASSPHRASE \
    -in "$work/$name" -out "$BACKUP_DIR/$name.enc"
  out="$BACKUP_DIR/$name.enc"
else
  mv "$work/$name" "$BACKUP_DIR/$name"
  out="$BACKUP_DIR/$name"
fi
chmod 600 "$out"
echo "已保存：$out（$(du -h "$out" | cut -f1)）"

find "$BACKUP_DIR" -maxdepth 1 -name 'new-api-*.tar.gz*' -mtime +"$KEEP_DAYS" -print -delete

if [ -n "${BACKUP_S3_BUCKET:-}" ]; then
  if [ -z "${BACKUP_PASSPHRASE:-}" ]; then
    echo "设置了 BACKUP_S3_BUCKET 但没有 BACKUP_PASSPHRASE，未加密的备份不会上传。" >&2
    exit 1
  fi
  rclone() {
    docker run --rm -v "$BACKUP_DIR:/backups:ro" \
      -e RCLONE_CONFIG_REMOTE_TYPE=s3 \
      -e RCLONE_CONFIG_REMOTE_PROVIDER="${BACKUP_S3_PROVIDER:-Other}" \
      -e RCLONE_CONFIG_REMOTE_ENDPOINT="${BACKUP_S3_ENDPOINT:-}" \
      -e RCLONE_CONFIG_REMOTE_ACCESS_KEY_ID="${BACKUP_S3_ACCESS_KEY:-}" \
      -e RCLONE_CONFIG_REMOTE_SECRET_ACCESS_KEY="${BACKUP_S3_SECRET_KEY:-}" \
      -e RCLONE_S3_NO_CHECK_BUCKET=true \
      "${RCLONE_IMAGE:-rclone/rclone:1.71}" "$@"
  }
  echo "上传到 $BACKUP_S3_BUCKET ..."
  rclone copy "/backups/$(basename "$out")" "remote:$BACKUP_S3_BUCKET/" --retries 5
  rclone delete "remote:$BACKUP_S3_BUCKET/" --min-age "${REMOTE_KEEP_DAYS}d" --include 'new-api-*.tar.gz.enc'
  echo "异地备份完成"
fi
