#!/bin/bash
# shellcheck disable=SC2154  # ownership_read provides the current record fields
# Restore and uninstall share the same proof of ownership. Uninstall leaves
# the original and record alone. Restore consumes only successful records.

ownership_targets() {
    [[ -f "$_ledger" ]] || return 0
    awk -F '\t' -v m="$1" '$1 == m {a[++n]=$2} END {while(n) print a[n--]}' "$_ledger"
}

check_removal() {
    local dst rc=0
    ownership_read / || return 1
    while IFS= read -r dst; do
        ownership_read "$dst" || return 1
        backup_intact "$dst" || rc=1
        if ! ownership_matches "$dst"; then ownership_conflict "$dst"; rc=1; fi
    done < <(ownership_targets "$1")
    return "$rc"
}

# A migrated Nvim directory may still hold private files. Only remove copies
# that are also present byte-for-byte behind the original directory link.
restore_migration() (
    local dst="$1" file target
    [[ -d "$dst" ]] || return 0
    shopt -s nullglob dotglob
    target="$(readlink "$_backup" 2>/dev/null)" || target=""
    [[ "$target" == /* ]] || target="${dst%/*}/$target"
    for file in "$dst"/*; do
        if [[ "$_original" == symlink && ! -L "$file" && -f "$file" &&
              ( "${file##*/}" == local.lua || "${file##*/}" == envup.json ) ]] &&
           same_file_content "$file" "$target/${file##*/}"; then continue; fi
        log_error "preserve private file before directory restore: $file"; return 1
    done
    for file in "$dst"/*; do rm -f "$file" || return 1; done
    rmdir "$dst"
)

restore_target() {
    local mod="$1" dst="$2" stage=""
    ownership_read "$dst" || return 1
    if [[ "$_kind" == generated && ( "$mod" != git || "$dst" != "$HOME/.gitconfig.envup" ) ]]; then
        ownership_conflict "$dst"; return 1
    fi
    if [[ "$_owner" != "$mod" || "$_original" == unknown ]]; then
        log_error "original state unknown: $dst"; return 1
    fi
    if ! ownership_matches "$dst"; then
        # A crash can leave an intact original at the target.
        if [[ "$(physical_parent "$dst")" == "$_parent" ]] && original_matches "$dst"; then
            ownership_write "$dst"; return $?
        fi
        ownership_conflict "$dst"; return 1
    fi
    backup_intact "$dst" || return 1
    if [[ "$_original" == absent ]]; then log_info "remove managed $dst"
    else log_info "restore $dst from $_backup"; fi
    preview_enabled && return 0

    if [[ "$_original" != absent ]]; then
        mkdir -p "${dst%/*}" || return 1
        stage="$(mktemp -d "${dst%/*}/.envup-restore.XXXXXX")" || return 1
        cp -pRP "$_backup" "$stage/original" || { rm -rf "$stage"; return 1; }
    fi
    if ! ownership_matches "$dst"; then
        [[ -z "$stage" ]] || rm -rf "$stage"
        ownership_conflict "$dst"; return 1
    fi
    if [[ "$_kind" == migration ]]; then
        restore_migration "$dst" || { rm -rf "$stage"; return 1; }
    elif [[ -e "$dst" || -L "$dst" ]]; then
        rm -f "$dst" || { [[ -z "$stage" ]] || rm -rf "$stage"; return 1; }
    fi
    if [[ -n "$stage" ]]; then
        mv "$stage/original" "$dst" || { log_error "restore failed: $dst (copy in $stage)"; return 1; }
        rmdir "$stage" || return 1
    fi
    if [[ "$_kind" == generated ]]; then rm -f "$ENVUP_STATE_DIR/git-generated" || return 1; fi
    ownership_write "$dst"
}

restore_module() (
    local m="$1" dst scope rc=0
    local -a targets=()
    _engine_load "$m" || return 1
    scope="$(manifest_get "$m" scope)"
    if [[ "$scope" == config || "$scope" == both ]]; then _engine_hook restore_block || return 1; fi
    mapfile -t targets < <(ownership_targets "$m")
    if (( ! ${#targets[@]} )); then
        if [[ "$scope" == config || "$scope" == both ]] && (( ${#LINKS[@]} )); then
            log_error "[$m] original state unknown: ${LINKS[0]#*:}"; return 1
        fi
        log_info "[$m] nothing to restore"; return 0
    fi
    for dst in "${targets[@]}"; do
        restore_target "$m" "$dst" || rc=1
    done
    (( rc == 0 )) || return 1
    preview_enabled && return 0
    case "$scope" in
        both) manifest_tools_only "$m" ;;
        config) manifest_remove "$m" ;;
    esac
)

restore_modules() {
    local all="$1" m rc=0; shift
    local -a mods=(${1+"$@"})
    operation_begin restore || return 1
    ownership_read / || return 1
    if (( all )); then
        mapfile -t mods < <({ manifest_list; if [[ -f "$_ledger" ]]; then cut -f1 "$_ledger"; fi; } | sort -u)
        (( ${#mods[@]} )) || return 0
    fi
    (( ${#mods[@]} )) || { log_error "use restore --all or name modules"; return 1; }
    for m in "${mods[@]}"; do module_exists "$m" || { log_error "no such module: $m"; return 1; }; done
    for m in "${mods[@]}"; do restore_module "$m" || rc=1; done
    return "$rc"
}
