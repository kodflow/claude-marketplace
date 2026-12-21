#!/bin/bash
# brief.sh: the facts /warmup and /plan start from, at most 45 lines. Reads the
# git work tree it is run in, writes nothing, uses no network, always exits 0.
# Repository text is printed, never run; a remote URL is never printed.
export LC_ALL=C GIT_NO_LAZY_FETCH=1
g() { git --no-optional-locks --no-pager -c core.fsmonitor=false -c core.quotepath=off -c log.showSignature=false "$@" 2>/dev/null; }
section() { local body; body=$(cat); printf '## %s\n%s\n' "$1" "${body:-none}"; }
# RANK<TAB>LINE on stdin: the first $1 lines, best rank first, then how many are left.
ranked() {
    sort -s -n -k1,1 | cut -f2- | awk -v n="$1" -v what="${2:+ $2}" '
        NR <= n { print }
        END { if (NR > n) print "+" NR - n " more" what }'
}
# Lines on stdin joined by a comma, after the label $1.
joined() { awk -v label="$1" '{ all = all (NR > 1 ? ", " : label) $0 } END { if (NR) print all }'; }
# A credential goes before the cut: half of it would no longer look like one.
CLIP='function clip(s, n) {
    gsub(/:\/\/[^\/ @]+@/, "://", s)
    if (length(s) <= n) return s
    s = substr(s, 1, n); sub(/[\300-\377][\200-\277]*$/, "", s)
    return s "..." }
'
KEY='(^|[^a-z])(build|tests?|lint|run|fmt|format|check|dev|start|serve)([^a-z]|$)'
VENDORED='(^|/)(vendor|testdata|node_modules|third_party)/'

if ! root=$(git rev-parse --show-toplevel 2>&1) || ! cd -- "$root"; then
    case "$root" in
        *dubious*) echo "BRIEF=none reason=git-refuses-this-owner" ;;
        *) echo "BRIEF=none reason=not-a-git-work-tree" ;;
    esac
    exit 0
fi

distance() { g rev-list --left-right --count "$1...HEAD" -- | awk -v b="$1" '{ print ", ahead " $2 ", behind " $1 " of " b }'; }
state() {
    local branch def up ref far=''
    branch=$(g symbolic-ref --short -q HEAD) || branch="detached at $(g rev-parse --short HEAD)"
    def=$(g symbolic-ref --short -q refs/remotes/origin/HEAD) || for ref in origin/main origin/master main master; do
        g rev-parse --verify -q "$ref^{commit}" >/dev/null && { def=$ref; break; }
    done
    up=$(g rev-parse --abbrev-ref '@{upstream}') || up=''
    [ -z "$def" ] || [ "$def" = "$branch" ] || far=$(distance "$def")
    [ -z "$up" ] || [ "$up" = "$def" ] || far="$far$(distance "$up")"
    echo "branch $branch, default ${def:-unknown}$far"
    echo "$(g status --porcelain | awk 'END { print NR }') uncommitted, $(g ls-files | awk 'END { print NR }') tracked files, last commit $(g log -1 --date=short --format=%cd | grep . || echo none)"
    echo "$(g worktree list --porcelain | grep -c '^worktree ') worktrees, $(g stash list | awk 'END { print NR }') stashes"
}

manifests() {
    g ls-files --cached --others --exclude-standard | grep -vE "$VENDORED" | awk -F/ 'NF <= 4 &&
        $NF ~ /^(go\.mod|package\.json|Cargo\.toml|pyproject\.toml|requirements.*\.txt|pom\.xml|build\.gradle(\.kts)?|Gemfile|composer\.json|build\.zig|CMakeLists\.txt|Chart\.yaml)$/ { print NF "\t" $0 }' |
        sort -u | ranked 6 | joined ''
}

