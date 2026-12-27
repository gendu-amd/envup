#!/usr/bin/env bats
load '../test_helper'

setup() {
    common_setup
    export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state"
    export XDG_DATA_HOME="$HOME/.local/share" XDG_CACHE_HOME="$HOME/.cache"
    cli="$REPO_ROOT/envup"
    stub_bin nvim <<'SH'
#!/bin/sh
if [ "$1" = --version ]; then echo 'NVIM v0.11.1'; exit 0; fi
echo "$*" >> "$HOME/headless"
exit 1
SH
}
teardown() { common_teardown; }

@test "tools-only skips even invalid config, plugin checks, repair and removal" {
    mkdir -p "$XDG_CONFIG_HOME" "$HOME/private"
    ln -s "$HOME/private" "$XDG_CONFIG_HOME/nvim"
    echo mine > "$HOME/.gitconfig"
    "$cli" install git nvim --tools-only
    [ "$(manifest_get nvim scope)" = tools ]
    "$cli" status --json | jq -e '[.modules[] | select(.installed)] | length==2 and all(.scope=="tools" and .state=="ok")'
    "$cli" doctor --fix
    "$cli" uninstall --all
    [ "$(cat "$HOME/.gitconfig")" = mine ]
    [ ! -e "$HOME/.gitconfig.local" ]
    [ ! -e "$HOME/headless" ]
    [ ! -e "$ENVUP_BACKUP_DIR" ]
}

@test "config-only and tools-only merge in either order without running plugin hooks" {
    printf '[user]\n name = Existing\n' > "$HOME/.gitconfig"
    "$cli" install --tools-only nvim
    "$cli" install --config-only nvim git
    [ "$(manifest_get git scope)" = config ]
    [ "$(manifest_get nvim scope)" = both ]
    [ "$(manifest_get nvim provider)" = preinstalled ]
    [ -L "$XDG_CONFIG_HOME/nvim/init.lua" ]
    [ "$(git config --global --includes user.name)" = Existing ]
    cp "$HOME/.gitconfig.envup" "$TEST_TMP/first"
    "$cli" install --tools-only git
    [ "$(manifest_get git scope)" = both ]
    cmp "$HOME/.gitconfig.envup" "$TEST_TMP/first"
    [ ! -e "$HOME/headless" ]
}

@test "scope options are mutually exclusive and cannot override upgrade" {
    run "$cli" install --config-only --tools-only git
    [ "$status" -ne 0 ]
    run "$cli" upgrade --tools-only
    [ "$status" -ne 0 ]
    [ ! -e "$ENVUP_MANIFEST" ]
}
