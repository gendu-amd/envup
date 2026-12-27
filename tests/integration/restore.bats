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
