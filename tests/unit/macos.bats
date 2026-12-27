#!/usr/bin/env bats
load '../test_helper'

setup() {
    common_setup
    export ENVUP_HOME="$REPO_ROOT" ENVUP_OS=macos ENVUP_PLATFORM=macos
    export ENVUP_HOME_SHARED=0
    isolate_path
}
teardown() { common_teardown; }

@test "macos reuses working gh and uv without invoking brew" {
    stub_bin brew <<'SH'
#!/bin/sh
touch "$HOME/called"
exit 1
SH
    for tool in gh uv; do
        stub_bin "$tool" <<'SH'
#!/bin/sh
echo version 1.2.3
SH
    done
    run "$REPO_ROOT/envup" install gh uv
    [ "$status" -eq 0 ]
    [ ! -e "$HOME/called" ]
    [ "$(manifest_get gh provider)" = preinstalled ]
    [ "$(manifest_get uv provider)" = preinstalled ]
}

@test "missing gh and uv without brew fail and coreutils skips Linux" {
    ENVUP_OS=linux ENVUP_PLATFORM=linux run "$REPO_ROOT/envup" install gh uv coreutils
    [ "$status" -eq 1 ]
    [ "$(manifest_install_get gh state)" = failed ]
    [ "$(manifest_install_get uv state)" = failed ]
    [ "$(manifest_install_get coreutils state)" = skipped ]
}

@test "Homebrew provides the coreutils package for gtimeout without sudo" {
    stub_bin brew <<'SH'
#!/bin/sh
echo "$*" >> "$HOME/calls"
if [ "$1" = install ]; then
    printf '#!/bin/sh\necho "gtimeout 1.2.3"\n' > "$STUB_BIN/gtimeout"
    chmod +x "$STUB_BIN/gtimeout"
fi
SH
    # Direct provider test with a controlled PATH, even on hosts with coreutils.
    run lib_in_env ENVUP_NET=direct -- '_engine_load coreutils && provider_system && engine_verify'
    [ "$status" -eq 0 ]
    grep -qx 'install coreutils' "$HOME/calls"
}
