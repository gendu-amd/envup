#!/usr/bin/env bats
load '../test_helper'
setup() {
    common_setup
    export XDG_CONFIG_HOME="$HOME/.config"
    cli="$REPO_ROOT/envup"
    ledger="$ENVUP_STATE_DIR/ownership.tsv"
    printf '[user]\n name = First User\n' > "$HOME/.gitconfig"
    cp "$HOME/.gitconfig" "$TEST_TMP/original"
}
teardown() { common_teardown; }

@test "restore preserves the first backup, Git identity and tools across repair and upgrade" {
    echo '# prior' > "$HOME/.gitconfig.envup"
    "$cli" install git
    cp "$ledger" "$TEST_TMP/first"
    "$cli" install git
    "$cli" restore git -n
    cmp "$ledger" "$TEST_TMP/first"
    [ -L "$HOME/.gitconfig" ]
    "$cli" restore git
    [ "$(manifest_get git scope)" = tools ]
    "$cli" restore --all
    "$cli" doctor --fix
    ENVUP_OFFLINE=1 run "$cli" upgrade --keep-going
    [ "$status" -ne 0 ]
    [[ "$output" == *'ok:       git'* ]]
    [ ! -L "$HOME/.gitconfig" ]
    cmp "$HOME/.gitconfig" "$TEST_TMP/original"
    cmp "$ENVUP_BACKUP_DIR/.gitconfig" "$TEST_TMP/original"
    [ "$(cat "$HOME/.gitconfig.envup")" = '# prior' ]
    [ "$(git config --file "$HOME/.gitconfig.local" user.name)" = 'First User' ]
}

@test "uninstall retains original files, directories and broken links for later restore" {
    local n="$XDG_CONFIG_HOME/nvim"
    mkdir -p "$n/lua"
    echo private > "$n/local.lua"
    echo tree > "$n/lua/original"
    ln -s nowhere "$n/init.lua"
    "$cli" install --config-only git nvim
    "$cli" uninstall --all
    [ ! -e "$HOME/.gitconfig" ]
    "$cli" restore --all
    cmp "$HOME/.gitconfig" "$TEST_TMP/original"
    [ "$(readlink "$n/init.lua")" = nowhere ]
    [ "$(cat "$n/lua/original")" = tree ]
    [ "$(cat "$n/local.lua")" = private ]
    [ ! -L "$n/hosts" ]
    [ ! -s "$ledger" ]
    [ -z "$(manifest_list)" ]
}

@test "restore protects changed generated files and replacement targets, then retries" {
    "$cli" install --config-only git
    cp "$HOME/.gitconfig.envup" "$TEST_TMP/generated"
    echo '# added' >> "$HOME/.gitconfig.envup"
    run "$cli" plan delta
    [ "$status" -ne 0 ]
    [[ "$output" == *".gitconfig.envup"* ]]
    "$cli" plan delta --tools-only
    rm "$HOME/.gitconfig"
    echo mine > "$HOME/.gitconfig"
    for op in restore uninstall plan install; do
        run "$cli" "$op" git
        [ "$status" -ne 0 ]
        [[ "$output" == *".gitconfig"* ]]
        [ "$(cat "$HOME/.gitconfig")" = mine ]
        grep -q added "$HOME/.gitconfig.envup"
        [ -s "$ledger" ]
    done
    rm "$HOME/.gitconfig"
    cp "$TEST_TMP/generated" "$HOME/.gitconfig.envup"
    "$cli" restore git
    cmp "$HOME/.gitconfig" "$TEST_TMP/original"
    ! manifest_has git
}

@test "a damaged or missing backup blocks its target and allows a later retry" {
    "$cli" install git
    echo damaged >> "$ENVUP_BACKUP_DIR/.gitconfig"
    run "$cli" uninstall git
    [ "$status" -ne 0 ]
    [ -L "$HOME/.gitconfig" ]
    run "$cli" restore git
    [ "$status" -ne 0 ]
    [ -L "$HOME/.gitconfig" ]
    rm "$ENVUP_BACKUP_DIR/.gitconfig"
    run "$cli" restore git
    [ "$status" -ne 0 ]
    [ -L "$HOME/.gitconfig" ]
    cp "$TEST_TMP/original" "$ENVUP_BACKUP_DIR/.gitconfig"
    "$cli" restore git
    cmp "$TEST_TMP/original" "$HOME/.gitconfig"
}

@test "legacy links remain maintainable but never imply a missing original" {
    rm "$HOME/.gitconfig"
    ln -s "$REPO_ROOT/modules/git/files/.gitconfig" "$HOME/.gitconfig"
    mkdir -p "$ENVUP_STATE_DIR"
    printf 'git\tok\tpreinstalled\n' > "$ENVUP_MANIFEST"
    "$cli" install git
    run "$cli" restore git
    [ "$status" -ne 0 ]
    [ -L "$HOME/.gitconfig" ]
    # A legacy target must not strand the rest of the module mid-restore.
    [ -L "$HOME/.config/git/ignore" ]
    "$cli" plan git
    "$cli" uninstall git
    run "$cli" restore git
    [ "$status" -ne 0 ]
}

