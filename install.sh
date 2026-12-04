#!/usr/bin/env bash
# =============================================================================
#  install.sh —— 一键安装脚本（等价于 dstctl install）
#  用法： sudo bash install.sh
# =============================================================================
set -euo pipefail

DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ "$(id -u)" != "0" ]; then
    echo "请用 root 运行：sudo bash install.sh" >&2
    exit 1
fi

chmod +x "$DIR/dstctl" 2>/dev/null || true

echo "=============================================================="
echo "  饥荒联机版云服务器 —— 一键安装"
echo "=============================================================="
echo

bash "$DIR/dstctl" install

echo
echo "=============================================================="
echo "  安装结束。请按提示填写令牌后启动："
echo "    $DIR/dstctl token 1"
echo "    $DIR/dstctl start 1"
echo "=============================================================="
