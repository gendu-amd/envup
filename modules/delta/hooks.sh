#!/bin/bash
# Refresh git's generated pager config after delta becomes available.

plan_actions() {
    [[ "${scope:-both}" == both ]] || return 0
    _delta_git validate_config
}

post_install() {
    [[ "${scope:-both}" != both ]] && return 0
    _delta_git _git_write_generated
}

_delta_git() {
    # A standalone tool install must not change an unrelated Git configuration.
    if [[ "$(manifest_get git scope)" == tools ]] || ! manifest_has git || ! paths_same "$HOME/.gitconfig" "$ENVUP_HOME/modules/git/files/.gitconfig"; then
        log_info "[delta] git config is not managed here; keeping existing pager settings"
        return 0
    fi
    local hooks="$ENVUP_HOME/modules/git/hooks.sh"
    if [[ ! -f "$hooks" ]]; then
        log_debug "[delta] no git module here; nothing to reconfigure"
        return 0
    fi

    # Isolate git's hook functions from the current module.
    (
        # shellcheck source=/dev/null
        source "$hooks" || exit 1
        "$1"
    ) || {
        log_warn "[delta] could not update ~/.gitconfig.envup" \
                 "— run 'envup install git' to enable delta as git's pager"
        return 1
    }
}

# Uninstall leaves binaries in place, so the pager remains valid.
