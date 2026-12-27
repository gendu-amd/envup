#!/bin/bash
# Debian/Ubuntu install this binary as batcat; expose a stable `bat` command.

verify() {
    local b
    for b in bat batcat; do
        bin_path "$b" >/dev/null 2>&1 && bin_runs "$b" && return 0
    done
    return 1
}

plan_actions() { tool_alias bat batcat; }
post_install() { tool_alias bat batcat; }
post_uninstall() { remove_tool_alias bat; }
