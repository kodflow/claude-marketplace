#!/bin/bash
# run-tests.sh — kodflow-review's own suite. No claude CLI, no network: every
# input is synthetic, built in a tempdir. Runs under bash 3.2 and bash 5; CI's
# guard job finds it ("Plugins test themselves").
#
#   1. /improve's layout: the skill, its executable collector, and the rules it
#      points to instead of restating (single source).
#   2. collect.py on a fake config dir and a fake marketplace tree: every
#      attribution path, dedupe across sessions, the filters, malformed lines,
#      the ledger and its refusals.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
PLUG=$(cd "$HERE/.." && pwd)
SKILL=$PLUG/skills/improve
COLLECT=$SKILL/scripts/collect.py
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n       %s\n' "$1" "${2:-}"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$3] got [$2]"; fi; }
PY=python3
command -v python3.9 >/dev/null 2>&1 && PY=python3.9

echo "== /improve layout"
[ -f "$SKILL/SKILL.md" ] && ok "SKILL.md present" || bad "SKILL.md present"
[ -x "$COLLECT" ] && ok "collect.py executable" || bad "collect.py executable"
sed -n '2,/^---$/p' "$SKILL/SKILL.md" | grep -qx 'name: improve' && ok "name: improve" || bad "name: improve"
# Single source: the delivery and copy rules are pointed to, never restated.
grep -q 'Who delivers a change' "$SKILL/SKILL.md" && ok "points to « Who delivers a change »" || bad "points to « Who delivers a change »"
grep -q 'Plan review mode' "$SKILL/SKILL.md" && ok "points to « Plan review mode »" || bad "points to « Plan review mode »"
grep -q 'has `Edit` and `Write`' "$SKILL/SKILL.md" && bad "does not restate the delivery rule" || ok "does not restate the delivery rule"
grep -q 'AskUserQuestion' "$SKILL/SKILL.md" && ok "asks before opening" || bad "asks before opening"

echo "== collect.py"
CFG=$T/cfg; TREE=$T/tree; S=$CFG/kodflow/sessions
mkdir -p "$S/s1" "$S/s2" "$S/s3" "$TREE/plugins/kodflow-specialists/agents" \
         "$TREE/plugins/kodflow-workflow/skills/plan" "$TREE/plugins/kodflow-workflow/skills/fix" \
         "$TREE/plugins/kodflow-hooks/hooks"
: > "$TREE/plugins/kodflow-specialists/agents/developer-specialist-go.md"
: > "$TREE/plugins/kodflow-workflow/skills/plan/SKILL.md"
: > "$TREE/plugins/kodflow-workflow/skills/fix/SKILL.md"
now=$(date +%s); old=$((now - 40 * 86400))
GO="$CFG/plugins/cache/kodflow/kodflow-specialists/abc123/agents/developer-specialist-go.md"
rec() { # sid ts agent_type definition owner feedback
    printf '{"ts":%s,"sid":"%s","agent_type":"%s","agent_id":"a1","model":"claude-sonnet-5-5","effort":"high","source":"tool_result","definition":%s,"owner":"%s","feedback":"%s"}\n' \
        "$2" "$1" "$3" "$4" "$5" "$6"
}
{
    rec s1 "$now" kodflow-specialists:developer-specialist-go "\"$GO\"" kodflow "Scope omits git show."
    rec s1 "$now" kodflow-gamedev:rig-specialist-ik null local "The IK chain order is unstated."
    rec s1 "$now" general-purpose null local "kodflow-workflow:plan does not say where the plan goes."
    rec s1 "$now" general-purpose null local "The /fix skill should name the tracker."
    rec s1 "$now" general-purpose null local "The SubagentStart rules of kodflow-hooks repeat twice."
    rec s1 "$now" general-purpose null local "The brief named the wrong branch."
    rec s1 "$now" my-agent "\"$T/proj/.claude/agents/my-agent.md\"" local "My own agent lacks a tool."
    echo 'not json'
    echo '{"ts":1,"feedback":""}'
} > "$S/s1/agent-feedback.jsonl"
{
    rec s2 "$now" kodflow-specialists:developer-specialist-go "\"$GO\"" kodflow "scope omits  git show"
    rec s2 "$old" kodflow-specialists:developer-specialist-go "\"$GO\"" kodflow "An old need."
} > "$S/s2/agent-feedback.jsonl"

