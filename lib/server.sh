#!/usr/bin/env bash
# =============================================================================
#  server.sh —— 服务端启停、状态、日志
# =============================================================================

[ -n "${_DST_SERVER_LOADED:-}" ] && return 0
_DST_SERVER_LOADED=1

server_bin() {
    local b64="$DST_SERVER_DIR/bin64/dontstarve_dedicated_server_nullrenderer_x64"
    local b32="$DST_SERVER_DIR/bin/dontstarve_dedicated_server_nullrenderer"
    if [ -x "$b64" ]; then echo "$b64"
    elif [ -x "$b32" ]; then echo "$b32"
    else echo ""; fi
}

# 组装运行环境
# 优先挂载外部 glibc 运行时（老系统），并把服务端自带的 lib64/lib32 加进去
server_env_prefix() {
    local rt="$DST_ROOT/runtime"
    local arch_lib="$DST_SERVER_DIR/bin64/lib64"
    [ -d "$arch_lib" ] || arch_lib="$DST_SERVER_DIR/bin/lib32"

    local parts=()
    [ -d "$rt/usr/lib" ] && parts+=("$rt/usr/lib" "$rt/lib")
    [ -d "$arch_lib" ] && parts+=("$arch_lib")
    [ -n "${LD_LIBRARY_PATH:-}" ] && parts+=("$LD_LIBRARY_PATH")

    if [ ${#parts[@]} -gt 0 ]; then
        echo "LD_LIBRARY_PATH=$(IFS=:; echo "${parts[*]}")"
    fi
}

# 启动一个分片
# server_start_shard <实例号> <Master|Caves>
server_start_shard() {
    local id="$1" shard="$2"
    local sess; sess=$(screen_name "$id" "$shard")
    local bin; bin=$(server_bin)
    [ -n "$bin" ] || die "未找到服务端可执行文件，请先执行：dstctl install"

    if screen_exists "$sess"; then
        warn "[$shard] 已在运行（screen: $sess），跳过"
        return 0
    fi

    # 该分片的游戏端口占用检查
    local cdir; cdir=$(cluster_dir "$id")
    local port
    if [ "$shard" = "Master" ]; then
        port=$(ini_get "$cdir/Master/server.ini" NETWORK server_port)
    else
        port=$(ini_get "$cdir/Caves/server.ini" NETWORK server_port)
    fi
    port="${port:-$DEF_MASTER_PORT}"
    if port_in_use "$port"; then
        warn "端口 $port 已被占用，$shard 可能已在运行"
    fi

    local envp; envp=$(server_env_prefix)
    log "启动 $shard（实例 $id，screen: $sess，端口 $port）"
    (
        cd "$DST_SERVER_DIR/bin64" 2>/dev/null || cd "$DST_SERVER_DIR/bin" || exit 1
        [ -n "$envp" ] && export "${envp?}"
        # 必须用绝对路径：screen 执行命令走 $PATH，不会搜索当前目录
        screen -dmS "$sess" "$bin" -conf_dir "DST_${id}" -shard "$shard"
    ) || die "启动 $shard 失败"

    # 秒退检测：给 3 秒，若会话已消失则大概率配置/令牌有问题
    sleep 3
    if ! screen_exists "$sess"; then
        err "[$shard] 启动后立即退出。日志尾部："
        echo "-----"
        tail -n 15 "$cdir/$shard/server_log.txt" 2>/dev/null || echo "（无日志）"
        echo "-----"
        warn "常见原因：令牌为空/错误、配置文件缺失、端口被占用、glibc 过低"
        return 1
    fi
    return 0
}

# server_start [实例号] [master|caves|both]
server_start() {
    local id="${1:-$DST_DEFAULT_ID}" mode="${2:-both}"
    local cdir; cdir=$(cluster_dir "$id")
    [ -d "$cdir" ] || die "存档目录不存在：$cdir（先执行 dstctl cluster init $id）"
    [ -f "$cdir/cluster.ini" ] || die "缺少 cluster.ini，请先执行：dstctl cluster init $id"

    local tok; tok=$(tr -d '[:space:]' < "$cdir/cluster_token.txt" 2>/dev/null)
    if [ -z "$tok" ]; then
        warn "cluster_token.txt 为空，服务端会因令牌校验失败而退出"
        warn "请先执行：dstctl token $id"
        confirm "仍要继续启动？" n || return 1
    fi

    local shard_enabled
    shard_enabled=$(ini_get "$cdir/cluster.ini" SHARD shard_enabled)
    [ "$shard_enabled" = "true" ] || mode="master"

    local failed=0
    case "$mode" in
        master) server_start_shard "$id" Master || failed=1 ;;
        caves)  server_start_shard "$id" Caves  || failed=1 ;;
        both)
            server_start_shard "$id" Master || failed=1
            sleep 2
            server_start_shard "$id" Caves || failed=1
            ;;
        *) die "未知模式：$mode（可选 master|caves|both）" ;;
    esac

    sleep 1
    server_status "$id"
    echo
    log "查看实时日志： dstctl log $id"
    return "$failed"
}

