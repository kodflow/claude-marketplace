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
#        docs.sh template <id>[,<id>…]    the common header once, then each template
#        docs.sh open                     request on stdin: a line per document, then the templates named
#        docs.sh verify   <id>            check the Sources links and the À confirmer count
#        docs.sh drift    [<id>…]         written documents whose subject has new commits
# Exit 0 = answered · 2 = usage · 3 = jq missing · 4 = not in a git work tree
#      5 = unknown document id · 6 = manifest unreadable (nothing is changed)
#      7 = verify found a broken link, a wrong count or no source · 8 = the document is not written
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

# `open` is injected into the skill: it answers on every failure, with exit 0.
if ! command -v jq >/dev/null 2>&1; then
    if [ "${1:-}" = open ]; then echo "ERROR jq not found"; exit 0; fi
    echo '{"error":"jq not found"}'; exit 3
fi

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
catalogue="$here/../catalogue.json"
cmd="${1:-}"

root="$(git rev-parse --show-toplevel 2>/dev/null)" || {
    if [ "$cmd" = open ]; then echo "ERROR not in a git work tree"; exit 0; fi
    echo '{"error":"not in a git work tree"}'; exit 4
}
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

template_text() { # id[,id...] -> the common header once, then each section
    awk '/^Every document opens/ { p = 1 } p { print } p && /^~~~$/ { exit }' "$here/../templates.md"
    for id in $(printf '%s' "$1" | tr ',' ' '); do
        echo
        awk -v id="$id" '
            index($0, "## " id " — ") == 1 { p = 1 }
            p && /^---$/ { exit }
            p { if ($0 == "") { blank++; next } while (blank > 0) { print ""; blank-- } print }
        ' "$here/../templates.md"
    done
}

template() {
    [ -n "${1:-}" ] || { echo "usage: docs.sh template <id>[,<id>…]" >&2; exit 2; }
    for id in $(printf '%s' "$1" | tr ',' ' '); do
        known_id "$id" || { echo "unknown document: $id" >&2; exit 5; }
    done
    template_text "$1"
}

open_request() { # the request on stdin: the states, then the templates of the ids named first
    req="$(cat)"
    first="$(printf '%s\n' "$req" | tr -s ' \t' '\n' | grep -v '^$' | head -1)"
    manifest_bad && echo "ERROR $bad_message"
    compute | jq -r '.docs[] | "\(.id) \(.state) \(.path)" + (if .state == "ignored" and .reason != "" then " (\(.reason))" else "" end)'
    named=""
    for id in $(printf '%s' "$first" | tr ',' ' '); do
        known_id "$id" 2>/dev/null && named="$named,$id"
    done
    named="${named#,}"
    count="$(printf '%s' "$named" | tr ',' '\n' | grep -c .)"
    if [ -n "$named" ] && [ "$count" -le 4 ]; then
        echo
        template_text "$named"
    fi
}

url_path() { # the path of a link, its %XX decoded
    printf '%b' "$(printf '%s' "$1" | sed -E -e 's/\\/\\\\/g' -e 's/%([0-9A-Fa-f]{2})/\\x\1/g')"
}

verify() { # id -> JSON on the Sources links and the À confirmer count of the document
    p="$(compute | jq -r --arg id "$1" '.docs[] | select(.id == $id) | .path')"
    present "$p" || { printf '{"id":"%s","error":"document not written"}\n' "$1"; exit 8; }
    case "$p" in
        */) files="$(cd "$root" && find "${p%/}" -type f -name '*.md' | sort)" ;;
        *)  files="$p" ;;
    esac
    links=0; confirm=0; header=0; has_header=0; deduced=0
    broken=""; mismatch=""; unsourced=""
    while IFS= read -r f; do
        [ -s "$root/$f" ] || continue
        dir="$(dirname "$root/$f")"
        n="$(grep -cE '^([-*] +)?À confirmer' "$root/$f")"
        confirm=$((confirm + n))
        d="$(grep -c '(déduit)' "$root/$f")"
        deduced=$((deduced + d))
        h="$(grep -m1 -E '^> .*À confirmer : [0-9]+' "$root/$f" | sed -E 's/.*À confirmer : ([0-9]+).*/\1/')"
        if [ -n "$h" ] && [ "$1" != adr ]; then
            has_header=1; header=$((header + h))
            [ "$h" = "$n" ] || mismatch="$mismatch$f
