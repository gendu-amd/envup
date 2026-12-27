#!/bin/bash
# Render the same live health probes as JSON or a terminal table.

_json_escape() {
    local str="$1" code char escape
    str="${str//\\/\\\\}"; str="${str//\"/\\\"}"
    # Metadata and diagnostic text can contain JSON-forbidden control bytes.
    for (( code=1; code<32; code++ )); do
        printf -v char '\\%03o' "$code"
        printf -v char '%b' "$char"
        printf -v escape '\\u%04x' "$code"
        str="${str//"$char"/"$escape"}"
    done
    printf '%s' "$str"
}

_status_json() {
    local first=1 m p desc probe state tool inst n_unlinked n_dangling n_foreign last
    local -a row=()
    # net is whatever a previous command already probed: status is read-only and
    # must not spend five seconds reaching for github to answer a local question.
    printf '{"platform":"%s","arch":"%s","pkg":"%s","priv":"%s","net":"%s","modules":[' \
        "$(_json_escape "$ENVUP_PLATFORM")" "$(_json_escape "$ENVUP_ARCH")" \
        "$(_json_escape "$ENVUP_PKG")" "$(_json_escape "$ENVUP_PRIV")" \
        "$(_json_escape "${ENVUP_NET:-unprobed}")"
    for m in $(modules_available); do
        probe="$(health_probe "$m")"
        state="$(health_field "$probe" state)"
        tool="$(health_field "$probe" tool)"
        read -r n_unlinked n_dangling n_foreign < <(health_link_counts "$probe")
        # An uninstalled module has no link problems, it has no links at all.
        # Reporting nine of them invites a consumer to "repair" nothing.
        mapfile -t row < <(manifest_snapshot "$m")
        if (( ${#row[@]} )); then inst=true
        else inst=false; n_unlinked=0; n_dangling=0; n_foreign=0; fi
        desc="$(_json_escape "$(module_meta "$m" DESCRIPTION)")"
        (( first )) || printf ','; first=0
        printf '{"name":"%s","description":"%s","installed":%s,"state":"%s","tool":"%s","provider":"%s","version":"%s","link_issues":{"unlinked":%s,"dangling":%s,"foreign":%s},"last_install":' \
            "$(_json_escape "$m")" "$desc" "$inst" "$state" "$tool" \
            "$(_json_escape "${row[2]:-}")" \
            "$(_json_escape "${row[3]:-}")" \
            "${n_unlinked:-0}" "${n_dangling:-0}" "${n_foreign:-0}"
        last="$(manifest_install_get "$m" all)"
        if [[ -n "$last" ]]; then
            printf '{"state":"%s","phase":"%s","reason":"%s","time":"%s"}' \
                "$(_json_escape "$(health_field "$last" state)")" \
                "$(_json_escape "$(health_field "$last" phase)")" \
                "$(_json_escape "$(health_field "$last" reason)")" \
                "$(_json_escape "$(health_field "$last" time)")"
        else printf 'null'; fi
        printf ',"scope":"%s","installed_tool":{"path":"%s","source_revision":"%s","release_tag":"%s"}' \
            "$(_json_escape "${row[8]:-}")" "$(_json_escape "${row[5]:-}")" \
            "$(_json_escape "${row[6]:-}")" \
            "$(_json_escape "${row[7]:-}")"
        printf ',"check":{"state":"%s","detail":"%s"}}' \
            "$(_json_escape "$(health_field "$probe" check)")" \
            "$(_json_escape "$(health_field "$probe" check 3)")"
    done
    printf '],"profiles":['
    first=1
    for p in $(profiles_available); do (( first )) || printf ','; first=0; printf '"%s"' "$(_json_escape "$p")"; done
    printf ']}\n'
}

# Real state, not the manifest's memory of it. Deleting ~/.zshrc by hand used to
# leave a green tick here for as long as the manifest line survived.
status_table() {
    log_info "Platform: $ENVUP_PLATFORM ($ENVUP_ARCH)  PkgMgr: $ENVUP_PKG  Priv: $ENVUP_PRIV"
    echo; echo "Modules:"
    local m probe state detail sym col unlinked=0 last
    for m in $(modules_available); do
        probe="$(health_probe "$m")"
        state="$(health_field "$probe" state)"
        detail=""
        case "$state" in
            ok)       sym="✓"; col="$C_GRN" ;;
            degraded) sym="~"; col="$C_YEL"
                      detail="$(health_field "$probe" tool 3)" ;;
            broken)   sym="!"; col="$C_RED"
                      detail="$(health_link_summary "$probe")"
                      [[ "$detail" == *"not created yet"* ]] && unlinked=1 ;;
            absent)   sym="○"; col="" ;;
            *)        sym="?"; col="$C_RED"; detail="${detail:-unreadable metadata or health check}" ;;
        esac
        case "$(health_field "$probe" check)" in
            degraded|broken|unknown)
                if [[ "$state" == broken && "$detail" != "link problem" ]]; then
                    detail="${detail:+$detail; }$(health_field "$probe" check 3)"
                else detail="$(health_field "$probe" check 3)"; fi ;;
        esac
        printf '  %s%s%s %-8s %s%s%s%s\n' "$col" "$sym" "$C_NC" "$m" \
            "$C_CYN" "$(module_meta "$m" DESCRIPTION)" "$C_NC" \
            "${detail:+  — $detail}"
        [[ "$state" == absent ]] || printf '    scope: %s\n' "$(health_field "$probe" scope)"
        last="$(manifest_install_get "$m" all)"
        case "$(health_field "$last" state)" in
            failed|running|degraded)
                printf '    last install: %s (%s): %s\n' "$(health_field "$last" state)" \
                    "$(health_field "$last" phase)" "$(health_field "$last" reason)" ;;
        esac
    done
    echo "  ✓ ok   ~ degraded (tool or components incomplete)   ! needs attention   ○ not installed"
    # "not linked yet" is what you see after a git pull that added files to a
    # module, and it is the one ! that means nothing is wrong — so say the
    # command instead of leaving a red mark to worry about.
    (( unlinked )) && log_hint "links the repo has grown since the last install: envup install <module> (or: envup doctor --fix)"
    echo; echo "Profiles:"
    local p; for p in $(profiles_available); do echo "  - $p"; done
}
