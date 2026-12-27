#!/bin/bash
# Update the checkout, then reinstall recorded modules through cmd_install.
# Managed links follow checkout changes immediately; source/provider failures
# must report the resulting revision rather than imply a complete rollback.
# Depends on: log.sh, net.sh, health.sh

# _upgrade_git — is $ENVUP_HOME something git can act on at all?
_upgrade_git() {
    have git || { log_error "git is not installed — envup upgrade cannot update the source"; return 1; }
    git -C "$ENVUP_HOME" rev-parse --git-dir >/dev/null 2>&1 && return 0
    log_error "$ENVUP_HOME is not a git checkout"
    log_hint "installed from an archive? re-clone it: git clone <url> $ENVUP_HOME"
    return 1
}

# _upgrade_branch — the branch name, or empty when HEAD is detached.
_upgrade_branch() { git -C "$ENVUP_HOME" symbolic-ref --short -q HEAD 2>/dev/null; }

# _upgrade_detached_note — the message for a detached HEAD, which is a certain
# failure for `git pull` and worth catching before spending the network budget
# on a fetch that cannot be used.
_upgrade_detached_note() {
    local at; at="$(git -C "$ENVUP_HOME" describe --tags --always 2>/dev/null)"
    log_error "HEAD is detached${at:+ at $at} — there is no branch to pull"
    log_hint "this is what 'envup upgrade --ref ${at:-<tag>}' leaves behind, by design"
    log_hint "back to the branch: envup upgrade --ref main"
}

