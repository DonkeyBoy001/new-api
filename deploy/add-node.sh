#!/usr/bin/env bash
# 在主节点（香港）上运行：一条命令把一台新服务器加成从节点，用于扩容或替换坏掉的节点。
#
# 用法（root，主节点已按 README 完成多节点配置）：
#   ./add-node.sh --name us-node-2 --ip <新服务器公网IP> --line 境外 [--master-ip <本机公网IP>]
#   ./add-node.sh --name hk-node-2 --ip <新服务器公网IP> --line 境内     # 香港再加一台分担国内流量
#
# 会依次完成：建立 WireGuard 内网（自动分配内网 IP）→ 生成并传送节点配置 → 在新服务器上安装启动
#   → 检查新节点健康 → 在 DNSPod 添加解析（--line 不填则跳过）。
# 前提：本机能用密钥 ssh root@新服务器（先执行 ssh-copy-id root@新服务器IP）。
#
# 替换坏掉的节点：先用本脚本加一台新的，再执行
#   docker compose --profile watch run --rm dns-watch remove <坏节点IP>
set -euo pipefail

cd "$(dirname "$0")"
NAME="" IP="" LINE="" MASTER_IP="" WG_IP="" SSH_PORT=22 REPLICAS=2
while [ $# -gt 0 ]; do
  case "$1" in
    --name) NAME="$2"; shift 2 ;;
    --ip) IP="$2"; shift 2 ;;
    --line) LINE="$2"; shift 2 ;;
    --master-ip) MASTER_IP="$2"; shift 2 ;;
    --wg-ip) WG_IP="$2"; shift 2 ;;
    --ssh-port) SSH_PORT="$2"; shift 2 ;;
    --replicas) REPLICAS="$2"; shift 2 ;;
    *) echo "未知参数：$1" >&2; exit 1 ;;
  esac
done
[ -n "$NAME" ] && [ -n "$IP" ] || { sed -n '2,15p' "$0"; exit 1; }
[ "$(id -u)" -eq 0 ] || { echo "请用 root 运行。" >&2; exit 1; }
[ -f /etc/wireguard/publickey ] || { echo "本机还没有运行 wg-setup.sh init，请先完成 README 的多节点配置。" >&2; exit 1; }

set -a
# shellcheck disable=SC1091
. ./.env
set +a
: "${PRIVATE_IP:?.env 里缺少 PRIVATE_IP}"

step() { printf '\n==> %s\n' "$1"; }
SSH=(ssh -p "$SSH_PORT" -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 "root@$IP")
SCP=(scp -P "$SSH_PORT" -o BatchMode=yes -o StrictHostKeyChecking=accept-new -q)

if [ -z "$MASTER_IP" ]; then
  MASTER_IP="$(curl -fsS -4 -m 10 https://api.ipify.org || true)"
  [ -n "$MASTER_IP" ] || { echo "无法自动获取本机公网 IP，请用 --master-ip 指定。" >&2; exit 1; }
fi

if [ -z "$WG_IP" ]; then
  prefix="${PRIVATE_IP%.*}"
  used=" ${PRIVATE_IP##*.} $(grep -oE "AllowedIPs *= *${prefix//./\\.}\.[0-9]+" /etc/wireguard/wg0.conf | grep -oE '[0-9]+$' | tr '\n' ' ')"
  for n in $(seq 2 254); do
    [[ "$used" == *" $n "* ]] || { WG_IP="$prefix.$n"; break; }
  done
fi

step "检查 ssh root@$IP"
"${SSH[@]}" true || { echo "无法用密钥登录 $IP。请先执行：ssh-copy-id root@$IP" >&2; exit 1; }

step "建立 WireGuard 内网：本机 $PRIVATE_IP <-> $NAME $WG_IP"
"${SCP[@]}" wg-setup.sh "root@$IP:/root/wg-setup.sh"
"${SSH[@]}" "bash /root/wg-setup.sh init $WG_IP" >/dev/null
peer_key="$("${SSH[@]}" cat /etc/wireguard/publickey)"
./wg-setup.sh add-peer "$peer_key" "$WG_IP" >/dev/null
"${SSH[@]}" "bash /root/wg-setup.sh add-peer $(cat /etc/wireguard/publickey) $PRIVATE_IP $MASTER_IP" >/dev/null
ok=""
for _ in $(seq 1 10); do
  if "${SSH[@]}" "timeout 3 bash -c 'exec 3<>/dev/tcp/$PRIVATE_IP/5432'" 2>/dev/null; then ok=1; break; fi
  sleep 2
done
[ -n "$ok" ] || { echo "新节点连不上 $PRIVATE_IP:5432。请检查两边防火墙 / 安全组是否放行 51820/udp。" >&2; exit 1; }
echo "内网已连通"

step "生成节点配置并传送"
env_file="$(mktemp)"
trap 'rm -f "$env_file"' EXIT
./make-node-env.sh "$NAME" > "$env_file"
echo "APP_REPLICAS=$REPLICAS" >> "$env_file"
"${SCP[@]}" "$env_file" "root@$IP:/root/$NAME.env"
"${SSH[@]}" "chmod 600 /root/$NAME.env"

step "在 $NAME 上安装并启动（需要几分钟）"
"${SCP[@]}" install-node.sh "root@$IP:/root/install-node.sh"
"${SSH[@]}" "bash /root/install-node.sh --env-file /root/$NAME.env"

step "检查新节点对外服务"
healthy=""
for _ in $(seq 1 24); do
  if curl -fsS -m 10 --resolve "$DOMAIN:443:$IP" "https://$DOMAIN/api/status" 2>/dev/null | grep -q '"success":\s*true'; then
    healthy=1; break
  fi
  sleep 5
done
[ -n "$healthy" ] || { echo "新节点 HTTPS 还不可用（可能证书还在申请），请稍后执行：curl --resolve $DOMAIN:443:$IP https://$DOMAIN/api/status" >&2; exit 1; }
echo "新节点 https://$DOMAIN（$IP）正常"

if [ -n "$LINE" ]; then
  step "DNSPod 添加解析：$DOMAIN $LINE -> $IP"
  docker compose --profile watch build -q dns-watch
  docker compose --profile watch run --rm dns-watch add "$IP" --line "$LINE"
fi

cat <<MSG

完成。$NAME（$IP，内网 $WG_IP）已加入集群。
注意数据库连接数：所有实例的 SQL_MAX_OPEN_CONNS 之和要小于 POSTGRES_MAX_CONNECTIONS（见 README「高并发与故障切换」）。
MSG
