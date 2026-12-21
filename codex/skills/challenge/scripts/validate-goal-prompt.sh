#!/usr/bin/env bash
# Gate for the /goal contract that /challenge and /refine write.
#
# The 4000-character ceiling is a hard tool limit, not a style preference: a
# longer directive is rejected by /goal outright, and a prompt that never reaches
# the goal state is worse than no prompt. Everything else checked here is what
# makes the directive executable rather than aspirational.
#
# Usage: validate-goal-prompt.sh <file>
# Exit:  0 valid · 1 invalid (reasons on stdout) · 2 usage
set -uo pipefail

[ $# -eq 1 ] || { echo "usage: $0 <file>" >&2; exit 2; }
F=$1
[ -r "$F" ] || { echo "unreadable: $F" >&2; exit 2; }

fail=0
say() { printf '  %s %s\n' "$1" "$2"; }
bad() { say "FAIL" "$1"; fail=1; }
ok()  { say "ok  " "$1"; }

# The lines of one section
section() { awk -v s="$1" '$0 ~ "^##[[:space:]]+" s "([[:space:]]|$)" {f=1;next} /^##[[:space:]]/{f=0} f' "$F"; }
# Prose without its code spans: a command is not judged as wording
nocode() { sed -E 's/`[^`]*`//g'; }
# Not iconv: Apple's refuses a valid file when its read buffer cuts a character.
# need = continuation bytes still due; lo-hi = the range of the next one, which
# is what refuses the overlong forms, the surrogates and what is past U+10FFFF.
utf8() {
  od -An -v -tu1 "$1" 2>/dev/null | LC_ALL=C awk '
    { for (i = 1; i <= NF; i++) {
        b = $i + 0
        if (need) {
          if (b < lo || b > hi) { broken = 1; exit }
          need--; lo = 128; hi = 191
        } else if (b > 127) {
          lo = 128; hi = 191
          if (b >= 194 && b <= 223) need = 1
          else if (b >= 224 && b <= 239) { need = 2; if (b == 224) lo = 160; if (b == 237) hi = 159 }
          else if (b >= 240 && b <= 244) { need = 3; if (b == 240) lo = 144; if (b == 244) hi = 143 }
          else { broken = 1; exit }
        }
    } }
    END { exit (broken || need) ? 1 : 0 }' 2>/dev/null
}

# --- size ---------------------------------------------------------------------
# Characters, not bytes: the limit is on the prompt as /goal sees it, and an
# accented French directive has more bytes than characters. In UTF-8 every
# character has one byte outside \200-\277, so they are counted without python3.
CHARS=$(LC_ALL=C tr -d '\200-\277\r' <"$F" | wc -c | tr -d ' ')
if ! utf8 "$F"; then
  bad "the file is not UTF-8, so its length is not known — write it again in UTF-8"
fi
BYTES=$(wc -c <"$F" | tr -d ' ')
if [ "$CHARS" -gt 4000 ]; then
  bad "length ${CHARS} chars > 4000 (over by $((CHARS-4000)))"
elif [ "$CHARS" -lt 400 ]; then
  bad "length ${CHARS} chars — too short to carry a plan; suspect a truncated write"
else
  ok "length ${CHARS} chars (${BYTES} bytes), within 4000"
fi

# --- required sections --------------------------------------------------------
for s in CONTEXT OBJECTIVE SCOPE TASKS CONSTRAINTS ACCEPTANCE VERIFY STOP; do
  grep -qE "^##[[:space:]]+${s}([[:space:]]|$)" "$F" && ok "section ${s}" || bad "missing section ${s}"
done

# --- the task list ------------------------------------------------------------
# The whole point of the exercise: a checkable list, so a half-finished run is
# visibly half-finished instead of being reported as done.
TASKS=$(section TASKS | grep -cE '^[[:space:]]*-[[:space:]]\[[ xX]\][[:space:]]+\S')
if [ "$TASKS" -lt 1 ]; then
  bad "task list is empty — need a '- [ ] ' item under TASKS"
else
  ok "task list: ${TASKS} checkbox items"
fi
if section TASKS | grep -qE '^[[:space:]]*-[[:space:]]\[[xX]\]'; then
  bad "a task is pre-ticked — the directive must start with everything unchecked"
fi

# --- verifiers ----------------------------------------------------------------
# An acceptance criterion nobody can run is a wish. Each VERIFY line must carry
# something executable: a command in backticks, or an explicit file:line.
VERIFY_BLOCK=$(section VERIFY)
VCOUNT=$(printf '%s' "$VERIFY_BLOCK" | grep -cE '`[^`]+`|[A-Za-z0-9_./-]+:[0-9]+')
# ACCEPTANCE pairs 1:1 with VERIFY: criterion N is proved by verifier N. A
# single `true` under VERIFY used to certify any number of criteria.
ACOUNT=$(section ACCEPTANCE | grep -cE '^[[:space:]]*[0-9]+[.)]')
VITEMS=$(printf '%s' "$VERIFY_BLOCK" | grep -cE '^[[:space:]]*[0-9]+[.)]')
numbers() { section "$1" | grep -oE '^[[:space:]]*[0-9]+[.)]' | tr -cd '0-9\n'; }
VBARE=$(printf '%s' "$VERIFY_BLOCK" | grep -E '^[[:space:]]*[0-9]+[.)]' | grep -cvE '`[^`]+`|[A-Za-z0-9_./-]+:[0-9]+')
if [ "$ACOUNT" -eq 0 ]; then
  bad "ACCEPTANCE has no numbered criterion"
elif [ "$ACOUNT" -ne "$VITEMS" ]; then
  bad "ACCEPTANCE has ${ACOUNT} criteria but VERIFY has ${VITEMS} — one verifier per criterion, same numbering"
elif [ "$(numbers ACCEPTANCE)" != "$(numbers VERIFY)" ]; then
  bad "ACCEPTANCE and VERIFY are not numbered alike — criterion N is proved by verifier N"
elif [ "$VBARE" -gt 0 ]; then
  bad "${VBARE} VERIFY item(s) carry no runnable check (a \`command\` or file:line)"
else
  ok "ACCEPTANCE ↔ VERIFY: ${ACOUNT} criteria, each with a verifier"
fi
if [ "$VCOUNT" -lt 1 ]; then
  bad "VERIFY carries no runnable check (expected a \`command\` or file:line)"
else
  ok "VERIFY: ${VCOUNT} runnable check(s)"
fi

# A verifier only reads. This is a list of commands, not a shell parser: it
# misses `make deploy` or `bash -c "rm x"`, and a cleanup of a temporary folder
# is fine, hence a note for the author to answer and never a refusal.
AT='(^|[|;&(])[[:space:]]*([A-Za-z_][A-Za-z_0-9]*=[^[:space:]]*[[:space:]]+)*'
END='([[:space:];|&)]|$)'
WRITES="${AT}(rm|mv|dd|truncate|shred|sudo)${END}"
WRITES="$WRITES|${AT}git([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)*[[:space:]]+(push|commit|reset|clean|checkout|restore)${END}"
WRITES="$WRITES|${AT}(gh|glab)[[:space:]]+[a-z-]+[[:space:]]+(create|merge|close|delete)${END}"
WRITES="$WRITES|${AT}(kubectl|terraform)[[:space:]]([^|;&]*[[:space:]])?(apply|delete|destroy)${END}"
WRITES="$WRITES|>"
CMDS=$(printf '%s\n' "$VERIFY_BLOCK" | grep -oE '`[^`]+`' | tr -d '`')
while IFS= read -r c; do
  # Quoted strings and harmless redirections out, then what is left is judged
  if printf '%s\n' "$c" | sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g; s,[0-9&]*>>?[[:space:]]*(/dev/null|&[0-9]),,g" | grep -qE "$WRITES"; then
    say "note" "verifier may change state: ${c}"
  fi
done <<COMMANDS
$CMDS
COMMANDS

# --- vague verbs --------------------------------------------------------------
# These are how a directive reaches the goal state without anything being true.
vague() { grep -oiE '\b(améliorer|optimiser|refactoriser|gérer|prendre en charge|si nécessaire|au besoin|improve|optimi[sz]e|refactor|clean up|handle|support|make (it )?better|as needed|if necessary)\b|\betc\.' | sort -u | tr '\n' ' '; }
VAGUE=$(section ACCEPTANCE | nocode | vague)
if [ -n "$VAGUE" ]; then
  bad "vague verb inside ACCEPTANCE: ${VAGUE}— acceptance must be binary"
else
  VAGUE=$(nocode <"$F" | vague)
  [ -n "$VAGUE" ] && say "note" "vague wording outside ACCEPTANCE (tolerated): ${VAGUE}"
fi

# --- model allocation ---------------------------------------------------------
# A directive that does not say who runs what runs everything on the
# orchestrator: a worker inherits the main-loop model unless told otherwise, so
# silence here is the expensive default, not a neutral one.
CONS=$(section CONSTRAINTS)
if printf '%s' "$CONS" | grep -qE '^[[:space:]]*([-*][[:space:]]+)?Models:'; then
  if printf '%s' "$CONS" | grep -qE 'Models:.*<[A-Za-z_]'; then
    bad "CONSTRAINTS Models: line still carries a placeholder — resolve it with detect-models.sh"
  elif ! printf '%s' "$CONS" | tr -s '[:space:]' ' ' | grep -qiE 'never inherit'; then
    bad "CONSTRAINTS Models: line does not state that workers never inherit the orchestrator model"
  else
    ok "model allocation stated and resolved"
  fi
else
  bad "CONSTRAINTS carries no 'Models:' line — see _shared/model-policy.md"
fi

# --- unresolved placeholders --------------------------------------------------
# <name> is a gap anywhere; the others are legitimate inside a command
# (`go test ./...`, `git grep -n TODO`), so only the prose is read for them. In
# prose any <...> is a gap, wrapped over two lines included, but a <https://...>.
PH=$({
  grep -oE '<[A-Za-z_ -]{3,}>' "$F"
  nocode <"$F" | grep -oE '\bTBD\b|\bTODO\b|\bXXX\b|\bFIXME\b|\.\.\.'
  nocode <"$F" | tr '\n' ' ' | grep -oE '<[[:alpha:]][^<>]*>' | grep -vE '^<https?://[^ ]*>$'
} | sort -u | tr '\n' ' ')
[ -n "$PH" ] && bad "unresolved placeholder(s): ${PH}" || ok "no placeholders"

# --- STOP ---------------------------------------------------------------------
STOP_BLOCK=$(section STOP)
printf '%s' "$STOP_BLOCK" | grep -qE '\S' && ok "STOP is non-empty" \
  || bad "STOP is empty — the directive never says when it is finished"
# A note: the clause is optional for /goal, and a contract in another language
# than these words is as good.
printf '%s' "$STOP_BLOCK" | grep -qiE '[0-9]+[[:space:]]+(turn|tour|turno|runde)' \
  || say "note" "STOP names no limit of turns — end it with 'or stop after 20 turns'"

echo
if [ "$fail" -eq 0 ]; then
  echo "VALID — ${CHARS}/4000 chars, ${TASKS} tasks, ${VCOUNT} verifiers"
  exit 0
fi
echo "INVALID — fix the FAIL lines above and re-validate. Do NOT hand this to /goal."
exit 1
