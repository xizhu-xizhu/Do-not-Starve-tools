#!/usr/bin/env bash
# =============================================================================
#  steam.sh —— SteamCMD 安装与游戏服务端更新
# =============================================================================

[ -n "${_DST_STEAM_LOADED:-}" ] && return 0
_DST_STEAM_LOADED=1

STEAMCMD_URL="https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz"
STEAMCMD_URL_CN="https://media.steampowered.com/installer/steamcmd_linux.tar.gz"

steam_installed() {
    [ -x "$STEAMCMD_DIR/steamcmd.sh" ]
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
    # 32 位版本（如需）
    local src32="$DST_SERVER_DIR/linux32/steamclient.so"
    if [ -f "$src32" ]; then
        ensure_dir "$HOME/.steam/sdk32"
        [ -e "$HOME/.steam/sdk32/steamclient.so" ] || \
            ln -sf "$src32" "$HOME/.steam/sdk32/steamclient.so"
    fi
}

server_installed() {
    [ -d "$DST_SERVER_DIR" ]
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

# 更新/安装游戏服务端（app 343050）
# 用法：steam_update_server [--quiet]
steam_update_server() {
    steam_installed || steam_install
    ensure_dir "$STEAM_DIR"
    local logfile="$DST_LOG_DIR/steam_update_$(date +%Y%m%d_%H%M%S).log"
    ensure_dir "$DST_LOG_DIR"

    log "开始安装/更新饥荒联机版服务端（AppID $DST_APPID），日志：$logfile"
    log "首次安装约需下载 1.5~2 GB，请耐心等待"
    echo

    ( cd "$STEAMCMD_DIR" && ./steamcmd.sh \
        +force_install_dir "$STEAM_DIR" \
        +login anonymous \
        +app_update "$DST_APPID" validate \
        +quit ) 2>&1 | tee "$logfile" | \
        grep --line-buffered -E 'Update|install|Success|Error|error|Downloading|Verifying' || true

    if server_installed; then
        steam_sdk_setup
        ok "服务端已就绪：$DST_SERVER_DIR"
        return 0
    fi
    err "服务端安装失败，请查看日志：$logfile"
    return 1
}

# 显示当前服务端版本
steam_server_version() {
    local f="$DST_SERVER_DIR/version.txt"
    [ -f "$f" ] && cat "$f" || echo "未知"
}
