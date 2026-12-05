#!/usr/bin/env bash
# 把 presets/ 里的中文站点预设写入数据库，并重启 new-api 使其生效。
#
# 用法：
#   ./apply-presets.sh           只写入数据库里还没有的配置（不会覆盖你在后台改过的内容）
#   ./apply-presets.sh --force   用预设覆盖这些配置（会冲掉后台的修改）
#
# 需要 new-api 和 postgres 已经启动过一次（数据表已创建）。
set -euo pipefail

cd "$(dirname "$0")"

MODE="keep"
if [ "${1:-}" = "--force" ]; then
  MODE="force"
fi

if [ ! -f .env ]; then
  echo "找不到 .env，请先运行 ./init-env.sh" >&2
  exit 1
fi
set -a
# shellcheck disable=SC1091
. ./.env
set +a

: "${DOMAIN:?.env 里缺少 DOMAIN}"
: "${CHAT_DOMAIN:?.env 里缺少 CHAT_DOMAIN}"
SITE_NAME="${SITE_NAME:-AI 转运站}"
SUPPORT_CONTACT="${SUPPORT_CONTACT:-请在 .env 里填写 SUPPORT_CONTACT}"
SOURCE_REPO="${SOURCE_REPO:-https://github.com/DonkeyBoy001/new-api}"
TOPUP_PRICE="${TOPUP_PRICE:-7.3}"
MIN_TOPUP="${MIN_TOPUP:-2}"
TOPUP_AMOUNTS="${TOPUP_AMOUNTS:-[2,5,10,20,50,100,200,500]}"
TOPUP_DISCOUNTS="${TOPUP_DISCOUNTS:-}"
[ -n "$TOPUP_DISCOUNTS" ] || TOPUP_DISCOUNTS='{"100":0.98,"200":0.97,"500":0.95}'
GROUP_RATIO_DEFAULT="${GROUP_RATIO_DEFAULT:-1.2}"
GROUP_RATIO_VIP="${GROUP_RATIO_VIP:-1.1}"
GROUP_RATIO_SVIP="${GROUP_RATIO_SVIP:-1.05}"
RATE_LIMIT_GROUPS="${RATE_LIMIT_GROUPS:-}"
[ -n "$RATE_LIMIT_GROUPS" ] || RATE_LIMIT_GROUPS='{"default":[120,60],"vip":[300,150],"svip":[600,300]}'
NEW_USER_QUOTA_USD="${NEW_USER_QUOTA_USD:-0.2}"
INVITER_QUOTA_USD="${INVITER_QUOTA_USD:-0.3}"
INVITEE_QUOTA_USD="${INVITEE_QUOTA_USD:-0.2}"
CHECKIN_MIN_USD="${CHECKIN_MIN_USD:-0.01}"
CHECKIN_MAX_USD="${CHECKIN_MAX_USD:-0.05}"

SITE_URL="https://${DOMAIN}"
CHAT_URL="https://${CHAT_DOMAIN}"

# new-api 内部 1 美元 = 500000 额度单位（QuotaPerUnit 默认值）
quota() { awk -v usd="$1" 'BEGIN { printf "%d", usd * 500000 }'; }

sed_escape() { printf '%s' "$1" | sed -e 's/[&|\\]/\\&/g'; }

render() {
  sed -e "s|{{SITE_NAME}}|$(sed_escape "$SITE_NAME")|g" \
      -e "s|{{SITE_URL}}|$(sed_escape "$SITE_URL")|g" \
      -e "s|{{CHAT_URL}}|$(sed_escape "$CHAT_URL")|g" \
      -e "s|{{SUPPORT_CONTACT}}|$(sed_escape "$SUPPORT_CONTACT")|g" \
      -e "s|{{SOURCE_REPO}}|$(sed_escape "$SOURCE_REPO")|g" \
      "presets/$1"
}

SQL_FILE="$(mktemp)"
trap 'rm -f "$SQL_FILE"' EXIT

if [ "$MODE" = "force" ]; then
  CONFLICT="ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value"
else
  CONFLICT="ON CONFLICT (key) DO NOTHING"
fi

# 用 PostgreSQL 的 $preset$ 引号包住值，内容里的单引号、换行都不用转义
check_quote() {
  if [[ "$2" == *'$preset$'* ]]; then
    echo "配置 $1 的内容里含有 \$preset\$，无法写入" >&2
    exit 1
  fi
}

