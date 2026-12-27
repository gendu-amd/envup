#!/bin/bash
# ---- links ---------------------------------------------------------------
# LINKS entries are "<repo-relative source>:<absolute destination>". A leading
# '?' marks the source as optional (missing is a warning, not an error) — used
# for submodule content that may not be checked out.
plugin_may_arrive() {
    [[ "$1" == */files/plugins/* && "$2" == both ]] && ! offline_requested
}

link_source_ready() {
    local src="$1"
    [[ "$src" == /* ]] || src="$ENVUP_HOME/$src"
    [[ -e "$src" ]] || return 1
    if [[ "$src" == */files/plugins/* && -d "$src" ]]; then
        local -a files=("$src"/*)
        [[ -e "${files[0]:-}" ]] || return 1
    fi
    return 0
}

_engine_links() {
    local entry src dst opt rc=0
    for entry in "${LINKS[@]+"${LINKS[@]}"}"; do
        [[ -n "$entry" ]] || continue
        opt=0; [[ "$entry" == '?'* ]] && { opt=1; entry="${entry#\?}"; }
        src="${entry%%:*}"; dst="${entry#*:}"
        if [[ "$src" == "$dst" || -z "$src" || -z "$dst" ]]; then
            log_error "[$NAME] malformed LINKS entry (want 'src:dst'): $entry"; rc=1; continue
        fi
        if (( opt )); then safe_link_optional "$src" "$dst" || rc=1
        else                safe_link          "$src" "$dst" || rc=1; fi
    done
    return $rc
}

_engine_unlinks() {
    local i entry dst rc=0
    # Use actual installation paths even if XDG_CONFIG_HOME or bin changed.
    # Only legacy installations need today's metadata as a fallback.
    local -a recorded=()
    mapfile -t recorded < <(ownership_targets "$NAME")
    if (( ${#recorded[@]} )); then
        for dst in "${recorded[@]}"; do
            ownership_read "$dst" || return 1
            [[ "${_kind:-}" == link ]] || continue
            ownership_matches "$dst" || { ownership_conflict "$dst"; return 1; }
            unlink_safe "$dst" || rc=1
        done
        return "$rc"
    fi
    for (( i = ${#LINKS[@]} - 1; i >= 0; i-- )); do
        entry="${LINKS[i]#\?}"
        dst="${entry#*:}"
        if [[ "$dst" == "$entry" || -z "$dst" ]]; then
            log_error "[$NAME] malformed LINKS entry: $entry"; rc=1; continue
        fi
        local src="${entry%%:*}"
        [[ "$src" == /* ]] || src="$ENVUP_HOME/$src"
        ownership_read "$dst" || return 1
        if [[ -n "$_owner" ]]; then
            ownership_conflict "$dst"; rc=1; continue
        elif [[ -L "$dst" ]] && paths_same "$dst" "$src"; then
            ownership_claim "$NAME" "$dst" link "$src" 1 || return 1
        else continue; fi
        unlink_safe "$dst" || rc=1
    done
    return "$rc"
}

# Debian executable names are tool aliases, independent of configuration.
tool_alias() {
    local executable="$1" dst="$ENVUP_LOCAL_BIN/$1" real
    if bin_path "$executable" >/dev/null; then preview_enabled || bin_runs "$executable"; return; fi
    real="$(bin_path "$2")" || return 0
    if [[ -e "$dst" || -L "$dst" ]]; then ownership_conflict "$dst"; return 1; fi
    if preview_enabled; then log_info "[dry-run] would link $dst -> $real"; return 0; fi
    mkdir -p "$ENVUP_LOCAL_BIN" && ln -s "$real" "$dst" || return 1
    created_note "alias $dst -> $real" || { rm -f "$dst"; return 1; }
    log_success "[$executable] linked $dst -> $real"
}

remove_tool_alias() {
    local dst="$ENVUP_LOCAL_BIN/$1" key
    [[ -L "$dst" ]] || return 0
    key="alias $dst -> $(readlink "$dst")"
    grep -qxF "$key" "$(_created_ledger)" 2>/dev/null || return 0
    if preview_enabled; then log_info "[dry-run] remove $dst"; return 0; fi
    rm -f "$dst" && created_forget "$key"
}
