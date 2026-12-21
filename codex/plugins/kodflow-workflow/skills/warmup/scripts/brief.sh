#!/bin/bash
# brief.sh: the facts /warmup and /plan start from, at most 45 lines. Reads the
# git work tree it is run in, writes nothing, uses no network, always exits 0.
# Repository text is printed, never run; a remote URL is never printed.
export LC_ALL=C GIT_NO_LAZY_FETCH=1
g() { git --no-optional-locks --no-pager -c core.fsmonitor=false -c core.quotepath=off -c log.showSignature=false "$@" 2>/dev/null; }
ranked() { sort -s -n -k1,1 | cut -f2- | awk -v n="$1" 'NR <= n { print } END { if (NR > n) print "+" NR - n " more" }'; }
section() { local body; body=$(cat); printf '## %s\n%s\n' "$1" "${body:-none}"; }
CLIP='function clip(s, n) { if (length(s) <= n) return s; s = substr(s, 1, n); sub(/[\300-\377][\200-\277]*$/, "", s); return s "..." }; '
KEY='(^|[^a-z])(build|tests?|lint|run|fmt|format|check|dev|start|serve)([^a-z]|$)'

if ! root=$(git rev-parse --show-toplevel 2>&1) || ! cd -- "$root"; then
    case "$root" in *dubious*) echo "BRIEF=none reason=git-refuses-this-owner" ;; *) echo "BRIEF=none reason=not-a-git-work-tree" ;; esac
    exit 0
fi

state() {
    local branch def base ref
    branch=$(g symbolic-ref --short -q HEAD) || branch="detached at $(g rev-parse --short HEAD)"
    def=$(g symbolic-ref --short -q refs/remotes/origin/HEAD) || for ref in origin/main origin/master main master; do
        g rev-parse --verify -q "$ref^{commit}" >/dev/null && { def=$ref; break; }; done
    base=$(g rev-parse --abbrev-ref '@{upstream}') || base=$def; [ "$base" = "$branch" ] && base=''
    echo "branch $branch, default ${def:-unknown}$(g rev-list --left-right --count "${base:-HEAD}...HEAD" -- | awk -v b="$base" 'b != "" { print ", ahead " $2 ", behind " $1 " of " b }')"
    echo "$(g status --porcelain | awk 'END { print NR }') uncommitted, $(g ls-files | awk 'END { print NR }') tracked files, last commit $(g log -1 --date=short --format=%cd | grep . || echo none)"
    echo "$(g worktree list --porcelain | grep -c '^worktree ') worktrees, $(g stash list | awk 'END { print NR }') stashes"
}
manifests() {
    g ls-files --cached --others --exclude-standard | awk -F/ 'NF <= 4 && !/(^|\/)(vendor|testdata|node_modules)\// &&
        $NF ~ /^(go\.mod|package\.json|Cargo\.toml|pyproject\.toml|requirements.*\.txt|pom\.xml|build\.gradle(\.kts)?|Gemfile|composer\.json|build\.zig|CMakeLists\.txt|Chart\.yaml)$/ { print NF "\t" $0 }' |
        sort -u | ranked 6 | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }'; }
