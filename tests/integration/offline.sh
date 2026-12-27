#!/usr/bin/env bash
# A real offline lifecycle with preinstalled tools and populated submodules.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
fixture="$(mktemp -d "${TMPDIR:-/tmp}/envup-offline.XXXXXX")"
trap 'rm -rf "$fixture"' EXIT
export HOME="$fixture/home" ENVUP_PRIV=none ENVUP_OFFLINE=1 ENVUP_HOME_SHARED=0
export SHELL=/bin/bash USER="${USER:-tester}" GIT_CONFIG_NOSYSTEM=1
export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache"
export XDG_STATE_HOME="$HOME/.local/state" XDG_DATA_HOME="$HOME/.local/share"
export ENVUP_STATE_DIR="$XDG_STATE_HOME/envup" ENVUP_BACKUP_DIR="$HOME/backup"
export ENVUP_LOCAL_BIN="$HOME/.local/bin" ENVUP_LOCAL_OPT="$HOME/.local/opt"
unset ENVUP_DRY_RUN ENVUP_NET ENVUP_TOOL_POLICY ENVUP_LOG_FILE ENVUP_LOG_DIR
unset GIT_CONFIG_GLOBAL ENVUP_NVIM_LAZY NVIM_APPNAME ZDOTDIR
mkdir -p "$HOME" "$fixture/blocked"
printf '[user]\n name = Offline User\n email = offline@example.invalid\n' > "$HOME/.gitconfig"
cp "$HOME/.gitconfig" "$fixture/original"

# Record prohibited calls, even if the installer would recover from them.
REAL_GIT="$(command -v git)"; export REAL_GIT
cat > "$fixture/blocked/git" <<'SH'
#!/bin/sh
case " $* " in
    *" submodule "*|*" clone "*|*" fetch "*|*" pull "*) echo git >> "$HOME/calls"; exit 1 ;;
    *) exec "$REAL_GIT" "$@" ;;
esac
SH
for command in curl wget brew apt-get sudo chsh; do
    # shellcheck disable=SC2016  # the stub resolves HOME at execution time
    printf '#!/bin/sh\necho "%s" >> "$HOME/calls"\nexit 1\n' "$command" > "$fixture/blocked/$command"
done
chmod +x "$fixture/blocked/"*
export PATH="$fixture/blocked:$PATH"
args=(-p minimal tmux)
if [[ "${1:-}" == --nvim ]]; then
    mkdir -p "$XDG_CONFIG_HOME/nvim"
    echo '{"plugins":false}' > "$XDG_CONFIG_HOME/nvim/envup.json"
    args+=(nvim)
fi
./envup plan "${args[@]}" > "$fixture/plan"
./envup install "${args[@]}" --dry-run > "$fixture/preview"
cmp "$fixture/plan" "$fixture/preview"
[[ ! -e "$ENVUP_STATE_DIR" ]]
cmp "$HOME/.gitconfig" "$fixture/original"
./envup install -p server --config-only
[[ ! -e "$HOME/.bashrc" && ! -e "$HOME/calls" ]]
./envup install "${args[@]}"
./envup install "${args[@]}"
cmp "$ENVUP_BACKUP_DIR/.gitconfig" "$fixture/original"
[[ "$(git config --global --includes user.name)" == 'Offline User' ]]
./envup status --json > "$fixture/status.json"
jq -e '(.modules | map({key:.name,value:.}) | from_entries) |
    .git.state=="ok" and .tmux.state=="ok" and .zsh.state=="degraded" and
    (.zsh.check.detail | contains("Oh My Zsh"))' "$fixture/status.json"
if [[ "${1:-}" == --nvim ]]; then
    jq -e '.modules[] | select(.name=="nvim" and .state=="ok")' "$fixture/status.json" >/dev/null
    nvim --headless -i NONE -n '+call setline(1, "offline")' "+write $fixture/edited" +qa
    grep -qx offline "$fixture/edited"
fi
rm "$HOME/.tmux.conf"
./envup doctor --module tmux --fix
[[ -L "$HOME/.tmux.conf" ]]
./envup uninstall --all
[[ ! -L "$HOME/.gitconfig" && ! -L "$HOME/.zshrc" && ! -L "$HOME/.tmux.conf" ]]
[[ -f "$HOME/.gitconfig.local" && ! -f "$HOME/calls" ]]
cmp "$ENVUP_BACKUP_DIR/.gitconfig" "$fixture/original"
./envup restore --all
cmp "$HOME/.gitconfig" "$fixture/original"
[[ ! -s "$ENVUP_STATE_DIR/ownership.tsv" && ! -e "$HOME/calls" ]]
echo 'Offline lifecycle OK'
