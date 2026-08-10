#!/bin/bash
# install.sh — 在 DGX Spark 上一键安装 spark-check 工具集
# 用法:
#   curl -fsSL https://raw.githubusercontent.com/Victzhang79/spark-check/main/install.sh | sudo bash
#   或本地: sudo ./install.sh [--ip 192.168.50.6] [--no-relay]
set -euo pipefail

LAN_IP=""
INSTALL_RELAY=1
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-install.sh}")" 2>/dev/null && pwd || true)"

while [ $# -gt 0 ]; do
  case "$1" in
    --ip) LAN_IP="$2"; shift 2 ;;
    --no-relay) INSTALL_RELAY=0; shift ;;
    *) echo "未知参数: $1" >&2; exit 1 ;;
  esac
done

# 从 stdin 管道运行时, 先下载仓库
if [ ! -f "$SRC_DIR/bin/spark-gui" ]; then
  TMP=$(mktemp -d)
  echo ">> 下载 spark-check 仓库到 $TMP"
  if command -v git >/dev/null; then
    git clone --depth 1 https://github.com/Victzhang79/spark-check.git "$TMP/spark-check" >/dev/null
  else
    curl -fsSL https://github.com/Victzhang79/spark-check/archive/refs/heads/main.tar.gz | tar xz -C "$TMP"
    mv "$TMP"/spark-check-* "$TMP/spark-check"
  fi
  SRC_DIR="$TMP/spark-check"
fi

# 自动探测 LAN IP (优先 enP7s7, 其次默认路由接口)
if [ -z "$LAN_IP" ]; then
  LAN_IP=$(ip -4 -br addr show enP7s7 2>/dev/null | awk '{print $3}' | cut -d/ -f1)
  if [ -z "$LAN_IP" ]; then
    IFACE=$(ip route show default 2>/dev/null | awk '{print $5; exit}')
    LAN_IP=$(ip -4 -br addr show "$IFACE" 2>/dev/null | awk '{print $3}' | cut -d/ -f1)
  fi
fi
[ -z "$LAN_IP" ] && { echo "!! 无法探测 LAN IP, 请用 --ip 指定" >&2; exit 1; }
echo ">> LAN IP: $LAN_IP"

echo ">> 安装 spark-gui / spark-boot-check / spark-bluetooth 到 /usr/local/bin"
install -m 0755 "$SRC_DIR/bin/spark-gui" /usr/local/bin/spark-gui
install -m 0755 "$SRC_DIR/bin/spark-boot-check" /usr/local/bin/spark-boot-check
install -m 0755 "$SRC_DIR/bin/spark-bluetooth" /usr/local/bin/spark-bluetooth

if [ "$INSTALL_RELAY" = 1 ]; then
  if ! command -v socat >/dev/null; then
    echo ">> 安装 socat"
    apt-get update -qq && apt-get install -y -qq socat
  fi
  echo ">> 安装 dgx-dashboard-lan.service (LAN 转发 $LAN_IP:11000 -> 127.0.0.1:11000)"
  sed "s/__LAN_IP__/$LAN_IP/" "$SRC_DIR/systemd/dgx-dashboard-lan.service" \
    > /etc/systemd/system/dgx-dashboard-lan.service
  systemctl daemon-reload
  systemctl enable --now dgx-dashboard-lan.service
fi

echo
echo ">> 安装完成. 验证:"
SPARK_LAN_IP="$LAN_IP" /usr/local/bin/spark-boot-check || true
echo
echo "常用命令:"
echo "  spark-gui status|off|on     桌面开关 (headless <-> desktop)"
echo "  spark-bluetooth status|off|on  蓝牙开关 (有线/无头场景)"
echo "  spark-boot-check [--wait]   开机自检"
echo "  DGX Dashboard:              http://$LAN_IP:11000/"
