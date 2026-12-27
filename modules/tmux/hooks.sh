#!/bin/bash
# tmux hooks: make sure the plugin submodules are actually populated before the
# engine links them. An empty plugin directory is the classic symptom of a
# non-recursive clone, and linking it produces a tmux that silently has no
# plugins — worth failing on.

pre_install() {
    [[ "${scope:-both}" != both ]] && return 0
    local -a dirs=(); local p
    for p in "${TMUX_PLUGINS[@]}"; do
        dirs+=("$ENVUP_HOME/modules/tmux/files/plugins/${p%%/*}")
    done
    submodule_ensure tmux "${dirs[@]}"
}

plan_actions() {
    if [[ "${scope:-both}" == both ]]; then log_info "prepare tmux plugin submodules"; fi
}

post_install() {
    [[ "${scope:-both}" != both ]] && return 0
    log_hint "reload: tmux source ~/.tmux.conf (or restart the server)"
    log_hint "jump to a project: prefix f  (or 'ts' from the shell)"
    log_hint "remote clipboard: allow OSC 52 writes in your local terminal, then just yank"
    log_hint "per-machine config: modules/tmux/files/hosts/$ENVUP_HOST.conf (committed) or ~/.tmux.local (private)"
    return 0
}

check_health() {
    local entry
    local -a missing=()
    for entry in "${TMUX_PLUGINS[@]}"; do
        [[ -x "$HOME/.tmux/plugins/$entry" ]] || missing+=("${entry%%/*}")
    done
    (( ${#missing[@]} )) || return 0
    echo "missing or non-executable tmux plugins: ${missing[*]}"
    return "$ENVUP_RC_DEGRADED"
}
