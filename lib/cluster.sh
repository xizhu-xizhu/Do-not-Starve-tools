#!/usr/bin/env bash
# =============================================================================
#  cluster.sh —— 存档/集群初始化、令牌、房间与分片配置
# =============================================================================

[ -n "${_DST_CLUSTER_LOADED:-}" ] && return 0
_DST_CLUSTER_LOADED=1

# 生成 cluster.ini
cluster_gen_ini() {
    local id="$1" name="$2" pw="$3" maxp="$4" mode="$5"
    local cdir; cdir=$(cluster_dir "$id")
    ensure_dir "$cdir"

    cat > "$cdir/cluster.ini" <<EOF
[GAMEPLAY]
game_mode = $mode
max_players = $maxp
pvp = false
pause_when_empty = true
vote_enabled = true

[NETWORK]
cluster_name = $name
cluster_description = 由 dstctl 创建
cluster_password = $pw
cluster_intention = cooperative
cluster_language = zh
lan_only_cluster = false
offline_cluster = false

[MISC]
console_enabled = true
max_snapshots = 8

[SHARD]
shard_enabled = true
bind_ip = 127.0.0.1
master_ip = 127.0.0.1
master_port = $DEF_MASTER_INNER
cluster_key = dstctl_$id
EOF
}

# 生成某分片的 server.ini
# cluster_gen_shard_ini <实例号> <Master|Caves> <游戏端口> <steam端口> <auth端口>
cluster_gen_shard_ini() {
    local id="$1" shard="$2" port="$3" sport="$4" aport="$5"
    local cdir; cdir=$(cluster_dir "$id")
    ensure_dir "$cdir/$shard"

    local is_master="true" name="Master" sid="1" mport="$DEF_MASTER_INNER"
    if [ "$shard" = "Caves" ]; then
        is_master="false"; name="Caves"; sid="2"; mport="$DEF_CAVES_INNER"
    fi

    cat > "$cdir/$shard/server.ini" <<EOF
[NETWORK]
server_port = $port

[SHARD]
is_master = $is_master
name = $name
id = $sid

[STEAM]
master_server_port = $sport
authentication_port = $aport
EOF
}

# 写入世界预设（来自 templates/leveldata/*.lua）
cluster_gen_world() {
    local id="$1"
    local cdir; cdir=$(cluster_dir "$id")
    local tpl="$DST_TEMPLATES_DIR/leveldata"

    if [ -f "$tpl/forest.lua" ]; then
        cp -f "$tpl/forest.lua" "$cdir/Master/leveldataoverride.lua"
    fi
    if [ -f "$tpl/caves.lua" ]; then
        cp -f "$tpl/caves.lua" "$cdir/Caves/leveldataoverride.lua"
    fi
}

# 初始化一个实例（含地面 + 洞穴）
# cluster_init [实例号]
cluster_init() {
    local id="${1:-$DST_DEFAULT_ID}"
    local cdir; cdir=$(cluster_dir "$id")

    if [ -d "$cdir" ] && [ -f "$cdir/cluster.ini" ]; then
        warn "实例 DST_${id} 已存在：$cdir"
        confirm "是否覆盖重建配置（存档文件不删除）？" n || return 0
    fi

    title "初始化实例 DST_${id}"

    local name pw maxp mode
    if [ -t 0 ]; then
        read -r -p "房间名称 [我的饥荒服务器]: " name; name="${name:-我的饥荒服务器}"
        read -r -p "房间密码（可留空）: " pw
        read -r -p "最大人数 [6]: " maxp; maxp="${maxp:-6}"
        read -r -p "游戏模式 survival/endless/wilderness [survival]: " mode
        mode="${mode:-survival}"
    else
        name="我的饥荒服务器"; pw=""; maxp=6; mode="survival"
    fi

    ensure_dir "$cdir/Master" "$cdir/Caves"
    cluster_gen_ini "$id" "$name" "$pw" "$maxp" "$mode"
    cluster_gen_shard_ini "$id" Master "$DEF_MASTER_PORT" "$DEF_MASTER_STEAM_PORT" "$DEF_AUTH_PORT"
    cluster_gen_shard_ini "$id" Caves  "$DEF_CAVES_PORT"  "$DEF_CAVES_STEAM_PORT"  "$((DEF_AUTH_PORT+1))"
    cluster_gen_world "$id"

    # 令牌占位
    if [ ! -f "$cdir/cluster_token.txt" ]; then
        : > "$cdir/cluster_token.txt"
    fi

    # 模组清单占位
    [ -f "$cdir/modoverrides.lua" ] || echo 'return {}' > "$cdir/modoverrides.lua"

    # 管理/白/黑名单占位
    : >> "$cdir/adminlist.txt"
    : >> "$cdir/whitelist.txt"
    : >> "$cdir/blocklist.txt"

    ok "实例配置已生成：$cdir"
    echo
    warn "还差一步：填写科雷令牌（cluster_token.txt）"
    echo "  获取地址：https://accounts.klei.com/account/game/servers"
    echo "  命令：    dstctl token $id"
}

