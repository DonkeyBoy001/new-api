#!/usr/bin/env bash
# 充值与额度异常巡检。每天由 cron 执行（见 ops/install-cron.sh），也可以手动运行：
#
#   ./ops/topup-audit.sh            检查最近 24 小时
#   ./ops/topup-audit.sh 72         检查最近 72 小时
#
# 只读数据库，不会修改任何数据。发现异常时打印明细；.env 里配置了 ALERT_WEBHOOK 时，
# 同时把摘要发到企业微信 / 飞书 / 钉钉群。
#
# 检查项（阈值可在 .env 里调整）：
#   1. 单个用户短时间内充值次数过多（AUDIT_MAX_ORDERS，默认 5 笔）或金额过大（AUDIT_BIG_MONEY，默认 ¥2000）
#   2. 额度来源对不上：用户累计额度（余额 + 已用）比 充值 + 兑换码 + 签到 + 邀请奖励 多出 AUDIT_FREE_USD 美元以上
#      （管理员在后台手动加过额度的用户也会出现在这里，核对后忽略即可）
#   3. 余额为负的用户（并发请求导致超额消费）
#   4. 邀请人数异常多的账号（AUDIT_MAX_INVITES，默认 20），可能在刷邀请奖励
#   5. 最近使用的兑换码数量和额度
set -euo pipefail

cd "$(dirname "$0")/.."
set -a
# shellcheck disable=SC1091
. ./.env
set +a

HOURS="${1:-24}"
case "$HOURS" in
  ''|*[!0-9]*) echo "用法：$0 [小时数]" >&2; exit 1 ;;
esac
MAX_ORDERS="${AUDIT_MAX_ORDERS:-5}"
BIG_MONEY="${AUDIT_BIG_MONEY:-2000}"
FREE_USD="${AUDIT_FREE_USD:-5}"
MAX_INVITES="${AUDIT_MAX_INVITES:-20}"
# new-api 内部 1 美元 = 500000 额度单位
UNIT=500000

psql_query() {
  docker compose exec -T postgres psql -q -U newapi -d new-api -v ON_ERROR_STOP=1 \
    -P footer=off -P border=1 "$@"
}

since="extract(epoch from now())::bigint - $HOURS * 3600"
report=""
problems=0

section() {
  local title="$1" sql="$2" out
  out="$(psql_query -c "$sql")"
  # 表头两行，没有数据行就算正常
  if [ "$(printf '%s\n' "$out" | sed -n '3,$p' | grep -c .)" -eq 0 ]; then
    echo "✓ $title：正常"
    return
  fi
  problems=$((problems + 1))
  echo "⚠ $title："
  printf '%s\n\n' "$out"
  report="${report}\n⚠ ${title}"
}

echo "===== 充值巡检 $(date '+%F %T')，最近 ${HOURS} 小时 ====="

psql_query -c "
SELECT count(*) AS 成功充值笔数,
       coalesce(round(sum(money)::numeric, 2), 0) AS 实收金额,
       count(DISTINCT user_id) AS 充值人数
FROM top_ups
WHERE status = 'success' AND complete_time >= $since;"

section "充值频繁或金额过大的用户" "
SELECT t.user_id AS 用户编号, u.username AS 用户名, count(*) AS 笔数,
       round(sum(t.money)::numeric, 2) AS 金额
FROM top_ups t LEFT JOIN users u ON u.id = t.user_id
WHERE t.status = 'success' AND t.complete_time >= $since
GROUP BY t.user_id, u.username
HAVING count(*) >= $MAX_ORDERS OR sum(t.money) >= $BIG_MONEY
ORDER BY 金额 DESC;"

section "额度来源对不上的用户" "
WITH paid AS (
  SELECT user_id, sum(amount)::numeric * $UNIT AS quota FROM top_ups
  WHERE status = 'success' GROUP BY user_id
), redeemed AS (
  SELECT used_user_id AS user_id, sum(quota)::numeric AS quota FROM redemptions
  WHERE used_user_id > 0 AND deleted_at IS NULL GROUP BY used_user_id
), checked AS (
  SELECT user_id, sum(quota_awarded)::numeric AS quota FROM checkins GROUP BY user_id
)
SELECT u.id AS 用户编号, u.username AS 用户名, u.\"group\" AS 分组,
       round((u.quota + u.used_quota)::numeric / $UNIT, 2) AS 累计额度_美元,
       round((coalesce(p.quota, 0) + coalesce(r.quota, 0) + coalesce(c.quota, 0) + u.aff_history)::numeric / $UNIT, 2) AS 可解释额度_美元
FROM users u
LEFT JOIN paid p ON p.user_id = u.id
LEFT JOIN redeemed r ON r.user_id = u.id
LEFT JOIN checked c ON c.user_id = u.id
WHERE u.role < 10 AND u.deleted_at IS NULL
  AND (u.quota + u.used_quota) - (coalesce(p.quota, 0) + coalesce(r.quota, 0) + coalesce(c.quota, 0) + u.aff_history) > $FREE_USD * $UNIT
ORDER BY 累计额度_美元 DESC
LIMIT 50;"

section "余额为负的用户" "
SELECT id AS 用户编号, username AS 用户名, round(quota::numeric / $UNIT, 4) AS 余额_美元
FROM users WHERE quota < 0 AND deleted_at IS NULL ORDER BY quota LIMIT 50;"

section "邀请人数异常多的账号" "
SELECT id AS 用户编号, username AS 用户名, aff_count AS 邀请人数,
       round(aff_history::numeric / $UNIT, 2) AS 邀请奖励_美元
FROM users WHERE aff_count >= $MAX_INVITES AND deleted_at IS NULL
ORDER BY aff_count DESC LIMIT 50;"

echo "最近 ${HOURS} 小时使用的兑换码："
psql_query -c "
SELECT count(*) AS 个数, round(coalesce(sum(quota), 0)::numeric / $UNIT, 2) AS 额度_美元
FROM redemptions WHERE redeemed_time >= $since AND deleted_at IS NULL;"

if [ "$problems" -eq 0 ]; then
  echo "未发现异常。"
  exit 0
fi

echo "发现 ${problems} 类异常，请登录后台核对（用户管理里可以禁用账号、调整额度）。"
if [ -n "${ALERT_WEBHOOK:-}" ]; then
  text="[${SITE_NAME:-new-api}] 充值巡检发现 ${problems} 类异常：$(printf '%b' "$report" | tr '\n' ' ')。在服务器上运行 deploy/ops/topup-audit.sh 查看明细。"
  case "$ALERT_WEBHOOK" in
    *qyapi.weixin.qq.com*|*oapi.dingtalk.com*) payload_key=wecom ;;
    *feishu.cn*|*larksuite.com*) payload_key=feishu ;;
    *) payload_key=plain ;;
  esac
  payload="$(TEXT="$text" KIND="$payload_key" python3 -c '
import json, os
t, k = os.environ["TEXT"], os.environ["KIND"]
if k == "wecom":
    print(json.dumps({"msgtype": "text", "text": {"content": t}}, ensure_ascii=False))
elif k == "feishu":
    print(json.dumps({"msg_type": "text", "content": {"text": t}}, ensure_ascii=False))
else:
    print(json.dumps({"text": t}, ensure_ascii=False))
')"
  curl -fsS -m 10 -H 'Content-Type: application/json' -d "$payload" "$ALERT_WEBHOOK" > /dev/null \
    || echo "告警发送失败" >&2
fi
