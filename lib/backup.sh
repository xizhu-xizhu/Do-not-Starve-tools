#!/usr/bin/env bash
# =============================================================================
#  backup.sh —— 存档备份 / 恢复 / 清理
# =============================================================================

[ -n "${_DST_BACKUP_LOADED:-}" ] && return 0
_DST_BACKUP_LOADED=1

BACKUP_KEEP="${BACKUP_KEEP:-10}"

backup_create() {
    local id="${1:-$DST_DEFAULT_ID}"
    local cdir; cdir=$(cluster_dir "$id")
    [ -d "$cdir" ] || die "实例不存在：$cdir"
    ensure_dir "$DST_BACKUP_DIR"

    local ts; ts=$(date +%Y%m%d_%H%M%S)
    local out="$DST_BACKUP_DIR/DST_${id}_${ts}.tar.gz"

    log "备份实例 DST_${id} → $out"
    tar -czf "$out" -C "$KLEI_DIR" "DST_${id}" 2>/dev/null || die "备份失败"
    ok "备份完成：$out（$(human_size "$(stat -c%s "$out")")）"
    backup_prune "$id"
}

backup_list() {
    ensure_dir "$DST_BACKUP_DIR"
    title "备份列表"
    local files; files=$(ls -1t "$DST_BACKUP_DIR"/DST_*.tar.gz 2>/dev/null)
    if [ -z "$files" ]; then
        echo "  （暂无备份）"
        return 0
    fi
    printf '  %-38s %10s  %s\n' "文件" "大小" "时间"
    printf '  %s\n' "$(printf -- '-%.0s' {1..70})"
    for f in $files; do
        printf '  %-38s %10s  %s\n' "$(basename "$f")" \
            "$(human_size "$(stat -c%s "$f")")" \
            "$(stat -c%y "$f" | cut -d. -f1)"
    done
}

# 只保留最近 N 份
backup_prune() {
    local id="$1"
    local files; files=$(ls -1t "$DST_BACKUP_DIR"/DST_${id}_*.tar.gz 2>/dev/null)
    local i=0
    for f in $files; do
        i=$((i+1))
        [ "$i" -gt "$BACKUP_KEEP" ] && { rm -f "$f"; log "已清理旧备份：$(basename "$f")"; }
    done
}

backup_restore() {
    local id="${1:-$DST_DEFAULT_ID}" file="$2"
    if [ -z "$file" ]; then
        file=$(ls -1t "$DST_BACKUP_DIR"/DST_${id}_*.tar.gz 2>/dev/null | head -1)
        [ -n "$file" ] || die "没有可用备份"
        log "未指定备份文件，使用最新的：$(basename "$file")"
    fi
    [ -f "$file" ] || die "备份不存在：$file"

    warn "恢复会覆盖当前实例 DST_${id} 的配置与存档"
    confirm "确认恢复？" n || return 0

    server_stop "$id" 0 >/dev/null 2>&1 || true
    local cdir; cdir=$(cluster_dir "$id")
    if [ -d "$cdir" ]; then
        local safety="$cdir.before_restore.$(date +%s)"
        mv "$cdir" "$safety"
        log "当前存档已移到：$safety"
    fi
    tar -xzf "$file" -C "$KLEI_DIR" || die "解包失败"
    ok "恢复完成：$file"
    log "重新启动：dstctl start $id"
}

# 一键备份所有实例
backup_all() {
    local found=0 d id
    for d in "$KLEI_DIR"/DST_*; do
        [ -d "$d" ] || continue
        id="${d##*/DST_}"
        backup_create "$id"
        found=1
    done
    [ "$found" = "0" ] && warn "没有找到任何实例"
}
