#!/usr/bin/env bash
# review-stop-gate.sh - Stop hook of /kodflow-review:review: an answer whose
# `Verdict:` line says APPROVE needs a verifier that passes on the open review.
#
# Reads the hook's JSON on stdin. Prints {"decision":"block","reason":...} or
# nothing. Always exits 0. Silent without jq, without an open review, after two
# refusals in a row, and when these cannot be counted: a session never loops.
#
# The `Level:` line of a full report names the scratch folder of its review: that
# one is checked. Without a name, it is the last one opened.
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

# The first word after `Verdict:`, whatever marks stand around it.
get '.last_assistant_message // ""' | tr -d '\r' |
  sed -n 's/^[^[:alnum:]]*[Vv][Ee][Rr][Dd][Ii][Cc][Tt][*_` ]*:[^[:alpha:]]*\([A-Za-z]*\).*$/\1/p' |
  grep -Eiqx 'approved?' || exit 0

COUNT=0
if [ "$(get '.stop_hook_active // false')" = true ]; then
  COUNT="$(cat "$DIR/refusals" 2>/dev/null)"
  case "$COUNT" in ''|*[!0-9]*) COUNT=0 ;; esac
  [ "$COUNT" -lt 2 ] || exit 0
fi

RUN=""
for t in $(get '.last_assistant_message // ""' | grep -E '^[^[:alnum:]]*Level[*_` ]*:' | grep -Eo '[0-9]{8}T[0-9]{6}Z(-[0-9]+)?'); do
  if [ -f "$DIR/$t/run.env" ]; then RUN="$DIR/$t/run.env"; break; fi
done
if [ -z "$RUN" ]; then
  [ -f "$DIR/current" ] || exit 0
  RUN="$(head -1 "$DIR/current")"
fi
VERIFY="$(cd "$(dirname "$0")" && pwd)/review-verify-manifest.sh"
[ -f "$VERIFY" ] || exit 0
if [ ! -f "$RUN" ]; then
  WHY="No review was opened on the last request: its target or its base was not found."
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
