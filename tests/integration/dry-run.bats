#!/usr/bin/env bats
# I4 end-to-end: `install --dry-run` for every profile must exit 0 and create
# no config symlinks in $HOME. Runs against the real repo with a throwaway HOME.

setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    TEST_HOME="$(mktemp -d "${BATS_TMPDIR:-/tmp}/envup-int.XXXXXX")"
}
teardown() {
    [[ -n "${TEST_HOME:-}" && -d "$TEST_HOME" ]] && rm -rf "$TEST_HOME"
    return 0
}

_no_config_symlinks() {
    # None of the config targets envup would link should exist after a dry-run.
    [ ! -e "$TEST_HOME/.zshrc" ]
    [ ! -e "$TEST_HOME/.gitconfig" ]
    [ ! -e "$TEST_HOME/.tmux.conf" ]
    [ ! -e "$TEST_HOME/.config/nvim" ]
}

@test "install --dry-run: minimal profile is side-effect free" {
    HOME="$TEST_HOME" run "$REPO_ROOT/envup" install -p minimal --dry-run
    [ "$status" -eq 0 ]
    _no_config_symlinks
}

@test "install --dry-run: standard profile is side-effect free" {
    HOME="$TEST_HOME" run "$REPO_ROOT/envup" install -p standard --dry-run
    [ "$status" -eq 0 ]
    _no_config_symlinks
}

@test "install --dry-run: full profile is side-effect free" {
    HOME="$TEST_HOME" run "$REPO_ROOT/envup" install -p full --dry-run
    [ "$status" -eq 0 ]
    _no_config_symlinks
}

@test "install --dry-run: the shell itself reports no errors" {
    # A helper was renamed and one caller was missed. bash reported it on every
    # single run — `pkg_have: command not found`, three times — and every test
    # here still passed, because they assert exit codes and symlinks and nobody
    # was reading stderr. The cost was not cosmetic: the call it broke was the
    # one that decides whether a prerequisite is already installed, so the
    # answer was always "no" and every install ran apt-get for packages the
    # machine already had.
    local p
    for p in minimal standard full; do
        HOME="$TEST_HOME" run "$REPO_ROOT/envup" install -p "$p" --dry-run
        [[ "$output" != *"command not found"* ]] || { echo "$output"; return 1; }
        [[ "$output" != *"unbound variable"* ]]  || { echo "$output"; return 1; }
        [[ "$output" != *"syntax error"* ]]      || { echo "$output"; return 1; }
    done
}

@test "the read-only commands report no shell errors either" {
    # Same guard, for the commands you run when something already looks wrong.
    # `doctor --authoring` and not `doctor`, because the machine health check
    # probes the network and this suite must pass offline.
    local args
    for args in "status" "status --json" "doctor --authoring" "--version"; do
        # shellcheck disable=SC2086
        HOME="$TEST_HOME" run "$REPO_ROOT/envup" $args
        [[ "$output" != *"command not found"* ]] || { echo "$args: $output"; return 1; }
        [[ "$output" != *"unbound variable"* ]]  || { echo "$args: $output"; return 1; }
    done
}

@test "install --dry-run: previews the resolved install order" {
    HOME="$TEST_HOME" run "$REPO_ROOT/envup" install -p standard --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"install order"* ]]
}

@test "plan equals install preview and protects the whole selection before writing" {
    export HOME="$TEST_HOME" ENVUP_BACKUP_DIR="$TEST_HOME/backups"
    export XDG_CONFIG_HOME="$HOME/.config" ENVUP_STATE_DIR="$HOME/state"
    export ENVUP_PRIV=none
    mkdir "$HOME/blocked"
    for name in curl wget sudo brew chsh; do
        printf '#!/bin/sh\necho called >> "$HOME/calls"\nexit 1\n' > "$HOME/blocked/$name"
        chmod +x "$HOME/blocked/$name"
    done
    export PATH="$HOME/blocked:$PATH"
    echo mine > "$HOME/.gitconfig"
    run "$REPO_ROOT/envup" plan git nvim
    [ "$status" -eq 0 ]
    local plan="$output"
    [[ "$plan" == *"backup"*"$ENVUP_BACKUP_DIR/.gitconfig"* ]]
    run "$REPO_ROOT/envup" install git nvim -n
    [ "$status" -eq 0 ]
    [ "$output" = "$plan" ]
    [ ! -e "$HOME/calls" ]
    [ ! -e "$ENVUP_BACKUP_DIR" ]
    [ ! -e "$ENVUP_STATE_DIR" ]
    [ ! -e "$XDG_CONFIG_HOME" ]
    mkdir "$ENVUP_BACKUP_DIR"
    echo original > "$ENVUP_BACKUP_DIR/.gitconfig"
    for op in plan install; do
        run "$REPO_ROOT/envup" "$op" nvim git --config-only
        [ "$status" -ne 0 ]
        [[ "$output" == *"backup already exists"* ]]
        [ ! -e "$XDG_CONFIG_HOME" ]
        [ "$(cat "$HOME/.gitconfig")" = mine ]
    done
}

@test "plan suppresses gh version telemetry without creating any HOME entries" {
    export HOME="$TEST_HOME" XDG_STATE_HOME="$TEST_HOME/.local/state"
    mkdir "$HOME/bin"
    cat > "$HOME/bin/gh" <<'SH'
#!/bin/sh
if [ "${GH_TELEMETRY:-}" != 0 ]; then
    mkdir -p "$XDG_STATE_HOME/gh"
    touch "$XDG_STATE_HOME/gh/device-id"
fi
echo 'gh version 2.102.1'
SH
    chmod +x "$HOME/bin/gh"
    PATH="$HOME/bin:$PATH" run "$REPO_ROOT/envup" plan gh
    [ "$status" -eq 0 ]
    [ ! -e "$XDG_STATE_HOME" ]
}
