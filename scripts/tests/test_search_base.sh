#!/bin/bash
# ============================================================================
# test_search_base.sh - base-state.sh against throwaway knowledge bases
# ============================================================================
# /search runs base-state.sh before Claude reads the skill. It must answer with
# or without a base, a repository or jq, date the documents today and not on
# the day the index was built, write nothing and always exit 0.
# ============================================================================

set -u

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/plugins/kodflow-workflow/skills/search/scripts/base-state.sh"
# The interpreter under test: the macOS job sets /bin/bash (3.2).
RUN="${BASE_BASH:-bash}"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/my home" GIT_CONFIG_NOSYSTEM=1
unset CLAUDE_CONFIG_DIR GIT_DIR GIT_WORK_TREE
DOCS="$HOME/.claude/docs"
mkdir -p "$HOME" "$T/plain"
pass=0; fail=0

check() { # name expected actual
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else
        fail=$((fail + 1)); printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"; fi
}
line() { # name whole-line
    if grep -qxF -- "$2" "$T/out"; then pass=$((pass + 1)); else
        fail=$((fail + 1)); printf 'FAIL %s\n  missing: %s\n' "$1" "$2"; sed 's/^/  | /' "$T/out"; fi
}
state() { # name dir: runs it, checks the exit code and a silent stderr
    (cd "$2" && "$RUN" "$SRC" > "$T/out" 2> "$T/err"); check "$1: exit code" 0 "$?"
    check "$1: nothing on stderr" "" "$(cat "$T/err")"
}
first() { check "$1: first line" "$2" "$(head -n 1 "$T/out")"; }
ago() { python3 -c 'import datetime, sys; print(datetime.date.today() - datetime.timedelta(int(sys.argv[1])))' "$1"; }

# --- no base, no repository -----------------------------------------------
state "no base" "$T/plain"
check "no base: three lines" "BASE=absent|CONTEXTS: $HOME/.claude/contexts|none|" "$(tr '\n' '|' < "$T/out")"
check "no base: no folder is created" "" "$(ls -A "$HOME")"

# --- a base without its index, then with a broken one ----------------------
mkdir -p "$DOCS/security" "$DOCS/ddd"
state "no index" "$T/plain"; first "no index" "BASE=no-index"
echo '{broken' > "$DOCS/INDEX.json"
state "broken index" "$T/plain"; first "broken index" "BASE=unreadable reason=INDEX.json-is-not-valid"
: > "$DOCS/INDEX.json"
state "empty index" "$T/plain"; first "empty index" "BASE=unreadable reason=INDEX.json-is-not-valid"

# --- freshness: computed today, whatever status the index recorded ---------
doc() { printf '{"path":"%s","verified":%s,"ttl_days":180,"status":"fresh"}' "$1" "$2"; }
{
    printf '{"generated":"2026-01-02","documents":['
    doc security/today.md "\"$(ago 0)\""; printf ,
    doc security/limit.md "\"$(ago 180)\""; printf ,
    doc security/over.md "\"$(ago 181)\""; printf ,
    doc security/twice.md "\"$(ago 360)\""; printf ,
    doc security/past.md "\"$(ago 361)\""; printf ,
    doc ddd/undated.md null; printf ,
    doc ddd/entity.md "\"$(ago 1)\""
    printf ']}\n'
} > "$DOCS/INDEX.json"
state "freshness" "$T/plain"; first "freshness" "BASE=ok docs=7 generated=2026-01-02"
line "freshness: at the limit fresh, past it stale, past twice expired" \
    "security: limit over(stale) past(expired) today twice(stale)"
line "freshness: a document without a date is stale" "ddd: entity undated(stale)"

# --- the calendar: leap days and year ends, against the same arithmetic -----
mkdir "$T/bin"
# shellcheck disable=SC2016  # the fake date expands its own arguments
printf '#!/bin/sh\ncase "$1" in +%%Y-%%m-%%d) echo 2028-03-01 ;; *) exec /bin/date "$@" ;; esac\n' > "$T/bin/date"
chmod +x "$T/bin/date"
printf '{"generated":"g","documents":[%s,%s]}\n' \
    '{"path":"x/a.md","verified":"2028-02-28","ttl_days":2}' '{"path":"x/b.md","verified":"2027-12-31","ttl_days":60}' > "$T/leap.json"
