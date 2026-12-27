#!/bin/bash
# Per-host state and the lock for CLI changes spanning multiple modules.

# XDG_STATE_HOME is honoured, but never at the cost of losing state that is
# already on disk: a machine that has been using the historical path keeps
# using it, so setting the variable later can't make an installed environment
# look uninstalled.
_envup_state_default() {
    local legacy="$HOME/.local/state/envup"
    if [[ -n "${XDG_STATE_HOME:-}" && ! -d "$legacy" ]]
    then printf '%s/envup' "${XDG_STATE_HOME%/}"
    else printf '%s' "$legacy"; fi
}

# Remember whether the caller deliberately chose a state/log directory. An
# explicit path is an escape hatch and must not be silently re-scoped below.
_ENVUP_STATE_DIR_EXPLICIT=0
_ENVUP_LOG_DIR_EXPLICIT=0
[[ -n "${ENVUP_STATE_DIR+x}" ]] && _ENVUP_STATE_DIR_EXPLICIT=1
[[ -n "${ENVUP_LOG_DIR+x}" ]]   && _ENVUP_LOG_DIR_EXPLICIT=1
ENVUP_STATE_DIR="${ENVUP_STATE_DIR:-$(_envup_state_default)}"
ENVUP_LOG_DIR="${ENVUP_LOG_DIR:-$ENVUP_STATE_DIR/logs}"

# _envup_state_scope <host> <home-is-shared>
#
# A shared HOME makes ~/.local/state just as shared as ~/.zshrc. The installed
# provider/version, created-file ledger and logs are facts about one machine, so
# keep them below a hostname directory. caps.sh calls this after it has detected
# the host and filesystem. A user-supplied ENVUP_STATE_DIR remains authoritative.
_envup_state_scope() {
    local host="${1:-unknown}" shared="${2:-0}" base safe_host
    if (( _ENVUP_STATE_DIR_EXPLICIT )) || [[ "$shared" != 1 ]]; then
        export ENVUP_STATE_DIR ENVUP_LOG_DIR
        return 0
    fi

    base="${ENVUP_STATE_DIR%/}"
    safe_host="${host//[^A-Za-z0-9._-]/_}"
    [[ -n "$safe_host" ]] || safe_host=unknown
    ENVUP_LEGACY_STATE_DIR="$base"
    ENVUP_STATE_DIR="$base/hosts/$safe_host"
    (( _ENVUP_LOG_DIR_EXPLICIT )) || ENVUP_LOG_DIR="$ENVUP_STATE_DIR/logs"
    export ENVUP_STATE_DIR ENVUP_LOG_DIR ENVUP_LEGACY_STATE_DIR
}

# Copy the small pieces of legacy, unscoped state on the first mutating command.
# Keep the originals: on a genuinely shared HOME they may describe another host
# too, and deleting or moving them would make that host forget its installation.
_envup_state_migrate() {
    local old="${ENVUP_LEGACY_STATE_DIR:-}" item
    [[ -n "$old" && "$old" != "$ENVUP_STATE_DIR" && -d "$old" ]] || return 0
    [[ "${ENVUP_DRY_RUN:-0}" == 1 ]] && return 0

    mkdir -p "$ENVUP_STATE_DIR" || return 1
    for item in installed created; do
        [[ -f "$old/$item" && ! -e "$ENVUP_STATE_DIR/$item" ]] || continue
        cp -p "$old/$item" "$ENVUP_STATE_DIR/$item" || return 1
    done
    if [[ -d "$old/adopted" && ! -e "$ENVUP_STATE_DIR/adopted" ]]; then
        cp -R "$old/adopted" "$ENVUP_STATE_DIR/adopted" || return 1
    fi
}

# A second live checkout must not take ownership of just part of HOME.
# A genuinely moved checkout can be recovered by a full doctor --fix.
check_checkout_owner() {
    local root
    root="$(manifest_root)" || return 1
    [[ -n "$root" && -f "$root/envup" ]] || return 0
    paths_same "$root" "$ENVUP_HOME" && return 0
    # Uninstall keeps the header for history even after the last module.
    [[ -n "$(manifest_list)" ]] || return 0
    log_error "another checkout manages this HOME: $root"
    log_hint "run the command from $root or use an isolated HOME for testing"
    return 1
}

# File changes extend beyond each short manifest write. Refuse a second
# writer in this state directory, even when a stale lock looks abandoned.
operation_begin() {
    if preview_enabled; then
        case "$1" in
            doctor|uninstall) check_checkout_owner || return 1 ;;
            install|upgrade) check_checkout_owner || log_warn "preview only, applying this plan would be refused" ;;
        esac
        return 0
    fi
    local lock="$ENVUP_STATE_DIR/operation.lock" owner=""
    if [[ -n "${_envup_operation_lock+x}" ]]; then
        mkdir -p "$ENVUP_STATE_DIR" || return 1
        if [[ "$1" == install && "${_ENVUP_UPGRADE_OWNER:-}" == "$PPID" && -f "$lock" && ! -L "$lock" ]]; then
            IFS= read -r owner < "$lock" || return 1
            [[ "$owner" == "$PPID" ]] || { log_error "upgrade lost lock: $lock"; return 1; }
        elif [[ ! -e "$lock" && ! -L "$lock" ]] &&
             (set -C; printf '%s\n' "$$" > "$lock") 2>/dev/null; then
            _envup_operation_lock="$lock"
        else
            log_error "another operation may be active; inspect $lock before retrying"
            return 1
        fi
    fi
    case "$1" in
        install|uninstall|upgrade|doctor) check_checkout_owner || return 1 ;;
    esac
    _envup_state_migrate || {
        log_error "could not initialise per-host state: $ENVUP_STATE_DIR"
        return 1
    }
    log_init "$1"
}

operation_unlock() {
    local lock="${_envup_operation_lock:-}" owner
    [[ -n "$lock" && -f "$lock" && ! -L "$lock" ]] || return 0
    IFS= read -r owner < "$lock" || return 1
    [[ "$owner" != "$$" ]] || rm -f "$lock" || log_error "could not release $lock"
}
