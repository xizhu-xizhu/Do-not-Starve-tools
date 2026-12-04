#!/usr/bin/env bash
# =============================================================================
#  config.sh —— 全局路径与默认配置
# =============================================================================

[ -n "${_DST_CONFIG_LOADED:-}" ] && return 0
_DST_CONFIG_LOADED=1

# 安装根目录（可被环境变量覆盖）
DST_ROOT="${DST_ROOT:-$HOME/dst}"

# 各组件路径
STEAMCMD_DIR="${STEAMCMD_DIR:-$HOME/steamcmd}"
STEAM_DIR="${STEAM_DIR:-$HOME/Steam}"
KLEI_DIR="${KLEI_DIR:-$HOME/.klei}"

# 游戏服务端
DST_APPID="343050"
DST_SUBDIR="Don't Starve Together Dedicated Server"
DST_SERVER_DIR="$STEAM_DIR/steamapps/common/$DST_SUBDIR"

# 工具自身
DST_CONF_DIR="$DST_ROOT/conf"
DST_CONF_FILE="$DST_CONF_DIR/dstctl.conf"
DST_BACKUP_DIR="$DST_ROOT/backups"
DST_LOG_DIR="$DST_ROOT/logs"

# 默认实例编号（DST_<编号> 作为 -conf_dir）
DST_DEFAULT_ID="${DST_DEFAULT_ID:-1}"

# 默认端口
DEF_MASTER_PORT=10999      # 地面 Master 游戏端口
DEF_CAVES_PORT=11000       # 洞穴 Caves 游戏端口
DEF_MASTER_STEAM_PORT=27018
DEF_CAVES_STEAM_PORT=27019
DEF_AUTH_PORT=8768
DEF_MASTER_INNER=10888     # 主从 shard 内部通信端口
DEF_CAVES_INNER=10889

# 运行用户（root 下运行 DST 会警告，这里仅记录，不强制）
DST_RUN_USER="${DST_RUN_USER:-$(id -un)}"

# 加载用户配置（若存在）
dst_load_conf() {
    [ -f "$DST_CONF_FILE" ] || return 0
    # 只允许 KEY=VALUE 形式，避免执行任意代码
    while IFS='=' read -r k v; do
        case "$k" in
            ''|\#*) continue ;;
        esac
        case "$k" in
            DST_DEFAULT_ID|DEF_MASTER_PORT|DEF_CAVES_PORT|DST_RUN_USER)
                printf -v "$k" '%s' "$v" ;;
        esac
    done < "$DST_CONF_FILE"
}

dst_save_conf() {
    ensure_dir "$DST_CONF_DIR"
    cat > "$DST_CONF_FILE" <<EOF
# dstctl 用户配置（由程序自动生成，可手工修改）
DST_DEFAULT_ID=$DST_DEFAULT_ID
DEF_MASTER_PORT=$DEF_MASTER_PORT
DEF_CAVES_PORT=$DEF_CAVES_PORT
DST_RUN_USER=$DST_RUN_USER
EOF
}

# 某实例的集群目录，例如 ~/.klei/DST_1/Cluster_1
cluster_dir() {
    local id="${1:-$DST_DEFAULT_ID}"
    echo "$KLEI_DIR/DST_${id}/Cluster_1"
}

screen_name() {
    # $1=实例编号 $2=Master|Caves
    echo "DST_${1}_$2"
}
