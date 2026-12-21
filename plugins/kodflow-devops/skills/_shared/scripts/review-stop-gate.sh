#!/usr/bin/env bash
# review-stop-gate.sh - Stop hook of /kodflow-review:review: an answer whose
# `Verdict:` line says APPROVE needs a verifier that passes on the open review.
#
# Reads the hook's JSON on stdin. Prints {"decision":"block","reason":...} or
# nothing. Always exits 0. Silent without jq, without an open review, and after
# two refusals in a row, so that a session never loops.
set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
INPUT="$(cat)"
get() { printf '%s' "$INPUT" | jq -r "$1" 2>/dev/null; }

SESSION="$(get '.session_id // ""' | tr -d '\n' | tr -c 'A-Za-z0-9_-' '_')"
[ -n "$SESSION" ] || exit 0
DIR=""
for t in "${TMPDIR:-/tmp}" /tmp; do
  d="${t%/}/kodflow-review-$(id -u)"
  if [ -d "$d" ] && [ ! -L "$d" ] && [ -O "$d" ] && [ -f "$d/$SESSION/current" ]; then DIR="$d/$SESSION"; break; fi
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

RUN="$(head -1 "$DIR/current")"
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
printf '%s\n' "$((COUNT + 1))" > "$DIR/refusals"
jq -n --arg why "$(printf '%s' "$WHY" | grep -v '^\[PASS\]' | head -c 4000)" '{decision: "block",
  reason: ("Verdict APPROVE without a verifier that passes.\n" + $why
    + "\nGive what is missing, or change the verdict to INCONCLUSIVE.")}'
exit 0
