#!/bin/bash
# Install Oh-My-Zsh/plugins, keep login shell changes opt-in.

# A config-only install can create the framework directory just to hold
# plugin links. Only clear links that the upcoming link step can recreate.
_zsh_plugin_tree() (
    local root="$HOME/.oh-my-zsh" file
    local -a links=()
    [[ -d "$root" && ! -L "$root" ]] || return 1
    shopt -s nullglob dotglob
    for file in "$root"/* "$root"/custom/* "$root"/custom/{plugins,themes}/*; do
        case "$file" in
            "$root/custom"|"$root/custom/plugins"|"$root/custom/themes")
                [[ -d "$file" && ! -L "$file" ]] || return 1 ;;
            *)
                # shellcheck disable=SC2154  # ownership_read sets the record fields
                ownership_read "$file" && [[ "$_owner" == zsh && "$_kind" == link && -L "$file" ]] &&
                    ownership_matches "$file" && backup_intact "$file" && link_source_ready "$_proof" || return 1
                links+=("$file") ;;
        esac
    done
    (( ${#links[@]} )) || return 1
    [[ "$1" == clear ]] || return 0
    for file in "${links[@]}"; do unlink_safe "$file" || return 1; done
)

_zsh_omz() {
    # An empty ~/.oh-my-zsh directory is not a valid installation.
    [[ -f "$HOME/.oh-my-zsh/oh-my-zsh.sh" ]] && return 0
    if [[ "${ENVUP_DRY_RUN:-0}" == 1 ]]; then
        log_info "[dry-run] would install Oh-My-Zsh"; return 0
    fi

    if offline_requested; then
        log_warn "offline: Oh My Zsh unavailable, using basic shell settings"
        return 0
    fi
    if [[ -e "$HOME/.oh-my-zsh" || -L "$HOME/.oh-my-zsh" ]] && ! _zsh_plugin_tree check; then
        log_warn "preserving existing Oh My Zsh directory without a framework"
        # shellcheck disable=SC2016  # show the literal commands for later use
        log_hint 'review first, then: saved=$(mktemp -d "$HOME/omz.XXXXXX") && mv "$HOME/.oh-my-zsh" "$saved/" && ./envup install zsh'
        return 0
    fi

    log_step "installing Oh-My-Zsh"
    local url="https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh"
    local tmp; tmp="$(mktemp "${TMPDIR:-/tmp}/envup-omz.XXXXXX")" || return 1
    if ! net_fetch "$url" "$tmp"; then
        rm -f "$tmp"
        # Shell config remains usable without Oh-My-Zsh.
        log_warn "could not download the Oh-My-Zsh installer — continuing without it"
        log_hint "re-run 'envup install zsh' once the network is back"
        return 0
    fi
    if [[ -e "$HOME/.oh-my-zsh" || -L "$HOME/.oh-my-zsh" ]]; then
        _zsh_plugin_tree clear || { rm -f "$tmp"; return 1; }
    fi
    KEEP_ZSHRC=yes CHSH=no RUNZSH=no net_run_logged "oh-my-zsh installer" -- sh "$tmp" --unattended
    local rc=$?
    rm -f "$tmp"
    (( rc == 0 )) || { log_warn "the Oh-My-Zsh installer failed (rc=$rc) — continuing without it"; return 0; }
}

pre_install() {
    [[ "${scope:-both}" != both ]] && return 0
    _zsh_omz || return 1

    local -a dirs=(); local e
    for e in "${ZSH_PLUGINS[@]}"; do
        dirs+=("$ENVUP_HOME/modules/zsh/files/plugins/${e%%:*}")
    done
    submodule_ensure zsh "${dirs[@]}"
}

_zsh_make_default() {
    local path; path="$(bin_path zsh)" || return 1
    [[ "${SHELL:-}" != "$path" ]] || return 0
    chsh -s "$path" </dev/null || { log_error "chsh failed; check /etc/shells and account permissions"; return 1; }
}

# v0.2 appended this exact block. Refuse to delete edits or incomplete markers.
restore_block() {
    local file="$HOME/.bashrc" actual expected
    [[ -f "$file" ]] || return 0
    _block_markers zsh-default
    grep -qF "$_BLK_BEGIN" "$file" || return 0
    actual="$(awk -v start="$_BLK_BEGIN" -v end="$_BLK_END" '$0==start {show=1} show; $0==end {show=0}' "$file")" || return 1
    expected="$(cat <<'SHIM'
# >>> envup:zsh-default >>>
# Drop interactive bash into zsh (covers logins where chsh cannot change the
# shell, e.g. LDAP accounts). Escape with: NO_ZSH=1 bash
if [ -z "$ZSH_VERSION" ] && [ -t 1 ] && [ -z "$NO_ZSH" ] && command -v zsh >/dev/null 2>&1; then
    exec zsh
fi
# <<< envup:zsh-default <<<
SHIM
)"
    if [[ "$actual" != "$expected" || -L "$file" ]]; then ownership_conflict "$file"; return 1; fi
    block_del "$file" zsh-default
}

plan_actions() {
    [[ "${scope:-both}" == both ]] || return 0
    log_info "prepare Oh My Zsh and plugin submodules"
    if ! offline_requested && _zsh_plugin_tree check; then
        log_info "temporarily unlink managed plugins to install Oh My Zsh, then relink"
    fi
}

post_install() {
    [[ "${scope:-both}" != both ]] && return 0
    log_hint "open a new terminal (or 'exec zsh') to load the config"
    log_hint "'envup <Tab>' completes — make sure ~/.local/bin is on PATH"
    return 0
}

post_uninstall() {
    [[ "${scope:-both}" == tools ]] && return 0
    restore_block || return 1
    log_info "the zsh package and Oh-My-Zsh are kept"
    log_info "backups, if any: $HOME/.dotfiles_backup/"
    return 0
}

# Report missing components without sourcing framework or user startup files.
check_health() {
    local root="$HOME/.oh-my-zsh" plugin entry path
    local -a missing=()
    [[ -r "$root/oh-my-zsh.sh" ]] || missing+=("Oh My Zsh")
    [[ -r "$root/plugins/vi-mode/vi-mode.plugin.zsh" ]] || missing+=(vi-mode)
    for entry in "${ZSH_PLUGINS[@]}"; do
        plugin="${entry%%:*}"
        case "${entry#*:}" in
            themes) path="$root/custom/themes/$plugin/$plugin.zsh-theme" ;;
            plugins) path="$root/custom/plugins/$plugin/$plugin.plugin.zsh" ;;
            *) missing+=("$plugin"); continue ;;
        esac
        [[ -r "$path" ]] || missing+=("$plugin")
    done
    (( ${#missing[@]} )) || return 0
    echo "missing shell components: ${missing[*]}"
    return "$ENVUP_RC_DEGRADED"
}
