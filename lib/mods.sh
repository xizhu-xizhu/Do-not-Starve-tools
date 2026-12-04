#!/usr/bin/env bash
# =============================================================================
#  mods.sh —— 模组管理
#
#  DST 的模组由两类文件共同决定：
#    1) <服务端>/mods/dedicated_server_mods_setup.lua  —— 要下载哪些（ServerModSetup）
#    2) <cluster>/Master/modoverrides.lua              —— 地面分片启用哪些 + 参数
#       <cluster>/Caves/modoverrides.lua               —— 洞穴分片启用哪些 + 参数
#
#  实测（strace 跟踪专用服务端）：
#    Master 分片只打开 <cluster>/Master/modoverrides.lua
#    Caves  分片只打开 <cluster>/Caves/modoverrides.lua
#  两个分片互不干扰，模组可以不一样——所以这里按分片维护，绝不合并。
#
#  另外：游戏启动时会 DisableAllMods()，再按 modoverrides.lua 逐条启用；
#  而没下载过的模组即使写进 modoverrides 也不会被注册（日志 No mods registered）。
# =============================================================================

[ -n "${_DST_MODS_LOADED:-}" ] && return 0
_DST_MODS_LOADED=1

mods_setup_file() {
    echo "$DST_SERVER_DIR/mods/dedicated_server_mods_setup.lua"
}

# 某个分片的 modoverrides.lua 路径
mods_overrides_file() {
    local id="${1:-$DST_DEFAULT_ID}" shard="${2:-Master}"
    echo "$(cluster_dir "$id")/$shard/modoverrides.lua"
}