out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" 2>"$T/err")
check "exit 0" "$?" 0
check "malformed lines counted on stderr" "$(grep -c '2 malformed' "$T/err")" 1
q() { printf '%s\n' "$out" | $PY -c "import json,sys
rows=[json.loads(l) for l in sys.stdin if l.strip()]
$1"; }
check "cache definition -> agent file" \
    "$(q 'print([r["count"] for r in rows if r["target"]=="plugins/kodflow-specialists/agents/developer-specialist-go.md"][0])')" 3
check "exact duplicate merged across sessions" \
    "$(q 'r=[r for r in rows if r["target"].endswith("developer-specialist-go.md")][0]; print(r["sessions"], len(r["needs"]), r["needs"][0]["count"])')" "2 2 2"
check "namespaced type without definition -> agent file" \
    "$(q 'print(sum(r["target"]=="plugins/kodflow-gamedev/agents/rig-specialist-ik.md" and r["kind"]=="agent" for r in rows))')" 1
check "plugin:skill in the text -> skill" \
    "$(q 'print(sum(r["target"]=="plugins/kodflow-workflow/skills/plan/SKILL.md" and r["kind"]=="skill" for r in rows))')" 1
check "/skill in the text -> skill" \
    "$(q 'print(sum(r["target"]=="plugins/kodflow-workflow/skills/fix/SKILL.md" for r in rows))')" 1
check "kodflow-hooks in the text -> hook" \
    "$(q 'print(sum(r["target"]=="plugins/kodflow-hooks/" and r["kind"]=="hook" for r in rows))')" 1
check "nothing named -> brief" "$(q 'print([r["count"] for r in rows if r["kind"]=="brief"][0])')" 1
check "definition outside kodflow -> external" "$(q 'print(sum(r["kind"]=="external" for r in rows))')" 1
check "agents first, external last" "$(q 'print(rows[0]["kind"], rows[-1]["kind"])')" "agent external"

out=$($PY "$COLLECT" --config "$CFG" 2>/dev/null)
check "without --tree a built-in's feedback is brief" "$(q 'print([r["count"] for r in rows if r["kind"]=="brief"][0])')" 4

out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --session s2 2>/dev/null)
check "--session" "$(q 'print(len(rows), rows[0]["count"])')" "1 2"
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --since 7 --session s2 2>/dev/null)
check "--since" "$(q 'print(rows[0]["count"])')" 1
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --agent kodflow-gamedev:rig-specialist-ik 2>/dev/null)
check "--agent" "$(q 'print(len(rows))')" 1
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --target plugins/kodflow-workflow/ 2>/dev/null)
check "--target" "$(q 'print(len(rows))')" 2

L=$T/ledger/handled.tsv
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --session s2 --since 7 2>/dev/null)
key=$(q 'print(rows[0]["needs"][0]["key"])')
$PY "$COLLECT" --handled "$L" --mark "$key=delivered" && ok "--mark writes the ledger" || bad "--mark writes the ledger"
check "ledger line" "$(cut -f1,2 "$L")" "$key	delivered"
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --session s2 --handled "$L" 2>/dev/null)
check "a recorded need is not reported again" "$(q 'print(rows[0]["count"], rows[0]["needs"][0]["text"])')" "1 An old need."
$PY "$COLLECT" --handled "$L" --mark "$key=maybe" 2>/dev/null && bad "unknown verdict refused" || ok "unknown verdict refused"
$PY "$COLLECT" --handled "$L" --mark "zz=open" 2>/dev/null && bad "malformed key refused" || ok "malformed key refused"
$PY "$COLLECT" --mark "$key=open" 2>/dev/null && bad "--mark without --handled refused" || ok "--mark without --handled refused"
$PY "$COLLECT" --config "$CFG" --tree "$T/nowhere" >/dev/null 2>&1 && bad "a tree without plugins/ refused" || ok "a tree without plugins/ refused"
out=$($PY "$COLLECT" --config "$T/empty" 2>&1); rc=$?
check "no feedback: exit 0, no output" "$rc:$out" "0:"

