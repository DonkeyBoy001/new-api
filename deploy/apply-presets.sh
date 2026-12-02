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
MIN_TOPUP="${MIN_TOPUP:-10}"
NEW_USER_QUOTA_USD="${NEW_USER_QUOTA_USD:-0.2}"
INVITER_QUOTA_USD="${INVITER_QUOTA_USD:-0.5}"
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
put() {
  local key="$1" value="$2"
  if [[ "$value" == *'$preset$'* ]]; then
    echo "配置 $key 的内容里含有 \$preset\$，无法写入" >&2
    exit 1
  fi
  printf 'INSERT INTO options (key, value) VALUES ($preset$%s$preset$, $preset$%s$preset$) %s;\n' \
    "$key" "$value" "$CONFLICT" >> "$SQL_FILE"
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
fi

# 充值：人民币计价，只保留支付宝和微信
put Price "$TOPUP_PRICE"
put USDExchangeRate "$TOPUP_PRICE"
put MinTopUp "$MIN_TOPUP"
put PayMethods "$(render pay-methods.json)"
put general_setting.quota_display_type CNY
if [ -n "${EPAY_ADDRESS:-}" ]; then
  put PayAddress "$EPAY_ADDRESS"
  put EpayId "${EPAY_ID:-}"
  put EpayKey "${EPAY_KEY:-}"
fi

# 分组：用户只能自选 default；vip / svip 由管理员手动给老客户设置
put GroupRatio '{"default":1,"vip":0.9,"svip":0.8}'
put UserUsableGroups '{"default":"默认分组"}'

# 多渠道容灾：失败自动重试、自动禁用和恢复渠道
put RetryTimes 2
put AutomaticDisableChannelEnabled true
put AutomaticEnableChannelEnabled true

echo "写入 $(grep -c '^INSERT' "$SQL_FILE") 项配置（模式：$MODE）..."
docker compose exec -T postgres psql -q -v ON_ERROR_STOP=1 -U newapi -d new-api < "$SQL_FILE"

echo "重启 new-api 使配置生效..."
docker compose restart new-api >/dev/null
echo "完成。打开 ${SITE_URL} 查看效果。"
