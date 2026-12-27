#!/bin/bash
# One row per destination, under the operation lock. No empty TSV columns.
# module, target, original type, backup, managed kind, evidence, checksum,
# physical parent, physical backup parent. A legacy link has unknown origin.
_ledger="$ENVUP_STATE_DIR/ownership.tsv"

ownership_read() {
    _owner=""; _original=""; _backup=""; _kind=""; _proof=""; _sum=""; _parent=""; _store=""
    [[ ! -L "$_ledger" && ( ! -e "$_ledger" || ( -f "$_ledger" && -r "$_ledger" ) ) ]] ||
        { log_error "unsafe ownership record: $_ledger"; return 1; }
    [[ -f "$_ledger" ]] || return 0
    local m path fields
    while IFS=$'\t' read -r m path fields; do
        [[ "$path" == "$1" ]] || continue
        _owner="$m"
        IFS=$'\t' read -r _original _backup _kind _proof _sum _parent _store <<< "$fields"
        [[ -n "$_store" && "$_parent" == /* && "$m" =~ ^[a-zA-Z0-9_-]+$ ]] ||
            { log_error "invalid ownership record for $1"; return 1; }
        break
    done < "$_ledger"
    return 0
}

ownership_write() {
    preview_enabled && return 0
    local dst="$1" tmp line rest
    mkdir -p "$ENVUP_STATE_DIR" || return 1
    tmp="$(mktemp "$_ledger.XXXXXX")" || return 1
    if [[ -f "$_ledger" ]]; then
        while IFS= read -r line; do
            rest="${line#*$'\t'}"
            [[ "${rest%%$'\t'*}" == "$dst" ]] && continue
            printf '%s\n' "$line" >> "$tmp" || { rm -f "$tmp"; return 1; }
        done < "$_ledger"
    fi
    if [[ -n "${2:-}" ]]; then
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$2" "$dst" "$_original" "$_backup" \
            "$_kind" "$_proof" "$_sum" "$_parent" "$_store" >> "$tmp" || { rm -f "$tmp"; return 1; }
    fi
    mv -f "$tmp" "$_ledger" || { rm -f "$tmp"; return 1; }
}

# Resolve existing parents, including HOME aliases, without following the leaf.
physical_parent() {
    local dir="${1%/*}" tail=""
    [[ "$1" == /* && "$1" != *[[:cntrl:]]* && "$1/" != */../* && "$1/" != */./* ]] || return 1
    while [[ -n "$dir" && ! -d "$dir" ]]; do
        [[ ! -e "$dir" && ! -L "$dir" ]] || return 1
        tail="/${dir##*/}$tail"; dir="${dir%/*}"
    done
    cd -P "${dir:-/}" 2>/dev/null || return 1
    printf '%s%s' "$PWD" "$tail"
}

checked_parent() {
    _parent="$(physical_parent "$1")" || { ownership_conflict "$1"; return 1; }
    if [[ "$_parent" == "$ENVUP_HOME" || "$_parent" == "$ENVUP_HOME"/* ]]; then
        log_error "refusing link into checkout through destination parent: $1"; return 1
    fi
}

original_type() {
    if [[ -L "$1" ]]; then echo symlink
    elif [[ -f "$1" ]]; then echo file
    elif [[ -d "$1" ]]; then echo directory
    elif [[ ! -e "$1" ]]; then echo absent
    else return 1; fi
}

# A checksum detects damaged backups. Include symlink text, never its referent.
original_sum() (
    set -o pipefail
    case "$1" in
        file) cksum < "$2" ;;
        symlink) readlink "$2" | cksum ;;
        directory) cd "$2" && tar -cf - . | cksum ;;
        *) return 1 ;;
    esac
)

original_matches() {
    [[ "$(original_type "$1")" == "$_original" && "$(original_sum "$_original" "$1")" == "$_sum" ]]
}

backup_intact() {
    case "$_original" in
        absent|unknown) return 0 ;;
        file|symlink|directory)
            [[ "$_backup" == /* && "$(physical_parent "$_backup")" == "$_store" ]] &&
                original_matches "$_backup" && return 0 ;;
    esac
    log_error "missing or damaged backup for $1: $_backup"; return 1
}

ownership_matches() {
    local dst="$1"
    [[ "$(physical_parent "$dst")" == "$_parent" ]] || return 1
    [[ -e "$dst" || -L "$dst" ]] || return 0
    case "$_kind" in
        link) [[ -L "$dst" && "$(readlink "$dst")" == "$_proof" ]] ;;
        generated) _git_generated_owned ;;
        migration) [[ -d "$dst" && ! -L "$dst" ]] ;;
        *) return 1 ;;
    esac
}

ownership_conflict() {
    log_error "ownership conflict: $1 (target, parent or evidence changed)"
    return 1
}

# Called both during planning and immediately before deployment. Record intent
# before the first rename so a crash on either side of it remains recoverable.
ownership_claim() {
    local mod="$1" dst="$2" kind="$3" proof="$4" legacy="${5:-0}"
    [[ "$proof" != *[[:cntrl:]]* ]] || { ownership_conflict "$dst"; return 1; }
    ownership_read "$dst" || return 1
    if [[ "$_kind" == restored ]]; then
        log_error "already restored: $dst; finish with envup restore $_owner"
        return 1
    fi
    if [[ "${_DOC_REPO_MOVED:-0}" == 1 && "$_owner" == "$mod" && "$kind" == link &&
          "$_kind" == link && "$_proof" != "$proof" ]]; then
        local old; old="$(manifest_root)"
        if [[ -n "$old" && ! -f "$old/envup" && "$_proof" == "$old/${proof#"$ENVUP_HOME/"}" ]] &&
           ownership_matches "$dst" && backup_intact "$dst"; then
            if ! preview_enabled && [[ -L "$dst" ]]; then rm -f "$dst" || return 1; fi
            _proof="$proof"
            ownership_write "$dst" "$mod" || return 1
        fi
    fi
    if [[ -n "$_owner" ]]; then
        [[ "$_owner" == "$mod" && "$_kind" == "$kind" && "$_proof" == "$proof" ]] ||
            { ownership_conflict "$dst"; return 1; }
        if ownership_matches "$dst"; then
            backup_intact "$dst"; return $?
        fi
        # The previous process stopped after recording intent but before mv.
        if [[ "$(physical_parent "$dst")" != "$_parent" || -e "$_backup" || -L "$_backup" ]] ||
           ! original_matches "$dst"; then
            ownership_conflict "$dst"; return 1
        fi
    fi
    checked_parent "$dst" || return 1
    _kind="$kind"; _proof="$proof"; _backup=-; _sum=-; _store=-
    _original="$(original_type "$dst")" || { ownership_conflict "$dst"; return 1; }
    if [[ "$legacy" == 1 ]]; then
        _original=unknown
    elif [[ "$_original" != absent ]]; then
        _backup="$(backup_path "$dst")"
        backup_available "$_backup" || return 1
        _store="$(physical_parent "$_backup")" || return 1
        [[ "$_store" != "$ENVUP_HOME" && "$_store" != "$ENVUP_HOME"/* &&
           "$_store" != "$_parent/${dst##*/}" && "$_store" != "$_parent/${dst##*/}"/* ]] ||
            { ownership_conflict "$_backup"; return 1; }
        _sum="$(original_sum "$_original" "$dst")" || return 1
    fi
    ownership_write "$dst" "$mod" || { log_error "cannot record ownership: $dst"; return 1; }
}
