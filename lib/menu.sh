#!/usr/bin/env bash
# =============================================================================
#  menu.sh —— 交互式菜单
#  进入时先选存档（档位 | 房名），进主菜单后可随时 [S] 切换。
#  每个操作结束后都会提示「回车返回菜单」。
# =============================================================================

[ -n "${_DST_MENU_LOADED:-}" ] && return 0
_DST_MENU_LOADED=1

# ---------- 存档（实例）列表 ----------
# 注：instance_ids 定义在 lib/cluster.sh

instance_name() {
    local id="${1:-$DST_DEFAULT_ID}"
    local v; v=$(ini_get "$(cluster_dir "$id")/cluster.ini" NETWORK cluster_name)
    echo "${v:-未命名}"
}

instance_state() {
    local id="${1:-$DST_DEFAULT_ID}" running=""
    server_running "$id" Master && running="地面"
    server_running "$id" Caves  && running="${running:+$running+}洞穴"
    echo "${running:-未运行}"
}

# 渲染存档列表（返回 0 表示至少有一个实例）
instance_list() {
    local ids; ids=$(instance_ids)
    if [ -z "$ids" ]; then
        warn "还没有任何存档，请先创建：dstctl cluster init <编号>"
        return 1
    fi
    printf '  %-4s %-22s %-10s %s\n' "档位" "房名" "状态" "大小"
    printf '  %s\n' "$(printf -- '-%.0s' {1..60})"
    local id
    for id in $ids; do
        local sz; sz=$(du -sh "$(cluster_dir "$id")" 2>/dev/null | awk '{print $1}')
        printf '  %-4s %-22s %-10s %s\n' \
            "$id" "$(instance_name "$id")" "$(instance_state "$id")" "${sz:-0}"
    done
    return 0
}

# 交互选择存档；成功时结果写入 $PICKED_ID
instance_pick() {
    local ids; ids=$(instance_ids)
    if [ -z "$ids" ]; then
        err "没有可用存档"
        if confirm "现在创建一个新存档？" y; then
            cluster_init "1" && PICKED_ID="1" && return 0
        fi
        return 1
    fi

    local count; count=$(echo "$ids" | wc -l)
    if [ "$count" -eq 1 ] && [ "${FORCE_PICK:-0}" != "1" ]; then
        PICKED_ID="$ids"
        return 0
    fi

    while true; do
        echo
        printf '%s请选择存档%s\n' "$C_BOLD" "$C_OFF"
        instance_list
        printf '  %-4s %s\n' "99" "创建新存档"
        printf '  %-4s %s\n' "0"  "返回"
        echo
        local sel
        read -r -p "输入档位 [$DST_DEFAULT_ID]: " sel || return 1
        sel="${sel:-$DST_DEFAULT_ID}"

        case "$sel" in
            0) return 1 ;;
            99)
                local max=0 id
                for id in $ids; do [ "$id" -gt "$max" ] && max=$id; done
                if cluster_init "$((max + 1))"; then
                    PICKED_ID="$((max + 1))"
                    return 0
                fi
                ;;
            *)
                if echo "$ids" | grep -qx "$sel"; then
                    PICKED_ID="$sel"
                    return 0
                fi
                warn "无效档位：$sel"
                ;;
        esac
    done
}

# ---------- 界面 ----------

menu_header() {
    local id="$1" ver name state
    ver=$(steam_server_version)
    name=$(instance_name "$id")
    state=$(instance_state "$id")
    printf '\n'
    printf '%s%s%s\n' "$C_BLUE" "$(printf '=%.0s' {1..78})" "$C_OFF"
    printf '%s   饥荒联机版 · 云服务器管理工具 (dstctl)%s\n' "$C_BOLD" "$C_OFF"
    printf '%s%s%s\n' "$C_BLUE" "$(printf '=%.0s' {1..78})" "$C_OFF"
    printf '  当前存档 %sDST_%s%s  「%s」  %s\n' "$C_GREEN" "$id" "$C_OFF" "$name" "$state"
    printf '  服务端版本 %s   公网 IP %s\n' "$ver" "$(public_ip)"
    printf '%s%s%s\n' "$C_BLUE" "$(printf '=%.0s' {1..78})" "$C_OFF"
    printf '  %s[1] 启动%s   %s[2] 更新游戏%s   %s[3] 查看状态%s   %s[4] 关闭%s\n' \
        "$C_GREEN" "$C_OFF" "$C_YELLOW" "$C_OFF" "$C_BLUE" "$C_OFF" "$C_RED" "$C_OFF"
    printf '  %s[5] 配置%s   %s[6] 备份%s   %s[7] 恢复%s   %s[8] 日志%s   %s[9] 环境检测%s\n' \
        "$C_BLUE" "$C_OFF" "$C_BLUE" "$C_OFF" "$C_BLUE" "$C_OFF" "$C_GRAY" "$C_OFF" "$C_GRAY" "$C_OFF"
    printf '  %s[S] 切换存档%s   %s[C] 创建存档%s   %s[D] 删除存档%s   %s[q] 退出%s\n' \
        "$C_GREEN" "$C_OFF" "$C_GREEN" "$C_OFF" "$C_RED" "$C_OFF" "$C_GRAY" "$C_OFF"
    printf '%s%s%s\n\n' "$C_BLUE" "$(printf '=%.0s' {1..78})" "$C_OFF"
}

