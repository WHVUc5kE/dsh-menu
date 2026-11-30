#!/usr/bin/env bash
# ---------------------------------------------------------------
# 交互式固定 IPv4（Ubuntu netplan）
#   sudo bash set-static-ip.sh
# 特性：探测当前网卡/IP/网关；逐项询问（回车取默认）；改前备份；
#       改后自检，90 秒看门狗在网关或地址不通时自动回滚。
# ---------------------------------------------------------------
set -euo pipefail

# --- 需要 root，自动提权 -------------------------------------------------
if [ "$(id -u)" -ne 0 ]; then
  echo "需要 root 权限，正在提权..."
  exec sudo -E bash "$0" "$@"
fi

pause_exit() { echo; read -rp "按回车退出..." _ || true; exit "${1:-0}"; }

command -v netplan >/dev/null 2>&1 || { echo "[错误] 没找到 netplan，这脚本只适用于 Ubuntu (netplan)"; pause_exit 1; }
[ -d /etc/netplan ] || { echo "[错误] /etc/netplan 不存在"; pause_exit 1; }

IF0=$(ip route show default 2>/dev/null | awk '/default/{print $5; exit}')
IF0=${IF0:-$(ip -o link show | awk -F': ' '/^[0-9]+: (eth|ens|eno|enp)/{print $2; exit}')}
IP0=$(ip -4 addr show dev "$IF0" 2>/dev/null | awk '/inet /{split($2,a,"/");print a[1]; exit}')
GW0=$(ip route show default 2>/dev/null | awk '/default/{print $3; exit}')
PFX0=$(ip -4 addr show dev "$IF0" 2>/dev/null | awk '/inet /{split($2,a,"/");print a[2]; exit}')
PFX0=${PFX0:-24}
DNS0=$(awk '/^nameserver/{print $2; exit}' /etc/resolv.conf 2>/dev/null || true)
[ -n "${DNS0:-}" ] || DNS0=$GW0

echo "=========================================================="
echo " 当前网络：网卡 $IF0   IP ${IP0:-无}  前缀 ${PFX0}  网关 ${GW0:-无}"
echo "=========================================================="
echo "提示：改成本机当前的 IP 之外的地址会当场断连，需用新地址重连。"
echo

ask() { # $1=提示 $2=默认值
  local v
  read -rp "$1 [$2]: " v || true
  echo "${v:-$2}"
}
valid_ip() { [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; }

IFACE=$(ask "网卡名" "$IF0")
IP=$(ask "要固定的 IP" "${IP0:-}")
PFX=$(ask "子网前缀（如 24）" "$PFX0")
GW=$(ask "默认网关" "${GW0:-}")
DNS1=$(ask "DNS 首选" "${DNS0}")
DNS2=$(ask "DNS 备用" "223.5.5.5")

valid_ip "$IP" || { echo "[错误] IP 格式不对：$IP"; pause_exit 1; }
valid_ip "$GW" || { echo "[错误] 网关格式不对：$GW"; pause_exit 1; }
[ -e "/sys/class/net/$IFACE" ] || { echo "[错误] 网卡不存在：$IFACE"; pause_exit 1; }

echo
echo "即将写入："
echo "  网卡   $IFACE"
echo "  地址   $IP/$PFX"
echo "  网关   $GW"
echo "  DNS    $DNS1, $DNS2"
echo
read -rp "确认执行？(y/N): " ok
[ "${ok,,}" = "y" ] || { echo "已取消，未做任何修改。"; pause_exit 0; }

# --- 备份 ---------------------------------------------------------------
TS=$(date +%Y%m%d-%H%M%S)
BAK="/root/netplan-backup-$TS"
mkdir -p "$BAK"
cp -a /etc/netplan/. "$BAK"/
echo "[1/5] 已备份 /etc/netplan -> $BAK"

# --- 写配置 -------------------------------------------------------------
F=$(ls /etc/netplan/*.yaml 2>/dev/null | head -1 || true)
[ -n "${F:-}" ] || F=/etc/netplan/99-static.yaml
MAC=$(cat "/sys/class/net/$IFACE/address")
cat > "$F" <<EOF
network:
  version: 2
  ethernets:
    $IFACE:
      dhcp4: false
      dhcp6: false
      addresses: [$IP/$PFX]
      routes:
        - to: default
          via: $GW
      nameservers:
        addresses: [$DNS1, $DNS2]
      match:
        macaddress: $MAC
      set-name: $IFACE
EOF
chmod 600 "$F"
echo "[2/5] 已写入 $F"

# --- 校验 ---------------------------------------------------------------
if ! netplan generate 2>/tmp/netplan-generate.err; then
  echo "[错误] 配置校验失败，已回滚："
  cat /tmp/netplan-generate.err || true
  cp -a "$BAK"/. /etc/netplan/
  pause_exit 1
fi
echo "[3/5] netplan generate 通过"

# --- 看门狗：90 秒内地址或网关不通就自动还原 -----------------------------
( sleep 90
  if ! ip -4 addr show dev "$IFACE" 2>/dev/null | grep -q "inet $IP/$PFX" \
     || ! ping -c1 -W2 "$GW" >/dev/null 2>&1; then
    cp -a "$BAK"/. /etc/netplan/
    netplan apply >/dev/null 2>&1 || true
    echo "$(date '+%F %T') 网络异常，已自动回滚到 $BAK" >> /root/netplan-rollback.log
  fi ) >/dev/null 2>&1 &
disown
echo "[4/5] 已启动 90 秒看门狗（异常自动回滚）"

# --- 应用 ---------------------------------------------------------------
netplan apply || { echo "[错误] netplan apply 失败，回滚"; cp -a "$BAK"/. /etc/netplan/; netplan apply || true; pause_exit 1; }
echo "[5/5] netplan apply 完成"
sleep 4

echo
echo "--------- 结果 ---------"
ip -4 addr show dev "$IFACE" | grep "inet " || true
ip route show default || true
echo
if ping -c2 -W2 "$GW" >/dev/null 2>&1; then
  echo "✅ 网关可达，配置已生效（90 秒内无异常则看门狗自动结束）。"
  echo "   访问地址：$IP"
  echo "   如需回滚：cp -a $BAK/. /etc/netplan/ && sudo netplan apply"
else
  echo "❌ 网关不可达，等待看门狗自动回滚，或手动："
  echo "   cp -a $BAK/. /etc/netplan/ && sudo netplan apply"
fi
pause_exit 0