cp "$T/leap.json" "$DOCS/INDEX.json"
(cd "$T/plain" && PATH="$T/bin:$PATH" "$RUN" "$SRC" > "$T/out" 2>&1)
line "calendar: two days over 29 February, 61 from the year end" "x: a b(stale)"

# --- a document written after the index --------------------------------------
touch -t 202001010000 "$DOCS/INDEX.json"; echo x > "$DOCS/ddd/new.md"
state "old index" "$T/plain"; first "old index" "BASE=ok docs=2 generated=g index=older-than-a-document"

mv "$HOME/.claude/docs" "$T/linked docs"; ln -s "$T/linked docs" "$HOME/.claude/docs"
state "linked base" "$T/plain"; first "linked base" "BASE=ok docs=2 generated=g index=older-than-a-document"

# --- a large base: the folders and their counts ------------------------------
python3 -c 'import json, sys
print(json.dumps({"generated": "g", "documents": [{"path": "big/d%d.md" % i, "verified": "2026-01-01", "ttl_days": 9999} for i in range(int(sys.argv[1]))]}))' 401 > "$DOCS/INDEX.json"
state "large base" "$T/plain"; line "large base: a count, no names" "big: 401 documents"

# --- without jq -------------------------------------------------------------
mkdir "$T/nojq"
for tool in bash sh awk cat date find git grep head ls sed sort stat; do
    ln -s "$(command -v "$tool")" "$T/nojq/$tool"
done
(cd "$T/plain" && PATH="$T/nojq" "$RUN" "$SRC" > "$T/out" 2> "$T/err"); check "no jq: exit code" 0 "$?"
first "no jq" "BASE=unreadable reason=jq-is-missing"

# --- the context files -------------------------------------------------------
R="$T/my repo's \$x"; mkdir -p "$R/sub" "$R/.claude/contexts"; git init -q "$R"
for i in 1 2 3 4 5 6; do echo x > "$R/.claude/contexts/c $i.md"; touch -t "20200${i}010000" "$R/.claude/contexts/c $i.md"; done
echo x > "$R/.claude/contexts/c 6.md"
state "contexts" "$R/sub"
line "contexts: the top level of the repository" "CONTEXTS: $R/.claude/contexts"
line "contexts: the newest one, with its age" "c 6.md (0 days)"
check "contexts: five at most, newest first" "c 6 c 5 c 4 c 3 c 2 " \
    "$(sed -n 's/^\(c [0-9]\)\.md.*/\1/p' "$T/out" | tr '\n' ' ')"
mkdir -p "$T/conf/contexts"; echo x > "$T/conf/contexts/z.md"
(cd "$T/plain" && CLAUDE_CONFIG_DIR="$T/conf" "$RUN" "$SRC" > "$T/out" 2>&1)
line "contexts: outside a repository, the configuration folder" "CONTEXTS: $T/conf/contexts"
line "contexts: outside a repository, its files" "z.md (0 days)"

# --- the keyword filter of local.md ------------------------------------------
awk '/^jq -r --arg k / { on = 1 } on { print } on && /INDEX\.json$/ { exit }' \
    "${SRC%/scripts/*}/local.md" | sed "s/<keyword1>|<keyword2>/hit/" > "$T/filter.sh"
# A zone whose date is not the UTC one right now: one of the two always is.
zone=Etc/GMT+12
[ "$(TZ=$zone date +%Y-%m-%d)" != "$(date -u +%Y-%m-%d)" ] || zone=Etc/GMT-14
hit() { printf '{"path":"%s","title":"hit","summary":"","tags":[],"verified":%s,"ttl_days":0}' "$1" "$2"; }
{
    printf '{"documents":['
    hit a/null.md null; printf ,
    hit a/word.md '"soon"'; printf ,
    printf '{"path":"a/missing.md","title":"hit","summary":"","tags":[]},'
    hit a/today.md "\"$(TZ=$zone ago 0)\""; printf ,
    hit a/yesterday.md "\"$(TZ=$zone ago 1)\""
    printf ']}\n'
} > "$DOCS/INDEX.json"
TZ=$zone "$RUN" "$T/filter.sh" > "$T/out" 2> "$T/err"; check "filter: exit code" 0 "$?"
check "filter: no date is stale, every match listed, today is the local date" \
    "stale a/null.md|stale a/word.md|stale a/missing.md|fresh a/today.md|expired a/yesterday.md|" \
    "$(awk -F'\t' '{ printf "%s %s|", $1, $3 }' "$T/out")"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
