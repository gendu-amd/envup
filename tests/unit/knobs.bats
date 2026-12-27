#!/usr/bin/env bats
# Every ENVUP_* name must be documented or explicitly internal.

load '../test_helper'

setup() { common_setup; }
teardown() { common_teardown; }

# Plumbing: real variables that are deliberately not part of the interface.
# Each line says why, because "internal" ages badly without one.
INTERNAL=(
    ENVUP_ARCH_RAW          # uname -m before normalisation; caps.bats forces it
    ENVUP_HOME              # checkout root derived from the resolved envup executable
    ENVUP_LEGACY_STATE_DIR  # old unscoped state path, retained only for migration
    ENVUP_MANIFEST          # path to the manifest, derived from ENVUP_STATE_DIR
    ENVUP_MANIFEST_SCHEMA   # on-disk manifest format version, bumped by us
    ENVUP_PRIV_ARGV         # the sudo argv caps.sh assembled, for priv_run
    ENVUP_RC_DEGRADED       # ─┐ engine/net/caps exit codes. Callers compare
    ENVUP_RC_NOPRIV         #  │ against the names; nobody sets them from
    ENVUP_RC_OFFLINE        #  │ outside, and a user who did would only be
    ENVUP_RC_SKIPPED        #  │ lying to the status table.
    ENVUP_RC_UNAVAIL        # ─┘
    ENVUP_TS_PAUSE          # set by tmux-sessionizer --launch for itself only
)

# Names the code actually uses. The leading-boundary match keeps _ENVUP_LIB and
# other privately-prefixed locals out — they are not the same namespace.
_code_vars() {
    LC_ALL=C grep --exclude-dir=.git -rhoE '(^|[^A-Za-z0-9_])ENVUP_[A-Z][A-Z0-9_]*' \
        "$REPO_ROOT/envup" "$REPO_ROOT/lib.sh" \
        "$REPO_ROOT/lib" "$REPO_ROOT/modules" \
        "$REPO_ROOT/completions" "$REPO_ROOT/scripts" 2>/dev/null |
        grep -oE 'ENVUP_[A-Z][A-Z0-9_]*' | sed 's/_$//' | sort -u
}

# Names any reader could find. Prose counts — this asks whether the variable is
# discoverable, not whether it sits in a particular table.
_doc_vars() {
    grep -rhoE '(^|[^A-Za-z0-9_])ENVUP_[A-Z][A-Z0-9_]*' \
        "$REPO_ROOT/README.md" "$REPO_ROOT/README.zh-CN.md" \
        "$REPO_ROOT/CONTRIBUTING.md" "$REPO_ROOT/docs" 2>/dev/null |
        grep -oE 'ENVUP_[A-Z][A-Z0-9_]*' | sort -u
}

_is_internal() {
    local v
    for v in "${INTERNAL[@]}"; do [[ "$v" == "$1" ]] && return 0; done
    return 1
}

@test "every ENVUP_* the code uses is documented or declared internal" {
    local v undocumented=() inventory
    inventory="$(_doc_vars)"
    while read -r v; do
        [[ -n "$v" ]] || continue
        _is_internal "$v" && continue
        grep -qx "$v" <<< "$inventory" || undocumented+=("$v")
    done < <(_code_vars)

    if (( ${#undocumented[@]} )); then
        printf 'undocumented and not declared internal:\n'
        printf '  %s\n' "${undocumented[@]}"
        printf 'document it in README.md (and README.zh-CN.md), or add it to\n'
        printf 'INTERNAL in %s with the reason.\n' "$BATS_TEST_FILENAME"
        return 1
    fi
}

@test "the docs name no ENVUP_* that the code has dropped" {
    # The other direction, and the one that bites quietly: a variable gets
    # renamed, the README keeps advertising the old name, and the user's export
    # does nothing at all. Nothing about that failure is visible from either side.
    local v phantom=() inventory
    inventory="$(_code_vars)"
    while read -r v; do
        [[ -n "$v" ]] || continue
        grep -qx "$v" <<< "$inventory" || phantom+=("$v")
    done < <(_doc_vars)

    if (( ${#phantom[@]} )); then
        printf 'documented but no longer in the code:\n'
        printf '  %s\n' "${phantom[@]}"
        return 1
    fi
}

@test "INTERNAL lists nothing the code has already deleted" {
    local v stale=() inventory
    inventory="$(_code_vars)"
    for v in "${INTERNAL[@]}"; do
        grep -qx "$v" <<< "$inventory" || stale+=("$v")
    done

    if (( ${#stale[@]} )); then
        printf 'INTERNAL entries that no longer exist:\n'
        printf '  %s\n' "${stale[@]}"
        return 1
    fi
}

@test "nothing is both documented and declared internal" {
    # A contradiction rather than a gap: the docs promise a knob the code
    # treats as private, so it is one refactor away from being taken out from
    # under someone who read the README and believed it.
    local v both=() inventory
    inventory="$(_doc_vars)"
    for v in "${INTERNAL[@]}"; do
        grep -qx "$v" <<< "$inventory" && both+=("$v")
    done

    if (( ${#both[@]} )); then
        printf 'documented, yet listed as internal:\n'
        printf '  %s\n' "${both[@]}"
        printf 'pick one: drop it from INTERNAL, or stop documenting it.\n'
        return 1
    fi
}
