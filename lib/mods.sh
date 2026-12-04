#!/usr/bin/env bash
# =============================================================================
#  mods.sh —— 模组管理
# =============================================================================

[ -n "${_DST_MODS_LOADED:-}" ] && return 0
_DST_MODS_LOADED=1

mods_setup_file() {
    echo "$DST_SERVER_DIR/mods/dedicated_server_mods_setup.lua"
}

mods_overrides_file() {
    echo "$(cluster_dir "${1:-$DST_DEFAULT_ID}")/modoverrides.lua"
}

# 列出已启用的 mod
mods_list() {
    local f; f=$(mods_setup_file)
    title "已启用模组"
    if [ ! -f "$f" ]; then
        warn "未找到 $f（服务端可能还未安装）"
        return 0
    fi
    local ids
    ids=$(grep -oE 'ServerModSetup\("[0-9]+"\)' "$f" 2>/dev/null | grep -oE '[0-9]+' | sort -u)
    if [ -z "$ids" ]; then
        echo "  （空）"
        return 0
    fi
    local n=0
    for id in $ids; do
        n=$((n+1))
        printf '  %-3d %s\n' "$n" "$id"
    done
    echo
    printf '  共 %d 个模组；搜索 ID：https://steamcommunity.com/sharedfiles/filedetails/?id=<ID>\n' "$n"
}

# 添加模组
mods_add() {
    [ $# -gt 0 ] || die "用法：dstctl mod add <workshopId> [更多ID...]"
    local f; f=$(mods_setup_file)
    [ -f "$f" ] || die "未找到 $f，请先安装服务端"
    backup_file "$f"

    local id added=0
    for id in "$@"; do
        [[ "$id" =~ ^[0-9]+$ ]] || { warn "跳过非数字 ID：$id"; continue; }
        if grep -q "ServerModSetup(\"$id\")" "$f"; then
            warn "已存在：$id"
            continue
        fi
        printf 'ServerModSetup("%s")\n' "$id" >> "$f"
        ok "已添加：$id"
        added=$((added+1))
    done
    [ "$added" -gt 0 ] && warn "重启实例后生效：dstctl restart ${DST_DEFAULT_ID}"
}

# 删除模组
mods_remove() {
    [ $# -gt 0 ] || die "用法：dstctl mod remove <workshopId> [更多ID...]"
    local f; f=$(mods_setup_file)
    [ -f "$f" ] || die "未找到 $f"
    backup_file "$f"

    local id
    for id in "$@"; do
        if ! grep -q "ServerModSetup(\"$id\")" "$f"; then
            warn "未找到：$id"
            continue
        fi
        sed -i "\|ServerModSetup(\"$id\")|d" "$f"
        ok "已删除：$id"
    done
}

# 触发一次仅更新模组的运行
mods_update() {
    local id="${1:-$DST_DEFAULT_ID}"
    local bin; bin=$(server_bin)
    [ -n "$bin" ] || die "未安装服务端"

    local cdir; cdir=$(cluster_dir "$id")
    [ -d "$cdir" ] || die "实例不存在：$cdir"

    log "更新模组（会短暂启动一次服务端）..."
    (
        cd "$DST_SERVER_DIR/bin64" 2>/dev/null || cd "$DST_SERVER_DIR/bin" || exit 1
        timeout 180 ./"$(basename "$bin")" -conf_dir "DST_${id}" -shard Master \
            -only_update_server_mods 2>&1 | tail -30
    ) || warn "模组更新超时或异常，请检查网络"
    ok "模组更新流程结束"
}