# 输出本实例实际存在的分片 modoverrides 路径
mods_overrides_files() {
    local id="${1:-$DST_DEFAULT_ID}" cdir s
    cdir=$(cluster_dir "$id")
    for s in Master Caves; do
        [ -d "$cdir/$s" ] && echo "$cdir/$s/modoverrides.lua"
    done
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
            if (last == 0) {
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

# 列出模组（按分片显示启用状态）
mods_list() {
    local id="${1:-$DST_DEFAULT_ID}"
    local setup; setup=$(mods_setup_file)
    local files; files=$(mods_overrides_files "$id")

    title "模组列表（存档 DST_${id}）"
    if [ ! -f "$setup" ]; then
        warn "未找到 $setup（服务端可能还未安装）"
        return 0
    fi

    local ids
    # 下载清单里的 + 各分片 modoverrides 里声明的，取并集
    ids=$(
        { grep -oE '^[[:space:]]*ServerModSetup\("[0-9]+"\)' "$setup" 2>/dev/null | grep -oE '[0-9]+'
          for f in $files; do
              [ -f "$f" ] && grep -oE '\["workshop-[0-9]+"\]' "$f" | grep -oE '[0-9]+'
          done
        } | sort -u
    )

    if [ -z "$ids" ]; then
        echo "  （未添加任何模组）"
        echo
        echo "  添加：dstctl mod add <创意工坊ID>"
        return 0
    fi

    printf '  %-3s %-12s %-8s %-8s %s\n' "#" "工坊ID" "地面" "洞穴" "已下载"
    printf '  %s\n' "$(printf -- '-%.0s' {1..52})"
    local n=0 mod mf cf downloaded
    for mod in $ids; do
        n=$((n + 1))
        mf=$(mods_overrides_file "$id" Master)
        cf=$(mods_overrides_file "$id" Caves)
        local m="—" c="—"
        [ -f "$mf" ] && grep -q "\[\"workshop-$mod\"\]" "$mf" && m="开"
        [ -f "$cf" ] && grep -q "\[\"workshop-$mod\"\]" "$cf" && c="开"
        # 只认行首的语句，跳过 --ServerModSetup(...) 这种注释行
        grep -qE "^[[:space:]]*ServerModSetup\(\"$mod\"\)" "$setup" && downloaded="是" || downloaded="否"
        printf '  %-3s %-12s %-8s %-8s %s\n' "$n" "$mod" "$m" "$c" "$downloaded"
    done
    echo
    echo "  地面/洞穴 = 该分片是否启用；已下载 = 是否在下载清单里"
    echo "  改完需重启：dstctl restart ${id}"
}

# 添加模组：下载清单 + 两个分片的 modoverrides 一起写
mods_add() {
    [ $# -gt 0 ] || die "用法：dstctl mod add <workshopId> [更多ID...]"
    local setup; setup=$(mods_setup_file)
    [ -f "$setup" ] || die "未找到 $setup，请先安装服务端"

    local files; files=$(mods_overrides_files "$DST_DEFAULT_ID")
    if [ -z "$files" ]; then
        warn "还没有分片目录（Master/Caves），先把存档导入再添加模组"
    fi

    backup_file "$setup"
    local f id added=0
    for id in "$@"; do
        [[ "$id" =~ ^[0-9]+$ ]] || { warn "跳过非数字 ID：$id"; continue; }
        if grep -qE "^[[:space:]]*ServerModSetup\(\"$id\"\)" "$setup"; then
            warn "下载清单里已有：$id"
        else
            printf 'ServerModSetup("%s")\n' "$id" >> "$setup"
            ok "已加入下载清单：$id"
            added=$((added + 1))
        fi
    done

    for id in "$@"; do
        [[ "$id" =~ ^[0-9]+$ ]] || continue
        for f in $files; do
            backup_file "$f" 2>/dev/null
            _modoverrides_add "$f" "$id"
            ok "已启用：$id → ${f#$KLEI_DIR/}"
        done
    done

    [ "$added" -gt 0 ] && warn "重启后才会下载：dstctl restart ${DST_DEFAULT_ID}"
    return 0
}

# 删除模组：下载清单 + 两个分片都清
mods_remove() {
    [ $# -gt 0 ] || die "用法：dstctl mod remove <workshopId> [更多ID...]"
    local setup; setup=$(mods_setup_file)
    [ -f "$setup" ] || die "未找到 $setup"
    local files; files=$(mods_overrides_files "$DST_DEFAULT_ID")

    backup_file "$setup"
    local id f
    for id in "$@"; do
        if grep -qE "^[[:space:]]*ServerModSetup\(\"$id\"\)" "$setup" 2>/dev/null; then
            sed -i "\|^[[:space:]]*ServerModSetup(\"$id\")|d" "$setup"
            ok "已从下载清单移除：$id"
        fi
        for f in $files; do
            [ -f "$f" ] || continue
            backup_file "$f" 2>/dev/null
            _modoverrides_remove "$f" "$id"
        done
    done
    warn "重启后生效：dstctl restart ${DST_DEFAULT_ID}"
    return 0
}

# 扫描各分片 modoverrides，把声明了但没下载的模组补进下载清单
# 场景：从本地导入带模组的存档后，服务端不会自动下载这些模组
mods_sync() {
    local id="${1:-$DST_DEFAULT_ID}"
    local setup; setup=$(mods_setup_file)
    local files; files=$(mods_overrides_files "$id")
    [ -f "$setup" ] || die "未找到 $setup，请先安装服务端"

    local mods
    mods=$(
        for f in $files; do
            [ -f "$f" ] && grep -oE '\["workshop-[0-9]+"\]' "$f" | grep -oE '[0-9]+'
        done | sort -u
    )
    if [ -z "$mods" ]; then
        log "各分片 modoverrides 里没有声明任何模组"
        return 0
    fi

    backup_file "$setup"
    local mod added=0
    for mod in $mods; do
        if grep -qE "^[[:space:]]*ServerModSetup\(\"$mod\"\)" "$setup"; then
            continue
        fi
        printf 'ServerModSetup("%s")\n' "$mod" >> "$setup"
        ok "补入下载清单：$mod"
        added=$((added + 1))
    done

    if [ "$added" -eq 0 ]; then
        ok "模组清单已是最新，无需补充"
    else
        warn "共补充 $added 个，重启后会下载：dstctl restart $id"
    fi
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