echo "== review-verify-manifest doc-sync"
VERIFY=$PLUG/skills/_shared/scripts/review-verify-manifest.sh
DS=$T/ds; mkdir -p "$DS/det" "$DS/home"
# ds_repo NAME: a repo with a base commit holding src/a/x.go; prints nothing.
ds_repo() {
    rm -rf "${DS:?}/$1"; mkdir -p "$DS/$1/src/a"
    git -C "$DS/$1" init -q
    git -C "$DS/$1" config user.email t@t; git -C "$DS/$1" config user.name t
    git -C "$DS/$1" config commit.gpgsign false
    printf 'package a\n' > "$DS/$1/src/a/x.go"
    git -C "$DS/$1" add -A; git -C "$DS/$1" commit -q -m base
}
ds_commit() { git -C "$DS/$1" add -A; git -C "$DS/$1" commit -q -m change; }
# ds_run NAME MANIFEST_JSON [HEAD]: prints the doc-sync lines of the verifier.
ds_run() {
    printf '%s\n' "$2" > "$DS/$1.json"
    HOME="$DS/home" bash "$VERIFY" --repo "$DS/$1" --base "$(git -C "$DS/$1" rev-parse -q --verify HEAD~1 || git -C "$DS/$1" rev-parse HEAD)" \
        --head "${3:-HEAD}" --manifest "$DS/$1.json" --det "$DS/det" 2>&1 | grep -E '^ *\[(PASS|FAIL)\] doc-sync' | sed 's/^ *//'
}
NONE='{"doc_sync":{"claude_md":[]}}'

ds_repo r1; printf 'package a\n// c\n' > "$DS/r1/src/a/x.go"; ds_commit r1
check "no CLAUDE.md: not applicable" "$(ds_run r1 "$NONE")" "[PASS] doc-sync: not applicable, no CLAUDE.md on the touched paths"
GHOST="[FAIL] doc-sync: entry for a file that does not exist at the reviewed revision:"
check "no CLAUDE.md: an invented entry fails" \
    "$(ds_run r1 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"current","line":"I read it"}]}}')" "$GHOST"

ds_repo r2; printf 'rules\n' > "$DS/r2/CLAUDE.md"; git -C "$DS/r2" add -A; git -C "$DS/r2" commit -q -m claude
printf 'package a\n// c\n' > "$DS/r2/src/a/x.go"; ds_commit r2
check "parent CLAUDE.md only: missing entry fails" "$(ds_run r2 "$NONE" | head -1)" \
    "[FAIL] doc-sync: existing CLAUDE.md absent from doc_sync.claude_md[]:"
check "parent CLAUDE.md only: current with its line" \
    "$(ds_run r2 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"current","line":"rules"}]}}')" \
    "[PASS] doc-sync: all 1 existing CLAUDE.md on the touched paths accounted for"
check "current without its line fails" \
    "$(ds_run r2 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"current"}]}}' | head -1)" \
    "[FAIL] doc-sync: entry without its proof:"
check "current with a line absent from the file fails" \
    "$(ds_run r2 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"current","line":"invented"}]}}' | head -1)" \
    "[FAIL] doc-sync: entry without its proof:"