put() {
  local key="$1" value="$2"
  check_quote "$key" "$value"
  printf 'INSERT INTO options (key, value) VALUES ($preset$%s$preset$, $preset$%s$preset$) %s;\n' \
    "$key" "$value" "$CONFLICT" >> "$SQL_FILE"
}

# 合并 JSON 对象类配置（按模型名的价格表）：只增改预设里的条目，后台另外加的条目保留。
# 默认模式下后台已有的同名条目优先；--force 时预设优先。
put_merge() {
  local key="$1" value_sql="$2" merged
  if [ "$MODE" = "force" ]; then
    merged="options.value::jsonb || EXCLUDED.value::jsonb"
  else
    merged="EXCLUDED.value::jsonb || options.value::jsonb"
  fi
  printf 'INSERT INTO options (key, value) VALUES ($preset$%s$preset$, (%s)::text) ON CONFLICT (key) DO UPDATE SET value = (%s)::text;\n' \
    "$key" "$value_sql" "$merged" >> "$SQL_FILE"
}

# 品牌与页面
put SystemName "$SITE_NAME"
put ServerAddress "$SITE_URL"
put HomePageContent "$(render home.md)"
put About "$(render about.md)"
put Notice "$(render notice.md)"
# 顶部导航隐藏「文档」（默认指向 new-api 的管理员文档，对用户没用），常见问题放在「关于」页
put HeaderNavModules '{"home":true,"console":true,"pricing":{"enabled":true,"requireAuth":false},"rankings":{"enabled":true,"requireAuth":false},"docs":false,"about":true}'
put legal.user_agreement "$(render user-agreement.md)"
put legal.privacy_policy "$(render privacy-policy.md)"

# 聊天入口：控制台「聊天」菜单，一键带着用户自己的 Key 打开网页聊天
put Chats "$(render chats.json)"

# 注册与赠送
put RegisterEnabled true
put PasswordRegisterEnabled true
put QuotaForNewUser "$(quota "$NEW_USER_QUOTA_USD")"
put QuotaForInviter "$(quota "$INVITER_QUOTA_USD")"
put QuotaForInvitee "$(quota "$INVITEE_QUOTA_USD")"
put checkin_setting.enabled true
put checkin_setting.min_quota "$(quota "$CHECKIN_MIN_USD")"
put checkin_setting.max_quota "$(quota "$CHECKIN_MAX_USD")"

# 邮件：配置了 SMTP 才开启注册邮箱验证，否则用户收不到验证码
if [ -n "${SMTP_SERVER:-}" ]; then
  put SMTPServer "$SMTP_SERVER"
  put SMTPPort "${SMTP_PORT:-465}"
  put SMTPAccount "${SMTP_ACCOUNT:-}"
  put SMTPToken "${SMTP_TOKEN:-}"
  put SMTPFrom "${SMTP_FROM:-${SMTP_ACCOUNT:-}}"
  put SMTPSSLEnabled "${SMTP_SSL:-true}"
  put EmailVerificationEnabled true
  # 防止批量注册刷赠送额度：只允许常见邮箱，且不能用 abc+1@ 这类别名
  put EmailDomainRestrictionEnabled true
  put EmailDomainWhitelist "${EMAIL_DOMAIN_WHITELIST:-qq.com,foxmail.com,163.com,126.com,yeah.net,sina.com,sina.cn,sohu.com,aliyun.com,139.com,189.cn,gmail.com,outlook.com,hotmail.com,live.com,icloud.com,me.com,yahoo.com,proton.me,protonmail.com}"
  put EmailAliasRestrictionEnabled true
fi

# 充值：人民币计价，只保留支付宝和微信。
# 充值档位的单位是美元额度，页面上按 TOPUP_PRICE 换算成人民币显示，付多少钱就显示多少余额
put Price "$TOPUP_PRICE"
put USDExchangeRate "$TOPUP_PRICE"
put MinTopUp "$MIN_TOPUP"
put payment_setting.amount_options "$TOPUP_AMOUNTS"
put payment_setting.amount_discount "$TOPUP_DISCOUNTS"
put PayMethods "$(render pay-methods.json)"
put general_setting.quota_display_type CNY
if [ -n "${EPAY_ADDRESS:-}" ]; then
  put PayAddress "$EPAY_ADDRESS"
  put EpayId "${EPAY_ID:-}"
  put EpayKey "${EPAY_KEY:-}"
