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

# 某分片真实服务端进程的 pid（排除 SCREEN 外壳进程）
server_pid() {
    local id="$1" shard="$2" p
    for p in $(pgrep -f -- "-conf_dir DST_${id} -shard ${shard}" 2>/dev/null); do
        case "$(cat "/proc/$p/comm" 2>/dev/null)" in
            dontstarve*|*nullrenderer*) echo "$p"; return 0 ;;
        esac
    done
    return 1
}

server_running() { server_pid "$1" "$2" >/dev/null 2>&1; }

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

    # 秒退检测：给 5 秒，进程不在则大概率配置/令牌有问题
    sleep 5
    if ! server_running "$id" "$shard"; then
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

    # 本地存档导入后模组配置可能在 Master/ 里，服务端只读集群根目录
    cluster_sync_modoverrides "$id"

    # 多开时自动错开端口（冲突才改，改完会提示）
    cluster_auto_ports "$id" || true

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

# 关闭单个分片：等进程自己存盘退出，绝不提前强杀
server_stop_shard() {
    local id="$1" shard="$2" announce="$3"
    local sess; sess=$(screen_name "$id" "$shard")
    local pid; pid=$(server_pid "$id" "$shard")

    if [ -z "$pid" ]; then
        warn "[$shard] 未在运行"
        screen_exists "$sess" && screen -S "$sess" -X quit 2>/dev/null || true
        return 0
    fi

    log "[$shard] 正在关闭（pid $pid），等待存档写入磁盘…"
    if [ "$announce" = "1" ]; then
        screen_send_line "$sess" 'c_announce("服务器将在 10 秒后关闭，请及时退出。")'
        sleep 2
    fi
    # c_shutdown(true) 内部自带存档；不要再额外发 c_save，避免两次写盘打架
    screen_send_line "$sess" 'c_shutdown(true)'

    local i
    for i in $(seq 1 90); do
        kill -0 "$pid" 2>/dev/null || break
        [ $((i % 5)) -eq 0 ] && printf '.'
        sleep 1
    done
    [ $((i % 5)) -ne 0 ] && [ "$i" -gt 1 ] && printf '\n'

    if kill -0 "$pid" 2>/dev/null; then
        echo
        warn "[$shard] 90 秒未退出，改发 SIGTERM（仍不中断写盘）"
        kill -TERM "$pid" 2>/dev/null || true
        for i in $(seq 1 20); do
            kill -0 "$pid" 2>/dev/null || break
            sleep 1
        done
    fi
    if kill -0 "$pid" 2>/dev/null; then
        warn "[$shard] SIGTERM 无效，强制结束（可能导致存档回滚）"
        kill -KILL "$pid" 2>/dev/null || true
        sleep 1
    fi

    screen_exists "$sess" && screen -S "$sess" -X quit 2>/dev/null || true
    ok "[$shard] 已停止"
}

# 优雅关闭
# server_stop [实例号] [是否发公告]
server_stop() {
    local id="${1:-$DST_DEFAULT_ID}" announce="${2:-1}"
    local any=0 shard
    for shard in Master Caves; do
        if server_running "$id" "$shard" || screen_exists "$(screen_name "$id" "$shard")"; then
            server_stop_shard "$id" "$shard" "$announce"
            any=1
        fi
    done
    if [ "$any" = "0" ]; then
        warn "存档 DST_${id} 没有正在运行的分片"
    fi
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
        local st="未运行" pr="未运行" pt="关闭"
        screen_exists "$sess" && st="运行中"
        server_running "$id" "$shard" && pr="运行中"
        port_in_use "$port" && pt="监听中"
        printf '  %-8s %-10s %-8s %-10s\n' "$shard" "$st" "$pr" "$port ($pt)"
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
