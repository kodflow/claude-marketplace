#!/usr/bin/env bash
# test_goal_validator.sh — the gate of the /goal contract refuses what makes a
# contract unusable, and nothing else: a correct command in backticks is never
# read as prose.
#
# VALIDATOR=<path> runs the cases against another copy of the script;
# TEST_BASH=<path> under another bash.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
V=${VALIDATOR:-$ROOT/plugins/kodflow-workflow/skills/challenge/scripts/validate-goal-prompt.sh}
B=${TEST_BASH:-bash}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
F=$T/goal.md
npass=0; nfail=0
ok()  { npass=$((npass+1)); printf '  ok   %s\n' "$1"; }
bad() { nfail=$((nfail+1)); printf '  FAIL %s\n%s\n' "$1" "$2"; }

# A correct contract, then one variable per part a case changes
reset() {
    CONTEXT='The store returns bare errors, so a caller cannot tell a missing key from a
broken connection. The plan names the two error values and where they are made.'
    TASKS='- [ ] declare ErrMissing in internal/store/errors.go
- [ ] wrap the error returned by Get in internal/store/get.go'
    MODELS='Models: orchestrator opus @medium, code workers Sonnet @medium, review workers
Opus @high, workers never inherit.'
    ACC='1. Get returns ErrMissing for an absent key'
    # shellcheck disable=SC2016  # the backticks are the contract's
    VER='1. `go test -run TestGetMissing ./internal/store` exits 0'
    STOP='Met only when this conversation shows the command and its exit status.
Or stop after 20 turns.'
}
write() {
    cat > "$F" <<DOC
## CONTEXT
$CONTEXT

## OBJECTIVE
A caller tells a missing key from a broken connection.

## SCOPE
In: internal/store
Out: the wire format

## TASKS
$TASKS

## CONSTRAINTS
$MODELS

## ACCEPTANCE
$ACC

## VERIFY
$VER

## STOP
$STOP
DOC
}
run() { OUT=$("$B" "$V" "$F" 2>&1); RC=$?; }
valid()   { write; run; [ "$RC" -eq 0 ] && ok "$1" || bad "$1" "$OUT"; }
# invalid LABEL TEXT-of-the-FAIL-line
invalid() { write; refused "$1" "$2"; }
refused() {
    run
    if [ "$RC" -eq 1 ] && printf '%s\n' "$OUT" | grep FAIL | grep -qF -- "$2"; then ok "$1"
    else bad "$1" "rc=$RC, wanted a FAIL naming: $2
$OUT"; fi
}
# note LABEL TEXT: valid, with a note naming TEXT · quiet LABEL TEXT: valid, without
note()  { write; run; [ "$RC" -eq 0 ] && printf '%s\n' "$OUT" | grep note | grep -qF -- "$2" && ok "$1" || bad "$1" "rc=$RC, wanted a note: $2
$OUT"; }
quiet() { write; run; [ "$RC" -eq 0 ] && ! printf '%s\n' "$OUT" | grep note | grep -qF -- "$2" && ok "$1" || bad "$1" "rc=$RC, unwanted note: $2
$OUT"; }
# shellcheck disable=SC2016
cmd() { VER='1. `'"$1"'` prints the expected result'; }

echo "== the guide of verifiers and the validator agree"
GUIDE=$ROOT/plugins/kodflow-workflow/skills/refine/verifiers.md
printf '## Namespace\n' > "$T/other.md"; printf '## Name  \n' > "$T/name.md"
HEAD=$(sed -n 's/.*`grep -cE\{0,1\} \(.*\) path`.*/\1/p' "$GUIDE" | tr -d "'")
[ -n "$HEAD" ] && grep -q "$HEAD" "$T/name.md" && ! grep -q "$HEAD" "$T/other.md" \
    && ok "the heading pattern stops at the end of the heading" || bad "heading pattern" "$HEAD"
reset; ACC='1. the wording is clear to a new user'
VER='1. AskUserQuestion: is the wording clear? expected: yes'
invalid "a question to a person is no verifier" "no runnable check"
! grep -E '^\|.*only a person' "$GUIDE" | grep -q 'AskUserQuestion' \
    && ok "the guide offers no question as a verifier" || bad "guide" "$(grep 'only a person' "$GUIDE")"
# shellcheck disable=SC2016
reset; VER='1. internal/store/get.go:42 returns ErrMissing'; valid "a line of a file is a verifier"

echo "== a correct contract passes"
reset; valid "two tasks, one criterion, one verifier"
reset; TASKS='- [ ] wrap the error returned by Get'; valid "one task"
reset; cmd 'go test ./...'; valid "an ellipsis inside a command"
reset; cmd 'git grep -n TODO src/'; valid "TODO inside a command"
# shellcheck disable=SC2016
{ reset; ACC='1. `pkg/handle.go` exists'; cmd 'test -f pkg/handle.go'; valid "a file named after a vague verb"; }
reset; MODELS='- C-001 MUST keep the format
- Models: orchestrator opus @medium, code workers Sonnet @medium, workers never inherit.'; valid "a Models line with a bullet"
reset; MODELS='Models: orchestrator opus @medium, code workers Sonnet @medium, workers never
        inherit.'; valid "never inherit wrapped over two lines"
reset; CONTEXT="$CONTEXT See <https://example.com/a-b>."; valid "a link between angle brackets"
reset; CONTEXT="$CONTEXT The callers handle both today."; valid "a vague verb outside ACCEPTANCE"

echo "== what makes a contract unusable is refused"
reset; CONTEXT=$(printf '%4001s' '' | tr ' ' a); invalid "over 4000 characters" "> 4000"
reset; write; sed '/^## SCOPE/,/^$/d' "$F" > "$F.x"; mv "$F.x" "$F"; refused "a missing section" "missing section SCOPE"
reset; TASKS='wrap the error'; ACC='1. Get returns ErrMissing
- [ ] one
- [ ] two'; invalid "checkboxes only under ACCEPTANCE" "task list"
reset; TASKS='- [ ] one change
- [ ] another change
- [x] a done one'; invalid "a task ticked [x]" "pre-ticked"
reset; TASKS='- [ ] one change
- [ ] another change
- [X] a done one'; invalid "a task ticked [X]" "pre-ticked"
reset; ACC='1. a
2. b
3. c'; VER="$VER
2. \`true\` exits 0"; invalid "three criteria, two verifiers" "3 criteria but VERIFY has 2"
# shellcheck disable=SC2016  # the backticks are the contract's
{ reset; ACC='1. a
2. b'; VER='1. `true` exits 0
5. `true` exits 0'; invalid "two lists numbered differently" "not numbered alike"; }
reset; VER='1. the tests pass'; invalid "a verifier with no command" "no runnable check"
reset; ACC='1. improve the errors'; invalid "a vague verb in ACCEPTANCE" "vague verb"
for w in 'Gérer les erreurs proprement' 'Les erreurs sont lisibles, si nécessaire' 'Optimiser le store' 'errors, logs, etc.'; do
    reset; ACC="1. $w"; invalid "vague in ACCEPTANCE: $w" "vague verb"
done
reset; cmd 'go test <name>'; invalid "a placeholder inside a command" "<name>"
reset; CONTEXT="$CONTEXT TODO say why."; invalid "TODO in prose" "TODO"
reset; CONTEXT="$CONTEXT And so on..."; invalid "an ellipsis in prose" "..."
reset; CONTEXT="$CONTEXT <One sentence. The end state, not
the activity.>"; invalid "a placeholder wrapped over two lines" "<One sentence. The end state, not the activity.>"
reset; TASKS='- [ ] <first change, stated as a change to a named thing>'; invalid "a placeholder with a comma" "<first change, stated"
reset; STOP='Met when the command is shown. Or stop after <N> turns.'; invalid "an unfilled limit" "<N>"
# shellcheck disable=SC2016
awk '/^```markdown$/ {f=1; next} /^```$/ {f=0} f' "$ROOT/plugins/kodflow-workflow/skills/challenge/prompt.md" \
    | sed -e 's/<CLAUDE_TOP_UNGATED>/opus/' -e 's/^\([12]\)\. `<command>` <expected result>/\1. `true` exits 0/' > "$F"
refused "the template with only its commands filled" "unresolved placeholder"
reset; MODELS='No network.'; invalid "no Models line" "Models:"
reset; STOP=''; invalid "an empty STOP" "STOP is empty"

echo "== the length is measured, or the contract is refused"
reset; CONTEXT=$(printf '%3000s' '' | sed 's/ /é/g'); valid "3000 accented characters, 6000 bytes"
# Bytes are written as octal escapes: the cases need no converter
# shellcheck disable=SC2059  # the argument is the escapes
bytes() { printf "$1"; }
reset; CONTEXT="$CONTEXT $(bytes '\303\251 \342\202\254 \360\237\230\200')"
valid "characters of two, three and four bytes"
reset; CONTEXT="$CONTEXT $(bytes '\302\200 \337\277 \340\240\200 \355\237\277 \356\200\200 \360\220\200\200 \364\217\277\277')"
valid "the first and last character of each range"
# 8400 bytes of four-byte characters ahead of the sections, moved one byte at a
# time: every cut of a character falls on 1024, 4096 and 8192
FILL=$(printf '%2100s' '' | sed "s/ /$(bytes '\360\237\230\200')/g")
for shift in '' a aa aaa; do
    reset; write
    { printf '%s%s\n' "$shift" "$FILL"; cat "$F"; } > "$F.x"; mv "$F.x" "$F"
    run; [ "$RC" -eq 0 ] && ok "characters across the read blocks, moved by ${#shift}" \
        || bad "characters across the read blocks, moved by ${#shift}" "$OUT"
done
reset; CONTEXT="$CONTEXT $(bytes 'caf\351 cr\350me')"; invalid "a Latin-1 file" "not UTF-8"
reset; write; bytes '\342\202' >> "$F"; refused "a file cut in the middle of a character" "not UTF-8"
for c in 'a lone continuation byte:\251' 'an overlong form of two bytes:\300\257' \
         'an overlong form of three bytes:\340\200\257' 'an overlong form of four bytes:\360\200\200\257' \
         'a surrogate:\355\240\200' 'past U+10FFFF:\364\220\200\200' 'a lead byte that does not exist:\365\200\200\200'; do
    reset; CONTEXT="$CONTEXT $(bytes "${c#*:}") end"; invalid "${c%%:*}" "not UTF-8"
done
mkdir "$T/bin"
for c in awk sed grep wc tr sort cat od; do ln -s "$(command -v "$c")" "$T/bin/$c"; done
B=$(command -v "$B"); FULL=$PATH; PATH=$T/bin
reset; valid "without python3, a correct contract"
reset; CONTEXT="$CONTEXT $(bytes 'caf\351')"; invalid "without iconv, a Latin-1 file" "not UTF-8"
reset; CONTEXT=$(printf '%5000s' '' | sed 's/ /a/g'); invalid "without python3, over 4000 characters" "> 4000"
PATH=$FULL

echo "== a limit of turns is asked for, not required"
reset; quiet "a limit in English" "no limit of turns"
reset; STOP='Atteint quand la commande est montrée. Ou arrêt après 20 tours.'; quiet "a limit in French" "no limit of turns"
reset; STOP='Met when the command is shown.'; note "no limit" "no limit of turns"

echo "== a verifier that may change state is noted, not refused"
for c in 'rm -rf build' 'make x && mv a b' 'true | sudo tee /etc/x' 'dd if=/dev/zero of=x' 'truncate -s 0 x' \
         'shred x' 'git push' 'git -C sub commit -m x' 'true; git reset --hard' 'git clean -fd' 'git checkout main' \
         'git restore x' 'gh pr merge 12' 'glab mr create' 'kubectl apply -f x' 'kubectl -n a delete pod x' \
         'terraform destroy' 'echo x > out' 'echo x >> out' 'CI=1 rm x' 'make x || rm x'; do
    reset; cmd "$c"; note "noted: $c" "may change state: $c"
done
for c in 'gh pr checks 12' 'make test 2>&1' 'make test >/dev/null 2>&1' '! git grep -n old -- src/' 'git diff --exit-code' \
         "git grep -n 'a -> b'" "awk '\$1 > 3' f" "jq -e '.n > 0' f" 'grep -c "rm x; rm y" f' 'npm run build' \
         'git log --oneline -1' 'kubectl get pods' 'terraform plan'; do
    reset; cmd "$c"; quiet "not noted: $c" "may change state"
done

echo "== usage"
"$B" "$V" >/dev/null 2>&1; [ $? -eq 2 ] && ok "no argument: 2" || bad "no argument" ""
"$B" "$V" "$T/absent" >/dev/null 2>&1; [ $? -eq 2 ] && ok "an absent file: 2" || bad "absent file" ""

echo; echo "$npass passed, $nfail failed"
[ "$nfail" -eq 0 ]
