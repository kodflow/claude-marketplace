#!/bin/bash
# ============================================================================
# docs.sh - The project's documents: which exist, which are missing, and the
#           manifest that moves or ignores them, for /docs
# Usage: docs.sh state   [<session-id>]   kodflow-hooks' docs.json, else computed
#        docs.sh compute                  computed from the catalogue, always
#        docs.sh init                     create docs/manifest.json if missing
#        docs.sh ignore   <id> [<reason>] mark a document ignored
#        docs.sh unignore <id>            drop the mark
#        docs.sh path     <id> <path>     the document lives elsewhere
# Exit 0 = answered · 2 = usage · 3 = jq missing · 4 = not in a git work tree
#      5 = unknown document id · 6 = manifest unreadable (nothing is changed)
# ============================================================================
# The catalogue (../catalogue.json) is a byte copy of kodflow-hooks'
# hooks/docs-catalog.json, diffed in CI: a plugin is installed alone and cannot read a sibling's
# file, so /docs must be able to compute the state without the hooks.
#
# State, one entry per catalogue document, in catalogue order:
#   path   the manifest's `path` when a non-empty string, else `default`
#   state  ignored  the manifest's `ignored` is a string (even empty) or true;
#                   it wins over presence
#          ok       a file that exists and is not empty, or a directory
#                   (path ending in /) holding a non-empty .md anywhere below
# The same rules as kodflow-hooks' lib/docs.sh, so both agree on a state.
#          missing  anything else
#
# The manifest (docs/manifest.json at the git root) is rewritten with its
# unknown keys kept, `documents` in catalogue order (ids the catalogue does
# not know after them, in their own order), two-space indent, final newline.
#
# Read-only on everything but docs/manifest.json. Bash 3.2 safe.
# ============================================================================

set -u

command -v jq >/dev/null 2>&1 || { echo '{"error":"jq not found"}'; exit 3; }

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
catalogue="$here/../catalogue.json"
cmd="${1:-}"

root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo '{"error":"not in a git work tree"}'; exit 4; }
manifest="$root/docs/manifest.json"

bad_message="docs/manifest.json does not parse or has an unexpected shape"

# `documents` may be absent. Present, it is an object of objects: null and false
# are refused, so has() decides and not the `//` operator, which hides both.
manifest_ok() { # 0 when the manifest parses to an object holding one object per document
    jq -e 'type == "object" and ((has("documents") | not)
        or (.documents | type == "object" and all(.[]; type == "object")))' "$manifest" >/dev/null 2>&1
}

manifest_bad() { # 0 when the file exists, is not empty and is not readable as a manifest
    [ -s "$manifest" ] && ! manifest_ok
}

refuse_bad_manifest() { # the commands that write stop here and change nothing
    if manifest_bad; then
        echo "$bad_message" >&2
        exit 6
    fi
}

manifest_json() { # the manifest, or the empty one when absent or malformed
    if [ -f "$manifest" ] && manifest_ok; then
        cat "$manifest"
    else
        echo '{"version":1,"documents":{}}'
    fi
}

present() { # path relative to root -> 0 when the document is there
    case "$1" in
        */) [ -d "$root/$1" ] && [ -n "$(find "$root/$1" -type f -name '*.md' -size +0 2>/dev/null | head -1)" ] ;;
        *)  [ -s "$root/$1" ] ;;
    esac
}

known_id() {
    jq -e --arg id "$1" 'any(.documents[]; .id == $id)' "$catalogue" >/dev/null
}

