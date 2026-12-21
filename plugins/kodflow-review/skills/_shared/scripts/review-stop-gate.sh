#!/usr/bin/env bash
# review-stop-gate.sh - Stop hook of /kodflow-review:review: an answer whose
# `Verdict:` line says APPROVE needs a verifier that passes on the open review.
#
# Reads the hook's JSON on stdin. Prints {"decision":"block","reason":...} or
# nothing. Always exits 0. Silent without jq, without an open review, after two
# refusals in a row, and when these cannot be counted: a session never loops.
#
# `current` names the open review, and nothing else does: a `Level:` line that names
# another run is refused. The verdict is the one of the report: the first after its
# `Level:` line, else the first. Quotes and code fences are examples, not the report.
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
    { t = $0; sub(/^[ \t]*/, "", t); mark = substr(t, 1, 1); n = 0 }
    mark == "`" || mark == "~" { while (substr(t, n + 1, 1) == mark) n++ }
    fence != "" { if (n >= size && mark == fence && substr(t, n + 1) ~ /^[ \t]*$/) fence = ""; next }
    n >= 3 && (mark == "~" || index(substr(t, n + 1), mark) == 0) { fence = mark; size = n; next }
    mark == ">" { next }
    { print }'
}
BODY="$(get '.last_assistant_message // ""' | tr -d '\r' | report_text)"
# The first word after `Verdict:`, whatever marks stand around it.
verdict() {
  sed -n 's/^[^[:alnum:]]*[Vv][Ee][Rr][Dd][Ii][Cc][Tt][*_` ]*:[^[:alpha:]]*\([A-Za-z][A-Za-z]*\).*$/\1/p' | sed -n 1p
}
REPORT="$(printf '%s\n' "$BODY" | sed -n '/^[^[:alnum:]]*Level[*_` ]*:/,$p')"
SAID="$(printf '%s\n' "$REPORT" | verdict)"
[ -n "$SAID" ] || SAID="$(printf '%s\n' "$BODY" | verdict)"
printf '%s\n' "$SAID" | grep -Eiqx 'approved?' || exit 0

COUNT=0
if [ "$(get '.stop_hook_active // false')" = true ]; then
  COUNT="$(cat "$DIR/refusals" 2>/dev/null)"
  case "$COUNT" in ''|*[!0-9]*) COUNT=0 ;; esac
  [ "$COUNT" -lt 2 ] || exit 0
fi

NAMED="$(printf '%s\n' "$REPORT" | sed -n 1p | grep -Eo '[0-9]{8}T[0-9]{6}Z(-[0-9]+)?' | sed -n 1p)"
RUN=""
[ ! -f "$DIR/current" ] || RUN="$(head -1 "$DIR/current")"
[ -n "$RUN$NAMED" ] || exit 0
OPEN="${RUN%/run.env}"
OPEN="${OPEN##*/}"
VERIFY="$(cd "$(dirname "$0")" && pwd)/review-verify-manifest.sh"
[ -f "$VERIFY" ] || exit 0
if [ ! -f "$RUN" ]; then
  WHY="No review was opened on the last request: nothing to review, or its target or its base was not found."
elif [ -n "$NAMED" ] && [ "$NAMED" != "$OPEN" ]; then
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
