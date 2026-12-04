#!/usr/bin/env bash
# 用 WireGuard 把各节点连成一个加密内网，从节点通过内网访问主节点的数据库。
#
# 每台服务器先初始化（会打印本机公钥）：
#   主节点（香港）：./wg-setup.sh init 10.66.0.1
#   从节点（美国）：./wg-setup.sh init 10.66.0.2
# 再互相添加对方：
#   主节点上：./wg-setup.sh add-peer <从节点公钥> 10.66.0.2
#   从节点上：./wg-setup.sh add-peer <主节点公钥> 10.66.0.1 <主节点公网IP>
# 最后在从节点上测试：ping 10.66.0.1
set -euo pipefail

CONF=/etc/wireguard/wg0.conf
PORT=51820

if [ "$(id -u)" -ne 0 ]; then
  echo "请用 root 运行。" >&2
  exit 1
fi

ensure_wireguard() {
  if ! command -v wg >/dev/null; then
    apt-get update -qq
    apt-get install -y -qq wireguard-tools >/dev/null
  fi
}

case "${1:-}" in
  init)
    my_ip="${2:?用法: $0 init <本机内网IP，例如 10.66.0.1>}"
    ensure_wireguard
    umask 077
    mkdir -p /etc/wireguard
    if [ ! -f /etc/wireguard/privatekey ]; then
      wg genkey > /etc/wireguard/privatekey
      wg pubkey < /etc/wireguard/privatekey > /etc/wireguard/publickey
    fi
    if [ -f "$CONF" ]; then
      echo "$CONF 已存在，未覆盖。"
    else
      cat > "$CONF" <<CONF
[Interface]
Address = ${my_ip}/24
ListenPort = ${PORT}
PrivateKey = $(cat /etc/wireguard/privatekey)
CONF
    fi
    # Docker 要在 wg0 起来之后再启动，否则绑定在内网 IP 上的数据库端口会启动失败
    mkdir -p /etc/systemd/system/docker.service.d
    cat > /etc/systemd/system/docker.service.d/after-wireguard.conf <<'UNIT'
[Unit]
After=wg-quick@wg0.service
Wants=wg-quick@wg0.service
UNIT
    systemctl daemon-reload
    systemctl enable --now wg-quick@wg0 >/dev/null
    if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
      ufw allow ${PORT}/udp >/dev/null
    fi
    echo "本机内网 IP：${my_ip}"
    echo "本机公钥（发给对端节点）：$(cat /etc/wireguard/publickey)"
    ;;
  add-peer)
    peer_key="${2:?用法: $0 add-peer <对端公钥> <对端内网IP> [对端公网IP]}"
    peer_ip="${3:?缺少对端内网IP}"
    endpoint="${4:-}"
    if grep -q "$peer_key" "$CONF"; then
      echo "这个节点已经添加过了。"
      exit 0
    fi
    {
      echo
      echo "[Peer]"
      echo "PublicKey = ${peer_key}"
      echo "AllowedIPs = ${peer_ip}/32"
      if [ -n "$endpoint" ]; then
        echo "Endpoint = ${endpoint}:${PORT}"
        echo "PersistentKeepalive = 25"
      fi
    } >> "$CONF"
    # 接口已在运行时热加载，不中断其他节点已有的数据库连接
    if ip link show wg0 >/dev/null 2>&1; then
      wg syncconf wg0 <(wg-quick strip wg0)
    else
      systemctl restart wg-quick@wg0
    fi
    echo "已添加 ${peer_ip}，当前连接："
    wg show wg0
    ;;
  *)
    sed -n '2,12p' "$0"
    exit 1
    ;;
esac