compute() {
    m="$(manifest_json)"
    # One line per document: id <TAB> resolved path <TAB> ignored-or-empty flag
    lines="$(jq -r --argjson m "$m" '
        .documents[] as $d
        | ($m.documents[$d.id] // {}) as $e
        | [$d.id, (if ($e.path | type) == "string" and $e.path != "" then $e.path else $d.default end),
           (if ($e.ignored | type) == "string" or $e.ignored == true then "1" else "0" end)] | @tsv' "$catalogue")"
    states=""
    while IFS="$(printf '\t')" read -r id path ign; do
        [ -n "$id" ] || continue
        if [ "$ign" = 1 ]; then s=ignored
        elif present "$path"; then s=ok
        else s=missing
        fi
        states="$states$id=$s;"
    done <<EOF
$lines
EOF
    rel="${manifest#"$root"/}"
    err=""
    manifest_bad && err="$bad_message"
    jq --arg err "$err" --argjson m "$m" --arg root "$root" --arg rel "$rel" --arg states "$states" \
       --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
        ($states | split(";") | map(select(. != "") | split("=") | {(.[0]): .[1]}) | add) as $s
        | {version: 1, root: $root, manifest: $rel, updated: $now,
           docs: [.documents[] as $d
                  | ($m.documents[$d.id] // {}) as $e
                  | {id: $d.id, name: $d.name,
                     path: (if ($e.path | type) == "string" and $e.path != "" then $e.path else $d.default end),
                     state: $s[$d.id]}
                    + (if $s[$d.id] == "ignored"
                       then {reason: (if ($e.ignored | type) == "string" then $e.ignored else "" end)}
                       else {} end)
                    + {source: $d.source, why: $d.why}]}
        | if $err != "" then . + {manifest_error: $err} else . end' "$catalogue"
}

write_manifest() { # jq filter [jq args...]: applied to the manifest, then normalised
    filter="$1"; shift
    m="$(manifest_json)"
    new="$(printf '%s\n' "$m" | jq "$@" --slurpfile cat "$catalogue" "$filter"'
        | .version = (.version // 1)
        | .documents = (.documents // {})
        | ([$cat[0].documents[].id]) as $order
        | .documents = ((.documents | to_entries) as $all
            | ([$order[] as $id | $all[] | select(.key == $id)]
               + [$all[] | select(.key as $k | $order | index($k) | not)])
            | from_entries)')" || exit 1
    mkdir -p "$root/docs"
    printf '%s\n' "$new" > "$manifest"
}

case "$cmd" in
    state)
        sid="${2:-}"
        case "$sid" in ''|*'$'*|*'{'*|*/*) sid="" ;; esac
        f="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/kodflow/sessions/$sid/docs.json"
        if [ -n "$sid" ] && [ -f "$f" ] && jq -e --arg r "$root" '.root == $r' "$f" >/dev/null 2>&1; then
            if manifest_bad; then
                jq --arg err "$bad_message" '. + {manifest_error: $err}' "$f"
            else
                cat "$f"
            fi
        else
            compute
        fi
        ;;
    compute)
        compute
        ;;
    init)
        refuse_bad_manifest
        [ -f "$manifest" ] && { echo "exists ${manifest#"$root"/}"; exit 0; }
        write_manifest '.'
        echo "created ${manifest#"$root"/}"
        ;;
    ignore)
        [ -n "${2:-}" ] || { echo "usage: docs.sh ignore <id> [<reason>]" >&2; exit 2; }
        known_id "$2" || { echo "unknown document: $2" >&2; exit 5; }
        refuse_bad_manifest
        write_manifest '.documents[$id] = ((.documents[$id] // {}) + {ignored: $val})' --arg id "$2" --arg val "${3:-}"
        echo "ignored $2"
        ;;
    unignore)
        [ -n "${2:-}" ] || { echo "usage: docs.sh unignore <id>" >&2; exit 2; }
        known_id "$2" || { echo "unknown document: $2" >&2; exit 5; }
        refuse_bad_manifest
        write_manifest '.documents[$id] |= ((. // {}) | del(.ignored))
            | if .documents[$id] == {} then del(.documents[$id]) else . end' --arg id "$2"
        echo "unignored $2"
        ;;
    path)
        [ -n "${2:-}" ] && [ -n "${3:-}" ] || { echo "usage: docs.sh path <id> <path>" >&2; exit 2; }
        known_id "$2" || { echo "unknown document: $2" >&2; exit 5; }
        refuse_bad_manifest
        write_manifest '.documents[$id] = ((.documents[$id] // {}) + {path: $val})' --arg id "$2" --arg val "$3"
        echo "path $2 $3"
        ;;
    *)
        sed -n '4,9p' "$0" | sed 's/^# \{0,1\}//' >&2
        exit 2
        ;;
esac
