#!/usr/bin/env bash
# =============================================================================
#  env.sh —— 系统检测、依赖安装、swap、glibc 运行时检查
# =============================================================================

[ -n "${_DST_ENV_LOADED:-}" ] && return 0
_DST_ENV_LOADED=1

OS_ID=""; OS_VER=""; OS_FAMILY=""; OS_PRETTY=""

env_detect() {
    if [ -r /etc/os-release ]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        OS_ID="${ID:-unknown}"
        OS_VER="${VERSION_ID:-}"
        OS_PRETTY="${PRETTY_NAME:-$OS_ID $OS_VER}"
    else
        OS_ID="unknown"; OS_VER=""; OS_PRETTY="unknown"
    fi

    case "$OS_ID" in
        centos|rhel|rocky|almalinux|fedora|opencloudos|anolis|tencentos)
            OS_FAMILY="rhel" ;;
        ubuntu|debian|linuxmint|deepin|kali)
            OS_FAMILY="debian" ;;
        *)
            if has_cmd yum || has_cmd dnf; then OS_FAMILY="rhel"
            elif has_cmd apt-get; then OS_FAMILY="debian"
            else OS_FAMILY="unknown"; fi ;;
    esac
}

# 安装系统依赖
env_install_deps() {
    env_detect
    local pkgs=()
    case "$OS_FAMILY" in
        rhel)
            local pm="yum"; has_cmd dnf && pm="dnf"
            pkgs=(tar xz wget curl screen unzip binutils glibc libstdc++ libcurl)
            # steamcmd 需要 32 位运行库
            if [ "$(uname -m)" = "x86_64" ]; then
                pkgs+=(glibc.i686 libstdc++.i686 libcurl.i686)
            fi
            log "使用 $pm 安装依赖：${pkgs[*]}"
            $pm install -y "${pkgs[@]}" >/dev/null 2>&1 || {
                warn "部分 32 位依赖安装失败（若服务端为 64 位可忽略）"
            }
            ;;
        debian)
            export DEBIAN_FRONTEND=noninteractive
            pkgs=(tar xz-utils wget curl screen unzip binutils)
            log "使用 apt-get 安装依赖：${pkgs[*]}"
            apt-get update -qq >/dev/null 2>&1 || true
            apt-get install -y -qq "${pkgs[@]}" >/dev/null 2>&1 || \
                warn "部分依赖安装失败"
            if [ "$(uname -m)" = "x86_64" ]; then
                apt-get install -y -qq lib32gcc-s1 >/dev/null 2>&1 || \
                    apt-get install -y -qq lib32gcc1 >/dev/null 2>&1 || \
                    warn "32 位运行库 lib32gcc 安装失败（64 位服务端可忽略）"
            fi
            ;;
        *)
            warn "未识别的发行版，跳过依赖安装，请手动确保 tar/xz/curl/screen 已安装"
            ;;
    esac
    ok "依赖检查完成"
}

# 内存小于 2G 时自动加 swap
env_setup_swap() {
    local mem_mb swap_mb need_mb=2048 want_mb=4096
    mem_mb=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
    swap_mb=$(awk '/SwapTotal/{print int($2/1024)}' /proc/meminfo)

    if [ "$mem_mb" -ge "$need_mb" ]; then
        log "内存 ${mem_mb}MB，无需 swap"
        return 0
    fi
    if [ "$swap_mb" -gt 0 ]; then
        log "已存在 swap ${swap_mb}MB，跳过"
        return 0
    fi

    local size=2G
    [ "$mem_mb" -lt 1024 ] && size=2G || size=1G
    log "内存仅 ${mem_mb}MB，尝试创建 ${size} swap"

    if [ -f /swapfile ]; then
        warn "/swapfile 已存在但未启用，尝试启用"
        swapon /swapfile 2>/dev/null && return 0
        rm -f /swapfile
    fi

    if ! fallocate -l "$size" /swapfile 2>/dev/null; then
        dd if=/dev/zero of=/swapfile bs=1M count=$(( ${size%G} * 1024 )) status=none 2>/dev/null || {
            warn "swap 创建失败，跳过（可能影响小内存机器稳定性）"
            return 0
        }
    fi
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null 2>&1 && swapon /swapfile 2>/dev/null || {
        warn "swap 启用失败，跳过"; rm -f /swapfile; return 0; }

    if ! grep -q '^/swapfile' /etc/fstab 2>/dev/null; then
        backup_file /etc/fstab
        echo '/swapfile none swap sw 0 0' >> /etc/fstab
    fi
    ok "swap 已启用：$(free -h | awk '/Swap/{print $2}')"
}

# glibc 版本，例如 2.17
env_glibc_version() {
    ldd --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+$' | head -1
}

# 比较版本：ver_lt 2.17 2.28 → 0(真)
ver_lt() {
    [ "$1" = "$2" ] && return 1
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" = "$1" ]
}

# 检查游戏服务端所需的 glibc；过旧时提示运行时方案
env_check_glibc() {
    local cur need="2.28"
    cur=$(env_glibc_version)
    [ -z "$cur" ] && { warn "无法检测 glibc 版本"; return 0; }

    if ! ver_lt "$cur" "$need"; then
        ok "glibc ${cur} 满足要求（>= ${need}）"
        return 0
    fi

    warn "当前 glibc ${cur} 低于游戏服务端要求的 ${need}"
    warn "（CentOS 7 自带 2.17，新版饥荒服务端会报 GLIBC_2.28 not found）"
    echo
    echo "可选方案："
    echo "  A. 换用 Ubuntu 20.04+ / Debian 11+ 系统（推荐，最省事）"
    echo "  B. 使用外部 glibc 运行时：把运行时压缩包放到 \$DST_ROOT/runtime.tar.xz"
    echo "     然后执行  dstctl runtime install"
    echo
    return 1
}

# 安装外部 glibc 运行时（解压到 $DST_ROOT/runtime）
env_install_runtime() {
    local tar="$DST_ROOT/runtime.tar.xz"
    local dir="$DST_ROOT/runtime"
    if [ ! -f "$tar" ]; then
        die "未找到 $tar，请先把 glibc 运行时压缩包放到该路径"
    fi
    ensure_dir "$dir"
    log "解压运行时到 $dir"
    tar -xJf "$tar" -C "$dir" || die "解压失败"
    ok "运行时已就绪：$dir"
    warn "启动服务端时会自动设置 LD_LIBRARY_PATH=$dir/usr/lib"
}

# 环境自检总览
env_report() {
    env_detect
    title "环境检测"
    printf '  系统      : %s\n' "$OS_PRETTY"
    printf '  内核      : %s\n' "$(uname -r)"
    printf '  架构      : %s\n' "$(uname -m)"
    printf '  CPU       : %s 核\n' "$(nproc)"
    printf '  内存      : %s\n' "$(free -h | awk '/Mem/{print $2}')"
    printf '  Swap      : %s\n' "$(free -h | awk '/Swap/{print $2}')"
    printf '  磁盘(/ )  : %s\n' "$(df -h / | awk 'NR==2{print $4" 可用 / "$2}')"
    printf '  glibc     : %s\n' "$(env_glibc_version)"
    printf '  公网 IP   : %s\n' "$(public_ip)"
    echo
}