# 设置令牌
cluster_set_token() {
    local id="${1:-$DST_DEFAULT_ID}"
    local cdir; cdir=$(cluster_dir "$id")
    [ -d "$cdir" ] || die "实例不存在：$cdir"

    local tok=""
    if [ -t 0 ]; then
        read -r -p "粘贴 cluster_token（pds-g^...）: " tok
    elif [ ! -t 0 ]; then
        tok=$(cat)   # 支持管道：echo '...' | dstctl token 1
    fi
    tok=$(printf '%s' "$tok" | tr -d '[:space:]')

    if [ -z "$tok" ]; then
        die "令牌为空"
    fi
    case "$tok" in
        pds-g^*|pds-g^*) ;;
        *) warn "令牌格式看起来不像 pds-g^ 开头，请确认" ;;
    esac

    printf '%s' "$tok" > "$cdir/cluster_token.txt"
    chmod 600 "$cdir/cluster_token.txt"
    ok "令牌已写入：$cdir/cluster_token.txt"
}

# 展示当前实例配置
cluster_show() {
    local id="${1:-$DST_DEFAULT_ID}"
    local cdir; cdir=$(cluster_dir "$id")
    [ -d "$cdir" ] || die "实例不存在：$cdir"

    title "实例 DST_${id} 配置"
    printf '  目录        : %s\n' "$cdir"
    printf '  房间名      : %s\n' "$(ini_get "$cdir/cluster.ini" NETWORK cluster_name)"
    printf '  密码        : %s\n' "$(ini_get "$cdir/cluster.ini" NETWORK cluster_password)"
    printf '  最大人数    : %s\n' "$(ini_get "$cdir/cluster.ini" GAMEPLAY max_players)"
    printf '  游戏模式    : %s\n' "$(ini_get "$cdir/cluster.ini" GAMEPLAY game_mode)"
    printf '  PVP         : %s\n' "$(ini_get "$cdir/cluster.ini" GAMEPLAY pvp)"
    printf '  地面端口    : %s\n' "$(ini_get "$cdir/Master/server.ini" NETWORK server_port)"
    printf '  洞穴端口    : %s\n' "$(ini_get "$cdir/Caves/server.ini" NETWORK server_port)"
    local tok; tok=$(cat "$cdir/cluster_token.txt" 2>/dev/null)
    if [ -n "$tok" ]; then
        printf '  令牌        : %s...%s (已配置)\n' "${tok:0:10}" "${tok: -6}"
    else
        printf '  令牌        : %s未配置%s\n' "$C_RED" "$C_OFF"
    fi
    printf '  存档大小    : %s\n' "$(du -sh "$cdir" 2>/dev/null | awk '{print $1}')"
}

# 修改房间基本设置（非交互式也安全）
cluster_set() {
    local id="${1:-$DST_DEFAULT_ID}"; shift || true
    local cdir; cdir=$(cluster_dir "$id")
    [ -f "$cdir/cluster.ini" ] || die "实例不存在：$cdir"

    local key val
    for kv in "$@"; do
        key="${kv%%=*}"; val="${kv#*=}"
        case "$key" in
            name)     ini_set "$cdir/cluster.ini" NETWORK cluster_name "$val" ;;
            password) ini_set "$cdir/cluster.ini" NETWORK cluster_password "$val" ;;
            max)      ini_set "$cdir/cluster.ini" GAMEPLAY max_players "$val" ;;
            mode)     ini_set "$cdir/cluster.ini" GAMEPLAY game_mode "$val" ;;
            pvp)      ini_set "$cdir/cluster.ini" GAMEPLAY pvp "$val" ;;
            *) die "不支持的键：$key（可用 name/password/max/mode/pvp）" ;;
        esac
        ok "$key = $val"
    done
    warn "修改配置需要重启实例才会生效：dstctl restart $id"
}
