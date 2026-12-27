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

@test "mixed scope maintenance never provisions, imports history or adds shell config" {
    echo history > "$HOME/.zsh_history"
    for name in zsh atuin delta; do
        stub_bin "$name" <<'SH'
#!/bin/sh
if [ "$1" = --version ]; then echo "tool 1.0"; exit; fi
echo "$*" >> "$HOME/calls"; exit 1
SH
    done
    for name in curl wget brew sudo chsh; do
        stub_bin "$name" <<'SH'
#!/bin/sh
echo "$0" >> "$HOME/calls"; exit 1
SH
    done
    export REAL_GIT="$(command -v git)"
    stub_bin git <<'SH'
#!/bin/sh
case " $* " in
  *" pull "*) exit 0 ;;
  *" submodule "*|*" clone "*|*" fetch "*) echo "$*" >> "$HOME/calls"; exit 1 ;;
  *) exec "$REAL_GIT" "$@" ;;
esac
SH
    export ENVUP_NET=direct
    "$cli" install git zsh atuin delta --tools-only
    "$cli" install nvim jq lazygit --config-only
    [ "$(manifest_get git scope)" = tools ]
    ! manifest_has jq
    rm "$XDG_CONFIG_HOME/nvim/init.lua"
    "$cli" doctor --fix
    [ -L "$XDG_CONFIG_HOME/nvim/init.lua" ]
    "$cli" upgrade
    [ "$(manifest_get nvim scope)" = config ]
    [ ! -e "$HOME/.gitconfig" ]
    [ ! -e "$HOME/.bashrc" ]
    [ ! -e "$HOME/.zshrc" ]
    [ ! -e "$HOME/headless" ]
    [ ! -e "$HOME/calls" ]
}

@test "config-only still deploys when the tool is unusable" {
    stub_bin nvim <<'SH'
#!/bin/sh
exit 1
SH
    "$cli" install --config-only nvim
    [ -L "$XDG_CONFIG_HOME/nvim/init.lua" ]
    [ "$(manifest_get nvim state)" = degraded ]
    [ "$(manifest_get nvim scope)" = config ]
}

@test "only an explicit full Zsh request can change the login shell" {
    export SHELL=/bin/bash ENVUP_OFFLINE=1
    stub_bin chsh <<'SH'
#!/bin/sh
echo "$*" >> "$HOME/changes"
SH
    stub_bin zsh <<'SH'
#!/bin/sh
echo zsh 5.9
SH
    run "$cli" install git --set-shell
    [ "$status" -ne 0 ]
    run "$cli" install zsh --tools-only --set-shell
    [ "$status" -ne 0 ]
    run "$cli" plan zsh --set-shell
    [ "$status" -eq 0 ]
    [[ "$output" == *chsh* ]]
    "$cli" install zsh
    [ ! -e "$HOME/.bashrc" ]
    [ ! -e "$HOME/changes" ]
    "$cli" install zsh --set-shell
    [ "$(cat "$HOME/changes")" = "-s $STUB_BIN/zsh" ]
    [ ! -e "$HOME/.bashrc" ]
}

@test "server fails without required tmux and still supplies independent tools" {
    export ENVUP_OFFLINE=1 ENVUP_PRIV=none
    for name in zsh fzf rg fd jq bat zoxide; do
        stub_bin "$name" <<'SH'
#!/bin/sh
echo version 1.0
SH
    done
    stub_bin tmux <<'SH'
#!/bin/sh
exit 1
SH
    run "$cli" install -p server
    [ "$status" -eq 1 ]
    [[ "$output" == *"failed:   tmux"* ]]
    [ "$(manifest_install_get tmux phase)" = tool ]
    [ ! -e "$HOME/.tmux.conf" ]
    [ "$(manifest_get zoxide state)" = ok ]
    [ "$(manifest_get zsh state)" = degraded ]
    [ ! -e "$HOME/.bashrc" ]
}

