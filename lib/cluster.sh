#!/usr/bin/env bash
# =============================================================================
#  cluster.sh —— 存档/集群初始化、令牌、房间与分片配置
# =============================================================================

[ -n "${_DST_CLUSTER_LOADED:-}" ] && return 0
_DST_CLUSTER_LOADED=1

# 列出所有已初始化的实例号（存在 Cluster_1/cluster.ini）
instance_ids() {
    local d id
    for d in "$KLEI_DIR"/DST_*; do
        [ -d "$d/Cluster_1" ] || continue
        [ -f "$d/Cluster_1/cluster.ini" ] || continue
        id="${d##*/DST_}"
        [[ "$id" =~ ^[0-9]+$ ]] && echo "$id"
    done | sort -n
}

# 在其它存档里找一个非空令牌，输出 "档位 路径"
cluster_token_source() {
    local exclude="$1" d id
    for d in "$KLEI_DIR"/DST_*; do
        [ -d "$d/Cluster_1" ] || continue
        id="${d##*/DST_}"
        [ "$id" = "$exclude" ] && continue
        if [ -s "$d/Cluster_1/cluster_token.txt" ]; then
            printf '%s %s\n' "$id" "$d/Cluster_1/cluster_token.txt"
            return 0
        fi
    done
    return 1
}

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

# 注意：不生成 leveldataoverride.lua。
# DST 会校验该文件的结构，空表（return {}）会直接报
# "Level data override is invalid!" 并让分片启动失败。
# 不提供该文件时，游戏自动使用默认世界；需要自定义时由用户
# 把自己存档里的同名文件复制进来。
cluster_gen_world() {
    :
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

    # 令牌：默认沿用其它存档的（同一个科雷令牌可以开多个存档）
    if [ ! -f "$cdir/cluster_token.txt" ]; then
        : > "$cdir/cluster_token.txt"
    fi
    if [ ! -s "$cdir/cluster_token.txt" ]; then
        local src_info src_id src_path
        if src_info=$(cluster_token_source "$id"); then
            src_id="${src_info%% *}"
            src_path="${src_info#* }"
            cp "$src_path" "$cdir/cluster_token.txt"
            chmod 600 "$cdir/cluster_token.txt"
            ok "已沿用存档 DST_${src_id} 的令牌作为默认值"
            if [ -t 0 ] && confirm "要改成别的令牌吗？" n; then
                cluster_set_token "$id"
            fi
        fi
    fi

    # 不预建 modoverrides.lua：
    # 没有模组的存档本来就没有这个文件，服务端缺失时按「全部禁用」处理即可。
    # 真正添加模组时（dstctl mod add）才按需创建，避免空文件造成误解。

    # 管理/白/黑名单占位
    : >> "$cdir/adminlist.txt"
    : >> "$cdir/whitelist.txt"
    : >> "$cdir/blocklist.txt"

    ok "实例配置已生成：$cdir"

    if [ ! -s "$cdir/cluster_token.txt" ]; then
        echo
        warn "还没有令牌，启动前需要填一个"
        echo "  获取地址：https://accounts.klei.com/account/game/servers"
        echo "  命令：    dstctl token $id"
    fi

    cluster_import_hint "$id"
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

# 新建存档后，引导用户把本地存档搬上来
cluster_import_hint() {
    local id="$1" cdir
    cdir=$(cluster_dir "$id")

    title "存档 DST_${id} 已创建"

    cat <<EOF
  服务器上的目标目录（已经建好，现在是空的骨架）：

    $cdir/
      ├── Master/        ← 把本地 Master 文件夹整个复制进来
      ├── Caves/         ← 把本地 Caves 文件夹整个复制进来
      └── cluster.ini    ← 把本地 cluster.ini 复制进来

  ── 本地存档在哪 ──────────────────────────────────────────────
  找名字叫 Cluster_1 的那个文件夹：

    Windows : 文档\\Klei\\DoNotStarveTogether\\Cluster_1
              或  Steam\\userdata\\<你的数字ID>\\322330\\Cluster_1
    macOS   : ~/Documents/Klei/DoNotStarveTogether/Cluster_1

  ── 怎么传上来 ────────────────────────────────────────────────
  用 WinSCP / FileZilla 连服务器，把 Master、Caves 两个文件夹和
  cluster.ini 一起拖到：

    $cdir/

  遇到同名文件选择「覆盖」。

  ── 传完之后 ──────────────────────────────────────────────────
  1) 填令牌：菜单 [5] 配置，或命令
       dstctl token $id
     （如果本地存档里已经带了 cluster_token.txt，可跳过）

  2) 模组配置（有模组才需要）：
     你本地是 Cluster_1/Master/modoverrides.lua 和 Caves/modoverrides.lua，
     但专用服务器只读【集群根目录】的那一份，
     所以要把它放到：
       $cdir/modoverrides.lua
     不要放回 Master/ 里，否则服务端读不到，会显示 No mods registered。
     （启动时 dstctl 会自动帮你从 Master/ 上移一次）

  3) 如果这不是第一个存档，先改端口避免冲突：
       $cdir/Master/server.ini    server_port = 11001
       $cdir/Caves/server.ini     server_port = 11002
     每多开一个存档，端口顺延 +2，安全组也要对应放通。
     （启动时 dstctl 也会自动检测冲突并改）

  4) 启动：菜单 [1] 启动，或
       dstctl start $id

  注意：cluster.ini 会覆盖你刚填的房间名/密码/人数，传完记得核对。
