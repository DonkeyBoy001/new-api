#!/usr/bin/env bash
# 服务器安全加固（Ubuntu / Debian，root 运行）：
#   1. SSH 只允许密钥登录（禁止密码登录；root 只能用密钥）
#   2. fail2ban：SSH 多次登录失败自动封 IP
#   3. 自动安装系统安全更新
#   4. 防火墙 ufw：只放行 SSH、80、443（以及 WireGuard 的 51820/udp，如果已配置）
#
# 为防止把自己锁在门外：没有找到任何 SSH 公钥时不会关闭密码登录。
# 运行前请先确认你能用密钥登录：在自己电脑上执行 ssh-copy-id root@服务器IP，再用新窗口测试登录。
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "请用 root 运行。" >&2; exit 1; }
command -v apt-get >/dev/null || { echo "只支持 Ubuntu / Debian。" >&2; exit 1; }

step() { printf '\n==> %s\n' "$1"; }

step "安装 fail2ban、ufw、unattended-upgrades"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq fail2ban ufw unattended-upgrades >/dev/null

ssh_port="$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')"
ssh_port="${ssh_port:-22}"

step "SSH 只允许密钥登录"
keys=0
for f in /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys; do
  [ -s "$f" ] && keys=$(( keys + $(grep -cE '^(ssh-|ecdsa-|sk-)' "$f" || true) ))
done
if [ "$keys" -eq 0 ]; then
  echo "没有找到任何 SSH 公钥，为避免无法登录，暂不关闭密码登录。" >&2
  echo "请先在自己电脑上执行 ssh-copy-id root@服务器IP，确认能用密钥登录后重新运行本脚本。" >&2
else
  mkdir -p /etc/ssh/sshd_config.d
  cat > /etc/ssh/sshd_config.d/99-new-api-hardening.conf <<CONF
# 由 new-api deploy/ops/harden.sh 生成
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
PubkeyAuthentication yes
MaxAuthTries 4
CONF
  sshd -t
  systemctl reload ssh 2>/dev/null || systemctl reload sshd
  echo "已关闭密码登录（找到 $keys 个公钥）。请不要关闭当前窗口，先开一个新窗口确认能登录。"
fi

step "fail2ban：SSH 登录失败 5 次封禁 1 小时"
cat > /etc/fail2ban/jail.d/new-api.local <<CONF
[sshd]
enabled = true
port = $ssh_port
backend = systemd
maxretry = 5
findtime = 10m
bantime = 1h
CONF
systemctl enable -q --now fail2ban
systemctl restart fail2ban

step "自动安装安全更新"
cat > /etc/apt/apt.conf.d/20auto-upgrades <<CONF
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
CONF
systemctl enable -q --now unattended-upgrades

step "防火墙：放行 SSH($ssh_port)、80、443"
ufw allow "$ssh_port/tcp" >/dev/null
ufw allow 80/tcp >/dev/null
ufw allow 443 >/dev/null
if [ -f /etc/wireguard/wg0.conf ]; then
  ufw allow 51820/udp >/dev/null
  echo "检测到 WireGuard，已放行 51820/udp"
fi
ufw --force enable >/dev/null
ufw status verbose | sed -n '1,20p'

cat <<MSG

加固完成。注意：
  - Docker 发布的端口不受 ufw 控制，本项目只发布了 80/443，数据库和 Redis 不对公网开放。
  - 云服务器控制台的安全组也请只放行 SSH、80、443（多节点再加 51820/udp）。
MSG