check "current with the line, spaces around" \
    "$(ds_run r2 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"current","line":"  rules "}]}}')" \
    "[PASS] doc-sync: all 1 existing CLAUDE.md on the touched paths accounted for"
check "needs-update with a finding" \
    "$(ds_run r2 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"needs-update","finding":"F-1"}]}}')" \
    "[PASS] doc-sync: all 1 existing CLAUDE.md on the touched paths accounted for"
check "created is no status" \
    "$(ds_run r2 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"created"}]}}' | head -1)" \
    "[FAIL] doc-sync: status not in {current,needs-update,updated}:"
check "updated but not in the diff fails" \
    "$(ds_run r2 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"updated"}]}}' | head -1)" \
    "[FAIL] doc-sync: marked updated but absent from the diff:"

printf 'more rules\n' >> "$DS/r2/CLAUDE.md"; printf 'package a\n// d\n' > "$DS/r2/src/a/x.go"; ds_commit r2
check "diff touches CLAUDE.md: updated accepted" \
    "$(ds_run r2 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"updated"}]}}')" \
    "[PASS] doc-sync: all 1 existing CLAUDE.md on the touched paths accounted for"

ds_repo r3; printf 'CLAUDE.md\n' > "$DS/r3/.gitignore"; printf 'x\n' > "$DS/r3/CLAUDE.md"
printf 'package a\n// c\n' > "$DS/r3/src/a/x.go"
check "ignored CLAUDE.md is not required (working tree)" "$(ds_run r3 "$NONE" WORKTREE)" \
    "[PASS] doc-sync: not applicable, no CLAUDE.md on the touched paths"
check "an entry for an ignored CLAUDE.md fails (working tree)" \
    "$(ds_run r3 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"current","line":"x"}]}}' WORKTREE)" "$GHOST"

ACC="existing CLAUDE.md on the touched paths accounted for"
NOPROOF="[FAIL] doc-sync: entry without its proof:"
ABSENT="[FAIL] doc-sync: existing CLAUDE.md absent from doc_sync.claude_md[]:"
# ds_cur PATH LINE [PATH LINE]: a manifest of `current` entries.
ds_cur() {
    python3 -c 'import json, sys
a = sys.argv[1:]
print(json.dumps({"doc_sync": {"claude_md": [{"path": p, "status": "current", "line": l} for p, l in zip(a[::2], a[1::2])]}}))' "$@"
}
# ds_block NAME [HEAD]: the listing of passes.md, run from another folder.
awk '/^# Touched directories \+ ALL/ { on = 1 } /^```/ { on = 0 } on' "$PLUG/skills/review/passes.md" > "$DS/block.sh"
ds_block() {
    (cd "$DS/home" && PROJECT_DIR="$DS/$1" HEAD="${2:-HEAD}" BASE="$(git -C "$DS/$1" rev-parse HEAD~1)" LC_ALL=C bash "$DS/block.sh" | tr '\n' '|')
}
check "an entry beside the real one, for no file, fails" \
    "$(ds_run r2 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"updated"},{"path":"nope/CLAUDE.md","status":"current","line":"rules"}]}}')" "$GHOST"

ds_repo r4; mkdir "$DS/r4/old"; printf -- '- Use make test.\n---\n' > "$DS/r4/AGENTS.md"; ln -s AGENTS.md "$DS/r4/CLAUDE.md"
printf 'old rule\n' > "$DS/r4/old/CLAUDE.md"; printf 'package old\n' > "$DS/r4/old/y.go"; ds_commit r4
printf 'package a\n// c\n' > "$DS/r4/src/a/x.go"; ds_commit r4
for h in HEAD WORKTREE; do
    check "linked CLAUDE.md: a real line passes ($h)" "$(ds_run r4 "$(ds_cur CLAUDE.md '- Use make test.')" $h)" "[PASS] doc-sync: all 1 $ACC"
    check "linked CLAUDE.md: the name of the target fails ($h)" "$(ds_run r4 "$(ds_cur CLAUDE.md AGENTS.md)" $h)" "$NOPROOF"
    check "a separator is no proof ($h)" "$(ds_run r4 "$(ds_cur CLAUDE.md ---)" $h)" "$NOPROOF"
