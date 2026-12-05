#!/usr/bin/env bash
# 安装定时任务（root）：每天 04:00 备份，09:00 充值巡检，每周日 05:00 清理旧调用日志。输出写到 /var/log/new-api-ops.log。
set -euo pipefail

dir="$(cd "$(dirname "$0")/.." && pwd)"
cat > /etc/cron.d/new-api <<CRON
# 由 $dir/ops/install-cron.sh 生成
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
0 4 * * * root $dir/ops/backup.sh >> /var/log/new-api-ops.log 2>&1
0 5 * * 0 root $dir/ops/cleanup-logs.sh >> /var/log/new-api-ops.log 2>&1
0 9 * * * root $dir/ops/topup-audit.sh >> /var/log/new-api-ops.log 2>&1
CRON
chmod 644 /etc/cron.d/new-api
echo "已安装定时任务：/etc/cron.d/new-api（日志：/var/log/new-api-ops.log）"
