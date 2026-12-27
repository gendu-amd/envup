#!/bin/bash
# ============================================
# envup — module authoring checks (`envup doctor --authoring`)
# ============================================
# Static validation of the module contract, run against the *repo* rather than
# the machine. It catches the mistakes that are invisible until the one machine
# where they matter: a package name that only exists on Debian, a bare curl that
# escapes the mirror, an install.sh left over from the v1 contract that nothing
# will ever run again.
#
# Read-only, no logs, no network. CI runs it on every push.
#
# Depends on: log.sh, module.sh
# ============================================

# The contract's field list, read out of _engine_load rather than copied here.
# A copy kept in sync by hand is a copy that goes stale, and this particular
# staleness is silent in both directions: a new field would be reported as a
# typo, and a typo would be accepted as a field.
_authoring_fields() {
    sed -n '/^_engine_load()/,/^}/p' "$_ENVUP_LIB/engine.sh" |
        grep -oE '\b[A-Z][A-Z0-9_]*=' | tr -d '='
}

# Fields meta.sh sets that the engine has never heard of. `VERIFY_MIN_VER=1.0`
# is not an error anywhere — the engine reads VERIFY_MIN_VERSION, finds it
# empty, and skips the version gate. The module looks fine and silently isn't.
#
# A module may still define a field of its own (zsh's ZSH_PLUGINS, tmux's
# TMUX_PLUGINS) as long as something in the module reads it back. What is left
# after that rule is a name nothing anywhere uses, which can only be a mistake.
_authoring_unknown_fields() {
    local m="$1" dir="$2" known name n=0
    known="${_known_fields:- $(_authoring_fields | tr '\n' ' ')}"
    while IFS= read -r name; do
        [[ " $known " == *" $name "* ]] && continue
        grep -qE '\$\{?'"$name"'\b' "$dir"/meta.sh "$dir"/hooks.sh 2>/dev/null && continue
        log_error "[$m] meta.sh sets $name, which nothing reads — misspelt contract field?"
        n=$((n + 1))
    done < <(grep -oE '^[[:space:]]*(declare[[:space:]]+-[a-zA-Z]+[[:space:]]+)?[A-Z][A-Z0-9_]*\+?=' "$dir/meta.sh" |
             sed 's/^[[:space:]]*//; s/^declare[[:space:]]*-[a-zA-Z]*[[:space:]]*//; s/+*=$//' | sort -u)
    return "$n"
}

