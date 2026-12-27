#!/bin/bash
# shellcheck disable=SC2034  # every field here is read by lib/engine.sh
# tmux + vendored TPM plugins and session restore.

NAME="tmux"
DESCRIPTION="Terminal multiplexer with TPM + session restore"
DEPENDS=()

SELF_DEPS=(git)

VERIFY_BIN="tmux"
# Older tmux only supports -V.
VERIFY_VERSION_ARG="-V"
PROVIDERS=(system manual)
MANUAL_HINT="ask an admin for the 'tmux' package — envup will link ~/.tmux.conf regardless"

# Keep in sync with @plugin entries in files/.tmux.conf.
TMUX_PLUGINS=(
    tpm/tpm
    tmux-sensible/sensible.tmux
    tmux-resurrect/resurrect.tmux
    tmux-continuum/continuum.tmux
    vim-tmux-navigator/vim-tmux-navigator.tmux
)

LINKS=("modules/tmux/files/.tmux.conf:$HOME/.tmux.conf")
for _p in "${TMUX_PLUGINS[@]}"; do
    LINKS+=("modules/tmux/files/plugins/${_p%%/*}:$HOME/.tmux/plugins/${_p%%/*}")
done
unset _p

# tmux cannot expand a hostname in source-file; envup links the selected file.
LINKS+=("?modules/tmux/files/hosts/${ENVUP_HOST}.conf:$HOME/.tmux/host.conf")

LINKS+=("modules/tmux/files/bin/tmux-sessionizer:$ENVUP_LOCAL_BIN/tmux-sessionizer")
LINKS+=("modules/tmux/files/bin/tmux-resume:$ENVUP_LOCAL_BIN/tmux-resume")

# Resurrect saves are user data, not cache.
CLEAN_PATHS=()
