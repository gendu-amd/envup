#!/bin/bash
# ---- links ---------------------------------------------------------------
# LINKS entries are "<repo-relative source>:<absolute destination>". A leading
# '?' marks the source as optional (missing is a warning, not an error) — used
# for submodule content that may not be checked out.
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
            if [[ "$_owner" != "$NAME" ]] || ! ownership_matches "$dst"; then
                ownership_conflict "$dst"; rc=1; continue
            fi
        elif [[ -L "$dst" ]] && paths_same "$dst" "$src"; then
            ownership_claim "$NAME" "$dst" link "$src" 1 || return 1
        else continue; fi
        unlink_safe "$dst" || rc=1
    done
    return "$rc"
}

