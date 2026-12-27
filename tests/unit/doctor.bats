#!/usr/bin/env bats
# Machine health, repair, and issue-vs-note exit behavior.

load '../test_helper'

setup() {
    common_setup
    mkdir -p "$ENVUP_HOME/files"
    echo hello > "$ENVUP_HOME/files/thing"
}
teardown() { common_teardown; }

mk_meta() {
    local n="$1"; shift
    mkdir -p "$ENVUP_HOME/modules/$n"
    printf '#!/bin/bash\nNAME="%s"\nDESCRIPTION="fixture"\n%s\n' "$n" "$*" \
        > "$ENVUP_HOME/modules/$n/meta.sh"
}

# A module that is installed and healthy.
mk_installed() {
    mk_meta cfg 'LINKS=("files/thing:$HOME/.thing")'
    ln -s "$ENVUP_HOME/files/thing" "$HOME/.thing"
    manifest_add cfg
    manifest_set_root "$ENVUP_HOME"
}

# ---- the verdict ---------------------------------------------------------

@test "doctor: a healthy machine passes" {
    mk_installed
    run doctor_main
    [ "$status" -eq 0 ]
    [[ "$output" == *"healthy"* ]]
}

@test "doctor: a failed retry is a note when current managed configuration is healthy" {
    mk_installed
    manifest_install_record cfg failed pre_install "pre_install failed"
    run doctor_main --module cfg
    [ "$status" -eq 0 ]
    [[ "$output" == *"last install failed at pre_install"* ]]
    [[ "$output" == *"[cfg] ok"* ]]
}

@test "doctor --fix: first failed attempts are visible without creating unowned links" {
    mk_meta partial 'LINKS=("files/thing:$HOME/.partial")'
    manifest_install_record partial failed tool "download failed"
    run doctor_main --fix
    [ "$status" -eq 0 ]
    [[ "$output" == *"last install failed at tool"* ]]
    [ ! -e "$HOME/.partial" ]
    ! manifest_has partial
}

@test "doctor: a deleted config is an issue, and exits non-zero" {
    # The acceptance case: rm ~/.zshrc must not still read as installed.
    mk_installed
    rm -f "$HOME/.thing"
    run doctor_main
    [ "$status" -ne 0 ]
    [[ "$output" == *"link missing"* ]]
    [[ "$output" == *"issue(s)"* ]]
}

@test "doctor --fix: rebuilds a deleted link and then passes" {
    mk_installed
    rm -f "$HOME/.thing"
    run doctor_main --fix
    [ "$status" -eq 0 ]
    [ -L "$HOME/.thing" ]

    run doctor_main
    [ "$status" -eq 0 ]
}

@test "doctor --fix: re-checks after repairing, and says so if it did not work" {
    # "I tried to fix it" is a weaker claim than "it is fixed", and only the
    # second pass can make the stronger one.
    mk_installed
    rm -f "$HOME/.thing" "$ENVUP_HOME/files/thing"   # source gone: unfixable
    run doctor_main --fix
    [ "$status" -ne 0 ]
    [[ "$output" == *"re-checking after repair"* ]]
}

@test "doctor: a degraded module is a note, not a failure" {
    # No root, no package, no release asset — the config still landed, and that
    # is the designed outcome. A tool that exits 1 over it gets ignored.
    mk_meta srv 'VERIFY_BIN="definitely-not-a-real-binary"
LINKS=("files/thing:$HOME/.thing")'
    ln -s "$ENVUP_HOME/files/thing" "$HOME/.thing"
    manifest_add srv; manifest_set_root "$ENVUP_HOME"
    run doctor_main
    [ "$status" -eq 0 ]
    [[ "$output" == *"1 degraded module(s): srv"* ]]
    [[ "$output" != *"machine is healthy"* ]]
    [[ "$output" == *"note(s)"* ]]
}

@test "doctor: a manifest entry for a module that no longer exists is an orphan" {
    manifest_add ghost
    manifest_set_root "$ENVUP_HOME"
    run doctor_main
    [ "$status" -ne 0 ]
    [[ "$output" == *"orphan"* ]]
}

@test "doctor --fix: drops the orphan entry" {
    manifest_add ghost
    manifest_set_root "$ENVUP_HOME"
    run doctor_main --fix
    [ "$status" -eq 0 ]
    run manifest_has ghost
    [ "$status" -ne 0 ]
}

@test "doctor: a moved repo is reported once, not as N dangling links" {
    mk_installed
    manifest_set_root "$TEST_TMP/where-the-repo-used-to-be"
    run doctor_main
    [ "$status" -ne 0 ]
    [[ "$output" == *"the repo moved"* ]]
}

@test "doctor --fix: relinks after a move and records the new root" {
    mk_installed
    rm -f "$HOME/.thing"
    manifest_set_root "$TEST_TMP/where-the-repo-used-to-be"
    run doctor_main --fix
    [ "$status" -eq 0 ]
    [ -L "$HOME/.thing" ]
    run manifest_root
    [ "$output" = "$ENVUP_HOME" ]
}

