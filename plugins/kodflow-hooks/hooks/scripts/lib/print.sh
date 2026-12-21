# print.sh — the answers of kodflow-workflow that need no model.
# shellcheck shell=bash
#
# Sourced by on-user.sh on UserPromptExpansion. A typed `/flow` view, card, or
# `--help` of a kodflow-workflow skill is stored text: printing it from here
# costs nothing, where a turn reads the file and types it again.
#
#   . "$LIB/print.sh"
#   kf_print <command_name> <command_args>   → the text on stdout, else return 1
#
# Anything it does not know returns 1 and the skill runs as usual: free text,
# `--check`, an unknown skill, a missing file, more than 9000 characters (a
# hook's text is cut at 10,000).

# The directory of the kodflow-workflow plugin beside this one: a clone or
# --plugin-dir first, else what installed_plugins.json names.
_kf_workflow_dir() {
    local here=${BASH_SOURCE[0]%[/\\]*}/../../../.. d
    [ -d "$here/kodflow-workflow/skills" ] && { printf '%s\n' "$here/kodflow-workflow"; return 0; }
    while IFS= read -r d; do
        kf_unixpath d
        [ -d "$d/skills" ] && [ ! -e "$d/.orphaned_at" ] && { printf '%s\n' "$d"; return 0; }
    done <<EOF
$(jq -r '.plugins // {} | to_entries[] | select((.key | split("@")[0]) == "kodflow-workflow")
    | .value[]? | .installPath? // empty | strings' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json" 2>/dev/null)
EOF
    return 1
}

# The help of a SKILL.md: the first fenced block under `## --help`, else the
# table that has a `--help` row, else the first table after the sentence that
# says to print it for `--help`.
_kf_help() {
    awk '
        { sub(/\r$/, "") }
        /^## / && !fence { on = ($0 == "## --help") }
        /^```/ { fence = !fence; if (on && fence) { block = 1; next } if (block) { done = 1; exit } }
        block { print; next }
        !fence && /^\|/ { table = table $0 "\n"; if ($0 ~ /^\| *`--help` *\|/) mine = 1; next }
        { shut(); if (!fence && /`--help`.*print this table/) said = 1 }
        function shut() {
            if (mine && kept == "") kept = table
            if (table != "" && said && near == "") near = table
            table = ""; mine = 0
        }
        END { if (!done && !block) { shut(); printf "%s", (kept != "" ? kept : near) } }' "$1" 2>/dev/null
}

kf_print() {
    local name=${1#kodflow-workflow:} args=$2 dir out w view="" ascii=""
    [ "$name" != "$1" ] || return 1
    case "$name" in ''|*[!a-z0-9-]*) return 1 ;; esac
    # read splits without expanding a glob the user typed
    args=$(printf '%s' "$args" | tr '\t\r\n' '   ')
    local -a words=()
    IFS=' ' read -r -a words <<< "$args"
    if [ "${#words[@]}" -eq 1 ] && [ "${words[0]}" = --help ]; then
        dir=$(_kf_workflow_dir) || return 1
        out=$(_kf_help "$dir/skills/$name/SKILL.md")
    elif [ "$name" = flow ] && [ "${#words[@]}" -le 2 ]; then
        for w in ${words[@]+"${words[@]}"}; do
            case "$w" in
                --ascii) ascii=--ascii; continue ;;
                --path|--artifacts|--hooks|--agents) w=${w#--} ;;
                *[!a-z0-9-]*|-*) return 1 ;;
                *) w="card $w" ;;
            esac
            [ -z "$view" ] || return 1
            view=$w
        done
        dir=$(_kf_workflow_dir) || return 1
        [ -f "$dir/skills/flow/scripts/flow-view.sh" ] || return 1
        # shellcheck disable=SC2086 # "card <skill>" is two words on purpose
        out=$(bash "$dir/skills/flow/scripts/flow-view.sh" ${view:-map} $ascii 2>/dev/null) || return 1
    else
        return 1
    fi
    [ -n "$out" ] && [ "${#out}" -le 9000 ] || return 1
    printf '%s\n' "$out"
}
