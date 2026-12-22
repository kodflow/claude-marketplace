#!/usr/bin/env bash
# review-stop-gate.sh - Stop hook of /kodflow-review:review: an answer whose
# `Verdict:` line says APPROVE needs a verifier that passes on the open review.
#
# Reads the hook's JSON on stdin. Prints {"decision":"block","reason":...} or
# nothing. Always exits 0. Silent without jq, without an open review, after two
# refusals in a row, and when these cannot be counted: a session never loops.
#
# `current` names the open review, and nothing else does: a `Level:` line that names
# another run is refused. Every verdict of the report counts, each with the `Level:`
# line above it: those after the first `Level:` line, else all. Quotes and code fences
# are examples, not the report, unless the answer has no verdict outside them.
set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
INPUT="$(cat)"
get() { printf '%s' "$INPUT" | jq -r "$1" 2>/dev/null; }

SESSION="$(get '.session_id // ""' | tr -d '\n' | tr -c 'A-Za-z0-9_-' '_')"
[ -n "$SESSION" ] || exit 0
DIR=""
for t in "${TMPDIR:-/tmp}" /tmp; do
  d="${t%/}/kodflow-review-$(id -u)"
  if [ -d "$d" ] && [ ! -L "$d" ] && [ -O "$d" ] && [ -d "$d/$SESSION" ]; then DIR="$d/$SESSION"; break; fi
done
[ -n "$DIR" ] || exit 0

# The answer without its quotes and its code blocks.
report_text() {
  awk '
    { t = $0; sub(/^ ? ? ?/, "", t); mark = substr(t, 1, 1); n = 0 }
    mark == "`" || mark == "~" { while (substr(t, n + 1, 1) == mark) n++ }
    fence != "" { if (n >= size && mark == fence && substr(t, n + 1) ~ /^[ \t]*$/) fence = ""; next }
    n >= 3 && (mark == "~" || index(substr(t, n + 1), mark) == 0) { fence = mark; size = n; next }
    mark == ">" { next }
    { print }'
}
# approvals: one line per verdict that approves, with the run its `Level:` line names or
# `-`; `none` when the text has no verdict. The verdict is the first word after
# `Verdict:`, whatever marks stand around it.
approvals() {
  awk '
    { t = $0; sub(/^[^A-Za-z0-9]*/, "", t) }
    t ~ /^Level[*_` ]*:/ {
      run = "-"
      if (match(t, /[0-9]+T[0-9]+Z(-[0-9]+)?/)) run = substr(t, RSTART, RLENGTH)
      if (first == "") first = run
      next
    }
    { t = tolower(t) }
    t ~ /^verdict[*_` ]*:[^a-z]*[a-z]/ {
      sub(/^verdict[*_` ]*:[^a-z]*/, "", t); n++; at[n] = run
      yes[n] = (t ~ /^approved?([^a-z]|$)/)
      if (run != "") after++
    }
    END {
      if (!n) print "none"
      for (i = 1; i <= n; i++)
        if (yes[i] && (at[i] != "" || !after)) print (at[i] != "" ? at[i] : first != "" ? first : "-")
    }'
}
ANSWER="$(get '.last_assistant_message // ""' | tr -d '\r')"
RUNS="$(printf '%s\n' "$ANSWER" | report_text | approvals)"
[ "$RUNS" != none ] || RUNS="$(printf '%s\n' "$ANSWER" | approvals)"
case "$RUNS" in ''|none) exit 0 ;; esac

COUNT=0
if [ "$(get '.stop_hook_active // false')" = true ]; then
  COUNT="$(cat "$DIR/refusals" 2>/dev/null)"
  case "$COUNT" in ''|*[!0-9]*) COUNT=0 ;; esac
  [ "$COUNT" -lt 2 ] || exit 0
fi

RUN=""
[ ! -f "$DIR/current" ] || RUN="$(head -1 "$DIR/current")"
OPEN="${RUN%/run.env}"
OPEN="${OPEN##*/}"
NAMED="$(printf '%s\n' "$RUNS" | grep -Fvx -e - | grep -Fvx -e "$OPEN" | sed -n 1p)"
[ -n "$RUN$NAMED" ] || exit 0
VERIFY="$(cd "$(dirname "$0")" && pwd)/review-verify-manifest.sh"
[ -f "$VERIFY" ] || exit 0
if [ ! -f "$RUN" ]; then
  WHY="No review was opened on the last request: nothing to review, or its target or its base was not found."
elif [ -n "$NAMED" ]; then
  WHY="The report names the run $NAMED, the open review is $OPEN."
else
  WHY="$(
    SCRATCH="" DET="" REPO="" BASE="" HEAD="" PATHSPEC=""
    # shellcheck disable=SC1090
    . "$RUN"
    if [ ! -f "$SCRATCH/manifest.json" ]; then
      printf 'This review has no manifest (%s).' "$SCRATCH/manifest.json"
      exit 1
    fi
    bash "$VERIFY" --repo "$REPO" --base "$BASE" --head "$HEAD" --pathspec "$PATHSPEC" \
      --manifest "$SCRATCH/manifest.json" --det "$DET" 2>&1
  )" && { rm -f "$DIR/refusals"; exit 0; }
fi
COUNT=$((COUNT + 1))
{ printf '%s\n' "$COUNT" > "$DIR/refusals"; } 2>/dev/null
[ "$(cat "$DIR/refusals" 2>/dev/null)" = "$COUNT" ] || exit 0
jq -n --arg why "$(printf '%s' "$WHY" | grep -v '^\[PASS\]' | head -c 4000)" '{decision: "block",
  reason: ("Verdict APPROVE without a verifier that passes.\n" + $why
    + "\nGive what is missing, or change the verdict to INCONCLUSIVE.")}'
exit 0