EOF
}

# 交互式新建存档（菜单 [C] 使用）
cluster_create_wizard() {
    local ids max=0 id new n
    ids=$(instance_ids)
    for id in $ids; do [ "$id" -gt "$max" ] && max=$id; done
    new=$((max + 1))

    echo
    printf '  已有存档：%s\n' "${ids:-（无）}"
    read -r -p "新存档档位号 [$new]: " n
    n="${n:-$new}"

    if ! [[ "$n" =~ ^[0-9]+$ ]]; then
        warn "档位号必须是数字"
        return 1
    fi
    if echo "$ids" | grep -qx "$n"; then
        warn "档位 $n 已存在"
        confirm "要覆盖重建它的配置文件吗？" n || return 1
    fi

    cluster_init "$n" || return 1
    echo
    if confirm "现在就切换到存档 $n 吗？" y; then
        PICKED_ID="$n"
        return 0
    fi
    return 1
}

# 判断一个 lua 文件是否只是空表 return {}
_lua_is_empty_table() {
    local f="$1"
    [ -f "$f" ] || return 1
    local s
    s=$(tr -d '[:space:]' < "$f" 2>/dev/null)
    [ -z "$s" ] && return 0
    [ "$s" = "return{}" ] && return 0
    return 1
}

# 本地存档导入后，模组配置常被放在 Master/ 里，但专用服务器只读集群根目录。
# 这里自动上移，避免「复制了存档但模组不生效」。
cluster_sync_modoverrides() {
    local id="$1" cdir
    cdir=$(cluster_dir "$id")
    [ -d "$cdir" ] || return 0

    local root="$cdir/modoverrides.lua"
    local src="$cdir/Master/modoverrides.lua"

    # 根目录已有且不是空表 → 不动
    if [ -f "$root" ] && ! _lua_is_empty_table "$root"; then
        return 0
    fi
    [ -f "$src" ] || return 0
    # Master/ 里那份也是空的就没意义
    _lua_is_empty_table "$src" && return 0

    mv -f "$src" "$root"
    warn "模组配置原本在 Master/ 里（客户端布局），服务端只读集群根目录"
    warn "已自动移动到：$root"
    return 0
}