@test "doctor --fix: failed relocation keeps the old root and reports failure" {
    mk_installed
    local oldroot="$TEST_TMP/old-checkout"
    manifest_set_root "$oldroot"
    rm "$ENVUP_HOME/files/thing"
    run doctor_main --fix
    [ "$status" -ne 0 ]
    [ "$(manifest_root)" = "$oldroot" ]
    [[ "$output" != *'relinked from the new location'* ]]
}

@test "doctor --fix: a checkout-root write failure is reported after successful relinking" {
    mk_installed
    local oldroot="$TEST_TMP/old-checkout"
    manifest_set_root "$oldroot"
    rm "$HOME/.thing"
    manifest_set_root() { return 1; }
    run doctor_main --fix
    [ "$status" -ne 0 ]
    [ -L "$HOME/.thing" ]
    [ "$(manifest_root)" = "$oldroot" ]
    [[ "$output" == *'could not record the new checkout location'* ]]
}

@test "doctor --fix: a failed preparation is not erased by healthy links" {
    mk_installed
    printf 'prepare_config() { return 1; }\n' > "$ENVUP_HOME/modules/cfg/hooks.sh"
    run doctor_main --fix --module cfg
    [ "$status" -ne 0 ]
    [[ "$output" == *'configuration repair failed'* ]]
    [[ "$output" != *'this machine is healthy'* ]]
    [ -L "$HOME/.thing" ]
    rm "$ENVUP_HOME/modules/cfg/hooks.sh"
    run doctor_main --fix --module cfg
    [ "$status" -eq 0 ]
}

@test "doctor: the user's own file at a link target is reported, never assumed" {
    mk_installed
    rm -f "$HOME/.thing"; echo mine > "$HOME/.thing"
    run doctor_main
    [ "$status" -ne 0 ]
    [[ "$output" == *"link foreign"* ]]
}

@test "doctor --fix: backs up a foreign file instead of clobbering it (I1)" {
    mk_installed
    rm -f "$HOME/.thing"; echo mine > "$HOME/.thing"
    run doctor_main --fix
    [ "$status" -eq 0 ]
    [ -L "$HOME/.thing" ]
    run cat "$ENVUP_BACKUP_DIR/.thing"
    [ "$output" = "mine" ]
}

@test "doctor --fix: legacy directory links cannot corrupt checkout sources" {
    mk_meta cfg 'LINKS=("files/thing:$HOME/.config/legacy/thing")'
    mkdir -p "$HOME/.config"
    ln -s "$ENVUP_HOME/files" "$HOME/.config/legacy"
    manifest_add cfg
    manifest_set_root "$ENVUP_HOME"

    run doctor_main --fix --module cfg
    [ "$status" -ne 0 ]
    [[ "$output" == *"refusing link into checkout"* ]]
    [[ "$output" != *"links rebuilt"* ]]
    [ ! -L "$ENVUP_HOME/files/thing" ]
    [ "$(cat "$ENVUP_HOME/files/thing")" = hello ]
    [ ! -e "$ENVUP_BACKUP_DIR" ]
}

@test "doctor --module: restricts the check to one module" {
    mk_installed
    manifest_add ghost
    run doctor_main --module cfg
    [ "$status" -eq 0 ]
    [[ "$output" != *"orphan"* ]]
}

@test "doctor: an unknown module name is refused" {
    run doctor_main --module not-a-module
    [ "$status" -ne 0 ]
    [[ "$output" == *"no such module"* ]]
}

@test "doctor: nothing installed is not an error" {
    run doctor_main
    [ "$status" -eq 0 ]
    [[ "$output" == *"nothing installed"* ]]
}

@test "doctor --authoring: still runs the module-contract checks" {
    mkdir -p "$ENVUP_HOME/modules/nodesc"
    printf '#!/bin/bash\nNAME="nodesc"\n' > "$ENVUP_HOME/modules/nodesc/meta.sh"
    run doctor_main --authoring
    [ "$status" -ne 0 ]
    [[ "$output" == *"missing DESCRIPTION"* ]]
}

@test "doctor refuses a second active checkout before repairing any selected link" {
    mk_installed
    local old="$TEST_TMP/original"
    mkdir -p "$old/files"
    touch "$old/envup" "$old/files/thing"
    ln -sf "$old/files/thing" "$HOME/.thing"
    manifest_set_root "$old"
    for args in '--fix -n' '--fix' '--fix --module cfg'; do
        run doctor_main $args
        [ "$status" -ne 0 ]
        [[ "$output" == *"another checkout"* ]]
        [ "$(readlink "$HOME/.thing")" = "$old/files/thing" ]
        [ "$(manifest_root)" = "$old" ]
        [ ! -e "$ENVUP_BACKUP_DIR" ]
    done
}

@test "doctor relocates a recorded link after a real move and retains its original backup" {
    mk_meta cfg 'LINKS=("files/thing:$HOME/.thing")'
    echo mine > "$HOME/.thing"
    engine_install cfg
    local old="$ENVUP_HOME"
    mv "$old" "$TEST_TMP/moved"
    export ENVUP_HOME="$TEST_TMP/moved"
    doctor_main --fix
    [ "$(readlink "$HOME/.thing")" = "$ENVUP_HOME/files/thing" ]
    restore_module cfg
    [ "$(cat "$HOME/.thing")" = mine ]
}