# _upgrade_dirty — report uncommitted changes, most explainable cause first.
# Returns 0 when it printed something, 1 when the tree is clean.
_upgrade_dirty() {
    local -a drift=() other=()
    local line path n=0

    while IFS= read -r line; do [[ -n "$line" ]] && drift+=("${line#*$'\t'}"); done < <(health_drift)

    # Everything else that is modified or staged. Submodules move whenever a
    # plugin updates; that is expected state, not an obstacle worth naming.
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        path="${line:3}"
        [[ -f "$ENVUP_HOME/$path/.git" || -d "$ENVUP_HOME/$path/.git" ]] && continue
        printf '%s\n' "${drift[@]+"${drift[@]}"}" | grep -qxF "$path" && continue
        other+=("$path")
    done < <(git -C "$ENVUP_HOME" status --porcelain --untracked-files=no 2>/dev/null)

    (( ${#drift[@]} + ${#other[@]} )) || return 1

    if (( ${#drift[@]} )); then
        log_error "managed config files have been edited in place:"
        for path in "${drift[@]}"; do
            (( ++n > 5 )) && { log_error "  ... and $(( ${#drift[@]} - 5 )) more"; break; }
            log_error "  $path"
        done
        log_hint "these are the files your shell symlinks to, so something wrote through the link"
        log_hint "move the additions out and restore the repo: envup adopt"
    fi
    if (( ${#other[@]} )); then
        n=0
        log_error "the checkout has uncommitted changes:"
        for path in "${other[@]}"; do
            (( ++n > 5 )) && { log_error "  ... and $(( ${#other[@]} - 5 )) more"; break; }
            log_error "  $path"
        done
        log_hint "commit them, or set them aside: git -C $ENVUP_HOME stash"
    fi
    return 0
}

# _upgrade_why — everything envup knows about why the update just failed, in
# the order a person would check. git has already printed its own message; this
# says what it means for this repo.
_upgrade_why() {
    local branch upstream
    branch="$(_upgrade_branch)"

    if [[ -z "$branch" ]]; then _upgrade_detached_note; return 0; fi
    if _upgrade_dirty; then return 0; fi

    if ! upstream="$(git -C "$ENVUP_HOME" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)" ||
       [[ -z "$upstream" ]]; then
        log_error "branch '$branch' is not tracking anything — git has nowhere to pull from"
        log_hint "git -C $ENVUP_HOME branch --set-upstream-to=origin/$branch $branch"
        return 0
    fi

    if [[ "${ENVUP_NET:-}" == offline ]]; then
        log_error "no route to the network — the source cannot be updated here"
        return 0
    fi

    log_error "git could not update '$branch' from $upstream — its message is above"
    log_hint "check it by hand: git -C $ENVUP_HOME status && git -C $ENVUP_HOME pull"
    return 0
}

# A submodule failure can occur after HEAD changed; report the actual checkout.
_upgrade_source_result() {
    local before="$1" after
    after="$(git -C "$ENVUP_HOME" rev-parse HEAD 2>/dev/null)" || after=unknown
    if [[ "${2:-}" == success ]]; then log_info "source checkout: $after"; return 0; fi
    if [[ "$before" == "$after" ]]; then
        log_info "source HEAD unchanged at $after; submodule changes were not rolled back"
    else
        log_warn "source HEAD changed: $before -> $after; checkout changes were not rolled back"
    fi
}

# Refuse to hand a partial installation to a CLI that would reinstall it
# with both scopes. Preview only inspects locally available revisions.
_upgrade_check_scopes() {
    local ref="$1" schema
    [[ -n "$ref" ]] || return 0
    _manifest_rows | awk -F '\t' '$9=="tools" || $9=="config" {partial=1} END {exit !partial}' || return 0
    schema="$(git -C "$ENVUP_HOME" show "$ref:lib/manifest.sh" 2>/dev/null |
        sed -n 's/^ENVUP_MANIFEST_SCHEMA=\([0-9]*\)$/\1/p')"
    if [[ ! "$schema" =~ ^[0-9]+$ ]] || (( schema < 4 )); then
        log_error "cannot verify installation scope support in '$ref'; keeping the current checkout"
        return 1
    fi
}

# upgrade_source [ref] — move the checkout forward. 2 blocks even --keep-going.
# with the reason already reported. Honours ENVUP_DRY_RUN.
upgrade_source() {
    local ref="${1:-}"

    if [[ "${ENVUP_DRY_RUN:-0}" == 1 ]]; then
        _upgrade_check_scopes "$ref" || return 2
        if [[ -n "$ref" ]]; then log_info "[dry-run] would: git fetch --tags && git checkout $ref"
        else log_info "[dry-run] would: git pull --ff-only --no-recurse-submodules"; fi
        return 0
    fi

    if offline_requested; then
        log_error "offline: source upgrade requires remote Git access"
        return 1
    fi
    _upgrade_git || return 1
    local before; before="$(git -C "$ENVUP_HOME" rev-parse HEAD)" || return 1

    if [[ -n "$ref" ]]; then
        if ! ( cd "$ENVUP_HOME" && net_run "git fetch" -- git fetch --tags --no-recurse-submodules ); then
            log_error "fetch for '$ref' failed"
            _upgrade_source_result "$before"; return 1
        fi
        _upgrade_check_scopes "$ref" || return 2
        if ! git -C "$ENVUP_HOME" checkout "$ref"; then
            log_error "checkout of '$ref' failed"
            _upgrade_dirty || {
                log_error "no tag or branch called '$ref'"
                log_hint "what is available: git -C $ENVUP_HOME tag; git -C $ENVUP_HOME branch -r"
            }
            _upgrade_source_result "$before"; return 1
        fi
        # Installation hooks update only their own selected submodules.
        _upgrade_source_result "$before" success; return 0
    fi

    # A detached HEAD cannot be pulled into, so say so instead of spending the
    # network timeout finding out.
    [[ -n "$(_upgrade_branch)" ]] || { _upgrade_detached_note; return 1; }

    if ( cd "$ENVUP_HOME" && net_run "git pull" -- git pull --ff-only --no-recurse-submodules ); then
        _upgrade_source_result "$before" success; return 0
    fi
    log_error "git pull failed"
    _upgrade_why
    _upgrade_source_result "$before"
    return 1
}

upgrade_modules() {
    local ref="$1" keep="$2"; shift 2
    local -a fwd=(${1+"$@"})
    operation_begin upgrade || return 1

    # upgrade_source reports its own reason — see lib/upgrade.sh, which knows
    # the failures this repo's design actually produces (a config edited
    # through its symlink, a HEAD left detached by an earlier --ref).
    local ok=1
    upgrade_source "$ref" || {
        [[ $? != 2 ]] || return 1
        ok=0
        [[ $keep == 1 ]] || { log_hint "use --keep-going to reinstall with the current source"; return 1; }
    }

    local -a inst=(); mapfile -t inst < <(manifest_list)
    if (( ${#inst[@]} == 0 && ${#fwd[@]} == 0 )); then
        log_info "nothing installed to upgrade"; return $(( 1 - ok ))
    fi
    preview_enabled && fwd+=(--dry-run)
    # Older checkouts must reject an unsupported locked request, not ignore it.
    [[ "$ENVUP_TOOL_POLICY" == locked ]] && fwd+=(--tools locked)

    # fwd is empty for a plain `envup upgrade`, and bash before 4.4 treats
    # expanding an empty array under `set -u` as an unbound variable. The
    # ${a[@]+...} form is how the rest of the codebase says "expand to nothing".
    # Reload the entry point and libraries from the checkout we just selected.
    _ENVUP_UPGRADE_OWNER="$$" "$BASH" "$ENVUP_HOME/envup" install "${fwd[@]+"${fwd[@]}"}" "${inst[@]}"; local rc=$?
    if (( ok == 0 )); then echo; log_error "REMINDER: source update was incomplete; reinstalled the current checkout without rolling back its changes"; return 1; fi
    if (( rc != 0 )); then
        log_error "installation incomplete; source remains at $(git -C "$ENVUP_HOME" rev-parse HEAD 2>/dev/null); tool/config/plugin changes were not rolled back as a whole"
    fi
    return $rc
}
