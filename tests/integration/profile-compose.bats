#!/usr/bin/env bats
# WI-3.1: profiles compose (full = standard + nvim, standard = minimal + tools)
# and still resolve to the exact same module order as the pre-refactor lists.

setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    TEST_HOME="$(mktemp -d "${BATS_TMPDIR:-/tmp}/envup-prof.XXXXXX")"
}
teardown() {
    [[ -n "${TEST_HOME:-}" && -d "$TEST_HOME" ]] && rm -rf "$TEST_HOME"
    return 0
}

@test "minimal resolves to: zsh git" {
    HOME="$TEST_HOME" run "$REPO_ROOT/envup" install -p minimal --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"install order: zsh git"* ]]
}

@test "standard adds portable terminal essentials" {
    HOME="$TEST_HOME" run "$REPO_ROOT/envup" install -p standard --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"install order: zsh git tmux fzf ripgrep fd bat eza zoxide atuin delta direnv jq tealdeer"* ]]
}

@test "full adds the editor and interactive terminal tools" {
    HOME="$TEST_HOME" run "$REPO_ROOT/envup" install -p full --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"install order: zsh git tmux fzf ripgrep fd bat eza zoxide atuin delta direnv jq tealdeer nvim lazygit yazi"* ]]
}

@test "macos provides gtimeout first and composes with the full workstation tools" {
    HOME="$TEST_HOME" ENVUP_PLATFORM=macos run "$REPO_ROOT/envup" install -p macos nvim lazygit yazi gh -n
    [ "$status" -eq 0 ]
    [[ "$output" == *"install order: coreutils zsh git tmux fzf ripgrep fd bat eza zoxide atuin delta direnv jq tealdeer gh uv nvim lazygit yazi"* ]]
    [ ! -e "$TEST_HOME/.gitconfig" ]
    [ ! -e "$TEST_HOME/.local/state/envup/installed" ]
}

@test "container and server profiles compose with explicit modules" {
    HOME="$TEST_HOME" run "$REPO_ROOT/envup" plan -p container
    [ "$status" -eq 0 ]
    [[ "$output" == *"install order: git zsh fzf ripgrep fd jq"* ]]
    HOME="$TEST_HOME" run "$REPO_ROOT/envup" plan -p server nvim
    [ "$status" -eq 0 ]
    [[ "$output" == *"install order: git zsh fzf ripgrep fd jq tmux bat zoxide nvim"* ]]
}
