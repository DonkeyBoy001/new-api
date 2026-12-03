#!/usr/bin/env bash
# 删除 LOG_KEEP_DAYS 天以前的调用日志（logs 表），防止数据库越来越大、越来越慢。
# 用户余额、充值订单、令牌在其他表里，不受影响。分批删除，不会长时间锁表。
set -euo pipefail

cd "$(dirname "$0")/.."
set -a
# shellcheck disable=SC1091
. ./.env
set +a

days="${LOG_KEEP_DAYS:-90}"
if [ "$days" = "0" ]; then
  echo "LOG_KEEP_DAYS=0，不清理"
  exit 0
fi
cutoff="$(( $(date +%s) - days * 86400 ))"
total=0
while :; do
  n="$(docker compose exec -T postgres psql -qtA -v ON_ERROR_STOP=1 -U newapi -d new-api -c \
    "WITH d AS (DELETE FROM logs WHERE id IN (SELECT id FROM logs WHERE created_at < $cutoff ORDER BY id LIMIT 5000) RETURNING 1) SELECT count(*) FROM d;")"
  total=$(( total + n ))
  [ "$n" -lt 5000 ] && break
  sleep 1
done
echo "[$(date '+%F %T')] 删除了 $total 条 $days 天前的调用日志"
if [ "$total" -gt 0 ]; then
  docker compose exec -T postgres psql -q -U newapi -d new-api -c 'VACUUM (ANALYZE) logs;'
fi
