#!/usr/bin/env bash
# =============================================================================
#  mods.sh —— 模组管理
#
#  DST 的模组由两个文件共同决定：
#    1) <server>/mods/dedicated_server_mods_setup.lua   —— 要下载哪些（ServerModSetup）
#    2) <cluster>/modoverrides.lua                      —— 哪些启用 + 各自参数
#  游戏默认会 DisableAllMods()，再按 modoverrides.lua 里的条目逐个启用。
#  所以「只写下载清单」= 下载了但不生效，两边必须一起改。
# =============================================================================

[ -n "${_DST_MODS_LOADED:-}" ] && return 0
_DST_MODS_LOADED=1

mods_setup_file() {
    echo "$DST_SERVER_DIR/mods/dedicated_server_mods_setup.lua"
}

mods_overrides_file() {
    echo "$(cluster_dir "${1:-$DST_DEFAULT_ID}")/modoverrides.lua"
}

# 把单行空表 return {} 展开成多行，方便后续插入
_modoverrides_normalize() {
    local f="$1"
    [ -f "$f" ] || { printf 'return {\n}\n' > "$f"; return; }
    if grep -qE '^[[:space:]]*return[[:space:]]*\{[[:space:]]*\}[[:space:]]*$' "$f"; then
        printf 'return {\n}\n' > "$f"
    fi
}

# 在 modoverrides.lua 里加一条启用记录（不动已有的自定义参数）
_modoverrides_add() {
    local f="$1" id="$2"
    _modoverrides_normalize "$f"
    grep -q "\[\"workshop-$id\"\]" "$f" && return 0

    awk -v entry="  [\"workshop-$id\"] = { [\"enabled\"] = true, [\"configuration_options\"] = {} }," '
        { lines[NR] = $0 }
        END {
            last = 0
            for (i = NR; i >= 1; i--)
                if (lines[i] ~ /^[[:space:]]*}[[:space:]]*$/) { last = i; break }
            if (last == 0) {                       # 没有收尾大括号，兜底重建
                print "return {"
                for (i = 1; i <= NR; i++) print lines[i]
                print entry
                print "}"
                exit
            }
            for (i = 1; i < last; i++) print lines[i]
            print entry
            for (i = last; i <= NR; i++) print lines[i]
        }' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
}

# 从 modoverrides.lua 里删掉一条（按大括号配对跳过整个条目）
_modoverrides_remove() {
    local f="$1" id="$2"
    [ -f "$f" ] || return 0
    awk -v key="[\"workshop-$id\"]" '
        { line = $0 }
        skip == 0 && index(line, key) > 0 { skip = 1; depth = 0 }
        skip == 1 {
            a = line; b = line
            opens  = gsub(/\{/, "", a)
            closes = gsub(/\}/, "", b)
            depth += opens - closes
            if (opens + closes > 0 && depth <= 0) skip = 0
            next
        }
        { print }' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
}

# 列出已声明的 mod（含启用状态）
mods_list() {
    local setup; setup=$(mods_setup_file)
    local ov;    ov=$(mods_overrides_file "${1:-$DST_DEFAULT_ID}")

    title "模组列表"
    if [ ! -f "$setup" ]; then
        warn "未找到 $setup（服务端可能还未安装）"
        return 0
    fi

    local ids id n=0 enabled
    ids=$(grep -oE 'ServerModSetup\("[0-9]+"\)' "$setup" 2>/dev/null | grep -oE '[0-9]+' | sort -u)
    if [ -z "$ids" ]; then
        echo "  （未添加任何模组）"
        echo
        echo "  添加：dstctl mod add <创意工坊ID>"
        return 0
    fi

    printf '  %-3s %-12s %s\n' "#" "工坊ID" "状态"
    printf '  %s\n' "$(printf -- '-%.0s' {1..40})"
    for id in $ids; do
        n=$((n + 1))
        if [ -f "$ov" ] && grep -q "\[\"workshop-$id\"\]" "$ov" 2>/dev/null; then
            enabled="已启用"
        else
            enabled="已下载/未启用"
        fi
        printf '  %-3s %-12s %s\n' "$n" "$id" "$enabled"
    done
    echo
    printf '  共 %d 个；详情：https://steamcommunity.com/sharedfiles/filedetails/?id=<ID>\n' "$n"
}

# 添加模组：下载清单 + 启用记录一起写
mods_add() {
    [ $# -gt 0 ] || die "用法：dstctl mod add <workshopId> [更多ID...]"
    local setup; setup=$(mods_setup_file)
    [ -f "$setup" ] || die "未找到 $setup，请先安装服务端"
    local ov; ov=$(mods_overrides_file "$DST_DEFAULT_ID")

    backup_file "$setup"
    [ -f "$ov" ] && backup_file "$ov"

    local id added=0
    for id in "$@"; do
        [[ "$id" =~ ^[0-9]+$ ]] || { warn "跳过非数字 ID：$id"; continue; }
        if grep -q "ServerModSetup(\"$id\")" "$setup"; then
            warn "已存在：$id"
        else
            printf 'ServerModSetup("%s")\n' "$id" >> "$setup"
            ok "已加入下载清单：$id"
            added=$((added + 1))
        fi
        _modoverrides_add "$ov" "$id"
    done

    [ -f "$ov" ] && ok "已写入 modoverrides.lua（enabled = true）"
    [ "$added" -gt 0 ] && warn "重启实例后才会下载并生效：dstctl restart ${DST_DEFAULT_ID}"
    return 0
}

# 删除模组：两个文件都清
mods_remove() {
    [ $# -gt 0 ] || die "用法：dstctl mod remove <workshopId> [更多ID...]"
    local setup; setup=$(mods_setup_file)
    local ov; ov=$(mods_overrides_file "$DST_DEFAULT_ID")
    [ -f "$setup" ] || die "未找到 $setup"

    backup_file "$setup"
    [ -f "$ov" ] && backup_file "$ov"

    local id
    for id in "$@"; do
        if grep -q "ServerModSetup(\"$id\")" "$setup" 2>/dev/null; then
            sed -i "\|ServerModSetup(\"$id\")|d" "$setup"
            ok "已从下载清单移除：$id"
        else
            warn "下载清单里没有：$id"
        fi
        _modoverrides_remove "$ov" "$id"
    done
    warn "重启实例后生效：dstctl restart ${DST_DEFAULT_ID}"
    return 0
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
        timeout 180 "$(basename "$bin")" -conf_dir "DST_${id}" -shard Master \
            -only_update_server_mods 2>&1 | tail -30
    ) || warn "模组更新超时或异常，请检查网络"
    ok "模组更新流程结束"
}