# Print the issue count. Return nonzero if metadata cannot be loaded safely
# for the cross-module checks, even if other modules are still usable.
authoring_module() {
    local m="$1" dir="$ENVUP_HOME/modules/$1" n=0 f d p e src dst

    [[ -f "$dir/meta.sh" ]] || { log_error "[$m] no meta.sh"; echo 1; return 1; }
    for f in "$dir/meta.sh" "$dir/hooks.sh"; do
        [[ -f "$f" ]] || continue
        "${BASH:-bash}" -n "$f" 2>/dev/null || { log_error "[$m] $(basename "$f"): syntax error"; n=$((n+1)); }
    done
    (( n )) && { echo "$n"; return 1; }

    # authoring_main already calls this function in a subshell. Load once for
    # all field checks, after rejecting actions and malformed source.
    if _module_meta_has_actions "$dir/meta.sh"; then
        log_error "[$m] meta.sh runs install steps — meta.sh is declarative, use hooks.sh"
        echo 1; return 1
    fi
    local NAME="" DESCRIPTION="" DEPENDS=() PROVIDERS=() LINKS=() CLEAN_PATHS=()
    # shellcheck source=/dev/null
    source "$dir/meta.sh" >/dev/null || { log_error "[$m] cannot load meta.sh"; echo 1; return 1; }
    [[ -n "$NAME" ]] || { log_error "[$m] meta.sh: missing NAME"; n=$((n+1)); }
    if [[ -n "$NAME" && "$NAME" != "$m" ]]; then
        log_error "[$m] NAME must match the module directory"; n=$((n+1))
    fi
    [[ -n "$DESCRIPTION" ]] || { log_error "[$m] meta.sh: missing DESCRIPTION"; n=$((n+1)); }

    for d in ${DEPENDS[@]+"${DEPENDS[@]}"}; do
        [[ -n "$d" ]] || continue
        module_exists "$d" || { log_error "[$m] DEPENDS on missing module: $d"; n=$((n+1)); }
    done

    # The v1 contract is gone: an install.sh left behind is dead code that
    # nothing will ever run, which is worse than an error.
    for f in install.sh uninstall.sh; do
        [[ -e "$dir/$f" ]] && { log_error "[$m] $f is from the old contract — move it into hooks.sh"; n=$((n+1)); }
    done

    # Every byte envup pulls goes through lib/net.sh, which is where the
    # mirror, the proxy, the offline check and the timeout live. A hand-rolled
    # download in a module silently escapes all four.
    for f in "$dir/meta.sh" "$dir/hooks.sh"; do
        [[ -f "$f" ]] || continue
        # Comments stripped first: several modules legitimately *mention* curl
        # in a SELF_DEPS note, and a linter that cries wolf gets switched off.
        if sed 's/#.*//' "$f" | grep -Eq '(^|[^[:alnum:]_./-])(curl|wget)[[:space:]]|git[[:space:]]+clone'; then
            log_error "[$m] $(basename "$f"): bare curl/wget/git clone — use net_fetch / net_clone"; n=$((n+1))
        fi
    done

    for e in ${PROVIDERS[@]+"${PROVIDERS[@]}"}; do
        [[ -n "$e" ]] || continue
        case "${e%%:*}" in
            system|github_release|git|script|manual) ;;
            *) log_error "[$m] unknown provider: $e"; n=$((n+1)) ;;
        esac
    done

    local opt
    [[ "${scopes[$m]:-both}" == tools ]] && LINKS=()
    for e in ${LINKS[@]+"${LINKS[@]}"}; do
        [[ -n "$e" ]] || continue
        opt=0; [[ "$e" == '?'* ]] && { opt=1; e="${e#\?}"; }
        src="${e%%:*}"; dst="${e#*:}"
        if [[ "$src" == "$e" || -z "$src" || "$dst" != /* ]]; then
            log_error "[$m] malformed LINKS entry (want 'src:dst'): $e"; n=$((n+1)); continue
        fi
        # '?' means the module already said missing is fine — a hosts/<hostname>
        # file exists on the one machine it describes and nowhere else, so
        # warning about it would fire on every other machine, forever.
        [[ "$src" == /* ]] || src="$ENVUP_HOME/$src"
        if (( ! opt )) && [[ ! -e "$src" ]]; then
            log_error "[$m] LINKS source does not exist: $src"; n=$((n+1))
        fi
    done

    for p in ${CLEAN_PATHS[@]+"${CLEAN_PATHS[@]}"}; do
        case "$p" in
            *".local/share/atuin"*|*".local/share/zoxide"*|*resurrect*|*".atuin"*|*".zsh_history"*|*".bash_history"*)
                log_error "[$m] CLEAN_PATHS includes user data (clean must never delete it): $p"; n=$((n+1)) ;;
        esac
    done

    _authoring_unknown_fields "$m" "$dir" || n=$((n + $?))

    echo "$n"
}

# Two modules linking different sources to the same destination: whichever
# installs second wins, and the loser's config is simply absent with nothing
# reported. Check the selected set together, including its dependencies during
# install; an unrelated module must not prevent installing this set.
authoring_links_unique() {
    local -A owner=() sources=(); local m e src dst original parent other n=0
    local -a mods=(${1+"$@"})
    (( ${#mods[@]} )) || mapfile -t mods < <(modules_available)
    for m in "${mods[@]}"; do
        [[ "${scopes[$m]:-both}" == tools ]] && continue
        while IFS= read -r e; do
            [[ -n "$e" ]] || continue
            src="${e#\?}"; src="${src%%:*}"
            [[ "$src" == /* ]] || src="$ENVUP_HOME/$src"
            if [[ "$e" == '?'* ]] && ! link_source_ready "$src" &&
               ! plugin_may_arrive "$src" "${scopes[$m]:-both}"; then continue; fi
            e="${e#\?}"; dst="${e#*:}"
            [[ "$dst" == "$e" || "$dst" != /* ]] && continue # malformed; reported already
            original="$dst"
            # Resolve the parent only: replacing distinct symlinks to the same
            # source is fine, but two parent aliases can address the same link.
            parent="$(_realpath "${dst%/*}")"
            dst="${parent%/}/${dst##*/}"
            if [[ -n "${owner[$dst]:-}" && "${sources[$dst]}" != "$src" ]]; then
                log_error "[$m] LINKS destination already claimed by ${owner[$dst]}: $dst"
                n=$((n + 1))
            else
                # A child link would write through a newly linked directory
                # into its source tree, regardless of installation order.
                for other in ${owner[@]+"${!owner[@]}"}; do
                    if [[ "$dst" == "$other"/* || "$other" == "$dst"/* ||
                          "$original" == "$other"/* || "$other" == "$original"/* ]]; then
                        log_error "[$m] LINKS destination overlaps ${owner[$other]}: $dst and $other"
                        n=$((n + 1))
                        break
                    fi
                done
                # Keep declared paths too: on reinstall, an existing directory
                # link resolves children into the repo and hides their overlap.
                owner[$original]="$m"
                sources[$original]="$src"
                owner[$dst]="$m"
                sources[$dst]="$src"
            fi
        done < <(module_meta "$m" LINKS)
    done
    echo "$n"
}

# authoring_main [module...] — check every module, or the named ones.
authoring_main() {
    local -a mods=(${1+"$@"})
    (( ${#mods[@]} )) || mapfile -t mods < <(modules_available)

    local total=0 m one _known_fields
    local -a checked=()
    _known_fields=" $(_authoring_fields | tr '\n' ' ')"

    for m in "${mods[@]}"; do
        # authoring_module reports its count on stdout, so every message it
        # logs has to go to stderr. log_error and log_warn already do; keep it
        # that way if you add one.
        module_exists "$m" || { log_error "invalid module: $m"; return 1; }
        if one="$(authoring_module "$m")"; then checked+=("$m"); fi
        [[ "$one" =~ ^[0-9]+$ ]] || { log_error "[$m] validation failed"; return 1; }
        total=$((total + one))
    done
    if (( ${#checked[@]} )); then
        one="$(authoring_links_unique "${checked[@]}")" || return 1
        total=$((total + one))
    fi

    echo
    if (( total )); then
        log_error "module validation: $total authoring issue(s) found"
        return 1
    fi
    log_success "module validation: metadata OK (${#mods[@]} checked)"
}
