#!/usr/bin/env bash
# =============================================================================
#  common.sh —— 公共基础库（日志、颜色、交互、路径、screen/端口工具）
#  被 dstctl 与其它 lib/*.sh source
# =============================================================================

# 防止重复 source
[ -n "${_DST_COMMON_LOADED:-}" ] && return 0
_DST_COMMON_LOADED=1

# ---------- 颜色（非 tty 自动关闭） ----------
if [ -t 1 ]; then
    C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'
    C_BLUE=$'\033[36m'; C_GRAY=$'\033[90m'; C_BOLD=$'\033[1m'; C_OFF=$'\033[0m'
else
    C_RED=''; C_GREEN=''; C_YELLOW=''; C_BLUE=''; C_GRAY=''; C_BOLD=''; C_OFF=''
fi

# ---------- 日志 ----------
log()   { printf '%s[信息]%s %s\n' "$C_BLUE"  "$C_OFF" "$*"; }
ok()    { printf '%s[成功]%s %s\n' "$C_GREEN" "$C_OFF" "$*"; }
warn()  { printf '%s[警告]%s %s\n' "$C_YELLOW" "$C_OFF" "$*" >&2; }
err()   { printf '%s[错误]%s %s\n' "$C_RED"   "$C_OFF" "$*" >&2; }
die()   { err "$*"; exit 1; }
title() {
    printf '\n%s%s%s\n' "$C_BOLD" "$(printf '=%.0s' {1..78})" "$C_OFF"
    printf '%s  %s%s\n' "$C_BOLD" "$*" "$C_OFF"
    printf '%s%s%s\n\n' "$C_BOLD" "$(printf '=%.0s' {1..78})" "$C_OFF"
}

# ---------- 交互 ----------
# confirm "提示" [默认y/N]
confirm() {
    local prompt="$1" def="${2:-n}" ans
    if [ "${ASSUME_YES:-0}" = "1" ]; then return 0; fi
    if [ ! -t 0 ]; then
        [ "$def" = "y" ] && return 0 || return 1
    fi
    case "$def" in
        y|Y) prompt="$prompt [Y/n] " ;;
        *)   prompt="$prompt [y/N] " ;;
    esac
    read -r -p "$prompt" ans
    ans="${ans:-$def}"
    [[ "$ans" =~ ^[Yy]$ ]]
}

need_root() {
    [ "$(id -u)" = "0" ] || die "该操作需要 root 权限，请先执行：sudo -i"
}

# ---------- 命令检查 ----------
has_cmd() { command -v "$1" >/dev/null 2>&1; }