fi

# 模型价格：presets/model-prices.json 是各家官方美元价（每百万 token），
# 用 new-api 的阶梯计费表达式，长上下文、缓存读写分开计价。说明见 PRICING.md。
PRICES="$(cat presets/model-prices.json)"
check_quote model-prices.json "$PRICES"
put_merge billing_setting.billing_expr "\$preset\$${PRICES}\$preset\$::jsonb"
put_merge billing_setting.billing_mode "SELECT jsonb_object_agg(name, 'tiered_expr') FROM jsonb_object_keys(\$preset\$${PRICES}\$preset\$::jsonb) AS name"

# 分组倍率就是加价倍数：用户实际价格 = 官方价 × 分组倍率。
# 用户只能自选 default；vip / svip 由管理员手动给老客户、大客户设置
put GroupRatio "{\"default\":${GROUP_RATIO_DEFAULT},\"vip\":${GROUP_RATIO_VIP},\"svip\":${GROUP_RATIO_SVIP}}"
put TopupGroupRatio '{"default":1,"vip":1,"svip":1}'
put UserUsableGroups '{"default":"默认分组"}'

# 风控：按用户限流，每分钟 [总请求数, 成功请求数]，按分组设置
put ModelRequestRateLimitEnabled true
put ModelRequestRateLimitDurationMinutes 1
put ModelRequestRateLimitCount 120
put ModelRequestRateLimitSuccessCount 60
put ModelRequestRateLimitGroup "$RATE_LIMIT_GROUPS"
# 每次请求都先预扣额度，防止靠并发请求透支余额
put quota_setting.trust_quota_usd 0
# 每个用户最多创建 100 个 API Key
put token_setting.max_user_tokens 100

# 风控：违规内容拦截。presets/content-filter.txt 每行一个关键词，请求里出现就直接拒绝。
# 后台「系统设置 → 请求插件」里可以继续修改；默认模式下后台已有这条规则就不覆盖。
FILTER_WORDS="$(grep -v '^[[:space:]]*$' presets/content-filter.txt || true)"
check_quote content-filter.txt "$FILTER_WORDS"
FILTER_SQL="jsonb_build_array(jsonb_build_object(
  'id', 'rp_preset_filter', 'name', '违规内容拦截', 'plugin', 'request-filter',
  'enabled', true, 'global', true, 'groups', '[]'::jsonb, 'models', '[]'::jsonb,
  'config', jsonb_build_object(
    'rules', '[]'::jsonb, 'keywords', \$preset\$${FILTER_WORDS}\$preset\$,
    'keywordsCaseSensitive', false, 'replies', false,
    'message', '请求包含违反本站使用规范的内容，已被拒绝。如有误判请联系客服。')))"
if [ "$MODE" = "force" ]; then
  FILTER_KEEP="false"
else
  FILTER_KEEP="EXISTS (SELECT 1 FROM jsonb_array_elements(options.value::jsonb) AS item WHERE item->>'id' = 'rp_preset_filter')"
fi
cat >> "$SQL_FILE" <<SQL
INSERT INTO options (key, value) VALUES ('request_plugin_setting.instances', (${FILTER_SQL})::text)
ON CONFLICT (key) DO UPDATE SET value = CASE WHEN ${FILTER_KEEP} THEN options.value ELSE (
  SELECT (coalesce(jsonb_agg(item), '[]'::jsonb) || ${FILTER_SQL})::text
  FROM jsonb_array_elements(options.value::jsonb) AS item WHERE item->>'id' <> 'rp_preset_filter'
) END;
SQL

# 多渠道容灾：失败自动重试、自动禁用和恢复渠道
put RetryTimes 2
put AutomaticDisableChannelEnabled true
put AutomaticEnableChannelEnabled true

echo "写入 $(grep -c '^INSERT' "$SQL_FILE") 项配置（模式：$MODE）..."
docker compose exec -T postgres psql -q -v ON_ERROR_STOP=1 -U newapi -d new-api < "$SQL_FILE"

echo "重启 new-api 使配置生效..."
docker compose restart new-api >/dev/null
echo "完成。打开 ${SITE_URL} 查看效果。"
