#!/usr/bin/env bash
# =============================================================================
#  steam.sh —— SteamCMD 安装、游戏服务端版本检测与更新
# =============================================================================

[ -n "${_DST_STEAM_LOADED:-}" ] && return 0
_DST_STEAM_LOADED=1

STEAMCMD_URL="https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz"
STEAMCMD_URL_CN="https://media.steampowered.com/installer/steamcmd_linux.tar.gz"

steam_installed() {
    [ -x "$STEAMCMD_DIR/steamcmd.sh" ]
}

server_installed() {
    [ -d "$DST_SERVER_DIR" ]
}

# 把服务端自带的 steamclient.so 链接到 ~/.steam/sdk64（部分系统需要）
steam_sdk_setup() {
    local src="$DST_SERVER_DIR/linux64/steamclient.so"
    [ -f "$src" ] || src="$DST_SERVER_DIR/steamclient.so"
    [ -f "$src" ] || return 0

    local sdk="$HOME/.steam/sdk64"
    ensure_dir "$sdk"
    if [ ! -e "$sdk/steamclient.so" ]; then
        ln -sf "$src" "$sdk/steamclient.so" && log "已链接 steamclient.so → $sdk"
    fi
    local src32="$DST_SERVER_DIR/linux32/steamclient.so"
    if [ -f "$src32" ]; then
        ensure_dir "$HOME/.steam/sdk32"
        [ -e "$HOME/.steam/sdk32/steamclient.so" ] || \
            ln -sf "$src32" "$HOME/.steam/sdk32/steamclient.so"
    fi
}

# 安装/修复 steamcmd
steam_install() {
    if steam_installed; then
        log "SteamCMD 已安装：$STEAMCMD_DIR"
        return 0
    fi
    ensure_dir "$STEAMCMD_DIR"
    local tmp; tmp=$(mktemp -d)
    local url
    for url in "$STEAMCMD_URL_CN" "$STEAMCMD_URL"; do
        log "下载 SteamCMD: $url"
        if curl -fsSL --retry 3 --connect-timeout 15 -o "$tmp/steamcmd.tar.gz" "$url"; then
            break
        fi
        warn "下载失败，尝试备用地址"
        url=""
    done
    [ -n "$url" ] || die "SteamCMD 下载失败，请检查网络"

    tar -xzf "$tmp/steamcmd.tar.gz" -C "$STEAMCMD_DIR" || die "解压 SteamCMD 失败"
    rm -rf "$tmp"
    chmod +x "$STEAMCMD_DIR/steamcmd.sh" 2>/dev/null
    steam_installed || die "SteamCMD 安装后仍不可用"
    ok "SteamCMD 安装完成"
}

# ---------- 版本检测 ----------

# 本地已安装版本的 buildid
steam_local_buildid() {
    local f="$STEAM_DIR/steamapps/appmanifest_${DST_APPID}.acf"
    [ -f "$f" ] || return 0
    grep -o '"buildid"[[:space:]]*"[0-9]*"' "$f" 2>/dev/null | head -1 | grep -o '[0-9]\+'
}

# 远端最新 buildid（需要联网查询 Steam，约 5~20 秒）
# 注意：输出中可能出现多个 buildid（不同分支），取 public 分支那一段
steam_remote_buildid() {
    steam_installed || return 0
    local out
    out=$( cd "$STEAMCMD_DIR" && \
           ./steamcmd.sh +login anonymous +app_info_update 1 \
                         +app_info_print "$DST_APPID" +quit 2>/dev/null )
    [ -n "$out" ] || return 0

    # 优先抓 "public" 分支下的 buildid
    printf '%s\n' "$out" | awk '
        /"buildid"/ {
            line=$0
            gsub(/[^0-9]/,"",line)
            if (line != "") { last=line }
            if (inpub && line != "") { print line; exit }
        }
        /"public"/ { inpub=1; next }
        END { if (last != "") print last }
    ' | head -1
}

# 是否需要更新
# 返回：0=需要更新  1=已是最新  2=无法检测
steam_check_update() {
    server_installed || return 0      # 没装过当然要装

    local lb rb
    lb=$(steam_local_buildid)
    rb=$(steam_remote_buildid)

    if [ -z "$lb" ] || [ -z "$rb" ]; then
        return 2
    fi
    [ "$lb" = "$rb" ] && return 1 || return 0
}

# 安装/更新游戏服务端
# 用法：steam_update_server [force]
#   force=1 时跳过版本检测，强制校验更新
steam_update_server() {
    local force="${1:-0}"
    steam_installed || steam_install
    ensure_dir "$STEAM_DIR"
    ensure_dir "$DST_LOG_DIR"

    # ---- 先检测，已是最新就不下载 ----
    if [ "$force" != "1" ] && server_installed; then
        local lb rb
        lb=$(steam_local_buildid)
        log "当前本地版本 buildid：${lb:-未知}"
        log "正在向 Steam 查询最新版本（约 10~20 秒）…"
        rb=$(steam_remote_buildid)

        if [ -n "$lb" ] && [ -n "$rb" ]; then
            printf '  Steam 最新版本 buildid：%s\n' "$rb"
            if [ "$lb" = "$rb" ]; then
                echo
                ok "已是最新版本（buildid $lb），无需下载"
                log "如仍要强制校验文件，执行：dstctl update --force"
                return 0
            fi
            echo
            log "发现新版本：$lb → $rb，开始更新"
        else
            echo
            warn "无法获取版本号，改为直接执行校验更新"
        fi
    fi

    # ---- 执行更新 ----
    local logfile="$DST_LOG_DIR/steam_update_$(date +%Y%m%d_%H%M%S).log"
    log "开始安装/更新饥荒联机版服务端（AppID $DST_APPID），日志：$logfile"
    log "首次安装约需下载 1.5~2 GB，请耐心等待"
    echo

    ( cd "$STEAMCMD_DIR" && ./steamcmd.sh \
        +force_install_dir "$STEAM_DIR" \
        +login anonymous \
        +app_update "$DST_APPID" validate \
        +quit ) 2>&1 | tee "$logfile" | \
        grep --line-buffered -E 'Update|install|Success|Error|error|Downloading|Verifying|already' || true

    if server_installed; then
        steam_sdk_setup
        local nb; nb=$(steam_local_buildid)
        ok "服务端已就绪：$DST_SERVER_DIR（buildid ${nb:-未知}）"
        return 0
    fi
    err "服务端安装失败，请查看日志：$logfile"
    return 1
}

# 显示当前服务端版本
steam_server_version() {
    local f="$DST_SERVER_DIR/version.txt"
    if [ -f "$f" ]; then
        echo "$(cat "$f") (buildid $(steam_local_buildid))"
    else
        echo "未知"
    fi
}