# The makefile of the root, then the tracked files it includes by a literal
# name, two levels down. "./": awk would read a name with = as an assignment.
makefiles() {
    local mk f='' level list
    for mk in [Mm]akefile GNUmakefile; do [ -f "$mk" ] && f=$mk; done
    list=${f:+./$f}
    for level in 0 1 2; do
        [ -n "$list" ] || return
        printf '%s\n' "$list"; [ "$level" = 2 ] || list=$(printf '%s\n' "$list" | included)
    done
}
included() {   # makefiles on stdin: what they include
    local mk word
    while IFS= read -r mk; do awk '
        { sub(/\r$/, ""); sub(/#.*/, "") }
        /^ *[-s]?include[ \t]/ { for (i = 2; i <= NF; i++) if ($i !~ /[$*?[]|^\/|(^|\/)\.\.\// ) print $i }' "$mk"
    done | {
        set --; while IFS= read -r word; do [ -f "$word" ] && set -- "$@" "$word"; done
        [ $# -eq 0 ] || g --literal-pathspecs ls-files -- "$@" | sed 's|^|./|'; }
}

targets() {   # RANK<TAB>LINE: the exact names, then the others that hold one, then the rest
    local mk; set --
    while IFS= read -r mk; do [ -f "$mk" ] && set -- "$@" "$mk"; done <<FILES
$(makefiles | awk '!seen[$0]++')
FILES
    [ $# -eq 0 ] || awk -v key="$KEY" '
        FNR == 1 { f = substr(FILENAME, 3); k = 0 }
        { sub(/\r$/, "") }
        /^## *[A-Za-z0-9_.\/-]+: / {   # a help line above the target
            s = $0; sub(/^## */, "", s); n = s; sub(/:.*/, "", n); sub(/^[^:]*: */, "", s); help[n] = s; next }
        /^\t/ {   # the first line of the recipe
            s = $0; sub(/^[\t @+-]*/, "", s); sub(/ *\\$/, "", s)
            for (i = 1; i <= k; i++) if (!(cur[i] in first)) first[cur[i]] = s
            next }
        /^[^#\t =:][^=:#]*:([^=:]|:[^=:]|:?$)/ {
            s = $0; sub(/^[^:]*::? */, "", s); if (s ~ /^[A-Za-z0-9_]+ *[:?+]?=/) next
            s = $0; sub(/:.*/, "", s); k = split(s, cur, / +/); h = index($0, "##")
            for (i = 1; i <= k; i++) {
                n = cur[i]; if (n !~ /^[A-Za-z0-9_][A-Za-z0-9_.\/-]*$/) continue
                if (!(n in at)) { at[n] = f ":" FNR; name[++c] = n }
                if (h) help[n] = substr($0, h + 2) } }
        END {
            for (i = 1; i <= c; i++) {
                n = name[i]
                if (n !~ key) { rest = rest (rest == "" ? "" : ", ") n; continue }
                s = (n in help) ? help[n] : first[n]; sub(/^ */, "", s)
                print (n ~ /^(build|test|lint|run|fmt|format)$/ ? 0 : 1) "\tmake " n " (" at[n] ")" (s == "" ? "" : ": " s) }
            if (rest != "") print "2\tother make targets: " rest }' "$@"
    [ -f package.json ] || return
    if ! command -v jq >/dev/null; then printf '1\tpackage.json scripts: not read, jq is missing\n'; return; fi
    jq -r --arg key "$KEY" '.scripts // {} | to_entries[] | select(.key | test($key)) |
        (if .key | test("^(build|test|lint|run|fmt|format)$") then "0" else "1" end) + "\tnpm run \(.key) (package.json): \(.value | tostring | gsub("[\n\t]"; " "))"' package.json 2>/dev/null
}

below_root() {   # nothing at the root says how to build: where to look
    g ls-files | grep -vE "$VENDORED" | awk -F/ 'NF > 1 && /\/(GNUm|[Mm])akefile$/ { print NF "\t" $0 }' |
        sort -k1,1n -k2 | ranked 6 | joined 'makefiles below the root: '
    g ls-files | awk 'tolower($0) ~ /^(readme|contributing|building|compiling|hacking|development|install)(\.[a-z0-9]+)?$/' |
        joined 'documents of the root to read for the build: '
}

ci_lines() {   # RANK<TAB>LINE; the tests and builds first
    g grep -nIE 'go|cargo|npm|yarn|bun|make|test|tox|lint|ruff|shellcheck|mvn|gradle' \
        -- '.github/workflows/*.yml' '.github/workflows/*.yaml' .gitlab-ci.yml '.gitlab/*.yml' | awk '
        BEGIN {
            key = "(^|[^A-Za-z0-9_/.-])((go|cargo) (test|build|vet|clippy)([^a-z]|$)|(npm|pnpm|yarn|bun)( run)? [a-z:-]*(test|lint|build)|make( -[^ ]+)* [A-Za-z0-9_-]*(test|lint|build|check)|(pytest|tox|golangci-lint|ruff|eslint|shellcheck|mvn|(\\./)?(mvnw|gradlew)|gradle)([ ;]|$)|(bash|python3) [^ ]*tests?/)"
            # any other target: only where a command starts, "make" is a common verb
            start = "(^|[;&|(] *|(^|[ ;])(sudo|then|do|time|exec) +)([A-Za-z_]+=[^ ]* +)*make( -[^ ]+)* [A-Za-z0-9_]" }
        {   s = $0; sub(/^[^:]*:[0-9]+:/, "", s); at = substr($0, 1, length($0) - length(s) - 1); sub(/\r$/, "", s)
            sub(/^[ \t]*(- +)?/, "", s); sub(/^(run|script|before_script|after_script): *([|>][+-]? *$)?/, "", s)
            if (s ~ /^(#|\/\/)/ || s ~ /^["\47]?[A-Za-z0-9_.-]+["\47]?:( |$)/ || s ~ / install /) next
            sub(/^["\47]/, "", s)
            rank = (s ~ key) ? 0 : ((s ~ start && s !~ /make (sure|it|the|an?|this|that) /) ? 1 : 2)
            if (rank < 2 && !seen[s]++) print rank "\tCI: " s " (" at ")" }' | ranked 6 'CI lines'
}

areas() {
    g log -50 --no-renames --format=%x01 --name-only | awk -F/ '
        /^\001/ { c++; next }
        NF { d = NF > 2 ? $1 "/" $2 : NF > 1 ? $1 : "(root)"; if (!seen[c, d]++) n[d]++ }
        END { for (d in n) print n[d] "\t" d }' |
        sort -k1,1nr -k2 | awk -F'\t' 'NR <= 5 { print $2 " " $1 }' | joined ''
}

in_flight() {   # the five latest of the last 60 days, then one line for the older ones
    local f days now; now=$(date +%s); set --
    for f in .claude/plans/*.md .claude/goals/*.md .claude/contexts/*.md; do [ -f "$f" ] && set -- "$@" "$f"; done
    [ $# -gt 0 ] || return
    { stat -L -c '%Y %n' "$@" 2>/dev/null || stat -L -f '%m %N' "$@"; } | sort -s -k1,1nr | awk -v now="$now" '
        { days = int((now - $1) / 86400); if (days < 0) days = 0; sub(/^[^ ]* /, "") }
        days <= 60 { if (++recent <= 5) print days "\t" $0; next }
        !old++ { last = $0 ", " days " days old" }
        END { if (recent > 5) print "\t+" recent - 5 " more of the last 60 days"
              if (old) print "\t" old " older than 60 days, the latest " last }' |
    while IFS= read -r f; do
        days=${f%%	*}; f=${f#*	}
        [ -n "$days" ] || { printf '%s\n' "$f"; continue; }
        awk -v f="$f" -v days="$days" "$CLIP"'
            /^[ \t]*[-*] \[[ xX]\] / {
                all++; s = $0; sub(/^[ \t]*[-*] \[[ xX]\] */, "", s)
                if ($0 !~ /^[ \t]*[-*] \[ \]/) done++
                else if (++open <= 3) todo = todo (open > 1 ? " | " : "") clip(s, 60) }
            END { print f ", " days " days old" (all ? ", " done + 0 "/" all " ticked" : ""); if (open) print "  open: " todo }' "./$f"
    done
}

constraints() {   # RANK<TAB>LINE, MUST first; the full ledger wins over the excerpt CLAUDE.md keeps
    local f
    for f in .claude/constraints.md CLAUDE.md .claude/CLAUDE.md; do
        [ -f "$f" ] && awk -v f="$f" '
        # A rule goes on until a blank line, a new item, a heading or a block.
        function item() { return $0 ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]/ }
        function indent() { match($0, /^[ \t]*/); return RLENGTH }
        { sub(/\r$/, "") }
        # The rule stops here without its end: say so.
        function cut() { if (wrap && txt[n] != "") txt[n] = txt[n] " ..."; wrap = 0 }
        # A fence closes on its own character, at least as long, with nothing after.
        code != "" { s = $0; gsub(/^[ \t]+|[ \t]+$/, "", s)
            if (index(s, code) == 1) { gsub(substr(code, 1, 1), "", s); if (s == "") code = "" }
            next }
        /^[ \t]*(```|~~~)/ { cut(); match($0, /(```+|~~~+)/); code = substr($0, RSTART, RLENGTH); next }
        wrap && /^[ \t]*[|>]/ { cut() }
        wrap && !item() && !/^[ \t]*($|#|\||>|<!--|---|\*\*\*|___|===)/ {
            s = $0; sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s)
            txt[n] = (s ~ /superseded by C-/ || txt[n] == "") ? "" : txt[n] " " s; next }
        # Nested items belong to the rule and are not quoted: say so.
        wrap && item() && indent() > deep { txt[n] = txt[n] " ..." }
        { wrap = 0 }
        /^### C-[0-9]/ || /^[ \t]*[-*] \**C-[0-9]/ {
            match($0, /C-[0-9]+/); id = substr($0, RSTART, RLENGTH); s = substr($0, RSTART + RLENGTH)
            sub(/^[*: ]*(\342\200\224|-)? */, "", s); on = /^###/; n++; ids[n] = id; at[n] = f ":" FNR
            txt[n] = /superseded by/ ? "" : s; wrap = !on && txt[n] != ""; deep = indent(); next }
        /^#/ { on = 0 }
        on && txt[n] != "" && /\*\*Rule:\*\*/ {
            s = $0; sub(/.*\*\*Rule:\*\* */, "", s); txt[n] = s; wrap = 1; deep = indent() }
        END { for (i = 1; i <= n; i++) { gsub(/\t/, " ", txt[i]); print ids[i] "\t" at[i] "\t" txt[i] } }' "$f"
    done | awk -F'\t' "$CLIP"'!seen[$1]++ && $3 != "" {
        print ($3 ~ /SHOULD|MAY/ && $3 !~ /MUST/ ? 1 : 0) "\t" $1 " " clip($3, 208 - length($1 $2)) " (" $2 ")" }'
}

commands() {
    local found; found=$(targets | ranked 8)
    if [ -n "$found" ]; then printf '%s\n' "$found"; else below_root; fi
    ci_lines
}
{
    facts=$(state | section State; manifests | section Manifests; commands | section Commands
        areas | section 'Active areas (commits among the last 50)'; in_flight | section 'In flight')
    printf '%s\n' "$facts"
    constraints | ranked $((43 - $(printf '%s\n' "$facts" | awk 'END { print NR }'))) | section Constraints
} | awk "$CLIP"'{ gsub(/[\001-\010\013-\037\177]/, ""); print clip($0, 220) }'
