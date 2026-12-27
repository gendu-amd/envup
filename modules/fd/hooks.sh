#!/bin/bash
# Debian/Fedora install this binary as fdfind; expose a stable `fd` command.
verify() {
    local b
    for b in fd fdfind; do
        bin_path "$b" >/dev/null 2>&1 && bin_runs "$b" && return 0
    done
    return 1
}

plan_actions() { tool_alias fd fdfind; }
post_install() { tool_alias fd fdfind; }
post_uninstall() { remove_tool_alias fd; }
