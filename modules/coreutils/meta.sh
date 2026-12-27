#!/bin/bash
# shellcheck disable=SC2034  # metadata is consumed by lib/engine.sh

NAME="coreutils"
DESCRIPTION="GNU coreutils, including gtimeout for envup checks on macOS"
# shellcheck disable=SC2016  # evaluated by the engine during installation
APPLIES_IF='[[ "$ENVUP_OS" == macos ]]'
VERIFY_BIN="gtimeout"
PROVIDERS=(system)