require_cmd() {
    local missing=()
    for c in "$@"; do has_cmd "$c" || missing+=("$c"); done
    if [ ${#missing[@]} -gt 0 ]; then
        die "缺少命令：${missing[*]}，请先安装"
    fi
}

# ---------- 目录/文件 ----------
ensure_dir() { [ -d "$1" ] || mkdir -p "$1"; }

# 备份单个文件（带时间戳），不存在则忽略
backup_file() {
    local f="$1"
    [ -f "$f" ] || return 0
    local dst="${f}.bak.$(date +%Y%m%d_%H%M%S)"
    cp -p "$f" "$dst" && log "已备份：$dst"
}

# ---------- screen 会话 ----------
# 注意：screen -ls 即使有会话也返回退出码 1。
# dstctl 开了 set -o pipefail，若直接 `screen -ls | grep` 会把整条管道判为失败，
# 所以这里先把输出取出来、吞掉退出码，只让 grep 决定结果。
screen_exists() {
    local name="$1" out
    out=$(screen -ls 2>/dev/null) || true
    printf '%s\n' "$out" | grep -qE "\.${name}[[:space:]]"
}

# 向会话发送一行命令（回车）
screen_send_line() {
    local sess="$1"; shift
    screen -S "$sess" -p 0 -X stuff "$(printf '%s\r' "$*")" 2>/dev/null || true
}

# ---------- 端口 ----------
# 同样要避免 pipefail 干扰：先取输出，再交给 awk/grep
port_in_use() {
    local p="$1" out
    if has_cmd ss; then
        out=$(ss -tuln 2>/dev/null) || true
    else
        out=$(netstat -tuln 2>/dev/null) || true
    fi
    printf '%s\n' "$out" | awk '{print $5}' | grep -qE "[:.]${p}$"
}

# ---------- 简易 ini 读写 ----------
# ini_get 文件 节 键
ini_get() {
    local file="$1" sec="$2" key="$3"
    awk -F'=' -v sec="[$sec]" -v key="$key" '
        /^\[/ { cur=$0; gsub(/[ \t\r]/,"",cur); next }
        cur==sec && $1 ~ "^[ \t]*"key"[ \t]*$" {
            sub(/^[^=]*=[ \t]*/,""); gsub(/\r$/,""); print; exit
        }' "$file" 2>/dev/null
}

# ini_set 文件 节 键 值
ini_set() {
    local file="$1" sec="$2" key="$3" val="$4"
    [ -f "$file" ] || { printf '[%s]\n%s = %s\n' "$sec" "$key" "$val" > "$file"; return; }
    local tmp; tmp=$(mktemp)
    awk -v sec="[$sec]" -v key="$key" -v val="$val" '
        BEGIN { done=0; insec=0 }
        /^\[/ {
            if (insec && !done) { print key" = "val; done=1 }
            cur=$0; gsub(/[ \t\r]/,"",cur); insec=(cur==sec)
            print; next
        }
        insec && $1 ~ "^[ \t]*"key"[ \t]*$" && !done {
            print key" = "val; done=1; next
        }
        { print }
        END {
            if (!done) {
                if (!insec) print sec
                print key" = "val
            }
        }' "$file" > "$tmp" && mv "$tmp" "$file"
}

# ---------- 杂项 ----------
# 取本机公网 IP（带 1 小时缓存，避免菜单每次刷新都联网）
public_ip() {
    [ -n "${_PUBLIC_IP_CACHE:-}" ] && { echo "$_PUBLIC_IP_CACHE"; return; }

    local cache="$DST_CONF_DIR/.public_ip" ts ip
    if [ -f "$cache" ]; then
        read -r ts ip < "$cache" 2>/dev/null || true
        if [ -n "${ip:-}" ] && [ -n "${ts:-}" ] && \
           [ $(( $(date +%s) - ts )) -lt 3600 ]; then
            _PUBLIC_IP_CACHE="$ip"
            echo "$ip"
            return
        fi
    fi

    for u in https://api.ipify.org https://ifconfig.me/ip https://ipinfo.io/ip; do
        ip=$(curl -fsS --max-time 4 "$u" 2>/dev/null | tr -d '[:space:]')
        [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && break
        ip=""
    done
    if [ -z "$ip" ]; then
        ip=$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}')
    fi
    ip="${ip:-unknown}"

    ensure_dir "$DST_CONF_DIR" 2>/dev/null
    printf '%s %s\n' "$(date +%s)" "$ip" > "$cache" 2>/dev/null || true
    _PUBLIC_IP_CACHE="$ip"
    echo "$ip"
}

# 判断 $1 是否在 $2 这个「空格分隔的词表」里
_in_wordlist() {
    case " $2 " in
        *" $1 "*) return 0 ;;
        *)        return 1 ;;
    esac
}

# 人类可读大小
human_size() {
    local b="$1"
    if   [ "$b" -ge 1073741824 ]; then awk -v b="$b" 'BEGIN{printf "%.2f GB", b/1073741824}'
    elif [ "$b" -ge 1048576 ];    then awk -v b="$b" 'BEGIN{printf "%.2f MB", b/1048576}'
    elif [ "$b" -ge 1024 ];       then awk -v b="$b" 'BEGIN{printf "%.2f KB", b/1024}'
    else echo "$b B"; fi
}