# 优雅关闭
# server_stop [实例号] [是否发公告]
server_stop() {
    local id="${1:-$DST_DEFAULT_ID}" announce="${2:-1}"
    local stopped=0
    for shard in Master Caves; do
        local sess; sess=$(screen_name "$id" "$shard")
        if ! screen_exists "$sess"; then
            continue
        fi
        if [ "$announce" = "1" ]; then
            screen_send_line "$sess" 'c_announce("服务器将在 10 秒后关闭，请及时退出。")'
            sleep 1
        fi
        screen_send_line "$sess" 'c_save()'
        sleep 1
        screen_send_line "$sess" 'c_shutdown(true)'
        log "[$shard] 已发送关闭指令，等待退出..."
        for _ in $(seq 1 20); do
            screen_exists "$sess" || break
            sleep 1
        done
        if screen_exists "$sess"; then
            warn "[$shard] 未在 20 秒内退出，强制结束"
            pkill -f "conf_dir DST_${id}.*-shard $shard" 2>/dev/null || true
            sleep 1
            screen -S "$sess" -X quit 2>/dev/null || true
        fi
        stopped=1
        ok "[$shard] 已停止"
    done
    [ "$stopped" = "0" ] && warn "实例 $id 没有正在运行的分片"
    return 0
}

server_restart() {
    local id="${1:-$DST_DEFAULT_ID}"
    server_stop "$id" 1
    sleep 2
    server_start "$id" both
}

# 状态表格
server_status() {
    local id="${1:-$DST_DEFAULT_ID}"
    local cdir; cdir=$(cluster_dir "$id")
    title "实例 DST_${id} 状态"

    printf '  %-8s %-10s %-8s %-10s\n' "分片" "screen" "进程" "端口"
    printf '  %s\n' "$(printf -- '-%.0s' {1..44})"
    for shard in Master Caves; do
        local sess; sess=$(screen_name "$id" "$shard")
        local port
        if [ "$shard" = "Master" ]; then
            port=$(ini_get "$cdir/Master/server.ini" NETWORK server_port); port="${port:-$DEF_MASTER_PORT}"
        else
            port=$(ini_get "$cdir/Caves/server.ini" NETWORK server_port); port="${port:-$DEF_CAVES_PORT}"
        fi
        local st="未运行" pt="关闭"
        screen_exists "$sess" && st="运行中"
        port_in_use "$port" && pt="监听中"
        printf '  %-8s %-10s %-8s %-10s\n' "$shard" "$st" "$st" "$port ($pt)"
    done

    local ver; ver=$(steam_server_version)
    echo
    printf '  服务端版本 : %s\n' "$ver"
    printf '  存档目录   : %s\n' "$cdir"
    printf '  公网 IP    : %s\n' "$(public_ip)"
}

# 进入某分片的 screen（仅在交互式终端下有效）
server_attach() {
    local id="${1:-$DST_DEFAULT_ID}" shard="${2:-Master}"
    local sess; sess=$(screen_name "$id" "$shard")
    screen_exists "$sess" || die "会话不存在：$sess"
    [ -t 0 ] || die "attach 需要交互式终端"
    exec screen -r "$sess"
}

# 查看日志（服务端日志在 cluster 目录下）
server_log() {
    local id="${1:-$DST_DEFAULT_ID}" shard="${2:-Master}" lines="${3:-60}"
    local cdir; cdir=$(cluster_dir "$id")
    local f="$cdir/$shard/server_log.txt"
    [ -f "$f" ] || die "日志不存在：$f"
    tail -n "$lines" -f "$f"
}
