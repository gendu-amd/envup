# shellcheck shell=bash
# shellcheck disable=SC2034  # MODULES is consumed by load_profile()
use_profile standard
MODULES=(coreutils "${MODULES[@]}" gh uv)