"
        fi
        targets="$(awk '/^## Sources[[:space:]]*$/ { s = 1; next } /^## / { s = 0 } s' "$root/$f" \
            | grep -oE '\]\((<[^>]+>|[^)]+)\)' | sed -E 's/^\]\((.*)\)$/\1/')"
        here_links=0
        while IFS= read -r t; do
            [ -n "$t" ] || continue
            case "$t" in '<'*'>') t="${t#?}"; t="${t%?}" ;; esac
            case "$t" in *://*|mailto:*|\#*) continue ;; esac
            here_links=$((here_links + 1))
            file="$(url_path "${t%%#*}")"   # split first: an encoded # is part of the name
            frag=""; case "$t" in *'#'*) frag="${t#*#}" ;; esac
            # Tracked or new: a document may cite one written in the same run.
            if [ ! -e "$dir/$file" ] || [ -z "$(cd "$dir" && git --literal-pathspecs ls-files \
                    --cached --others --exclude-standard -- "$file" 2>/dev/null | head -1)" ]; then
                broken="$broken$f: $t (no file, or a file git ignores, read from the document's folder)
"
                continue
            fi
            case "$frag" in
                L[0-9]*)
                    nn="${frag##*[!0-9]}"
                    lines="$(awk 'END { print NR }' "$dir/$file")"
                    if [ "${nn:-0}" -gt "$lines" ] || [ "${nn:-0}" -lt 1 ]; then
                        broken="$broken$f: $t (the file has $lines lines)
"
                    fi ;;
            esac
        done <<KF_LINKS_END
$targets
KF_LINKS_END
        links=$((links + here_links))
        # One sourced file says nothing for the others. ADRs are the exception:
        # the folder also holds decisions this skill did not write.
        [ "$1" = adr ] || [ $((here_links + n + d)) -gt 0 ] || unsourced="$unsourced$f
"
    done <<KF_FILES_END
$files
KF_FILES_END
    reason=""
    [ $((links + deduced + confirm)) -gt 0 ] && [ -z "$unsourced" ] || reason="no source"
    jq -n --arg id "$1" --argjson links "$links" --argjson confirm "$confirm" \
        --arg header "$header" --argjson has "$has_header" --arg broken "$broken" --arg mismatch "$mismatch" \
        --arg reason "$reason" --arg unsourced "$unsourced" '
        {id: $id, links: $links,
         broken: ($broken | split("\n") | map(select(. != ""))),
         confirm: $confirm,
         header_confirm: (if $has == 1 then ($header | tonumber) else null end),
         count_mismatch: ($mismatch | split("\n") | map(select(. != ""))),
         reason: (if $reason == "" then null else $reason end),
         no_source: ($unsourced | split("\n") | map(select(. != "")))}'
    [ -z "$broken" ] && [ -z "$mismatch" ] && [ -z "$reason" ]
}

drift() { # [id...] -> JSON array of the written documents whose subject has commits since
    ids="$*"
    [ -n "$ids" ] || ids="data threat rgpd ops"
    for id in $ids; do known_id "$id" || { echo "unknown document: $id" >&2; exit 5; }; done
    states="$(compute)"
    out=""
    for id in $ids; do
        [ "$(printf '%s' "$states" | jq -r --arg id "$id" '.docs[] | select(.id == $id) | .state')" = ok ] || continue
        p="$(printf '%s' "$states" | jq -r --arg id "$id" '.docs[] | select(.id == $id) | .path')"
        set --
        while IFS= read -r t; do
            if [ -n "$t" ]; then set -- "$@" "$t"; fi
        done <<KF_TOUCH_END
$(jq -r --arg id "$id" '.documents[] | select(.id == $id) | .touches[]' "$catalogue")
KF_TOUCH_END
        [ "$#" -gt 0 ] || continue
        base="$(git -C "$root" log -1 --format=%H -- "$p" 2>/dev/null)"
        [ -n "$base" ] || continue
        n="$(git -C "$root" log --format=%h "$base"..HEAD -- "$@" ":(exclude)$p" | grep -c .)"
        [ "$n" -gt 0 ] || continue
        since="$(git -C "$root" log -1 --format=%cd --date=short "$base")"
        # Every file, on stdin: the refresh edits for listed files only, and one
        # argument holds 128 KiB at most.
        out="$out$(git -C "$root" -c core.quotePath=false diff --name-only "$base" HEAD -- "$@" ":(exclude)$p" \
            | jq -R -s -c --arg id "$id" --arg path "$p" --arg since "$since" --argjson n "$n" \
                '{id: $id, path: $path, since: $since, commits: $n, files: (split("\n") | map(select(. != "")))}')
"
    done
    printf '%s' "$out" | jq -s .
    [ -z "$out" ] || echo "A commit count is a reason to re-read the document, not proof that it is wrong." >&2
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
    template)
        template "${2:-}"
        ;;
    open)
        open_request
        exit 0
        ;;
    verify)
        [ -n "${2:-}" ] || { echo "usage: docs.sh verify <id>" >&2; exit 2; }
        known_id "$2" || { echo "unknown document: $2" >&2; exit 5; }
        verify "$2" || exit 7
        ;;
    drift)
        shift
        drift "$@"
        ;;
    *)
        sed -n '4,13p' "$0" | sed 's/^# \{0,1\}//' >&2
        exit 2
        ;;
esac