targets() {   # RANK<TAB>LINE: the exact names, then the others that hold one, then the rest
    local mk f=''
    for mk in [Mm]akefile GNUmakefile; do [ -f "$mk" ] && f=$mk; done
    [ -z "$f" ] || awk -v key="$KEY" -v f="$f" '
        { sub(/\r$/, "") } /^## *[A-Za-z0-9_.\/-]+: / { s = $0; sub(/^## */, "", s); n = s; sub(/:.*/, "", n); sub(/^[^:]*: */, "", s); help[n] = s; next }
        /^\t/ { s = $0; sub(/^[\t @+-]*/, "", s); sub(/ *\\$/, "", s); for (i = 1; i <= k; i++) if (!(cur[i] in first)) first[cur[i]] = s; next }
        /^[^#\t =:][^=:#]*:([^=:]|:[^=]|$)/ {
            s = $0; sub(/^[^:]*::? */, "", s); if (s ~ /^[A-Za-z0-9_]+ *[:?+]?=/) next
            s = $0; sub(/:.*/, "", s); k = split(s, cur, / +/); h = index($0, "##")
            for (i = 1; i <= k; i++) { n = cur[i]; if (n !~ /^[A-Za-z0-9_][A-Za-z0-9_.\/-]*$/) continue
                if (!(n in line)) { line[n] = FNR; name[++c] = n }; if (h) help[n] = substr($0, h + 2) } }
        END { for (i = 1; i <= c; i++) { n = name[i]
                if (n !~ key) { rest = rest (rest == "" ? "" : ", ") n; continue }
                s = (n in help) ? help[n] : first[n]; sub(/^ */, "", s)
                print (n ~ /^(build|test|lint|run|fmt|format)$/ ? 0 : 1) "\tmake " n " (" f ":" line[n] ")" (s == "" ? "" : ": " s) }
              if (rest != "") print "2\tother make targets: " rest }' "$f"
    [ -f package.json ] || return; if ! command -v jq >/dev/null; then printf '1\tpackage.json scripts: not read, jq is missing\n'; return; fi
    jq -r --arg key "$KEY" '.scripts // {} | to_entries[] | select(.key | test($key)) |
        (if .key | test("^(build|test|lint|run|fmt|format)$") then "0" else "1" end) + "\tnpm run \(.key) (package.json): \(.value | tostring | gsub("[\n\t]"; " "))"' package.json 2>/dev/null
}
ci_lines() {
    g grep -nIE '(^|[^A-Za-z0-9_/.-])((go|cargo) (test|build|vet|clippy)|(npm|pnpm|yarn|bun)( run)? [a-z:-]*(test|lint|build)|make [A-Za-z0-9_-]*(test|lint|build|check)|pytest|tox|golangci-lint|ruff|eslint|shellcheck|mvn|gradlew?|(bash|python3) [^ ]*tests?/)' \
        -- '.github/workflows/*.yml' '.github/workflows/*.yaml' .gitlab-ci.yml '.gitlab/*.yml' | awk '
        { s = $0; sub(/^[^:]*:[0-9]+:/, "", s); at = substr($0, 1, length($0) - length(s) - 1)
          sub(/^[ \t]*(- +)?/, "", s); if (s ~ /^(#|(name|uses|key|path):)/ || s ~ / install /) next
          sub(/^(run|script): *[|>]?-? */, "", s); if (s != "" && !seen[s]++) print "CI: " s " (" at ")" }' | awk 'NR <= 6'; }
areas() {
    g log -50 --no-renames --format=%x01 --name-only | awk -F/ '/^\001/ { c++; next } NF { d = NF > 2 ? $1 "/" $2 : NF > 1 ? $1 : "(root)"; if (!seen[c, d]++) n[d]++ }
        END { for (d in n) print n[d] "\t" d }' | sort -k1,1nr -k2 | awk -F'\t' 'NR <= 5 { printf "%s%s %d", (NR > 1 ? ", " : ""), $2, $1 }'; }
in_flight() {
    local f now; now=$(date +%s)
    # shellcheck disable=SC2012
    ls -td .claude/plans/*.md .claude/goals/*.md .claude/contexts/*.md 2>/dev/null | awk 'NR <= 5' | while IFS= read -r f; do
        [ -f "$f" ] && awk -v f="$f" -v days=$(( (now - $(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f")) / 86400 )) "$CLIP"'
            /^[ \t]*[-*] \[[ xX]\] / { all++; s = $0; sub(/^[ \t]*[-*] \[[ xX]\] */, "", s); if ($0 !~ /^[ \t]*[-*] \[ \]/) done++; else if (++open <= 3) todo = todo (open > 1 ? " | " : "") clip(s, 60) }
            END { print f ", " days " days old" (all ? ", " done + 0 "/" all " ticked" : ""); if (open) print "  open: " todo }' "$f"
    done; }
constraints() {   # RANK<TAB>LINE, MUST first; the full ledger wins over the excerpt CLAUDE.md keeps
    local f; for f in .claude/constraints.md CLAUDE.md .claude/CLAUDE.md; do [ -f "$f" ] && awk -v f="$f" '
        { sub(/\r$/, "") } /^[ \t]*```/ { code = !code; next } code { next }
        /^### C-[0-9]/ || /^[ \t]*[-*] \**C-[0-9]/ { match($0, /C-[0-9]+/); id = substr($0, RSTART, RLENGTH); s = substr($0, RSTART + RLENGTH)
            sub(/^[*: ]*(\342\200\224|-)? */, "", s); on = /^###/; n++; ids[n] = id; txt[n] = /superseded by/ ? "" : s; at[n] = f ":" FNR; next }
        /^#/ { on = 0 } on && txt[n] != "" && /\*\*Rule:\*\*/ { s = $0; sub(/.*\*\*Rule:\*\* */, "", s); txt[n] = s }
        END { for (i = 1; i <= n; i++) print ids[i] "\t" at[i] "\t" txt[i] }' "$f"; done |
        awk -F'\t' '!seen[$1]++ && $3 != "" { print ($3 ~ /SHOULD|MAY/ && $3 !~ /MUST/ ? 1 : 0) "\t" $1 " " $3 " (" $2 ")" }'; }
{   facts=$(state | section State; manifests | section Manifests
        { targets | ranked 8; ci_lines; } | section Commands; areas | section 'Active areas (commits among the last 50)'; in_flight | section 'In flight')
    printf '%s\n' "$facts"
    constraints | ranked $((43 - $(printf '%s\n' "$facts" | awk 'END { print NR }'))) | section Constraints
} | awk "$CLIP"'{ gsub(/[\001-\010\013-\037\177]/, ""); gsub(/:\/\/[^\/ @]+@/, "://"); print clip($0, 220) }'