@test "a redirected parent cannot redirect restore or uninstall" {
    "$cli" install --config-only nvim
    mv "$XDG_CONFIG_HOME/nvim" "$HOME/private"
    ln -s "$HOME/private" "$XDG_CONFIG_HOME/nvim"
    for op in restore uninstall; do
        run "$cli" "$op" nvim
        [ "$status" -ne 0 ]
        [ -L "$HOME/private/init.lua" ]
    done
}

@test "failed ownership write leaves the original in place and a stopped rename is recoverable" {
    mkdir -p "$ENVUP_HOME/files"
    echo shared > "$ENVUP_HOME/files/git"
    NAME=git
    run bash -c 'source "$ENVUP_HOME/lib.sh"; NAME=git; ownership_write() { return 1; }; safe_link files/git "$HOME/.gitconfig"'
    [ "$status" -ne 0 ]
    cmp "$TEST_TMP/original" "$HOME/.gitconfig"
    [ ! -e "$ledger" ]
    ownership_claim git "$HOME/.gitconfig" link "$ENVUP_HOME/files/git"
    mkdir -p "$ENVUP_BACKUP_DIR"
    mv "$HOME/.gitconfig" "$ENVUP_BACKUP_DIR/.gitconfig"
    mkdir -p "$ENVUP_HOME/modules/git"
    echo NAME=git > "$ENVUP_HOME/modules/git/meta.sh"
    restore_module git
    cmp "$TEST_TMP/original" "$HOME/.gitconfig"
    [ ! -s "$ledger" ]
}

@test "Nvim restores a legacy directory link without discarding private edits" {
    local n="$XDG_CONFIG_HOME/nvim"
    mkdir -p "$XDG_CONFIG_HOME"
    ln -s "$REPO_ROOT/modules/nvim/files" "$n"
    "$cli" install nvim --config-only
    echo mine > "$n/local.lua"
    run "$cli" restore nvim
    [ "$status" -ne 0 ]
    [ "$(cat "$n/local.lua")" = mine ]
    mv "$n/local.lua" "$HOME/saved.lua"
    "$cli" restore nvim
    [ "$(readlink "$n")" = "$REPO_ROOT/modules/nvim/files" ]
}

@test "a failed final manifest update can be retried without touching a restored file" {
    "$cli" install git
    export REAL_MV="$(command -v mv)"
    stub_bin mv <<'SH'
#!/bin/sh
for dest; do :; done
[ "$dest" != "$ENVUP_STATE_DIR/installed" ] || exit 1
exec "$REAL_MV" "$@"
SH
    run "$cli" restore git
    [ "$status" -ne 0 ]
    [ ! -L "$HOME/.gitconfig" ]
    cmp "$TEST_TMP/original" "$HOME/.gitconfig"
    echo '# after recovery' >> "$HOME/.gitconfig"
    rm "$STUB_BIN/mv"
    "$cli" restore git
    [ "$(manifest_get git scope)" = tools ]
    [ ! -s "$ledger" ]
    grep -q 'after recovery' "$HOME/.gitconfig"
}

@test "partial restoration prevents re-adoption by repair and upgrade" {
    "$cli" install git
    mv "$HOME/.config/git/ignore" "$HOME/saved"
    echo edited > "$HOME/.config/git/ignore"
    run "$cli" restore git
    [ "$status" -ne 0 ]
    cmp "$HOME/.gitconfig" "$TEST_TMP/original"
    export ENVUP_BACKUP_DIR="$TEST_TMP/new-backup"
    run "$cli" doctor --fix --module git
    [ "$status" -ne 0 ]
    [ ! -L "$HOME/.gitconfig" ]
    mv "$HOME/saved" "$HOME/.config/git/ignore"
    ENVUP_OFFLINE=1 run "$cli" upgrade --keep-going
    [ ! -L "$HOME/.gitconfig" ]
    [ ! -e "$ENVUP_BACKUP_DIR/.gitconfig" ]
    "$cli" restore git
    [ "$(manifest_get git scope)" = tools ]
    [ ! -s "$ledger" ]
}

@test "Nvim migration preview identifies private conflicts before removing links" {
    local n="$XDG_CONFIG_HOME/nvim"
    mkdir -p "$XDG_CONFIG_HOME"
    ln -s "$REPO_ROOT/modules/nvim/files" "$n"
    "$cli" install nvim --config-only
    "$cli" restore nvim -n
    echo mine > "$n/local.lua"
    for opt in -n ""; do
        run "$cli" restore nvim $opt
        [ "$status" -ne 0 ]
        [[ "$output" == *"$n/local.lua"* ]]
        [ -L "$n/init.lua" ]
    done
}

@test "uninstall uses recorded Nvim links when XDG_CONFIG_HOME changes" {
    local n="$XDG_CONFIG_HOME/nvim"
    mkdir -p "$n"
    echo original > "$n/init.lua"
    "$cli" install nvim --config-only
    export XDG_CONFIG_HOME="$HOME/second"
    mkdir -p "$XDG_CONFIG_HOME/nvim"
    ln -s "$REPO_ROOT/modules/nvim/files/init.lua" "$XDG_CONFIG_HOME/nvim/init.lua"
    "$cli" uninstall nvim
    [ ! -L "$n/init.lua" ]
    [ -L "$XDG_CONFIG_HOME/nvim/init.lua" ]
    "$cli" restore nvim
    [ "$(cat "$n/init.lua")" = original ]
}
