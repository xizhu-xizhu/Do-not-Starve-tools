#!/usr/bin/env bash
# =============================================================================
#  menu.sh —— 交互式菜单（对应原脚本的 [1]~[8] 功能）
# =============================================================================

[ -n "${_DST_MENU_LOADED:-}" ] && return 0
_DST_MENU_LOADED=1

menu_header() {
    local id="$1" ver
    ver=$(steam_server_version)
    clear 2>/dev/null || true
    printf '%s%s%s\n' "$C_BLUE" "$(printf '=%.0s' {1..78})" "$C_OFF"
    printf '%s   饥荒联机版 · 云服务器管理工具 (dstctl)%s\n' "$C_BOLD" "$C_OFF"
    printf '%s%s%s\n' "$C_BLUE" "$(printf '=%.0s' {1..78})" "$C_OFF"
    printf '  实例 DST_%s   服务端版本 %s   公网 IP %s\n' "$id" "$ver" "$(public_ip)"
    printf '%s%s%s\n' "$C_BLUE" "$(printf '=%.0s' {1..78})" "$C_OFF"
    printf '  %s[1] 启动%s   %s[2] 更新游戏%s   %s[3] 查看状态%s   %s[4] 关闭%s\n' \
        "$C_GREEN" "$C_OFF" "$C_YELLOW" "$C_OFF" "$C_BLUE" "$C_OFF" "$C_RED" "$C_OFF"
    printf '  %s[5] 配置%s   %s[6] 模组%s       %s[7] 备份%s       %s[8] 恢复%s\n' \
        "$C_BLUE" "$C_OFF" "$C_BLUE" "$C_OFF" "$C_BLUE" "$C_OFF" "$C_BLUE" "$C_OFF"
    printf '  %s[9] 日志%s   %s[0] 环境检测%s   %s[q] 退出%s\n' \
        "$C_GRAY" "$C_OFF" "$C_GRAY" "$C_OFF" "$C_GRAY" "$C_OFF"
    printf '%s%s%s\n\n' "$C_BLUE" "$(printf '=%.0s' {1..78})" "$C_OFF"
}

menu_loop() {
    local id="${1:-$DST_DEFAULT_ID}"
    local choice
    while true; do
        menu_header "$id"
        read -r -p "请输入编号: " choice || break
        case "$choice" in
            1)
                echo
                server_start "$id" both
                ;;
            2)
                echo
                steam_update_server
                ;;
            3)
                server_status "$id"
                ;;
            4)
                echo
                server_stop "$id" 1
                ;;
            5)
                cluster_show "$id"
                echo
                read -r -p "要修改吗？(y/N) " yn
                if [[ "$yn" =~ ^[Yy]$ ]]; then
                    local n p m
                    read -r -p "房间名 [$(ini_get "$(cluster_dir "$id")/cluster.ini" NETWORK cluster_name)]: " n
                    read -r -p "密码（留空不改）: " p
                    read -r -p "最大人数 [$(ini_get "$(cluster_dir "$id")/cluster.ini" GAMEPLAY max_players)]: " m
                    local args=()
                    [ -n "$n" ] && args+=("name=$n")
                    [ -n "$p" ] && args+=("password=$p")
                    [ -n "$m" ] && args+=("max=$m")
                    [ ${#args[@]} -gt 0 ] && cluster_set "$id" "${args[@]}"
                fi

                # 令牌单独处理：启动失败最常见的原因就是令牌为空/错误
                local cdir; cdir=$(cluster_dir "$id")
                local cur; cur=$(tr -d '[:space:]' < "$cdir/cluster_token.txt" 2>/dev/null)
                if [ -z "$cur" ]; then
                    printf '\n%s当前令牌：未配置%s\n' "$C_RED" "$C_OFF"
                fi
                read -r -p "要填写/更新科雷令牌吗？(y/N) " yt
                if [[ "$yt" =~ ^[Yy]$ ]]; then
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
                ;;
            6)
                mods_list
                echo
                read -r -p "输入 a<ID> 添加 / d<ID> 删除 / 回车返回: " act
                case "$act" in
                    a*) mods_add "${act#a}" ;;
                    d*) mods_remove "${act#d}" ;;
                    *) ;;
                esac
                ;;
            7)
                backup_create "$id"
                backup_list
                ;;
            8)
                backup_list
                read -r -p "输入要恢复的备份名（回车取消）: " bf
                [ -n "$bf" ] && backup_restore "$id" "$DST_BACKUP_DIR/$bf"
                ;;
            9)
                local cdir; cdir=$(cluster_dir "$id")
                if [ -f "$cdir/Master/server_log.txt" ]; then
                    tail -n 40 "$cdir/Master/server_log.txt"
                else
                    warn "暂无日志（服务端可能未启动过）"
                fi
                read -r -p "回车继续..." _
                ;;
            0)
                env_report
                read -r -p "回车继续..." _
                ;;
            q|Q|exit)
                break
                ;;
            *)
                warn "无效输入：$choice"
                sleep 1
                ;;
        esac
        echo
        read -r -p "回车返回菜单..." _ 2>/dev/null || true
    done
}
