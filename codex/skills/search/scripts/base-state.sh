#!/bin/bash
# base-state.sh: what /search can start from. The local knowledge base as one
# line of document names per folder, then the five newest context files.
# Freshness is computed today, from the `verified` date and the limit of each
# document. Takes no argument, writes nothing, uses no network, always exits 0.
export LC_ALL=C
base=${HOME:-}/.claude/docs
index=$base/INDEX.json
MANY=400   # above this many documents, only the folders and their counts

documents() {   # GENERATED, then PATH<TAB>VERIFIED<TAB>LIMIT, one per document
    jq -r '(.generated // "unknown" | tostring),
        (.documents | sort_by(.path)[] | [.path, (.verified // "" | tostring), (.ttl_days // 365 | tostring)] | @tsv)' "$index" 2>/dev/null
}
listing() {
    awk -F'\t' -v today="$(date +%Y-%m-%d)" -v many="$MANY" -v behind="$1" '
        function days(d,  y, m, k) {   # days since a fixed origin
            y = substr(d, 1, 4) + 0; m = substr(d, 6, 2) + 0; k = substr(d, 9, 2) + 0
            if (m < 3) { y--; m += 12 }
            return 365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (m - 3) + 2) / 5) + k
        }
        function dated(d) { return d ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ }
        { sub(/\r$/, "") }
        NR == 1 { generated = $0; next }
        {
            n++; dir = $1; name = $1
            if (!sub(/\/[^\/]*$/, "", dir)) dir = "."
            sub(/^.*\//, "", name); sub(/\.md$/, "", name)
            age = dated($2) ? days(today) - days($2) : $3 + 1
            if (age > 2 * $3) name = name "(expired)"; else if (age > $3) name = name "(stale)"
            if (!(dir in names)) order[++folders] = dir
            names[dir] = names[dir] " " name; count[dir]++
        }
        END {
            printf "BASE=ok docs=%d generated=%s%s\n", n, generated, behind
            for (i = 1; i <= folders; i++) print order[i] ":" (n > many ? " " count[order[i]] " documents" : names[order[i]])
        }'
}
knowledge() {
    local docs behind=''
    [ -d "$base" ] || { echo "BASE=absent"; return; }
    [ -f "$index" ] || { echo "BASE=no-index"; return; }
    command -v jq >/dev/null 2>&1 || { echo "BASE=unreadable reason=jq-is-missing"; return; }
    if ! docs=$(documents) || [ -z "$docs" ]; then echo "BASE=unreadable reason=INDEX.json-is-not-valid"; return; fi
    # The trailing slash follows a base that is a symbolic link.
    [ -z "$(find "$base/" -mindepth 2 -name '*.md' -newer "$index" 2>/dev/null | head -n 1)" ] || behind=' index=older-than-a-document'
    printf '%s\n' "$docs" | listing "$behind"
}
contexts() {
    local root dir now file at
    if root=$(git rev-parse --show-toplevel 2>/dev/null) && [ -n "$root" ]; then dir=$root/.claude/contexts
    else dir=${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}/contexts; fi
    echo "CONTEXTS: $dir"
    now=$(date +%s)
    # shellcheck disable=SC2012  # newest first, and one name per line is enough
    ls -t -- "$dir"/*.md 2>/dev/null | head -n 5 | while IFS= read -r file; do
        at=$(stat -c %Y -- "$file" 2>/dev/null || stat -f %m -- "$file" 2>/dev/null) || continue
        echo "${file##*/} ($(( (now - at) / 86400 )) days)"
    done | grep . || echo none
}
knowledge
contexts
exit 0