# 多开时自动错开端口：与本机其它存档或已监听端口冲突就顺延
# 返回 0 表示做了修改
cluster_auto_ports() {
    local id="$1"
    local cdir; cdir=$(cluster_dir "$id")
    [ -f "$cdir/Master/server.ini" ] || return 1

    local mport cport
    mport=$(ini_get "$cdir/Master/server.ini" NETWORK server_port); mport="${mport:-10999}"
    cport=$(ini_get "$cdir/Caves/server.ini"  NETWORK server_port); cport="${cport:-11000}"

    # 其它存档占用的游戏端口
    local used=" " d oid p
    for d in "$KLEI_DIR"/DST_*; do
        [ -d "$d/Cluster_1" ] || continue
        oid="${d##*/DST_}"
        [ "$oid" = "$id" ] && continue
        for p in $(ini_get "$d/Cluster_1/Master/server.ini" NETWORK server_port) \
                 $(ini_get "$d/Cluster_1/Caves/server.ini"  NETWORK server_port); do
            [ -n "$p" ] && used="$used$p "
        done
    done

    local conflict=0
    _in_wordlist "$mport" "$used" && conflict=1
    _in_wordlist "$cport" "$used" && conflict=1
    [ "$mport" = "$cport" ] && conflict=1
    port_in_use "$mport" && conflict=1
    port_in_use "$cport" && conflict=1
    [ "$conflict" = "0" ] && return 1

    # 在 10800-12000 里找一对相邻空闲端口
    local base
    for ((base = 10800; base < 12000; base += 2)); do
        _in_wordlist "$base"        "$used" && continue
        _in_wordlist "$((base+1))"  "$used" && continue
        port_in_use "$base"         && continue
        port_in_use "$((base+1))"   && continue
        break
    done
    if [ "$base" -ge 12000 ]; then
        warn "10800-12000 段没有空闲端口对了，请手动改 $cdir/*/server.ini"
        return 1
    fi

    # 本实例序号，用来错开 Steam 的辅助端口
    local idx=0 n
    for n in $(instance_ids); do
        [ "$n" = "$id" ] && break
        idx=$((idx + 1))
    done

    ini_set "$cdir/Master/server.ini" NETWORK server_port "$base"
    ini_set "$cdir/Caves/server.ini"  NETWORK server_port "$((base + 1))"
    ini_set "$cdir/Master/server.ini" STEAM master_server_port  "$((27018 + idx * 2))"
    ini_set "$cdir/Caves/server.ini"  STEAM master_server_port  "$((27019 + idx * 2))"
    ini_set "$cdir/Master/server.ini" STEAM authentication_port "$((8768 + idx * 2))"
    ini_set "$cdir/Caves/server.ini"  STEAM authentication_port "$((8769 + idx * 2))"

    warn "检测到端口冲突，已自动错开：地面 $base / 洞穴 $((base + 1))"
    warn "请在云安全组放通 UDP $base-$((base + 1))（或直接放通 10800-12000）"
    return 0
}

# 删除存档（可选先备份）
cluster_delete() {
    local id="$1"
    [[ "$id" =~ ^[0-9]+$ ]] || { warn "档位号必须是数字"; return 1; }

    local cdir; cdir=$(cluster_dir "$id")
    [ -d "$cdir" ] || { warn "存档 DST_${id} 不存在"; return 1; }

    title "删除存档 DST_${id}"
    cluster_show "$id"
    echo
    warn "将删除整个目录：${KLEI_DIR}/DST_${id}"
    warn "里面的存档、配置、日志会一并删除，且不可恢复"
    echo
    if ! confirm "确认删除？" n; then
        log "已取消"
        return 1
    fi

    if confirm "删除前先备份一份到 $DST_BACKUP_DIR ？" y; then
        backup_create "$id"
    fi

    if server_running "$id" Master || server_running "$id" Caves; then
        log "先关闭正在运行的分片…"
        server_stop "$id" 1
    fi

    rm -rf "${KLEI_DIR:?}/DST_${id}" || { err "删除失败"; return 1; }
    ok "存档 DST_${id} 已删除"
    return 0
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