menu_pause() {
    # 注意：bash 的 read -p 把提示写到 stderr，若重定向 stderr 提示就没了，
    # 所以这里用 printf 显式输出提示。
    printf '\n—— 按回车返回菜单 ——'
    read -r _ 2>/dev/null || true
    printf '\n'
}

# 修改房间配置（含令牌）
menu_config() {
    local id="$1"
    cluster_show "$id"
    echo
    if confirm "要修改房间设置吗？" n; then
        local n p m md
        local cur; cur=$(cluster_dir "$id")
        read -r -p "房间名 [$(ini_get "$cur/cluster.ini" NETWORK cluster_name)]: " n
        read -r -p "密码（留空不改）: " p
        read -r -p "最大人数 [$(ini_get "$cur/cluster.ini" GAMEPLAY max_players)]: " m
        read -r -p "模式 survival/endless/wilderness [$(ini_get "$cur/cluster.ini" GAMEPLAY game_mode)]: " md
        local args=()
        [ -n "$n" ]  && args+=("name=$n")
        [ -n "$p" ]  && args+=("password=$p")
        [ -n "$m" ]  && args+=("max=$m")
        [ -n "$md" ] && args+=("mode=$md")
        [ ${#args[@]} -gt 0 ] && cluster_set "$id" "${args[@]}"
        warn "需要重启该存档才会生效"
    fi

    local cdir; cdir=$(cluster_dir "$id")
    local tok; tok=$(tr -d '[:space:]' < "$cdir/cluster_token.txt" 2>/dev/null)
    [ -z "$tok" ] && printf '\n%s当前令牌：未配置%s\n' "$C_RED" "$C_OFF"
    if confirm "要填写/更新科雷令牌吗？" n; then
        local t
        read -r -p "粘贴令牌（pds-g^...）: " t
        t=$(printf '%s' "$t" | tr -d '[:space:]')
        if [ -n "$t" ]; then
            printf '%s' "$t" > "$cdir/cluster_token.txt"
            chmod 600 "$cdir/cluster_token.txt"
            ok "令牌已保存"
        else
            warn "内容为空，已跳过"
        fi
    fi
}

# ---------- 主循环 ----------

menu_loop() {
    local id="${1:-}"

    if [ -z "$id" ]; then
        FORCE_PICK=0 instance_pick || return 0
        id="$PICKED_ID"
    fi

    local choice
    while true; do
        menu_header "$id"
        read -r -p "请输入编号: " choice || break
        case "$choice" in
            1)  echo; server_start "$id" both;                 menu_pause ;;
            2)  echo; steam_update_server;                     menu_pause ;;
            3)  server_status "$id";                            menu_pause ;;
            4)
                echo
                if confirm "确认关闭存档 DST_${id}（会先公告并保存）？" y; then
                    server_stop "$id" 1
                fi
                menu_pause
                ;;
            5)  menu_config "$id";                              menu_pause ;;
            6)  backup_create "$id"; backup_list;               menu_pause ;;
            7)
                backup_list
                echo
                read -r -p "输入要恢复的备份名（回车取消）: " bf
                if [ -n "$bf" ]; then
                    backup_restore "$id" "$DST_BACKUP_DIR/$bf"
                else
                    log "已取消"
                fi
                menu_pause
                ;;
            8)
                local cdir; cdir=$(cluster_dir "$id")
                if [ -f "$cdir/Master/server_log.txt" ]; then
                    tail -n 40 "$cdir/Master/server_log.txt"
                else
                    warn "暂无日志（服务端可能未启动过）"
                fi
                menu_pause
                ;;
            9)  env_report;                                     menu_pause ;;
            s|S) FORCE_PICK=1 instance_pick && id="$PICKED_ID" ;;
            c|C)
                PICKED_ID=""
                cluster_create_wizard
                [ -n "${PICKED_ID:-}" ] && id="$PICKED_ID"
                menu_pause
                ;;
            d|D)
                if FORCE_PICK=1 instance_pick; then
                    local _target="$PICKED_ID"
                    if cluster_delete "$_target"; then
                        # 删掉的正好是当前存档，就重新选一个
                        if [ ! -d "$(cluster_dir "$id")" ]; then
                            warn "当前存档已被删除，请重新选择"
                            if FORCE_PICK=1 instance_pick; then
                                id="$PICKED_ID"
                            else
                                break
                            fi
                        fi
                    fi
                fi
                menu_pause
                ;;
            q|Q|exit) break ;;
            *)
                warn "无效输入：$choice（有效：1-9 / S / C / D / q）"
                sleep 1
                menu_pause
                ;;
        esac
    done
}