done
git -C "$DS/r4" mv old/y.go src/a/y.go; ds_commit r4
check "a rename touches its source folder" "$(ds_run r4 "$(ds_cur CLAUDE.md '- Use make test.')")" "$ABSENT"
check "passes.md lists the source folder of a rename" "$(ds_block r4)" "CLAUDE.md|old/CLAUDE.md|"
git -C "$DS/r4" rm -q old/CLAUDE.md; ds_commit r4
check "a deleted CLAUDE.md may be reported" \
    "$(ds_run r4 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"needs-update","finding":"F-1"},{"path":"old/CLAUDE.md","status":"updated"}]}}')" \
    "[PASS] doc-sync: all 1 $ACC"

ds_repo r5; mkdir -p "$DS/r5/café"; printf 'root rule\n' > "$DS/r5/CLAUDE.md"; printf 'rule\n' > "$DS/r5/café/CLAUDE.md"; ds_commit r5
printf 'package c\n' > "$DS/r5/café/x.go"
for h in WORKTREE HEAD; do
    [ "$h" = WORKTREE ] || ds_commit r5
    check "accented folder: an omitted file fails ($h)" "$(ds_run r5 "$(ds_cur CLAUDE.md 'root rule')" $h)" "$ABSENT"
    check "accented folder: both given ($h)" "$(ds_run r5 "$(ds_cur CLAUDE.md 'root rule' café/CLAUDE.md rule)" $h)" "[PASS] doc-sync: all 2 $ACC"
    check "accented folder: passes.md lists both ($h)" "$(ds_block r5 $h)" "CLAUDE.md|café/CLAUDE.md|"
done
printf 'new rule\n' >> "$DS/r5/café/CLAUDE.md"; ds_commit r5
check "accented folder: updated accepted" \
    "$(ds_run r5 '{"doc_sync":{"claude_md":[{"path":"CLAUDE.md","status":"current","line":"root rule"},{"path":"café/CLAUDE.md","status":"updated"}]}}')" \
    "[PASS] doc-sync: all 2 $ACC"

ds_repo r6; mkdir "$DS/r6/a"; printf 'root rule\n' > "$DS/r6/CLAUDE.md"; printf 'a rule\n' > "$DS/r6/a/CLAUDE.md"; ds_commit r6
printf 'package a\n' > "$DS/r6/a/y.go"; ds_commit r6
check "a top folder named a: both given" "$(ds_run r6 "$(ds_cur CLAUDE.md 'root rule' a/CLAUDE.md 'a rule')")" "[PASS] doc-sync: all 2 $ACC"
check "a top folder named a: its file omitted fails" "$(ds_run r6 "$(ds_cur CLAUDE.md 'root rule')")" "$ABSENT"

ds_repo r7; printf '/pkg/CLAUDE.md\n' > "$DS/r7/.gitignore"; mkdir "$DS/r7/pkg" "$DS/r7/lib"; ds_commit r7
printf 'x\n' > "$DS/r7/pkg/CLAUDE.md"; printf 'package p\n' > "$DS/r7/pkg/z.go"; printf 'lib rule\n' > "$DS/r7/lib/CLAUDE.md"
check "passes.md: an ignored file is left out, an untracked one listed" "$(ds_block r7 WORKTREE)" "lib/CLAUDE.md|"
check "a new untracked CLAUDE.md is updated by the change" \
    "$(ds_run r7 '{"doc_sync":{"claude_md":[{"path":"lib/CLAUDE.md","status":"updated"}]}}' WORKTREE)" "[PASS] doc-sync: all 1 $ACC"

echo
echo "kodflow-review: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