@test "config-only carries identity without Git" {
    printf '[user]\n name = Existing\n' > "$HOME/.gitconfig"
    local real_git="$(command -v git)"
    isolate_path cksum tar
    rm "$TEST_TMP/isolated-bin/git"
    "$cli" install git --config-only
    [ "$(manifest_get git state)" = degraded ]
    [ "$("$real_git" config --global --includes user.name)" = Existing ]
}

@test "preview and config-only never probe sudo even with a proxy" {
    stub_bin sudo <<'SH'
#!/bin/sh
touch "$HOME/sudo-ran"
SH
    export ENVUP_PRIV=sudo https_proxy=http://proxy.invalid
    unset ENVUP_PRIV_KEEP_ENV
    "$cli" plan git
    "$cli" install git -n
    "$cli" install git --config-only
    [ ! -e "$HOME/sudo-ran" ]
}

@test "upgrade does not expand an uninstalled dependency to full configuration" {
    stub_bin lazygit <<'SH'
#!/bin/sh
echo lazygit 0.54.0
SH
    export REAL_GIT="$(command -v git)"
    stub_bin git <<'SH'
#!/bin/sh
case " $* " in *" pull "*) exit 0 ;; esac
exec "$REAL_GIT" "$@"
SH
    printf '[user]\n name = Existing\n' > "$HOME/.gitconfig"
    "$cli" install lazygit --tools-only
    "$cli" uninstall git
    "$cli" upgrade
    [ ! -L "$HOME/.gitconfig" ]
    [ ! -e "$HOME/.gitconfig.envup" ]
    [ "$(manifest_get git scope)" = tools ]
    [ "$(manifest_get lazygit scope)" = tools ]
}

@test "Git preserves included identity without modifying existing private overrides" {
    printf '[user]\n name = Alice\n email = a@example.invalid\n' > "$HOME/identity"
    printf '[include]\n path = ~/identity\n' > "$HOME/.gitconfig"
    printf '[color]\n ui = auto\n' > "$HOME/.gitconfig.local"
    cp "$HOME/.gitconfig.local" "$TEST_TMP/private"
    for op in plan install; do
        run "$cli" "$op" git --config-only
        [ "$status" -ne 0 ]
        [[ "$output" == *".gitconfig.local"* ]]
        [ ! -L "$HOME/.gitconfig" ]
        cmp "$TEST_TMP/private" "$HOME/.gitconfig.local"
    done
    mv "$HOME/.gitconfig.local" "$TEST_TMP/saved"
    "$cli" install git --config-only
    [ "$(git config --global --includes user.name)" = Alice ]
    [ "$(git config --global --includes user.email)" = a@example.invalid ]
    "$cli" install git --config-only
}

@test "Git refuses to silently drop direct identity with a partial private file" {
    printf '[user]\n name = Alice\n email = a@example.invalid\n' > "$HOME/.gitconfig"
    printf '[user]\n name = Alice\n' > "$HOME/.gitconfig.local"
    run "$cli" install git
    [ "$status" -ne 0 ]
    [ ! -L "$HOME/.gitconfig" ]
    [ "$(git config --global user.email)" = a@example.invalid ]
    cp "$HOME/.gitconfig" "$HOME/.gitconfig.local"
    "$cli" install git
    [ "$(git config --global --includes user.email)" = a@example.invalid ]
}

@test "without Git, a matching private config is safe but a different one needs review" {
    printf '[user]\n name = Existing\n' > "$HOME/.gitconfig"
    echo '# other' > "$HOME/.gitconfig.local"
    isolate_path cksum tar
    rm "$TEST_TMP/isolated-bin/git"
    run "$cli" install git --config-only
    [ "$status" -ne 0 ]
    [ ! -L "$HOME/.gitconfig" ]
    cp "$HOME/.gitconfig" "$HOME/.gitconfig.local"
    "$cli" plan git --config-only
    "$cli" install git --config-only
    [ -L "$HOME/.gitconfig" ]
    cmp "$ENVUP_BACKUP_DIR/.gitconfig" "$HOME/.gitconfig.local"
}
