#!/bin/bash
# Plan the whole selection first. The engine handles each individual module.

# Missing prerequisites are advisory. A provider may have another route.
install_prerequisites() {
    local m d fields
    local -a missing=()
    local -A seen=()
    for m in "$@"; do
        [[ "${scopes[$m]:-both}" == both ]] || continue
        fields="$(module_meta "$m" SELF_DEPS)" || return 1
        while IFS= read -r d; do
            [[ -n "$d" && -z "${seen[$d]:-}" ]] || continue
            seen[$d]=1
            have "$d" || missing+=("$d")
        done <<< "$fields"
    done
    (( ${#missing[@]} )) || return 0
    log_info "installing prerequisites: ${missing[*]}"
    pkg_install "${missing[@]}" || log_warn "could not install prerequisites (${missing[*]}) — modules will work around it"
}

# Plan in a subshell. Only read-only hooks and dry-run link/provider decisions
# may run here. Never invoke arbitrary installation hooks for preview.
plan_module() (
    local m="$1" scope="$2" rc=0
    export ENVUP_DRY_RUN=1
    _engine_load "$m" || return 1
    log_step "[$m] scope=$scope"
    if [[ -n "$APPLIES_IF" ]] && ! eval "$APPLIES_IF"; then
        log_info "skip: $APPLIES_IF"; return 0
    fi
    if [[ "$scope" != config ]]; then
        _engine_hook prepare_tool || return 1
        _engine_tool || rc=$?
        if (( rc == 1 )); then log_error "$_ENG_REASON"; return 1; fi
        log_info "tool: $_ENG_REASON"
    else
        log_info "local config only (no provisioning or downloads)"
    fi
    if [[ "$scope" != tools ]]; then
        _engine_hook validate_config || return 1
        _engine_links || return 1
    fi
    _engine_hook plan_actions
)

install_modules() {
    local profile="$1"; shift
    operation_begin install || return 1

    local -a want=() MODULES=()
    [[ -n "$profile" ]] && { load_profile "$profile" || return 1; want+=("${MODULES[@]}"); }
    (( $# )) && want+=("$@")
    (( ${#want[@]} )) || { load_profile standard || return 1; want=("${MODULES[@]}"); }

    local m
    for m in "${want[@]}"; do module_exists "$m" || { log_error "no such module: $m"; log_hint "see 'envup status'"; return 1; }; done

    local -a order=()
    local -A requires=() results=() scopes=()
    build_install_plan "${want[@]}" || return 1
    if (( ${set_shell:-0} )); then
        if [[ "${requested:-both}" != both || " ${order[*]} " != *" zsh "* ]]; then
            log_error "--set-shell requires a full Zsh installation"; return 1
        fi
        log_info "change login shell with chsh -s <zsh>"
    fi
    local -a selected=()
    for m in "${order[@]}"; do
        scopes[$m]="${requested:-both}"
        if [[ "${_ENVUP_UPGRADE_OWNER:-}" == "$PPID" ]]; then
            scopes[$m]="$(manifest_get "$m" scope)"
            # Only an explicit addition can opt into new configuration.
            # Dependencies absent from the manifest supply executables only.
            if [[ -z "${scopes[$m]}" ]]; then
                if [[ " ${want[*]} " == *" $m "* ]]; then scopes[$m]=both
                else scopes[$m]=tools; fi
            fi
        fi
        if [[ "${scopes[$m]}" == config && -z "$(module_meta "$m" LINKS)" ]]; then
            log_info "[$m] skipped: no configuration"; continue
        fi
        selected+=("$m")
    done
    (( ${#selected[@]} )) || return 0
    order=("${selected[@]}")
    authoring_main "${order[@]}" || return 1
    log_info "install order: ${order[*]}"

    for m in "${order[@]}"; do
        plan_module "$m" "${scopes[$m]}" || { log_error "[$m] configuration preflight failed"; return 1; }
    done
    preview_enabled && return 0
    install_prerequisites "${order[@]}" || return 1

    local d
    local -a good=() degraded=() skipped=() fail=()
    local rc blocked
    for m in "${order[@]}"; do
        blocked=""
        while IFS= read -r d; do
            [[ -n "$d" ]] || continue
            if [[ "${results[$d]}" != ok ]]; then
                blocked="required module $d is ${results[$d]}"
                break
            fi
        done <<< "${requires[$m]}"
        if [[ -n "$blocked" ]]; then
            _engine_install_failure "$m" dependency "$blocked"
            rc=1
        else
            run_module_hook "$m" install "${scopes[$m]}"; rc=$?
        fi
        results[$m]="$(engine_state_label "$rc")"
        case "${results[$m]}" in
            ok)       good+=("$m") ;;
            degraded) degraded+=("$m") ;;
            skipped)  skipped+=("$m") ;;
            *)        fail+=("$m") ;;
        esac
    done
    # Where the links were made from. doctor compares it against where envup is
    # running from, and turns "twenty dangling symlinks" into "the repo moved".
    local state_rc=0
    if (( ${set_shell:-0} )) && [[ "${results[zsh]}" == ok || "${results[zsh]}" == degraded ]]; then
        ( _engine_load zsh && _zsh_make_default ) || state_rc=1
    fi
    if ! preview_enabled && ! manifest_set_root "$ENVUP_HOME"; then
        log_error "could not record checkout root"; state_rc=1
    fi

    echo
    (( ${#good[@]} ))     && log_success "ok:       ${good[*]}"
    (( ${#degraded[@]} )) && log_warn    "degraded: ${degraded[*]} (usable but incomplete — see above)"
    (( ${#skipped[@]} ))  && log_info    "skipped:  ${skipped[*]} (not applicable to this machine)"
    (( ${#fail[@]} ))     && log_error   "failed:   ${fail[*]}"
    [[ -d "$ENVUP_BACKUP_DIR" ]] && log_info "backups: $ENVUP_BACKUP_DIR"

    # Only a real failure is a failing exit status. 'degraded' is a correct,
    # expected outcome on a locked-down server and scripts should not treat it
    # as an error.
    if (( ${#fail[@]} || state_rc )); then
        preview_enabled || log_hint "see log: $ENVUP_LOG_FILE"
        return 1
    fi
    return 0
}

uninstall_modules() {
    local all="$1"; shift
    local -a mods=(${1+"$@"})
    operation_begin uninstall || return 1

    (( all == 1 )) && mapfile -t mods < <(manifest_list)
    (( ${#mods[@]} )) || { log_error "no modules given (use --all or list names)"; return 1; }

    # Uninstall only the requested set (deps are NOT pulled in — removing atuin
    # must not remove zsh).
    local m
    local -a fail=() targets=()
    local -A seen=()
    for m in "${mods[@]}"; do
        module_exists "$m" || { log_error "no such module: $m"; return 1; }
        [[ -z "${seen[$m]:-}" ]] || continue
        seen[$m]=1
        targets+=("$m")
    done
    for m in "${targets[@]}"; do
        local scope; scope="$(manifest_get "$m" scope)"
        if run_module_hook "$m" uninstall "${scope:-both}"; then
            if ! preview_enabled && ! manifest_remove "$m"; then fail+=("$m"); fi
        else fail+=("$m"); fi
    done
    echo
    (( ${#fail[@]} )) && { log_error "uninstall failed for: ${fail[*]}"; return 1; }
    log_success "uninstall complete"
}
