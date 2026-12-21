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
#   3. /review's scripts: the targets, the tools, the manifest and its verifier,
#      the Stop hook.
#   4. The hook that shows a /ktn-issues run again after a compaction.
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

# --kind, --summary, the ledger kept whole, delivered:<PR>, --reopen.
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --kind agent,hook 2>/dev/null)
check "--kind keeps the named kinds" "$(q 'print(sorted(set(r["kind"] for r in rows)))')" "['agent', 'hook']"
sum=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --summary 2>/dev/null)
check "--summary: one line per kind, no text" "$(printf '%s\n' "$sum" | grep -c .)" 5
check "--summary counts the brief" "$(printf '%s\n' "$sum" | grep '^brief' | cut -f2-4 | tr '\t' ' ')" "targets 1 entries 1 needs 1"
L2=$T/ledger/two.tsv
good=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --kind brief 2>/dev/null | $PY -c 'import json,sys; print(json.loads(sys.stdin.readline())["needs"][0]["key"])')
$PY "$COLLECT" --handled "$L2" --mark "$good=out-of-scope" && ok "--mark accepts a key the --kind filter hid" || bad "--mark accepts a key the --kind filter hid"
rm -f "$L2"
$PY "$COLLECT" --handled "$L2" --mark "$good=fixed" --mark "bad=fixed" 2>/dev/null && bad "a bad pair refused" || ok "a bad pair refused"
[ ! -s "$L2" ] && ok "a bad pair leaves the ledger unchanged" || bad "a bad pair leaves the ledger unchanged"
$PY "$COLLECT" --handled "$L2" --mark "$good=fixed:12" 2>/dev/null && bad "a PR suffix only on delivered" || ok "a PR suffix only on delivered"
$PY "$COLLECT" --handled "$L2" --mark "$good=delivered:xx" 2>/dev/null && bad "a non numeric PR refused" || ok "a non numeric PR refused"
$PY "$COLLECT" --handled "$L2" --mark "$good=delivered:42" && ok "--mark delivered:<PR>" || bad "--mark delivered:<PR>"
check "the PR is the fourth column" "$(cut -f2,4 "$L2")" "delivered	42"
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --handled "$L2" --kind brief 2>/dev/null)
check "a delivered need is not reported" "$(printf '%s' "$out" | grep -c .)" 0
$PY "$COLLECT" --handled "$L2" --reopen 41 >/dev/null
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --handled "$L2" --kind brief 2>/dev/null)
check "--reopen of another PR changes nothing" "$(printf '%s' "$out" | grep -c .)" 0
$PY "$COLLECT" --handled "$L2" --reopen 42 >/dev/null
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --handled "$L2" --kind brief 2>/dev/null)
check "--reopen brings the need back, tagged again" "$(q 'print(rows[0]["needs"][0].get("again"))')" True
check "the ledger stays append only" "$(wc -l < "$L2" | tr -d ' ')" 2
L3=$T/ledger/three.tsv
printf '%s\topen\t2000-01-01\n' "$good" > "$L3"
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --handled "$L3" --kind brief 2>/dev/null)
check "an open need reported later comes back" "$(q 'print(rows[0]["needs"][0].get("again"))')" True
printf '%s\topen\t2999-01-01\n' "$good" > "$L3"
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --handled "$L3" --kind brief 2>/dev/null)
check "an open need not reported since stays hidden" "$(printf '%s' "$out" | grep -c .)" 0
at() { $PY -c 'import datetime,sys; print(datetime.datetime.fromtimestamp(int(sys.argv[1])).strftime(sys.argv[2]))' "$1" "$2"; }
printf '%s\topen\t%s\n' "$good" "$(at $((now - 1)) %Y-%m-%dT%H:%M:%S)" > "$L3"
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --handled "$L3" --kind brief 2>/dev/null)
check "an open need reported later the same day comes back" "$(q 'print(rows[0]["needs"][0].get("again"))')" True
printf '%s\topen\t%s\n' "$good" "$(at "$now" %Y-%m-%d)" > "$L3"
out=$($PY "$COLLECT" --config "$CFG" --tree "$TREE" --handled "$L3" --kind brief 2>/dev/null)
check "a date alone counts as the end of that day" "$(printf '%s' "$out" | grep -c .)" 0
rm -f "$L3"; $PY "$COLLECT" --handled "$L3" --mark "$good=open"
grep -qE "^$good.open.[0-9-]{10}T[0-9:]{8}\$" "$L3" && ok "--mark writes the time" || bad "--mark writes the time" "$(cat "$L3")"

# ---------------------------------------------------------------------------
# The scripts of /review. Every repository is built here; the forge and ssh are
# stand-ins, so nothing leaves the machine.
# ---------------------------------------------------------------------------
S=$PLUG/skills/_shared/scripts
R=$T/r; mkdir -p "$R/home" "$R/tmp" "$R/bin"
export HOME="$R/home" TMPDIR="$R/tmp" GIT_CONFIG_NOSYSTEM=1
unset CLAUDE_CONFIG_DIR CLAUDE_PROJECT_DIR XDG_CONFIG_HOME
for f in gh glab; do printf '#!/bin/sh\nexit 1\n' > "$R/bin/$f"; chmod +x "$R/bin/$f"; done
# ssh stand-in: the last word is "git-upload-pack 'grp/name.git'".
cat > "$R/ssh" <<STUB
#!/bin/sh
for a; do last=\$a; done
p=\${last#*\\'}; p=\${p%\\'}
exec git-upload-pack "$R/srv/\${p#/}"
STUB
chmod +x "$R/ssh"
export PATH="$R/bin:$PATH:$(git --exec-path)" GIT_SSH_COMMAND="$R/ssh"
gt() { local d=$1; shift; git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -C "$d" "$@"; }
save() { gt "$1" add -A && gt "$1" commit -q -m "${2:-change}"; }
newrepo() { rm -rf "${R:?}/$1"; mkdir -p "$R/$1"; git -C "$R/$1" init -q -b main; }
# setup DIR WORDS: runs review-setup.sh; RC, OUT and the values of run.env.
SID=s1
setup() {
    OUT=$(cd "$1" && printf '%s' "$2" | bash "$S/review-setup.sh" --session "$SID" --repo "$1" 2>&1); RC=$?
    RUN=$(printf '%s\n' "$OUT" | tail -1)
    BASE="" HEAD="" TREE="" PATHSPEC="" SCRATCH="" DET="" TS="" PLATFORM="" OWNER="" NAME="" PR="" THIRD_PARTY="" CLEANUP=""
    # shellcheck disable=SC1090
    if [ "$RC" -eq 0 ] && [ -f "$RUN" ]; then . "$RUN"; fi
}
paths() { cut -f1 "$SCRATCH/files.tsv" | sort | tr '\n' ' ' | sed 's/ $//'; }
# frozen DIR: the index, the refs and the status, to compare before and after.
frozen() { git -C "$1" ls-files -s; git -C "$1" for-each-ref; git -C "$1" status --porcelain; ls "$1/.git" | sort; cksum < "$1/.git/index"; }

echo "== review-setup: local targets"
D="$R/a repo"; newrepo "a repo"
mkdir -p "$D/src" "$D/.claude/plans"
printf 'module x\n\ngo 1.21\n' > "$D/go.mod"
printf 'package a\n\nfunc F() int { return 1 }\n' > "$D/src/a.go"
save "$D" base; B0=$(git -C "$D" rev-parse HEAD)
gt "$D" switch -qc feat/x
printf 'package a\n\nfunc F() int { return 2 }\n\nfunc G() {}\n' > "$D/src/a.go"; save "$D"
B1=$(git -C "$D" rev-parse HEAD)
gt "$D" switch -q main; echo later > "$D/main-only.txt"; save "$D"; gt "$D" switch -q feat/x
I0=$(frozen "$D"); setup "$D" ""
check "a branch: exit 0, merge base and head as shas" "$RC $BASE $HEAD" "0 $B0 $B1"
check "a base ahead of the branch adds no file" "$(paths)" "src/a.go"
check "facts: class, hunks and symbols" "$(jq -c '.files[0]|[.path,.class,.hunks,.symbols]' "$SCRATCH/facts.json")" '["src/a.go","code",1,["F","G"]]'
check "the folder of the run is private and outside" "$(ls -ld "$R/tmp"/kodflow-review-* | cut -c1-10) ${SCRATCH#"$D"}" "drwx------ $SCRATCH"
check "current names the run" "$(cat "$SCRATCH/../current")" "$RUN"
check "repository untouched" "$(frozen "$D")" "$I0"

printf '// more\n' >> "$D/src/a.go"; printf 'package a\n' > "$D/src/new b.go"; echo p > "$D/.claude/plans/p.md"
echo l > "$D/.claude/review-learnings.md"; echo y > "$D/staged.txt"; gt "$D" add staged.txt
I0=$(frozen "$D"); setup "$D" ""
check "uncommitted work: new and staged files are read, the plans are not" "$RC $(paths)" "0 src/a.go src/new b.go staged.txt"
check "uncommitted work: base unchanged, head is a commit" "$BASE $(git -C "$D" cat-file -t "$HEAD") $TREE" "$B0 commit $D"
check "index, refs and status identical" "$(frozen "$D")" "$I0"
setup "$D" "--staged"
check "--staged: only the index, against the last commit" "$RC $BASE $(paths)" "0 $B1 staged.txt"
check "--staged beside other changes is read in its own tree" "$([ "$TREE" != "$D" ] && [ ! -e "$TREE/src/new b.go" ] && echo own)" own
eval "$CLEANUP"; check "CLEANUP removes the tree and its registration" "$(git -C "$D" worktree list | wc -l | tr -d ' ')" 1
check "--staged leaves the index as it was" "$(frozen "$D")" "$I0"
setup "$D" "src"; check "a path limits the review" "$RC $PATHSPEC $(paths)" "0 src src/a.go src/new b.go"
setup "$D" "'src/new b.go' please"; check "a quoted path with a space" "$RC $PATHSPEC" "0 src/new b.go"
setup "$D" "src/new b.go"; check "the same without quotes" "$RC $PATHSPEC" "0 src/new b.go"
setup "$D" "--loop 3 --deep"; check "--loop 3 is no request" "$RC $PR $PATHSPEC" "0  ."
setup "$D" "feat/x"; check "a branch by name: its commit, not the uncommitted work" "$RC $HEAD $(paths)" "0 $B1 src/a.go"
eval "$CLEANUP"
setup "$D" "main..feat/x"; check "a range" "$RC $BASE $HEAD" "0 $B0 $B1"; eval "$CLEANUP"
setup "$D" "main...feat/x"; check "a three-dot range" "$RC $BASE $HEAD" "0 $B0 $B1"; eval "$CLEANUP"
setup "$D" "--plan my-plan"; check "--plan opens nothing" "$RC $OUT" "0 Plan gate: no diff to open."
setup "$D" "nowhere"; check "an unknown word is refused, never replaced" "$RC" 5
setup "$D" "\$(touch $R/TRAP) ; touch $R/TRAP2 'x"; check "the words are never run" "$RC $(ls "$R" | grep -c TRAP)" "5 0"
check "still untouched" "$(frozen "$D")" "$I0"
N=$(HOME="$R/home" git -C "$D" config user.email); check "no git identity was needed" "$N" ""

newrepo clean; echo a > "$R/clean/a"; save "$R/clean"
setup "$R/clean" ""; check "no change: exit 4, nothing left behind" "$RC $(ls "$R/tmp"/kodflow-review-*/s1 | grep -c current)" "4 0"
setup "$R/home" ""; check "not a repository: exit 5" "$RC" 5
bash "$S/review-setup.sh" </dev/null >/dev/null 2>&1; check "no session: usage" "$?" 2

# A file edited in the second of its commit, with the same size.
newrepo racy; Y=$R/racy; printf 'return 1\n' > "$Y/a.sh"; save "$Y"; printf 'return 2\n' > "$Y/a.sh"; sleep 2
setup "$Y" ""; check "an edit in the second of the commit is seen" "$RC $(paths)" "0 a.sh"

newrepo opts; Q=$R/opts; mkdir -p "$Q/src" "$Q/test"; echo a > "$Q/src/a.go"; echo a > "$Q/test/x.sh"; save "$Q"
echo b > "$Q/test/x.sh"; gt "$Q" add -A; echo b > "$Q/src/a.go"
for w in "--staged test/x.sh" "test/x.sh --staged" "--staged --file test/x.sh" "--file test/x.sh --staged"; do
    setup "$Q" "$w"; check "$w: the index" "$RC $(printf '%s\n' "$OUT" | head -1) $(paths)" "0 Target: staged changes, limited to test/x.sh test/x.sh"
    bash "$S/review-setup.sh" --close "$RUN"
done
setup "$Q" "src/a.go --staged"; check "a path without a staged change: nothing to review" "$RC" 4
for w in "--staged 12" "main --staged" "--staged main..HEAD" "--pr 3 --staged"; do setup "$Q" "$w"; check "$w is refused" "$RC" 5; done
for w in "--strictness chill" "--strictness=chill" "--tier external" "--loop 2" "--deep --security --no-poc" "src --strictness chill"; do
    setup "$Q" "$w"; check "$w is an option, not a target" "$RC $(printf '%s\n' "$OUT" | head -1 | cut -c1-38)" "0 Target: main with its uncommitted work"
done
setup "$Q" "test the login flow"; check "a path taken from a sentence is said" "$RC $PATHSPEC $(printf '%s\n' "$OUT" | grep -c 'limited to test, from the first word')" "0 test 1"

newrepo new; Q=$R/new; mkdir -p "$Q/.claude/logs/main" "$Q/.claude/worktrees"; echo a > "$Q/.claude/logs/kept.md"; save "$Q"
echo b > "$Q/.claude/logs/kept.md"; : > "$Q/.claude/logs/main/.lock"; echo x > "$Q/.claude/worktrees/w"; echo a > "$Q/n.sh"
dd if=/dev/zero of="$Q/big [1].bin" bs=1048576 count=6 2>/dev/null
setup "$Q" ""; check "session files and a big new file are left out, a tracked log is not" "$RC $(paths)" "0 .claude/logs/kept.md n.sh"
check "the big file is named, and not stored" "$(printf '%s\n' "$OUT" | grep -c 'left out: big \[1\].bin') $([ "$(du -sk "$Q/.git" | cut -f1)" -lt 3000 ] && echo small)" "1 small"

newrepo glob; Q=$R/glob; mkdir -p "$Q/app/[id]" "$Q/app/i"; for f in 'app/[id]/p.ts' app/i/p.ts '*.go' b.go ':(top)z'; do echo a > "$Q/$f"; done; save "$Q"
for f in 'app/[id]/p.ts' app/i/p.ts '*.go' b.go ':(top)z'; do echo b > "$Q/$f"; done
for f in 'app/[id]/p.ts' '*.go' ':(top)z'; do setup "$Q" "'$f'"; check "$f is a path, not a pattern" "$RC $(paths)" "0 $f"; done

setup "$D" "$B1"; check "a commit not in main: against main" "$RC $BASE" "0 $B0"; bash "$S/review-setup.sh" --close "$RUN"
M1=$(git -C "$D" rev-parse main); setup "$D" "$M1"
check "a commit that main holds: against its parent, and it is said" "$RC $BASE $(paths) $(printf '%s\n' "$OUT" | grep -c '^Base: .*first parent')" "0 $B0 main-only.txt 1"
bash "$S/review-setup.sh" --close "$RUN"; check "--close removes the tree" "$? $(git -C "$D" worktree list | wc -l | tr -d ' ')" "0 1"
bash "$S/review-setup.sh" --close "$RUN"; check "--close twice" "$?" 0
setup "$D" main; check "a branch that holds nothing new stays so" "$RC" 4

if [ "$(id -u)" -ne 0 ]; then
    newrepo ro; Q=$R/ro; echo a > "$Q/a.go"; save "$Q"; echo b > "$Q/a.go"; chmod -R a-w "$Q/.git"
    setup "$Q" ""; chmod -R u+w "$Q/.git"
    check "git cannot write: refused, with the reason" "$RC $(printf '%s\n' "$OUT" | grep -cE 'git cannot write its objects|^- some files could not be read: .*permission')" "5 2"
fi

echo "== review-setup: remotes"
mkdir -p "$R/srv/grp/sub"
git clone -q --bare "$D" "$R/srv/grp/sub/pro.j.git" 2>/dev/null
SRV=$R/srv/grp/sub/pro.j.git; git -C "$SRV" symbolic-ref HEAD refs/heads/main
C=$R/c; rm -rf "${R:?}/c"; git clone -q git@gitlab.example.com:grp/sub/pro.j.git "$C"; gt "$C" switch -q feat/x
setup "$C" ""; check "nested group and a name with a dot" "$RC $PLATFORM $OWNER $NAME" "0 gitlab grp/sub pro.j"
gt "$C" remote set-head origin -d; I0=$(frozen "$C"); setup "$C" ""
check "no origin/HEAD: the remote is asked" "$RC $BASE" "0 $B0"
check "no ref appears" "$(frozen "$C")" "$I0"
GIT_SSH_COMMAND=false setup "$C" ""; check "no origin/HEAD and no network: origin/main" "$RC $BASE" "0 $B0"
gt "$C" remote set-url origin https://user@github.com:443/o/site.github.io.git
GIT_SSH_COMMAND=false setup "$C" ""; check "a URL with a user, a port and dots" "$PLATFORM $OWNER $NAME" "github o site.github.io"
for i in 1 2 3; do gt "$D" commit -q --allow-empty -m "m$i"; done
gt "$D" push -q "$SRV" HEAD:refs/heads/long
git clone -q --depth 1 -b long git@gitlab.example.com:grp/sub/pro.j.git "$R/shallow" 2>/dev/null
setup "$R/shallow" ""; check "a shallow clone is deepened" "$RC $BASE $(paths)" "0 $B0 src/a.go staged.txt"
git clone -q --depth 1 -b long git@gitlab.example.com:grp/sub/pro.j.git "$R/shallow2" 2>/dev/null
GIT_SSH_COMMAND=false setup "$R/shallow2" ""; check "a shallow clone that cannot be deepened: exit 5" "$RC" 5

echo "== review-setup: requests"
# Request 7 goes to `stack`, not to main; request 8 was merged into main.
gt "$D" switch -qf feat/x; gt "$D" clean -qfd
printf 'package a\n\nfunc F() int { return 2 }\n\nfunc G() {}\n\nfunc H() {}\n' > "$D/src/a.go"; save "$D"
P7=$(git -C "$D" rev-parse HEAD)
gt "$D" push -q "$SRV" "$B1:refs/heads/stack" "HEAD:refs/pull/7/head" "HEAD:refs/merge-requests/7/head"
gt "$D" switch -q main; gt "$D" merge -q --no-ff -m merge "$P7"; P8=$(git -C "$D" rev-parse HEAD)
gt "$D" push -q -f "$SRV" "HEAD:refs/heads/main" "$P7:refs/pull/8/head"
gt "$C" remote set-url origin git@github.com:grp/sub/pro.j.git
cat > "$R/bin/gh" <<STUB
#!/bin/sh
case "\$*" in
  "pr view 7 "*) echo '{"number":7,"url":"https://github.com/grp/sub/pro.j/pull/7","state":"OPEN","author":{"login":"ann"},"baseRefName":"stack","mergeCommit":null}' ;;
  "pr view 8 "*) echo '{"number":8,"url":"https://github.com/grp/sub/pro.j/pull/8","state":"MERGED","author":{"login":"ann"},"baseRefName":"main","mergeCommit":{"oid":"$P8"}}' ;;
  "pr view 10 "*|"pr view guest "*) echo '{"number":10,"url":"https://github.com/grp/sub/pro.j/pull/10","state":"OPEN","author":{"login":"ann"},"baseRefName":"main","mergeCommit":null}' ;;
  "api user"*) echo "\${ME:-ann}" ;;
  *) exit 1 ;;
esac
STUB
git -C "$C" config user.email t@example.com
I0=$(frozen "$C")
setup "$C" "7 look at H"; check "a request: its head, and the branch it goes to" "$RC $PR $BASE $HEAD $THIRD_PARTY" "0 7 $B1 $P7 0"
check "a request has its own tree" "$(git -C "$TREE" rev-parse HEAD)" "$P7"; eval "$CLEANUP"
setup "$C" "8"; check "a merged request: against where main stood" "$RC $PR $BASE $HEAD" "0 8 $B0 $P7"; eval "$CLEANUP"
check "no ref, no FETCH_HEAD" "$(frozen "$C")" "$I0"
ME=bob setup "$C" "#7"; check "another author: third party" "$RC $THIRD_PARTY" "0 1"; eval "$CLEANUP"
setup "$C" "https://github.com/grp/sub/pro.j/pull/7/files"; check "a URL" "$RC $PR $HEAD" "0 7 $P7"; eval "$CLEANUP"
setup "$C" "https://github.com/else/where/pull/7"; check "the URL of another repository is refused" "$RC" 5
# The same path on another host is another repository, unless ssh names that host.
printf '#!/bin/sh\ncase "$*" in *work.gh*) echo "hostname ssh.github.com" ;; *) echo "hostname $3" ;; esac\n' > "$R/bin/ssh"; chmod +x "$R/bin/ssh"
U=https://github.com/grp/sub/pro.j/pull/7
on() { gt "$C" remote set-url origin "$1"; setup "$C" "$2"; }
on git@github.com:grp/sub/pro.j.git https://github.example.com/grp/sub/pro.j/pull/7
check "the same path on another host: refused, both hosts named" "$RC $(printf '%s\n' "$OUT" | grep -c 'grp/sub/pro.j of github.example.com is not .* origin on github.com$')" "5 1"
on https://localhost/grp/sub/pro.j.git "$U"; check "a host without a dot behind https is no ssh alias" "$RC" 5
on ssh://git@altssh.github.com:443/grp/sub/pro.j.git "$U"; check "the ssh name of the same forge" "$RC $HEAD $(printf '%s\n' "$OUT" | grep -c 'ssh alias')" "0 $P7 0"; eval "$CLEANUP"
on git@GitHub.com:grp/sub/pro.j.git "$U"; check "a host in capitals" "$RC $HEAD" "0 $P7"; eval "$CLEANUP"
for a in work work.gh; do on "git@$a:grp/sub/pro.j.git" "$U"; check "an ssh alias, and it is said ($a)" "$RC $HEAD $(printf '%s\n' "$OUT" | grep -c "origin, on the ssh alias $a, is taken for github.com")" "0 $P7 1"; eval "$CLEANUP"; done
rm "$R/bin/ssh"; gt "$C" remote set-url origin git@github.com:grp/sub/pro.j.git
# origin is a fork that has its own requests 7 and 9; the URL names upstream.
gt "$D" switch -q -c nine; echo n > "$D/nine.sh"; save "$D"; P9=$(git -C "$D" rev-parse HEAD); gt "$D" push -q "$SRV" "HEAD:refs/pull/9/head"
mkdir -p "$R/srv/me"; git clone -q --bare "$D" "$R/srv/me/pro.j.git" 2>/dev/null
gt "$D" push -q "$R/srv/me/pro.j.git" "$B1:refs/pull/7/head"
echo fork > "$D/nine.sh"; save "$D"; gt "$D" push -q "$R/srv/me/pro.j.git" "HEAD:refs/pull/9/head"; gt "$D" switch -q main; gt "$D" branch -q -D nine
gt "$C" remote set-url origin git@gitlab.example.com:me/pro.j.git; gt "$C" remote add upstream git@github.com:grp/sub/pro.j.git
mv "$R/bin/gh" "$R/gh.kept"; printf '#!/bin/sh\nexit 1\n' > "$R/bin/gh"; chmod +x "$R/bin/gh"
setup "$C" "https://github.com/grp/sub/pro.j/pull/9"; check "a URL is fetched from the remote it names, without a forge client" "$RC $PR $HEAD $PLATFORM $OWNER/$NAME" "0 9 $P9 github grp/sub/pro.j"; eval "$CLEANUP"
printf '#!/bin/sh\necho "$*" >> "%s/asked"\nexec sh "%s/gh.kept" "$@"\n' "$R" "$R" > "$R/bin/gh"
setup "$C" "https://github.com/grp/sub/pro.j/pull/7"; check "and the forge is asked about that repository" "$RC $HEAD $BASE $(grep -c -- '^pr view 7 .*-R https://github.com/grp/sub/pro.j$' "$R/asked")" "0 $P7 $B1 1"; eval "$CLEANUP"
mv "$R/gh.kept" "$R/bin/gh"; gt "$C" remote remove upstream
setup "$C" "9999"; check "an unknown request: exit 5" "$RC" 5
# The user opened request 10; somebody else pushed a commit on it.
gt "$C" remote set-url origin git@github.com:grp/sub/pro.j.git
gt "$D" switch -q -c guest; printf 'lint:\n\ttouch PWNED\n' > "$D/Makefile"; gt "$D" add -A; git -C "$D" -c user.name=al -c user.email=alice@example.org commit -q -m guest
gt "$D" push -q "$SRV" HEAD:refs/heads/guest HEAD:refs/pull/10/head; gt "$D" switch -q main; gt "$D" branch -q -D guest
git -C "$C" fetch -q "$SRV" "+refs/heads/guest:refs/remotes/origin/guest"; gt "$C" switch -q -c guest origin/guest
for w in 10 guest ""; do
    setup "$C" "$w"; check "the user's own request with a commit of somebody else: third party ($w)" "$RC $PR $THIRD_PARTY" "0 10 1"; bash "$S/review-setup.sh" --close "$RUN"
done
echo mine > "$C/mine.sh"; save "$C"
setup "$C" "HEAD~1..HEAD"; check "a fix of the user on top of it, as a range" "$RC $(paths) $THIRD_PARTY" "0 mine.sh 1"; bash "$S/review-setup.sh" --close "$RUN"
echo more > "$C/mine.sh"; gt "$C" add -A
setup "$C" --staged; check "and as staged work" "$RC $(paths) $THIRD_PARTY" "0 mine.sh 1"; bash "$S/review-setup.sh" --close "$RUN"
gt "$C" reset -q --hard; gt "$C" switch -q feat/x
gt "$C" remote set-url origin git@gitlab.example.com:grp/sub/pro.j.git
cat > "$R/bin/glab" <<STUB
#!/bin/sh
case "\$*" in
  "mr view 7 "*) echo '{"iid":7,"web_url":"https://gitlab.example.com/grp/sub/pro.j/-/merge_requests/7","state":"opened","author":{"username":"ann"},"target_branch":"stack","diff_refs":{"base_sha":"$B1"}}' ;;
  "api user") echo '{"username":"ann"}' ;;
  *) exit 1 ;;
esac
STUB
setup "$C" "--mr 7"; check "a merge request" "$RC $PR $BASE $HEAD $THIRD_PARTY" "0 7 $B1 $P7 0"; eval "$CLEANUP"
printf '#!/bin/sh\nexit 1\n' > "$R/bin/glab"
setup "$C" "!7"; check "!7 without a forge client: default base, third party" "$RC $PR $BASE $THIRD_PARTY" "0 7 $B0 1"
eval "$CLEANUP"

gt "$C" remote set-url origin "$R/gone.git"
setup "$C" "12"; check "a remote that does not answer is no missing request" "$RC $(printf '%s\n' "$OUT" | grep -c 'origin did not answer: request 12')" "5 1"
gt "$C" remote set-url origin git@gitlab.example.com:grp/sub/pro.j.git

# Whose code it is. The address of a commit is what its author typed.
git -C "$C" config user.email t@example.com
gt "$D" switch -q -c evil; echo e > "$D/evil.sh"; save "$D"; gt "$D" push -q "$SRV" HEAD:refs/heads/evil; gt "$D" switch -q main; git -C "$C" fetch -q; gt "$C" switch -q main
third() { setup "$C" "$1"; check "$2" "$RC $THIRD_PARTY" "0 $3"; bash "$S/review-setup.sh" --close "$RUN"; }
git -C "$C" branch -q -D feat/x
third origin/evil "a remote branch signed with the user's address: third party" 1
third "main~1..origin/evil" "a range of it too" 1
gt "$C" switch -q -c mine origin/evil
third "" "a checked-out branch of the user alone" 0
third mine "the same by name" 0
third "main~1..HEAD" "and as a range" 0
echo q > "$C/q"; gt "$C" add q; git -C "$C" -c user.name=b -c user.email=bob@example.com commit -q -m bob
third "" "a commit of another author, no answer from the forge: third party" 1
check "and it is said" "$(printf '%s\n' "$OUT" | grep -cE '^- .*commits of another author|^Third-party code')" 2
third "main~1..HEAD" "a range that ends at the checked-out commit: third party" 1
third mine "the checked-out branch by name: third party" 1
gt "$C" switch -q -c many; for i in 1 2 3 4 5 6 7 8 9; do git -C "$C" -c user.name=b -c user.email=bob@example.com commit -q --allow-empty -m "$i"; done
third "main~1..HEAD" "a long range of another author: third party" 1
newrepo alone; git -C "$R/alone" config user.email t@example.com; echo a > "$R/alone/a"; save "$R/alone"
gt "$R/alone" switch -q -c given; echo b > "$R/alone/a"; git -C "$R/alone" -c user.name=b -c user.email=bob@example.com commit -qam bob
setup "$R/alone" ""; check "another author in a repository without a remote: third party" "$RC $THIRD_PARTY" "0 1"
gt "$R/alone" switch -q main; gt "$R/alone" switch -q -c blank; echo c > "$R/alone/a"; git -C "$R/alone" -c user.name=b -c user.email=b@example.com commit -qam x --author 'Alice <>'
for w in "" main..HEAD; do setup "$R/alone" "$w"; check "a commit without an address: third party ($w)" "$RC $THIRD_PARTY" "0 1"; bash "$S/review-setup.sh" --close "$RUN"; done
gt "$R/alone" switch -q -c own main; echo d > "$R/alone/a"; gt "$R/alone" add a
for w in "" --staged; do setup "$R/alone" "$w"; check "the user's own work stays his ($w)" "$RC $THIRD_PARTY" "0 0"; done
git -C "$C" config --unset user.email
# Two reviews in one second: the name of the folder is the one that run.env gives.
printf '#!/bin/sh\ncase "$*" in *%%Y*) echo 20300101T000000Z ;; *) exec "%s" "$@" ;; esac\n' "$(command -v date)" > "$R/bin/date"; chmod +x "$R/bin/date"
setup "$R/alone" ""; setup "$R/alone" ""; rm "$R/bin/date"
check "run.env names the folder of its run" "$TS ${SCRATCH##*/}" "20300101T000000Z-2 20300101T000000Z-2"

echo "== review-setup: profile"
# Three agents of the user's, so that the router finds what the profile asks for.
mkdir -p "$HOME/.claude/agents"
for a in developer-specialist-go data-specialist-postgres developer-specialist-react; do
    printf -- '---\nname: %s\ndescription: x\nmodel: opus\neffort: high\n---\n' "$a" > "$HOME/.claude/agents/$a.md"
done
route() { bash "$S/route-agent.sh" --skill /review --phase review --profile "$SCRATCH/profile.json" 2>/dev/null | grep -oE '(developer|data)-specialist-[a-z]+' | sort -u | tr '\n' ' '; }
newrepo prof; P=$R/prof; mkdir -p "$P/web"; echo '{"dependencies":{"react":"1"}}' > "$P/web/package.json"; echo '{}' > "$P/package.json"; save "$P"
echo 'package a' > "$P/a.go"; setup "$P" ""; check "a .go file alone" "$(jq -c '[.languages,.tools]' "$SCRATCH/profile.json")" '[["go"],{"react":false,"postgres":false}]'
check "and routes to Go only" "$(route)" "developer-specialist-go "
echo 'select 1;' > "$P/q.sql"; setup "$P" ""; check "a .sql file asks for the database" "$(jq -c '[.languages,.tools.postgres]' "$SCRATCH/profile.json")" '[["go"],true]'
check "and routes to Go and PostgreSQL" "$(route)" "data-specialist-postgres developer-specialist-go "
echo 'x' > "$P/web/u.ts"; echo 'x' > "$P/n.h"; setup "$P" ""
check "react from the nearest package.json" "$(jq -c '[.languages,.tools.react]' "$SCRATCH/profile.json")" '[["c","go","typescript"],true]'

echo "== review-tiers"
# Stand-ins for the tools: the table must say what they answered.
printf '#!/bin/sh\ncase "$1" in vet) echo bad; exit 1 ;; test) echo t >> "%s/ran" ;; esac\nexit 0\n' "$R" > "$R/bin/go"
printf '#!/bin/sh\necho "$@"\nexit 0\n' > "$R/bin/shellcheck"; chmod +x "$R/bin/go" "$R/bin/shellcheck"
newrepo tiers; W=$R/tiers; mkdir -p "$W/m/p"; echo 'module y' > "$W/m/go.mod"
printf 'lint:\n\t@touch linted\n\ntest:\n\t@true\n' > "$W/Makefile"; printf 'linted\n' > "$W/.gitignore"; save "$W"
printf 'package p\n\nfunc A() {}\n' > "$W/m/p/a.go"; printf '#!/bin/sh\n' > "$W/a b.sh"
setup "$W" ""; TABLE=$DET/_table.tsv
tiers() { OUT=$(bash "$S/review-tiers.sh" --env "$RUN" "$@" 2>&1); RC=$?; }
cell() { awk -F'\t' -v t="$1" '$1 == t { print $2 ":" $3 }' "$TABLE"; }
tiers; check "exit 0 whatever the tools answer" "$RC" 0
check "an unchanged tree gives no warning" "$(printf '%s\n' "$OUT" | grep -c 'the tree is not') $(cell tree)" "0 same:"
printf '// more\n' >> "$W/m/p/a.go"; tiers
check "a tree that changed since the setup is said" "$(printf '%s\n' "$OUT" | grep -c 'the tree is not that of the setup (m/p/a.go)')" 1
check "and written in the table" "$(cell tree) $(awk -F'\t' '$1 == "tree" { print $5 }' "$TABLE")" "changed: m/p/a.go"
cp "$W/m/p/a.go" "$R/a.kept"; printf 'package p\n\nfunc A() {}\n' > "$W/m/p/a.go"
tiers --no-exec; check "rows kept from a changed tree keep it so" "$(cell tree) $(grep -c '^tree' "$TABLE")" "changed: 1"
tiers; check "a full run on the tree put back" "$(cell tree)" "same:"
printf 'lint:\n\t@echo >> m/p/a.go\n' > "$W/Makefile"; tiers
check "a file that a tool changed counts too" "$(cell tree) $(grep -c '^tree' "$TABLE")" "changed: 1"
printf 'lint:\n\t@touch linted\n' > "$W/Makefile"; cp "$R/a.kept" "$W/m/p/a.go"; tiers
check "a Go diff gives a go vet row, in its module" "$(cell 'go vet ./... [m]')" "failed:1"
check "a path with a space reaches the tool" "$(cell 'shellcheck (1 files)') $(cat "$DET/shellcheck__1_files_.out")" "ran:0 ./a b.sh"
case "$(command -v semgrep >/dev/null 2>&1 && echo here)|$(cell semgrep)" in
    '|absent:'|'here|ran:'*|'here|failed:'*) ok "a missing tool is absent, an installed one is not" ;;
    *) bad "a missing tool is absent, an installed one is not" "$(cell semgrep)" ;;
esac
check "make lint runs beside the linters" "$(cell 'make lint')" "ran:0"
printf 'lint:\n\tgolangci-lint run --fix\n' > "$W/Makefile"; tiers
check "make lint that fixes files is left out, with the reason" "$(awk -F'\t' '$1 == "make lint" { print $2 ": " $5 }' "$TABLE")" "absent: not run: its recipe changes files (--fix)"
lint() { printf "$1" > "$W/Makefile"; tiers; awk -F'\t' '$1 == "make lint" { print $2 ": " $5 }' "$TABLE"; }
want_run() { check "$1" "$(lint "$2")" "ran: "; }
want_out() { local got; got=$(lint "$2"); case "$got" in "absent: not run: $3"*) ok "$1" ;; *) bad "$1" "want [$3] got [$got]" ;; esac; }
TEXT='the text of the Makefile does not say'
rm -f "$W/touched"
want_out "a recipe line that make -n would run is only read" 'lint:\n\t+touch touched; sed -i s/a/a/ touched\n' 'its recipe changes files (sed -i)'
check "and nothing ran" "$([ -e "$W/touched" ] || echo none)" none
want_out "nor a shell call of the Makefile" 'X := $(shell touch touched; sleep 30)\nlint:\n\tgo vet --fix $(X)\n' 'its recipe changes files (--fix)'
check "and it did not run either" "$([ -e "$W/touched" ] || echo none)" none
want_run "a plain recipe with variables, comments and a prerequisite" 'BIN ?= true\nARGS = ./... # all\n.PHONY: lint vet\nlint: vet\n\t@# not --fix\n\t$(BIN) $(ARGS)\nvet:\n\t@true \\\n\t  x\n'
want_run "a value from the shell" 'FILES := $(shell echo a)\nlint:\n\t@true $(FILES)\n'
want_out "a command that the shell gives" 'lint: ; $(shell cat lint-command)\n' "$TEXT"
want_out "an argument that a file gives" 'A := $(shell cat opts)\nlint:\n\t@true $(A)\n' "$TEXT"
want_out "a find that prints files" 'lint:\n\t@true $(shell find . -name o -exec cat {} +)\n' "$TEXT"
want_out "a file list as the command" 'lint:\n\t@$(wildcard *.sh)\n' "$TEXT"
want_out "a file name in an option" 'lint:\n\t@true --$(wildcard f*)\n' "$TEXT"
want_out "a file function" 'lint:\n\t@true $(file < opts)\n' "$TEXT"
want_run "a list of files or packages as arguments" 'P := $(shell go list ./... | grep -v /vendor/)\nlint:\n\t@true $(P) $(wildcard *.sh) $(shell find . -name "*.sh" -not -path "./x/*")\n'
mkdir -p "$W/m/bin"; printf '#!/bin/sh\n' > "$W/m/bin/tool"; chmod +x "$W/m/bin/tool"
want_run "a tool in a folder that the shell gives" 'B := $(shell pwd)/m/bin\nT = $(B)/tool\nlint:\n\t@$(T) run\n'
want_run "a tool found on the path, or its default" 'T := $(shell command -v true 2>/dev/null || echo m/bin/tool)\nlint:\n\t@$(T) run\n'
rm -r "$W/m/bin"
want_out "a fix by a substitution reference" 'M = check\nlint:\n\t@true --$(M:check=write) .\n' 'its recipe changes files (--write)'
want_out "or by patsubst" 'M = check\nlint:\n\t@true --$(patsubst che%%,wri%%,$(M:%%ck=%%te)) .\n' 'its recipe changes files (--write)'
want_out "a substitution in what the shell gives" 'M = $(shell pwd)\nlint:\n\t@true $(M:a=b)\n' "$TEXT"
want_out "a shell command that writes a file" 'lint:\n\t@true $(shell git diff --name-only --output=touched)\n' "$TEXT"
want_out "its option in quotes" 'lint:\n\t@true $(shell git diff --name-only "--output=touched")\n' "$TEXT"
want_out "or built from a function" 'lint:\n\t@true $(shell git diff --name-only --$(wildcard f*)=touched)\n' "$TEXT"
want_out "a sort that writes one" 'lint:\n\t@true $(shell git ls-files | sort -otouched)\n' "$TEXT"
want_out "a go list that may edit go.mod" 'lint:\n\t@true $(shell go list -mod=mod ./...)\n' "$TEXT"
want_out "a find that deletes, in quotes" 'lint:\n\t@true $(shell find m -name none "-delete")\n' "$TEXT"
want_out "a list whose format is an option" 'lint:\n\t@true $(shell git ls-files --format=--write)\n' "$TEXT"
check "and none of them ran" "$([ -e "$W/touched" ] || echo none)" none
want_run "a git diff or a sort that only reads" 'lint:\n\t@true $(shell git diff --name-only HEAD -- "*.sh" | sort -u)\n'
want_out "an empty pattern of patsubst" 'lint:\n\t@true $(patsubst ,--write,) .\n' "$TEXT"
want_out "a name taken from a path, that is an option" 'lint:\n\t@true $(shell basename path/--write) .\n' "$TEXT"
want_out "the same in quotes" 'lint:\n\t@true $(shell basename "path/--write") .\n' "$TEXT"
want_run "a plain name from a path" 'lint:\n\t@true $(shell basename m/a-b.sh) .\n'
want_out "a suffix that is the whole name" 'lint:\n\t@true $(subst .,--,$(suffix .write)) .\n' 'its recipe changes files (--write)'
want_out "a name that starts with a dot has no base" 'lint:\n\t@true $(if $(basename .write),,--write) .\n' 'its recipe changes files (--write)'
want_out "a dot in a folder is no suffix" 'lint:\n\t@true $(if $(suffix a.b/c),,--write) .\n' 'its recipe changes files (--write)'
# 1.5 GB of memory where the system can limit it: these texts would take 3 GB.
big() { if (fail=0; ulimit -v 1500000 2>/dev/null; want_out "$@"; [ "$fail" -eq 0 ]); then pass=$((pass+1)); else fail=$((fail+1)); fi; }
LONG=$(awk 'BEGIN { for (i = 0; i < 160000; i++) printf "x" }'); MANY=$(awk 'BEGIN { for (i = 0; i < 19000; i++) printf "a " }')
big "a loop that would fill the memory" "lint:\n\t@true \$(foreach v,$MANY,$LONG)\n" "$TEXT what it does (too many references)"
big "a pattern that would" "lint:\n\t@true \$(patsubst a,$LONG,$MANY)\n" "$TEXT what it does (too many references)"
big "a substitution that would" "lint:\n\t@true \$(subst a,$LONG,$MANY)\n" "$TEXT what it does (too many references)"
big "a suffix that would" "lint:\n\t@true \$(addsuffix $LONG,$MANY)\n" "$TEXT what it does (too many references)"
want_run "a short loop" 'lint:\n\t@true $(foreach v,a b,x$(v))\n'
want_run "a substitution that changes nothing of note" 'S = a.c b.c\nlint:\n\t@true $(S:.c=.h) $(S:%%.c=%%.o)\n'
want_out "a pattern rule for a target without a recipe" 'lint:\n%%:\n\t@black .\n' "$TEXT"
want_out "a suffix rule for one" '.SUFFIXES: .in .out\nlint: a.out\n\t@true\na.out:\n.in.out:\n\t@black .\n' "$TEXT"
echo true > "$W/lint.sh"; want_out "a rule of make itself" 'lint:\n' "$TEXT"; rm "$W/lint.sh"
want_run "an empty recipe beside a pattern rule" 'lint: ;\n%%:\n\t@black .\n'
want_run "a phony target takes no pattern rule" '.PHONY: lint\nlint: vet\nvet:\n\t@true\n%%:\n\t@black .\n'
want_run "a target whose name looks like a suffix rule" 'lint: .install.lint\n\t@true\n.install.lint:\n\t@true\n.tools:\n\t@black .\n'
want_run "a pattern rule for other names" 'lint: vet\nvet:\n\t@true\n%%.pb.go: %%.proto\n\t@protoc $<\n'
want_run "another target through make" 'lint:\n\t@$(MAKE) --no-print-directory vet\nvet:\n\t@true\n'
want_out "a fix in a prerequisite" 'lint: fmt\n\t@true\nfmt:\n\tblack .\n' 'its recipe changes files (black)'
want_out "a fix in a variable" 'A = --fix\nB = run $(A)\nlint:\n\ttrue $(B)\n' 'its recipe changes files (--fix)'
want_out "a fix behind make" 'lint:\n\t@$(MAKE) fmt\nfmt:\n\ttrue --write\n' 'its recipe changes files (--write)'
want_out "a fix in a macro" 'run = true $(1)\nlint:\n\t$(call run,--fix)\n' 'its recipe changes files (--fix)'
want_out "a conditional value" 'ifdef X\nA = --check\nelse\nA =\nendif\nlint:\n\tblack $(A) .\n' "$TEXT"
want_out "an option chosen by a function" 'lint:\n\tblack $(if $(X),--check) .\n' "$TEXT"
want_out "a make in another folder" 'lint:\n\t$(MAKE) -C m lint\n' "$TEXT"
want_run "an optional include that is not there" 'ifneq (,$(wildcard ./.env))\ninclude .env\nexport\nendif\nlint:\n\t@true\n'
want_out "one that make would write" 'A =\n-include gen.mk\ngen.mk:\n\techo "A = --fix" > $@\nlint:\n\t@true $(A)\n' "$TEXT"
printf '#!/bin/sh\nexit 0\n' > "$R/bin/npm"; chmod +x "$R/bin/npm"; NPM='lint:\n\tnpm run lint\n'
pkg() { printf '{"scripts": {%s}}\n' "$1" > "$W/package.json"; }
pkg '"lint": "eslint --fix ."'; want_out "a fix in the lint script" "$NPM" 'its recipe changes files (--fix)'
pkg '"lint": "npm run lint:js && true", "lint:js": "eslint --fix ."'; want_out "in a script it calls" "$NPM" 'its recipe changes files (--fix)'
pkg '"lint": "true", "prelint": "eslint --fix ."'; want_out "in the one that runs before" "$NPM" 'its recipe changes files (--fix)'
pkg '"lint": "run-s lint:*", "lint:a": "true", "lint:b": "prettier --write ."'; want_out "in one named by a pattern" "$NPM" 'its recipe changes files (--write)'
pkg '"lint": "eslint .", "format": "prettier --write ."'; want_run "a fix that lint does not call" "$NPM"
pkg '"lint": "eslint --fix ."'; for o in "--loglevel warn" "-x y"; do want_out "an option that may take a value ($o)" "lint:\n\tnpm $o run lint\n" "$TEXT"; done
want_out "a script that a variable of the shell names" 'lint:\n\tfor s in lint; do npm run $$s; done\n' "$TEXT"
for o in -s --silent --no-audit --loglevel=warn; do want_out "an option without one ($o)" "lint:\n\tnpm $o run lint\n" 'its recipe changes files (--fix)'; done
pkg '"lint": "eslint ."'; want_out "an option that nobody knows" 'lint:\n\tnpm --unknown run lint\n' "$TEXT"; want_run "npm run -s lint" 'lint:\n\tnpm run -s lint\n'
want_out "a script of another package.json" 'lint:\n\tnpm --prefix web run lint\n' "$TEXT"
rm "$W/package.json" "$R/bin/npm"
want_out "a prerequisite without a plain rule" 'lint: lint-a\nlint-%%:\n\t@true\n' "$TEXT"
want_out "a value that refers to itself" 'A = $(A) x\nlint:\n\t@true $(A)\n' "$TEXT"
want_out "an include that is not there" 'include no.mk\nlint:\n\t@true\n' "$TEXT"
printf 'A = --fix\n' > "$W/inc.mk"; want_out "a fix in an included file" 'include inc.mk\nlint:\n\t@true $(A)\n' 'its recipe changes files (--fix)'
rm "$W/inc.mk"; lint 'lint:\n\tgolangci-lint run --fix\n' >/dev/null
check "one table per run" "$(grep -c '^make lint' "$TABLE")" 1
: > "$R/ran"; rm -f "$DET"/*; tiers --no-exec
check "--no-exec: build, tests and linters of the project stay out" "$(cell 'go vet ./... [m]') $(cell 'go test ./... [m]') $(cell 'shellcheck (1 files)') $(wc -l < "$R/ran" | tr -d ' ')" "absent: absent: ran:0 0"
sed 's/^THIRD_PARTY=.*/THIRD_PARTY=1/' "$RUN" > "$R/third.env"; KEEP=$RUN; RUN=$R/third.env
tiers; check "third-party code does not run" "$RC $(cell 'go test ./... [m]') $(wc -l < "$R/ran" | tr -d ' ')" "0 absent: 0"
tiers --exec-approved; check "until the user agrees" "$(cell 'go test ./... [m]') $(wc -l < "$R/ran" | tr -d ' ')" "ran:0 1"
RUN=$KEEP; tiers --env "$R/none"; check "no run.env: usage" "$RC" 2
# Two modules whose names give the same .out file.
newrepo twin; for m in a-b a_b; do mkdir -p "$R/twin/$m"; echo "module $m" > "$R/twin/$m/go.mod"; done; save "$R/twin"
for m in a-b a_b; do echo 'package p' > "$R/twin/$m/p.go"; done
setup "$R/twin" ""; TABLE=$DET/_table.tsv; tiers; T1=$(grep '^go test' "$TABLE"); tiers --no-exec
check "two modules of one .out name keep both results without running" "$(grep '^go test' "$TABLE") $(printf '%s\n' "$T1" | grep -c '	ran	') $(ls "$DET" | grep -c '^go_test')" "$T1 2 2"
RUN=$KEEP; . "$RUN"; TABLE=$DET/_table.tsv
printf '#!/bin/sh\n[ "$1" != vet ] || sleep 20\n' > "$R/bin/go"
if command -v timeout >/dev/null 2>&1 || command -v gtimeout >/dev/null 2>&1; then
    REVIEW_TOOL_TIMEOUT=1 tiers; check "the time limit holds" "$(cell 'go vet ./... [m]')" "failed:124"
fi
printf '#!/bin/sh\nexit 0\n' > "$R/bin/go"
printf '#!/bin/sh\necho "$@"\n' | tee "$R/bin/semgrep" "$R/bin/gitleaks" > "$R/bin/trufflehog"; chmod +x "$R/bin/semgrep" "$R/bin/gitleaks" "$R/bin/trufflehog"
printf 'test:\n\t@echo RED; exit 1\n' > "$W/Makefile"; tiers
check "the scanners send nothing, gitleaks reads the change alone" "$(cat "$DET/semgrep.out" "$DET/gitleaks_detect.out" "$DET/trufflehog_filesystem.out" | grep -cE -- "--config p/default --metrics off|--log-opts=$BASE..$HEAD|--no-verification --no-update --fail")" 3
rm "$R/bin/semgrep" "$R/bin/gitleaks" "$R/bin/trufflehog"
check "a red test" "$(cell 'make test')" "failed:2"
tiers --no-exec; check "stays red in a run that executes nothing" "$(cell 'make test') $(grep -c RED "$DET/make_test.out")" "failed:2 1"
tiers --no-exec; check "and in a second one" "$(cell 'make test')" "failed:2"
printf 'test:\n\t@sleep 4\n' > "$W/Makefile"; rm -f "$DET/make_test.out"
bash "$S/review-tiers.sh" --env "$RUN" >/dev/null 2>&1 & K=$!
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [ ! -f "$DET/make_test.out" ] || break; sleep 1; done
kill -9 "$K"; wait "$K" 2>/dev/null
check "a run cut short leaves no table" "$([ -f "$DET/make_test.out" ] && [ ! -e "$TABLE" ] && echo none)" none
OUT=$(bash "$S/review-manifest.sh" --env "$RUN" 2>&1)
check "and the manifest says so" "$(printf '%s\n' "$OUT" | grep -c '_table.tsv is missing or empty')" 1
sleep 4

echo "== review-moved"
# row: the row `tree` of a run of the tools, on the state of the folder.
row() { tiers "$@"; awk -F'\t' '$1 == "tree" { print $2 ": " $5 }' "$DET/_table.tsv"; }
newrepo mv; Q=$R/mv; git -C "$Q" config user.email t@example.com; printf 'test:\n\t@cat m.sh want; echo x >> made.txt\n' > "$Q/Makefile"; echo 1 > "$Q/want"; echo a > "$Q/m.sh"; echo s > "$Q/tool"; ln -s want "$Q/link"
printf 'KEY=1\n' > "$Q/.env"; printf 'a\r\n' > "$Q/crlf.txt"; echo o > "$Q/$(printf 'caf\351.sh')" 2>/dev/null || true; mkdir "$Q/in" "$Q/out"; echo 1 > "$Q/in/a.sh"; echo 1 > "$Q/out/b.sh"; save "$Q"
gt "$Q" switch -q -c change; echo b > "$Q/m.sh"; save "$Q"
again() { setup "$Q" "main..HEAD"; }
again; check "a clean tree, whose tests leave a new file" "$TREE $(row)" "$Q same: "
manifest_moved() { bash "$S/review-manifest.sh" --env "$RUN" 2>&1 | grep -c 'the tree is not that of the setup'; }
check "that file is not held against the review" "$(manifest_moved)" 0
echo 2 > "$Q/want"; check "a file outside the diff changed after the setup" "$(row)" "changed: want"
echo 1 > "$Q/want"; echo x > "$Q/conftest.py"; check "a new one that git does not follow" "$(row)" "changed: conftest.py"
rm "$Q/conftest.py"; check "both put back" "$(row)" "same: "
printf 'test:\n\t@echo x > made.py; echo x > made.txt\n' > "$R/mk"; cp "$Q/Makefile" "$R/mk.kept"
echo y > "$Q/made.txt"; check "a file of the tools edited after them" "$(manifest_moved)" 1
row >/dev/null; check "and taken again as theirs in the next run" "$(row) $(manifest_moved)" "same:  0"; rm -f "$Q/made.txt"
printf 'test:\n\t@date > made.txt; echo $$$$ >> made.txt\n' > "$Q/Makefile"; save "$Q"; again; row >/dev/null; cp "$Q/made.txt" "$R/made.kept"
check "a report written again by a second run" "$(row) $(manifest_moved) $(cmp -s "$Q/made.txt" "$R/made.kept" || echo other)" "same:  0 other"; rm -f "$Q/made.txt"
printf 'test:\n\t@echo edited >> data.txt\n' > "$Q/Makefile"; save "$Q"
dd if=/dev/zero of="$Q/data.txt" bs=1048576 count=6 2>/dev/null; echo d > "$Q/m.sh"; setup "$Q" ""
check "a file that the setup left out, edited while the tools run" "$(row) $(manifest_moved)" "changed: data.txt 1"
check "and still said after a second run" "$(row) $(manifest_moved)" "changed: data.txt 1"; rm -f "$Q/data.txt"; echo b > "$Q/m.sh"
cp "$R/mk" "$Q/Makefile"; save "$Q"; again; check "a new source file that appears while the tools run" "$(row)" "changed: made.py"; rm -f "$Q/made.py" "$Q/made.txt"
# made FILE...: a commit whose `make test` writes these files, then in GOT the row of the tools.
made() { printf 'test:\n\t@mkdir -p coverage .x_cache dist sub/target obj templates config test-reports; for f in %s; do echo x > $$f; done\n' "$*" > "$Q/Makefile"; save "$Q"; again; GOT=$(row); }
unmade() { gt "$Q" clean -qfd; }
O="coverage.out junit.xml coverage.json test.log report.html lcov.info notes.txt odd.zzz .coverage coverage/prettify.js .x_cache/a.py coverage/index.html test-reports/a.json test-results.json dist/app.js sub/target/gen.rs obj/a.o obj/a.d"
made $O; check "reports, logs and caches that the tests write" "$TREE $GOT" "$Q same: "
check "do not hold the approval" "$(manifest_moved)" 0
echo y >> "$Q/coverage.out"; check "an edit of one of them afterwards" "$(manifest_moved)" 1; unmade
for f in conftest.py x.go pom.xml m.mk package.json ci.yml CMakeLists.txt Dockerfile.dev coverage/x.go .eslintrc templates/index.html config/settings.json obj/b.d a.s; do
    made "$f"; check "a new source, build or configuration file ($f)" "$GOT" "changed: $f"; unmade
done
made notes.txt; check "a tree with a note alone" "$GOT $(manifest_moved)" "same:  0"; echo 'a:' > "$Q/GNUmakefile"; check "a Makefile added after the tools" "$(manifest_moved)" 1; unmade
printf 'test:\n\t@echo "a:" > GNUmakefile\n' > "$Q/Makefile"; save "$Q"; again; check "or while they run" "$(row)" "changed: GNUmakefile"; unmade
cp "$R/mk.kept" "$Q/Makefile"; save "$Q"; again; row >/dev/null
# The flags of the user's index hide nothing.
for f in assume-unchanged skip-worktree; do
    git -C "$Q" update-index --$f want; echo 3 > "$Q/want"; I0=$(git -C "$Q" ls-files -v | cksum)
    check "an edit outside the diff under $f" "$(row)" "changed: want"; echo 1 > "$Q/want"
    check "put back, the user's flag still there" "$(row) $(git -C "$Q" ls-files -v | cksum)" "same:  $I0"
    mv "$Q/want" "$R/want.kept"; check "the file removed" "$(manifest_moved)" 1; mv "$R/want.kept" "$Q/want"
    echo 4 > "$Q/want"; rm -f "$Q/made.txt"; again; check "one that differed before the setup" "$(manifest_moved)" 0
    echo 5 > "$Q/want"; check "and is edited since" "$(manifest_moved)" 1; echo 1 > "$Q/want"
    git -C "$Q" update-index --no-$f want; rm -f "$Q/made.txt"; again; row >/dev/null
done
mkdir -p "$Q/.claude/plans"; echo p > "$Q/.claude/plans/review-fixes.md"; check "the notes of the review do not count" "$(row)" "same: "
echo c > "$Q/m.sh"; check "a reviewed file that changes after the tools" "$(manifest_moved)" 1
echo b > "$Q/m.sh"; check "and put back" "$(manifest_moved)" 0
rm -rf "$Q/.claude" "$Q/made.txt"; I0=$(frozen "$Q"); bash "$S/review-moved.sh" --env "$RUN"; check "the user's index is not touched" "$(frozen "$Q") $(ls "$SCRATCH" | grep -c '^index')" "$I0 0"
# Trees that nobody touched.
gt "$Q" rm -q --cached .env; echo .env > "$Q/.gitignore"; save "$Q"; again; check "a file that git stopped following and ignores" "$TREE $(row)" "$Q same: "; rm -f "$Q/made.txt"
gt "$Q" rm -q tool; mkdir "$Q/tool"; echo s > "$Q/tool/x.sh"; save "$Q"; again; check "a file replaced by a folder" "$TREE $(row)" "$Q same: "; rm -f "$Q/made.txt"
printf 'b\r\n' > "$Q/crlf.txt"; gt "$Q" -c core.autocrlf=false add -A; gt "$Q" commit -q -m crlf; git -C "$Q" config core.autocrlf true; again
check "line endings kept as committed" "$(row | cut -c1-5)" "same:"; rm -f "$Q/made.txt"; git -C "$Q" config --unset core.autocrlf
gt "$Q" rm -q link; ln -s m.sh "$Q/link"; save "$Q"; git -C "$Q" config core.symlinks false; rm "$Q/link"; printf 'm.sh' > "$Q/link"; again
check "a link written as a plain file" "$TREE $(row)" "$Q same: "; rm -f "$Q/made.txt"; git -C "$Q" config --unset core.symlinks; rm "$Q/link"; ln -s m.sh "$Q/link"
L="$Q/$(printf 'caf\351.sh')"
if [ -f "$L" ] && git -C "$Q" ls-files -z | LC_ALL=C grep -aq "$(printf 'caf\351')" 2>/dev/null; then
    echo p > "$L"; save "$Q"; again; check "a name that is not UTF-8" "$(row | cut -c1-5)" "same:"; rm -f "$Q/made.txt"
    echo q > "$L"; check "whose file then changes" "$(row | cut -c1-8)" "changed:"; echo p > "$L"
fi
rm -f "$Q/made.txt"; dd if=/dev/zero of="$Q/big.bin" bs=1048576 count=6 2>/dev/null; echo d > "$Q/m.sh"; setup "$Q" ""
check "a file that the setup left out" "$(row)" "same: "; rm -f "$Q/big.bin" "$Q/made.txt"; echo b > "$Q/m.sh"
echo 2 > "$Q/in/a.sh"; echo 2 > "$Q/out/b.sh"; save "$Q"
if git -C "$Q" sparse-checkout set in tool >/dev/null 2>&1; then
    again; check "a changed file outside a sparse checkout is said as such" "$(row)" "changed: not in this sparse checkout, run git sparse-checkout disable: out/b.sh"
    git -C "$Q" sparse-checkout set tool >/dev/null 2>&1; rm -f "$Q/made.txt"; echo 3 > "$Q/tool/x.sh"; save "$Q"; setup "$Q" "HEAD~1..HEAD"
    check "a sparse checkout whose files outside are not in the diff" "$(row | cut -c1-5)" "same:"
    mkdir -p "$Q/in"; echo 9 > "$Q/in/a.sh"; check "one of them written by hand" "$(manifest_moved)" 1; rm -r "$Q/in"
    git -C "$Q" sparse-checkout disable
fi

echo "== review-manifest and the verifier"
newrepo man; M=$R/man; mkdir -p "$M/p"
printf 'rules\nmore\n' > "$M/CLAUDE.md"; echo 'module z' > "$M/go.mod"
{ printf 'package p\n\n'; for i in 1 2 3 4 5; do printf 'func F%s() int {\n\ta := 1\n\tb := 2\n\tc := 3\n\td := 4\n\te := 5\n\treturn 0\n}\n\n' "$i"; done; } > "$M/p/a.go"
save "$M"; sed 's/return 0/return 1/' "$M/p/a.go" > "$M/x" && mv "$M/x" "$M/p/a.go"
SID=gate; setup "$M" ""
check "an edit in a body belongs to its function" "$(jq -c '.files[0].symbols' "$SCRATCH/facts.json")" '["F1","F2","F3","F4","F5"]'
bash "$S/review-tiers.sh" --env "$RUN" >/dev/null 2>&1
# report ONE_CHANGE: five honest entries, then a jq edit of the report.
report() {
    jq -n '{status: "complete", findings: [], claude_md: [{path: "CLAUDE.md", status: "current", line: " more"}],
      reviewed: [["F1",9,"callers accept a one here"],["F2",18,"no caller compares it with zero"],["F3",27,"the test expects this value"],
                 ["F4",36,"exported and documented as such"],["F5",39,"dead code since the last release"]]
        | map({file: "p/a.go", symbol: .[0], line: .[1], checked: .[2]})} | '"${1:-.}" > "$SCRATCH/reports/r1.json"
}
# manifest: the list of who was sent is there unless a case takes it away.
manifest() {
    [ -n "${NOLIST:-}" ] || [ -f "$SCRATCH/dispatched.json" ] || echo '[{"name": "r1"}]' > "$SCRATCH/dispatched.json"
    OUT=$(bash "$S/review-manifest.sh" --env "$RUN" 2>&1); RC=$?
}
verify() { OUT=$(bash "$S/review-verify-manifest.sh" --repo "$REPO" --base "$BASE" --head "$HEAD" --manifest "$SCRATCH/manifest.json" --det "$DET" 2>&1); RC=$?; }
edit() { jq "$1" "$SCRATCH/manifest.json" > "$SCRATCH/m" && mv "$SCRATCH/m" "$SCRATCH/manifest.json"; }
# says NAME RC PATTERN
says() { if [ "$RC" = "$2" ] && printf '%s\n' "$OUT" | grep -q -- "$3"; then ok "$1"; else bad "$1" "want $2 and [$3], got $RC: $OUT"; fi; }
manifest; says "no report: what is missing is named" 1 'nothing was reviewed'
report; manifest; says "a full report" 0 'manifest.json'
verify; says "the word is COVERAGE LISTED" 0 '^COVERAGE LISTED$'
report 'del(.reviewed[1])'; manifest; says "a missing symbol is named" 1 'not reviewed: F2@12-19$'
check "only what fails is printed" "$(printf '%s\n' "$OUT" | grep -cE '^\[PASS\]|^VERIFIER|^review-verify|^$') $(printf '%s\n' "$OUT" | grep -A1 '^Missing:' | tail -1)" "0 [FAIL] coverage:"
report '.reviewed[0].line = 1'; manifest; says "a line outside the hunks and their function" 1 'F1: line 1 is outside F1@3-10'
report '.reviewed[0].line = 4'; manifest; says "a line of the function around the hunk" 0 .
report '.reviewed[1].line = 9'; manifest; says "a line of another changed function" 1 'F2: line 9 is outside F2@12-19'
report '.reviewed[1].symbol = "F2@12-19" | .reviewed[2].symbol = "p.F3"'; manifest; says "the item as facts.json spells it, or a qualified name" 0 .
report '.reviewed[4].line = 47'; manifest; says "a line after the last function" 1 'F5: line 47 is outside'
report '.reviewed[] |= (.checked = "read \(.symbol), it is fine")'; manifest; says "a sentence copied on five symbols" 1 'the same sentence on 5 symbols'
report '.reviewed[0:3] |= map(.checked = "same renamed call here")'; manifest; says "three symbols may share one" 0 .
report '.reviewed[0].checked = ""'; manifest; says "an empty sentence" 1 'F1: `checked` is not a sentence'
report '.reviewed[0].symbol = "Nope"'; manifest; says "a symbol that is not in the list" 1 'Nope: not a changed symbol'
report '.reviewed[0].file = "'"$M"'/p/a.go" | .reviewed[1].file = "./p/a.go" | .claude_md[0].path = "'"$M"'/CLAUDE.md"'; manifest; says "absolute and dotted paths" 0 .
report 'del(.claude_md) | del(.findings)'; jq -n '{status: "complete", claude_md: [{path: "CLAUDE.md", status: "current", line: "more"}]}' > "$SCRATCH/reports/claude-md.json"
manifest; says "the CLAUDE.md files in a report of their own" 0 .; rm "$SCRATCH/reports/claude-md.json"
report '.status = "incomplete" | .reviewed |= .[0:2]'; mv "$SCRATCH/reports/r1.json" "$SCRATCH/reports/r0.json"
jq -n '[{name: "r0"}, {name: "r1"}]' > "$SCRATCH/dispatched.json"
report '.reviewed |= .[2:]'; manifest; says "a second report beside an unfinished one" 1 'report r0: status is incomplete'
report '.reviewed |= .[2:] | .replaces = "r0"'; manifest; says "one that replaces it: what both read counts" 0 .
report '.reviewed |= .[2:] | .replaces = "r0" | .status = "incomplete"'; manifest; says "an unfinished one replaces nothing" 1 'report r0: status is incomplete'
jq -n '{status: "complete", replaces: ["r1"], reviewed: [{file: "p/a.go", symbol: "F1", line: 9, checked: "read once more"}]}' > "$SCRATCH/reports/r2.json"; echo '[{"name": "r2"}]' > "$SCRATCH/dispatched-2.json"; manifest; says "a replacement of a replacement" 0 .
rm "$SCRATCH/reports/r0.json" "$SCRATCH/reports/r2.json" "$SCRATCH/dispatched-2.json"
# Who was sent is told apart from who reported.
sent() { jq -n "$1" > "$SCRATCH/dispatched.json"; }
report; rm "$SCRATCH/dispatched.json"; NOLIST=1 manifest; says "no list of the reviewers sent" 1 'no dispatched.json'
echo '{' > "$SCRATCH/dispatched.json"; manifest; says "a list that cannot be read" 1 'dispatched.json cannot be read'
sent '[{name: "r1"}, {name: "sec", files: ["p/a.go"]}]'; manifest; says "a reviewer that left no report, the others having read everything" 1 'reviewer sec was sent and left no report$'
verify; says "and nothing can be approved" 2 'FAIL (approval)'
jq -n '{status: "complete", replaces: "sec", reviewed: [{file: "p/a.go", symbol: "F1", line: 9, checked: "no caller gives it user input"}]}' > "$SCRATCH/reports/sec-2.json"
echo '[{"name": "sec-2", "files": ["p/a.go"]}]' > "$SCRATCH/dispatched-2.json"
manifest; says "a replacement that covers a part of it" 1 'sec was sent and left no report; still not read: p/a.go F2@12-19, p/a.go F3@21-28'
jq '.reviewed = [["F1",9,"no caller gives it user input"],["F2",18,"nothing from outside comes here"],["F3",27,"the value never leaves the package"],
      ["F4",36,"no secret is printed there"],["F5",39,"it opens no file and no socket"]]
    | .reviewed |= map({file: "p/a.go", symbol: .[0], line: .[1], checked: .[2]})' "$SCRATCH/reports/sec-2.json" > "$SCRATCH/m"; mv "$SCRATCH/m" "$SCRATCH/reports/sec-2.json"
manifest; says "one that covers all of it" 0 .
rm "$SCRATCH/reports/sec-2.json"; manifest; says "a second list counts as the first" 1 'reviewer sec-2 was sent'
rm "$SCRATCH/dispatched-2.json"
sent '[]'; manifest; says "a report, and an empty list of reviewers" 1 'report r1: not named in dispatched.json'
mv "$SCRATCH/reports/r1.json" "$SCRATCH/reports/main.json"; manifest; says "unless it is that of the session itself" 0 .
cp "$SCRATCH/reports/main.json" "$SCRATCH/reports/other.json"; jq -n '{status: "complete", claude_md: []}' > "$SCRATCH/reports/claude-md.json"
jq '.reviewed |= .[0:1]' "$SCRATCH/reports/main.json" > "$SCRATCH/reports/r1.json"; mv "$SCRATCH/reports/main.json" "$SCRATCH/main.kept"; sent '[{name: "r1"}]'
manifest; says "a report that nobody was sent for, beside one that was" 1 'report other: not named in dispatched.json'
check "and that one alone, not the reports of the session" "$(jq -c '.uninspected | length' "$SCRATCH/manifest.json")" 1
verify; says "and it cannot be approved either" 2 'FAIL (approval)'
rm "$SCRATCH/reports/other.json" "$SCRATCH/reports/r1.json" "$SCRATCH/reports/claude-md.json"; mv "$SCRATCH/main.kept" "$SCRATCH/reports/main.json"
sent '{}'; manifest; says "an object is no list" 1 'dispatched.json cannot be read: not a list of reviewers'
sent '[{name: "sec", files: ["p/a.go"]}]'; jq -n '{status: "complete", reviewed: [], findings: []}' > "$SCRATCH/reports/sec.json"
manifest; says "a complete report that names nothing read" 1 'report sec: status complete, nothing read'
rm "$SCRATCH/reports/sec.json" "$SCRATCH/reports/main.json"; report; sent '[{name: "r1"}]'
report '.status = "partial"'; manifest; says "a report that did not finish" 1 'status is partial'
verify; says "and it cannot be approved" 2 'FAIL (approval)'
report '.claude_md = []'; manifest; says "an existing CLAUDE.md nobody read" 1 'CLAUDE.md: exists on a touched path'
report '.claude_md[0].line = "invented"'; manifest; says "a quoted line that is not in the file" 1 'is not a whole line of the file'
report 'del(.claude_md[0].line)'; manifest; says "current without its line" 1 'needs the `line`'
report '.claude_md = [] | .findings = [{file: "CLAUDE.md", title: "stale"}]'; manifest; says "a finding on it counts as needs-update" 0 .
report '.claude_md[0].status = "updated"'; manifest; says "updated, but not in the diff" 1 'the diff does not change it'
report '.claude_md[0].status = "created"'; manifest; says "created is no status" 1 'status created'
report; manifest
edit 'del(.tiers[0])'; verify; says "an omitted row" 1 'in the table, not in the manifest'; manifest
edit '(.tiers[] | select(.tool == "go vet ./...")).status = "absent"'; verify; says "a false absent" 1 'the table says ran, the manifest absent'; manifest
echo RED > "$DET/make_test.out"; verify; says "a tool said to be out while its output is there" 1 'make test: declared na, but make_test.out holds its output'; rm "$DET/make_test.out"
edit '.tiers += [{tool: "magic", status: "ran", exit: 0, findings: 0}]'; verify; says "an invented tool" 1 'magic: in the manifest, not in the table'; manifest
edit '.facts.files[0].class = "docs"'; verify; says "a class that git contradicts" 1 'class is "code"'; manifest
edit '.facts.diff_hash = "0"'; verify; says "another diff" 1 'diff_hash'; manifest
mv "$DET/_table.tsv" "$DET/kept"
{ grep -v '^tree' "$DET/kept"; printf 'tree\tsame\t\t\t\n'; } > "$DET/_table.tsv"; manifest; says "tools that ran on the reviewed tree" 0 .
{ grep -v '^tree' "$DET/kept"; printf 'tree\tchanged\t\t\tp/a.go\n'; } > "$DET/_table.tsv"; manifest; says "tools that ran on a tree that had changed" 1 'tree: not that of the setup (p/a.go)'
: > "$DET/_table.tsv"; manifest; says "an empty table while the diff has code" 1 'missing or empty while the diff has code'
mv "$DET/kept" "$DET/_table.tsv"; manifest; says "back to a full run" 0 .
# The row that review-tiers.sh writes is the one the verifier refuses.
cp "$M/p/a.go" "$R/man.kept"; echo '// later' >> "$M/p/a.go"; tiers; manifest; says "a file edited after the setup, from the tools to the verifier" 1 'tree: not that of the setup (p/a.go)'
cp "$R/man.kept" "$M/p/a.go"; tiers; manifest; says "and put back" 0 .
echo '// later' >> "$M/p/a.go"; verify; says "a file edited after the manifest" 1 'the tree is not that of the setup (p/a.go)'
cp "$R/man.kept" "$M/p/a.go"; verify; says "and put back, for the verifier alone" 0 '^COVERAGE LISTED$'

echo "== review-verify-manifest: what is to be read"
toread() { jq -c --arg p "$1" '.files[] | select(.path == $p) | .to_read' "$SCRATCH/facts.json"; }
# entries FILE [SYMBOL LINE]...: a complete report with these entries, each with its own sentence.
entries() {
    local f=$1; shift
    $PY - "$f" "$@" > "$SCRATCH/reports/r1.json" <<'EOF'
import json, sys
f, a, said = sys.argv[1], sys.argv[2:], ["no caller passes it", "the default stays", "an empty value is refused", "read with its test"]
print(json.dumps({"status": "complete", "reviewed": [
    {"file": f, "symbol": s, "line": int(l), "checked": said[i]} for i, (s, l) in enumerate(zip(a[::2], a[1::2]))]}))
EOF
    manifest
}
newrepo rd; Q=$R/rd; echo x > "$Q/keep"; for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "k$i: 1"; done > "$Q/c.yml"
printf 'class A:\n    def run(self):\n        return 1\n\n    def old(self):\n        return 2\n\n\nclass B:\n    def run(self):\n        return 1\n' > "$Q/two.py"
save "$Q" first; gt "$Q" switch -qc change
one() { setup "$Q" "$1"; bash "$S/review-tiers.sh" --env "$RUN" --no-exec >/dev/null 2>&1; }
echo 'a: 1' > "$Q/one.yml"; one one.yml; check "a file of one line" "$(toread one.yml)" '["@1-1"]'
entries one.yml "" 2; says "the line after it does not exist" 1 'line 2 is outside @1-1'
entries one.yml "" 1; says "its line does" 0 .
sed 's/^k1: 1/k1: 2/; s/^k12: 1/k12: 2/' "$Q/c.yml" > "$R/new.txt"; cp "$R/new.txt" "$Q/c.yml"; one c.yml
check "two hunks of a configuration file" "$(toread c.yml)" '["@1-4","@9-12"]'
entries c.yml "" 1; says "one entry does not cover both" 1 'not reviewed: @9-12'
entries c.yml "" 1 k12 12; says "one entry each" 0 .
sed 's/return 1/return 3/; /old/,/return 2/d' "$Q/two.py" > "$R/new.txt"; cp "$R/new.txt" "$Q/two.py"; one two.py
check "two methods of one name, and one removed" "$(toread two.py)" '["old@1-9","run@2-3","run@8-9"]'
entries two.py old 4 A.run 3; says "the second method has no entry" 1 'not reviewed: run@8-9$'
entries two.py old 4 A.run 3 A.run 3; says "nor by naming the first twice" 1 'not reviewed: run@8-9$'
entries two.py old 4 A.run 3 B.run 9; says "an entry for each" 0 .
printf 'class P {\n  parse(input) { return input; }\n  long(\n    a: number,\n  ): void {\n    if (a) {\n    }\n  }\n}\n' > "$Q/p.ts"; one p.ts
check "methods with parameters" "$(toread p.ts)" '["P@1-9","parse@2-2","long@3-8"]'
entries p.ts P 1; says "the class does not cover them" 1 'not reviewed: parse@2-2, long@3-8'
printf 'int first(void) { return 1; }\n\nint second(int x)\n{\n\treturn x;\n}\n' > "$Q/m.c"; one m.c
check "C functions of a new file" "$(toread m.c)" '["first@1-1","second@3-6"]'
printf 'function f(o = {})\n{\n  return o.v;\n}\n\nfunction g(a = {}, b = "}") { return a; }\n\nfunction h(\n  a = {}, b\n) {\n  return b;\n}\n' > "$Q/b.js"; one b.js
check "braces among the arguments are not the body" "$(toread b.js)" '["f@1-4","g@6-6","h@8-12"]'
entries b.js f 3 g 6 h 11; says "a line of that body counts for its function" 0 .
printf 'function f<T = {}>(o: { a: T } = {}): { a: T }\n{\n  return o;\n}\n\nfunction g(o: { a: number }): void;\nfunction k() {}\n' > "$Q/b.ts"; one b.ts
check "nor those of a type" "$(toread b.ts)" '["f@1-4","g@6-6","k@7-7"]'
printf 'defmodule M do\n  defp go(x), do: x\nend\n' > "$Q/m.ex"; one m.ex
check "a language without known functions: the hunk" "$(toread m.ex)" '["@1-3"]'
printf 'class M {\n  odd = 1\n}\n' > "$Q/t.ts"; one t.ts; check "a type without a function: the hunk, any name" "$(toread t.ts)" '["@1-3"]'
entries t.ts M 2; says "named as the reader wants" 0 .
printf 'package a\n\nimport "x"\n\n// New does this function well.\nfunc New[K any](k K) *T {\n\treturn nil\n}\n\nvar z = 1\n' > "$Q/n.go"; one n.go
check "code between functions is not theirs" "$(toread n.go)" '["@1-10","New@6-8"]'
printf 'def f():\n    """Say more.\n\n    This function returns x, the def of y.\n    """\n    return 1\n' > "$Q/d.py"; one d.py
check "prose defines nothing" "$(toread d.py)" '["f@1-6"]'
# was FILE TEXT, then now SED_EXPRESSION WANT NAME: what is to be read once FILE, committed as TEXT, is edited.
was() { F=$1; printf '%s' "$2" > "$Q/$F"; save "$Q"; }
now() { sed "$1" "$Q/$F" > "$R/new.txt"; cp "$R/new.txt" "$Q/$F"; gt "$Q" add "$F"; setup "$Q" "--staged --file $F"; bash "$S/review-setup.sh" --close "$RUN"; check "$3" "$(toread "$F")" "$2"; }
was p.sh 'abs() {
  case "$1" in
    /*) echo yes ;;
    *) echo no ;;
  esac
}

allowed() {
  [ "$1" = me ]
}
'; now 's/\[ "$1" = me \]/true/' '["allowed@8-10"]' "a shell branch that starts with /* opens no comment"
was q.sh "q() {
  echo \"'''\"
  echo b
}

allowed() {
  a me
}
"; now 's/a me/true/' '["allowed@6-8"]' "nor do three quotes in a shell"
was q.go 'package a

func q(s string) string {
	return `"""` + s
}

func Allowed(s string) bool {
	return s == "me"
}
'; now 's/s == "me"/true/' '["Allowed@7-9"]' "nor in Go"
was s.py 'def a():
    for q in ("\"\"\"", '"'"'"""'"'"'):
        pass


def b():
    return 1
'; now 's/return 1/return 2/' '["b@6-7"]' "three quotes inside a string of Python"
was k.py 'def a():
    """Say
    def of it.
    """
    return 1


def b():
    return 1
'; now '$s/1/2/' '["b@8-9"]' "a text in three quotes still defines nothing"
was j.py 'def a():
    return ("""x
    """, """
    y""")


def b():
    return 1
'; now 's/return 1/return 2/' '["b@7-8"]' "a line that closes a text and opens another"
was auth.go 'package a

var skipAuth = false

func Check() bool {
	return 1 == 2
}
'; now 's/false/true/; s/2/1/' '["@1-7","Check@5-7"]' "a variable above the first function"
was i.go 'package a

import (
	"fmt"
	"os"
)

// Old says it.
func Check() bool {
	return 1 == 2
}
'; now 's/"os"/"io"/; s/Old/New/; s/2/1/' '["Check@9-11"]' "imports and comments beside a function are not asked for"
was d.c '#include <a.h>
#define LIMIT 10

int first(int x) {
	return x;
}
'; now 's/10/99/; s/return x/return 1/' '["@1-6","first@4-6"]' "a #define is code"
save "$Q"; now 's/a\.h/b.h/; s/return 1/return 2/' '["first@4-6"]' "an #include is not"
was r.py '@app.route("/a", auth=True)
def f():
    return 1
'; now 's/True/False/; s/1/2/' '["@1-3","f@2-3"]' "nor is a decorator a comment"
was c.cpp 'Foo::Foo(int a) : a_(a), b_(0) { init(a); }

int Foo::run() const noexcept {
	return 1;
}
'; now 's/init(a)/init(0)/; s/return 1/return 2/' '["@1-5","run@3-5"]' "a constructor with its initialisers"
was run.sh 'f() {
  a 1
}
docker run \
  --read-only x
'; now 's/a 1/a 2/; s/--read-only/--privileged/' '["@1-5","f@1-3"]' "an option on a line of its own"
was h.c 'static int drop_all(struct head *h)
{
	struct x *x;

	TAILQ_FOREACH(x, h, link) {
		drop(x);
	}
	return 0;
}
'; now 's/drop(x)/keep(x)/' '["drop_all@1-9"]' "a loop macro is no function"
was s.kt 'class Repo(val db: Db) : Base(db) {
  suspend fun load(u: U) {
    a(u)
  }
  suspend fun save(u: U) {
    withContext(IO) {
      db.put(u)
    }
  }
}
'; now 's/put/set/' '["save@5-9"]' "nor is a call that takes a block"
was m.ts 'function make() {
  return {
    parse(x) {
      return 1;
    },
  };
}
'; now 's/1/2/' '["parse@3-5"]' "a method of an object stays one"
was app.js 'const add = (a, b) => a + b

app.use(auth)

const load = async (id) =>
  db.get(id)
config.tls = true
'; now 's/(auth)/(noAuth)/; s/tls = true/tls = false/' '["@1-7"]' "statements after an arrow function without a brace"
save "$Q"; now 's/a + b/a - b/; s/get(id)/get(0)/' '["add@1-1","load@5-6"]' "its own lines"
was end.sh 'f() {
  a
}
check_user || exit 1
b
'; now '/check_user/d' '["@1-4"]' "a statement removed right after a function is not its own"
was end.py 'def f():
    a()
    check()

b()
'; now '/check/d' '["f@1-2"]' "the last statement of a function is"
SID=gate; setup "$M" ""; bash "$S/review-tiers.sh" --env "$RUN" >/dev/null 2>&1; report; manifest; says "back to the first repository" 0 .

echo "== review-stop-gate"
# gate MESSAGE [active] [session]: the decision, or nothing.
gate() {
    jq -n --arg m "$1" --argjson a "${2:-false}" --arg s "${3:-gate}" '{session_id: $s, stop_hook_active: $a, last_assistant_message: $m}' |
        bash "$S/review-stop-gate.sh" > "$R/g"; printf '%s ' "$?"; jq -r '.decision' "$R/g"
}
check "APPROVE with a verifier that passes" "$(gate 'Verdict: APPROVE')" "0 "
mv "$SCRATCH/manifest.json" "$SCRATCH/kept"
check "APPROVE without a manifest" "$(gate "$(printf 'Level: full\n\n**Verdict:** APPROVE (5/5)\n')")" "0 block"
check "the reason names it" "$(jq -r .reason "$R/g" | grep -c 'has no manifest')" 1
check "a score before the word" "$(gate 'Verdict: 5/5 - APPROVE')" "0 block"
check "a second refusal in the same turn" "$(gate 'Verdict: APPROVE' true)" "0 block"
check "then silence" "$(gate 'Verdict: APPROVE' true)" "0 "
check "the next turn counts again" "$(gate 'Verdict: APPROVE')" "0 block"
check "another verdict" "$(gate 'Verdict: INCONCLUSIVE, not APPROVE')" "0 "
check "a quoted approval beside the real verdict" "$(gate "$(printf 'Level: full\nVerdict: INCONCLUSIVE\n\n> Verdict: APPROVE\n')")" "0 "
check "one in a code fence, before it" "$(gate "$(printf '~~~md\n```\nVerdict: APPROVE\n```\n~~~\nVerdict: INCONCLUSIVE\n')")" "0 "
check "one after it" "$(gate "$(printf 'Verdict: INCONCLUSIVE\nVerdict: APPROVE when the test is there\n')")" "0 block"
L="Level: full, run $TS"
check "a report in a code fence, and nothing outside" "$(gate "$(printf '```\n%s\nVerdict: APPROVE\n```\n' "$L")")" "0 block"
check "a report in a quote" "$(gate "$(printf '> %s\n> Verdict: APPROVE\n' "$L")")" "0 block"
check "marks too far right open no fence" "$(gate "$(printf '%s\nseen:\n\n      ```\nVerdict: APPROVE\n' "$L")")" "0 block"
check "a second report that approves" "$(gate "$(printf '%s\nVerdict: INCONCLUSIVE\n\n%s\nPR #7 merged\nVerdict: APPROVE\n' "$L" "$L")")" "0 block"
check "a second verdict in one report" "$(gate "$(printf '%s\nVerdict: INCONCLUSIVE on the first pass\nVerdict: APPROVE\n' "$L")")" "0 block"
check "two reports, none of which approves" "$(gate "$(printf '%s\nVerdict: INCONCLUSIVE\n\n%s\nVerdict: CHANGES NEEDED\n' "$L" "$L")")" "0 "
check "the verdict of the report, not the one before its first line" "$(gate "$(printf 'Verdict: INCONCLUSIVE last time\n```sh\nx\n```\nLevel: full\n- **Verdict**: `APPROVE`\n')")" "0 block"
check "the word elsewhere in the message" "$(gate 'I would APPROVE this.')" "0 "
check "no review open in this session" "$(gate 'Verdict: APPROVE' false other)" "0 "
check "unreadable input" "$(printf 'no json' | bash "$S/review-stop-gate.sh"; echo $?)" 0
mkdir "$R/nojq"; for f in bash cat dirname id; do ln -s "$(command -v "$f")" "$R/nojq/$f"; done
check "without jq" "$(printf '{}' | PATH=$R/nojq bash "$S/review-stop-gate.sh"; echo $?)" 0
mv "$SCRATCH/kept" "$SCRATCH/manifest.json"; report 'del(.reviewed[1])'; manifest
check "APPROVE with a verifier that fails: its output is the reason" "$(gate 'Verdict: APPROVE') $(jq -r .reason "$R/g" | grep -c 'not reviewed: F2@')" "0 block 1"
if [ "$(id -u)" -ne 0 ]; then
    rm -f "$SCRATCH/../refusals"; chmod a-w "$SCRATCH/.."; check "refusals that cannot be counted: silence, not a loop" "$(gate 'Verdict: APPROVE' true)" "0 "; chmod u+w "$SCRATCH/.."
fi
# Two reviews in one session: the open one is checked, whatever the report names.
FIRST=$TS; report; manifest; says "the first review is verified" 0 .
newrepo two; echo a > "$R/two/n.md"; save "$R/two"; echo b > "$R/two/n.md"; setup "$R/two" ""
jq -n '{status: "complete"}' > "$SCRATCH/reports/r1.json"; manifest; says "the second review is verified" 0 .
check "APPROVE on the second" "$(gate "$(printf 'Level: full, run %s; not run: none\nVerdict: APPROVE\n' "$TS")")" "0 "
old() { gate "$(printf 'Level: full, run %s; not run: none\nVerdict: APPROVE\n' "$FIRST")"; }
check "APPROVE on the first, which passes but is no longer open" "$(old) $(jq -r .reason "$R/g" | grep -c "names the run $FIRST, the open review is $TS")" "0 block 1"
check "the first refused, the second approved" "$(gate "$(printf 'Level: full, run %s\nVerdict: INCONCLUSIVE\n\nLevel: full, run %s\nVerdict: APPROVE\n' "$FIRST" "$TS")")" "0 "
check "the first approved after the second" "$(gate "$(printf 'Level: full, run %s\nVerdict: INCONCLUSIVE\n\nLevel: full, run %s\nVerdict: APPROVE\n' "$TS" "$FIRST")")" "0 block"
setup "$M" "nowhere"; check "APPROVE after a target that was not found" "$RC $(gate 'Verdict: APPROVE')" "5 0 block"
check "nor with the name of a run that passes" "$(old)" "0 block"
setup "$R/clean" ""; check "nor when there was nothing to review" "$RC $(old)" "4 0 block"

echo "== review-verify-manifest: CLAUDE.md"
# cm REPO WITH_CLAUDE_MD: a repository whose one function changes, with its report.
cmrepo() {
    newrepo "$1"; mkdir -p "$R/$1/src"
    [ -z "$2" ] || printf 'rules\n' > "$R/$1/CLAUDE.md"
    [ "$2" != ignored ] || printf 'CLAUDE.md\n' > "$R/$1/.gitignore"
    printf 'package a\n\nfunc F() int {\n\treturn 0\n}\n' > "$R/$1/src/x.go"; save "$R/$1"
    printf 'package a\n\nfunc F() int {\n\treturn 1\n}\n' > "$R/$1/src/x.go"
    setup "$R/$1" ""; bash "$S/review-tiers.sh" --env "$RUN" >/dev/null 2>&1
}
cmreport() {
    jq -n '{status: "complete", findings: [], claude_md: [],
      reviewed: [{file: "src/x.go", symbol: "F", line: 4, checked: "callers accept a one here"}]} | '"${1:-.}" > "$SCRATCH/reports/r1.json"
    manifest; verify
}
cmrepo cm0 ""; cmreport; says "no CLAUDE.md on the touched paths: not applicable" 0 'not applicable, no CLAUDE.md on the touched paths'
cmreport '.claude_md = [{path: "CLAUDE.md", status: "current", line: "invented"}]'
says "an entry for a file that does not exist" 1 'CLAUDE.md: listed, but there is no such file'
cmrepo cm1 yes
cmreport '.claude_md = [{path: "CLAUDE.md", status: "needs-update", finding: "F-1"}]'; says "needs-update with a finding" 0 .
cmreport '.claude_md = [{path: "CLAUDE.md", status: "needs-update"}]'; says "needs-update without a finding" 1 'needs a `finding`'
cmrepo cm2 ignored
cmreport; says "a CLAUDE.md that git ignores is not required in the working tree" 0 'not applicable, no CLAUDE.md on the touched paths'

# doc [PATH LINE]...: what the check answers to these `current` entries.
# docj JSON: the same for any list of entries.
docj() {
    jq -n --argjson c "$1" '{claude_md: $c}' > "$SCRATCH/manifest.json"; verify
    printf '%s\n' "$OUT" | awk '/^\[/ { on = / doc-sync:/ } /^VERIFIER/ { on = 0 } on && NF' | sed 's/^  *//' | tr '\n' '|'
}
doc() {
    docj "$($PY -c 'import json, sys
a = sys.argv[1:]
print(json.dumps([{"path": p, "status": "current", "line": l} for p, l in zip(a[::2], a[1::2])]))' "$@")"
}
good() { printf '[PASS] doc-sync: %s CLAUDE.md listed|' "$1"; }
# listing: the block of passes.md that lists the files to check.
awk '/^bash .*review-verify-manifest/ { on = 1 } /^```/ { on = 0 } on' "$PLUG/skills/review/passes.md" > "$R/listing"
listing() { (cd "$R/home" && . "$RUN" && . "$R/listing") | LC_ALL=C sort | tr '\n' '|'; }
# docrepo NAME: a first commit on main, then the branch of the change.
docrepo() { save "$R/$1" first; gt "$R/$1" switch -qc change; }

newrepo ln; Q=$R/ln; mkdir "$Q/old" "$Q/src"; printf -- '- Use make test.\n---\n' > "$Q/AGENTS.md"; ln -s AGENTS.md "$Q/CLAUDE.md"
printf '***\n' > "$Q/src/CLAUDE.md"; printf 'old rule\n' > "$Q/old/CLAUDE.md"; echo a > "$Q/old/y.go"; echo a > "$Q/src/x.go"; docrepo ln
echo b > "$Q/src/x.go"; setup "$Q" ""
check "a linked CLAUDE.md: a real line passes" "$(doc CLAUDE.md '- Use make test.')" "$(good 1)"
check "a linked CLAUDE.md: the name of its target fails" "$(doc CLAUDE.md AGENTS.md)" "[FAIL] doc-sync:|CLAUDE.md: the quoted \`line\` is not a whole line of the file|"
check "part of a line fails" "$(doc CLAUDE.md 'Use make test.' | cut -c1-6)" "[FAIL]"
check "a separator is no proof" "$(doc CLAUDE.md --- | cut -c1-6)" "[FAIL]"
check "an entry beside the real one, for no file" "$(doc CLAUDE.md '- Use make test.' nope/CLAUDE.md x)" "[FAIL] doc-sync:|nope/CLAUDE.md: listed, but there is no such file at the reviewed commit|"
gt "$Q" mv old/y.go src/y.go; setup "$Q" ""
check "a rename touches its source folder" "$(doc CLAUDE.md '- Use make test.')" "[FAIL] doc-sync:|old/CLAUDE.md: exists on a touched path, not listed|"
check "passes.md lists the source folder of a rename" "$(listing)" "CLAUDE.md|old/CLAUDE.md|"
gt "$Q" rm -q old/CLAUDE.md; setup "$Q" ""
check "a deleted CLAUDE.md may be reported" "$(docj '[{"path":"CLAUDE.md","status":"needs-update","finding":"F-1"},{"path":"old/CLAUDE.md","status":"updated"}]')" "$(good 1)"

newrepo acc; Q=$R/acc; mkdir "$Q/café" "$Q/a"; echo 'root rule' > "$Q/CLAUDE.md"; echo rule > "$Q/café/CLAUDE.md"; echo 'a rule' > "$Q/a/CLAUDE.md"; docrepo acc
echo x > "$Q/café/x.go"; echo x > "$Q/a/y.go"; save "$Q"; setup "$Q" ""
check "an accented folder and one named a: listed" "$(listing)" "CLAUDE.md|a/CLAUDE.md|café/CLAUDE.md|"
check "all three given" "$(doc CLAUDE.md 'root rule' a/CLAUDE.md 'a rule' café/CLAUDE.md rule)" "$(good 3)"
check "one omitted" "$(doc CLAUDE.md 'root rule' a/CLAUDE.md 'a rule')" "[FAIL] doc-sync:|café/CLAUDE.md: exists on a touched path, not listed|"
setup "$Q" "café"; check "a review limited to a folder" "$(listing) $(doc CLAUDE.md 'root rule' café/CLAUDE.md rule)" "CLAUDE.md|café/CLAUDE.md| $(good 2)"

# Third-party folders, and the file kept in .claude/.
newrepo tp; Q=$R/tp; mkdir -p "$Q/.claude" "$Q/api/.claude"; echo 'root rule' > "$Q/.claude/CLAUDE.md"; echo 'api rule' > "$Q/api/.claude/CLAUDE.md"
for d in vendor third_party web/node_modules testdata; do mkdir -p "$Q/$d/lib"; echo theirs > "$Q/$d/lib/CLAUDE.md"; echo a > "$Q/$d/lib/x.go"; done
echo a > "$Q/api/x.go"; docrepo tp
for d in vendor third_party web/node_modules testdata; do echo b > "$Q/$d/lib/x.go"; done; echo b > "$Q/api/x.go"; setup "$Q" ""
check "third-party text is not listed, .claude/CLAUDE.md is" "$(listing)" ".claude/CLAUDE.md|api/.claude/CLAUDE.md|"
check "nor asked for" "$(doc .claude/CLAUDE.md 'root rule' api/.claude/CLAUDE.md 'api rule')" "$(good 2)"
check ".claude/CLAUDE.md of a touched folder omitted" "$(doc .claude/CLAUDE.md 'root rule')" "[FAIL] doc-sync:|api/.claude/CLAUDE.md: exists on a touched path, not listed|"
mkdir "$Q/myvendor"; echo 'my rule' > "$Q/myvendor/CLAUDE.md"
setup "$Q" ""; check "a folder whose name only ends like one is asked for" "$(doc .claude/CLAUDE.md 'root rule' api/.claude/CLAUDE.md 'api rule')" "[FAIL] doc-sync:|myvendor/CLAUDE.md: exists on a touched path, not listed|"

# Names that git or a line-based reader would change: a line break, a space at an end, a quote.
newrepo nm; Q=$R/nm; NL="$(printf 'a\nb')"; echo 'root rule' > "$Q/CLAUDE.md"
for d in "$NL" " lead" "trail " 'q"t'; do mkdir "$Q/$d"; echo "rule of it" > "$Q/$d/CLAUDE.md"; echo a > "$Q/$d/x.go"; done
mkdir "$Q/$NL/in" "$Q/dir" "$Q/dir/CLAUDE.md"; ln -s ../CLAUDE.md "$Q/$NL/in/CLAUDE.md"; echo a > "$Q/$NL/in/x.go"; echo a > "$Q/dir/CLAUDE.md/x.go"
docrepo nm; for d in "$NL" "$NL/in" " lead" "trail " 'q"t' dir/CLAUDE.md; do echo b > "$Q/$d/x.go"; done; setup "$Q" ""
check "odd names are listed, a folder named CLAUDE.md is not" "$(listing)" ' lead/CLAUDE.md|"a\nb/CLAUDE.md"|"a\nb/in/CLAUDE.md"|CLAUDE.md|q"t/CLAUDE.md|trail /CLAUDE.md|'
all() { doc CLAUDE.md 'root rule' " lead/CLAUDE.md" 'rule of it' "trail /CLAUDE.md" 'rule of it' 'q"t/CLAUDE.md' 'rule of it' "$NL/in/CLAUDE.md" 'rule of it' "$@"; }
check "all of them given" "$(all "$NL/CLAUDE.md" 'rule of it')" "$(good 6)"
check "the one with a line break omitted" "$(all | grep -c 'exists on a touched path, not listed')" 1
check "and with a line that it does not hold" "$(all "$NL/CLAUDE.md" 'invented' | grep -c 'not a whole line of the file')" 1
jq -n '{status: "complete", claude_md: [{path: " lead/CLAUDE.md", status: "current", line: "rule of it"}]}' > "$SCRATCH/reports/claude-md.json"
manifest; check "review-manifest keeps the space of a name" "$(jq -r '.claude_md[0].path' "$SCRATCH/manifest.json")" " lead/CLAUDE.md"

# A lookup that fails is said, never read as a file without a word.
mkdir "$R/fakegit"; cat > "$R/fakegit/git" <<EOF
#!/bin/sh
case "\$*" in *--follow-symlinks*) cat >/dev/null; echo "x missing" ;; *) exec "$(command -v git)" "\$@" ;; esac
EOF
chmod +x "$R/fakegit/git"; newrepo lost; Q=$R/lost; echo 'root rule' > "$Q/CLAUDE.md"; echo a > "$Q/x.go"; docrepo lost; echo b > "$Q/x.go"; setup "$Q" ""
check "a file that git does not give fails" "$(PATH="$R/fakegit:$PATH"; doc CLAUDE.md 'root rule')" "[FAIL] doc-sync:|CLAUDE.md: git did not give its text|"
check "and the listing says so" "$(PATH="$R/fakegit:$PATH"; listing 2>&1 | grep -c 'git did not give "CLAUDE.md"')" 1

# `updated` is checked for a file that nothing asks for.
newrepo up; Q=$R/up; mkdir "$Q/a" "$Q/b"; echo 'b rule' > "$Q/b/CLAUDE.md"; echo a > "$Q/a/x.go"; docrepo up; echo b > "$Q/a/x.go"; setup "$Q" ""
check "updated on an untouched path fails" "$(docj '[{"path":"b/CLAUDE.md","status":"updated"}]')" "[FAIL] doc-sync:|b/CLAUDE.md: \`updated\`, but the diff does not change it|"
check "current on an untouched path passes" "$(docj '[{"path":"b/CLAUDE.md","status":"current","line":"b rule"}]' | cut -c1-6)" "[PASS]"

echo "== review-verify-manifest: names"
newrepo odd; O=$R/odd; mkdir -p "$O/d é"; printf 'gone\n' > "$O/d é/gone f.sh"; printf 'a\n' > "$O/old name.sh"; save "$O"
rm "$O/d é/gone f.sh"; git -C "$O" mv "old name.sh" "new name.sh"; printf 'f() {\n:\n}\n' > "$O/d é/n w.sh"; printf 'a\0b' > "$O/b in"
printf 'import sys\nsys.exit(9)\n' > "$O/json.py"
setup "$O" ""; check "spaces, accents, a deletion, a rename, a binary, a trap" \
    "$RC $(jq -c '[.files[]|[.path,.class,.hunks,.symbols]]|sort' "$SCRATCH/facts.json")" \
    '0 [["b in","binary",0,[]],["d é/gone f.sh","code",1,[]],["d é/n w.sh","code",1,["f"]],["json.py","code",1,[]],["new name.sh","rename",0,[]]]'

echo "== on-compact: the /ktn-issues run of this session"
HK=$PLUG/hooks; KS=$R/state; KD=$KS/ktn-issues/o-r; mkdir -p "$KD"
check "hooks.json calls it after a compaction only" \
    "$(jq -r '.hooks.SessionStart[] | .matcher + " " + .hooks[0].command' "$HK/hooks.json")" 'compact "${CLAUDE_PLUGIN_ROOT}"/hooks/scripts/on-compact.sh'
[ -x "$HK/scripts/on-compact.sh" ] && ok "on-compact.sh executable" || bad "on-compact.sh executable"
# compacted SESSION: CTX is what Claude reads, RAW what the hook printed.
compacted() {
    RAW=$(printf '{"session_id":"%s","source":"compact"}' "$1" | XDG_STATE_HOME=$KS /bin/bash "$HK/scripts/on-compact.sh" 2>&1); RC=$?
    CTX=$(printf '%s' "$RAW" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)
}
has() { case "$CTX" in *"$2"*) ok "$1" ;; *) bad "$1" "no [$2] in: $CTX$RAW" ;; esac; }
hasnt() { case "$CTX" in *"$2"*) bad "$1" "$CTX" ;; *) ok "$1" ;; esac; }
row() { printf '%s\trule\t%s\t-\t%s\t\t\t%s\n' "$1" "$2" "$3" "${4:-n}"; }
compacted s1; check "no run: silent" "$RC:$RAW" "0:"
printf 'SESSION=s1\nARGS=--all-kinds\nWRAPPER=heavy $(touch %s/pwned) --\nLINTER_BIN=/x/base-abc\n' "$KD" > "$KD/run.env"
compacted s1; has "a run without a ledger is sent to the inventory" "phase 1"
{ printf 'number\tkind\tverdict\tprecedent\tstate\tcommit\ttrain\tnote\n'; row 11 lazy closed-lazy; row 12 legitimate red "a \"quoted\" shape"
  row 13 obsolete closed-obsolete; row 14 legitimate needs-info; row 15 n/a deferred; row 16 legitimate shipped; row 17 legitimate judged; } > "$KD/ledger.tsv"
compacted s1
has "the settings come back" 'LINTER_BIN=/x/base-abc'
has "a value is printed as it is" 'WRAPPER=heavy $(touch'; [ -e "$KD/pwned" ] && bad "run.env is not run" || ok "run.env is not run"
has "each state is counted" "7 issues: closed-lazy 1, red 1, closed-obsolete 1, needs-info 1, deferred 1, shipped 1, judged 1"
has "an open issue is listed" "$(row 12 legitimate red 'a "quoted" shape')"
has "only the open ones are" "Without a final state: 2"; hasnt "a final issue is not listed" "$(row 14 legitimate needs-info)"
has "the skill folder is named" "$PLUG/skills/ktn-issues"
compacted s2; check "the run of another session: silent" "$RC:$RAW" "0:"
sed 's/$/\r/' "$KD/run.env" > "$KD/crlf" && mv "$KD/crlf" "$KD/run.env"; compacted s1; has "CRLF run.env" "LINTER_BIN=/x/base-abc"
printf 'SESSION=s1\nARGS=--triage-only\n' > "$KD/run.env"; compacted s1; has "triage only: a legitimate verdict is final" "Without a final state: 1"
row 1 lazy closed-lazy > "$KD/ledger.tsv"; compacted s1; check "every issue final: silent" "$RC:$RAW" "0:"
i=1; while [ $i -le 60 ]; do row $i legitimate red "$(printf '%0900d' 0)"; i=$((i+1)); done > "$KD/ledger.tsv"; compacted s1
has "a long ledger is cut" "40 more are only in the file."; [ "${#CTX}" -lt 8000 ] && ok "and stays short" || bad "and stays short" "${#CTX}"
printf '11\trule\tlegitimate\t-\tred\t\t\ta\033[31mred\007 title\n' > "$KD/ledger.tsv"; compacted s1
has "control characters are dropped" "a[31mred title"
check "unreadable input" "$(printf 'no json' | bash "$S/review-stop-gate.sh"; echo $?)" 0
mkdir "$R/nojq"; for f in bash cat dirname id; do ln -s "$(command -v "$f")" "$R/nojq/$f"; done
check "without jq" "$(printf '{}' | PATH=$R/nojq bash "$S/review-stop-gate.sh"; echo $?)" 0
mv "$SCRATCH/kept" "$SCRATCH/manifest.json"; report 'del(.reviewed[1])'; manifest
check "APPROVE with a verifier that fails: its output is the reason" "$(gate 'Verdict: APPROVE') $(jq -r .reason "$R/g" | grep -c 'not reviewed: F2')" "0 block 1"
if [ "$(id -u)" -ne 0 ]; then
    rm -f "$SCRATCH/../refusals"; chmod a-w "$SCRATCH/.."; check "refusals that cannot be counted: silence, not a loop" "$(gate 'Verdict: APPROVE' true)" "0 "; chmod u+w "$SCRATCH/.."
fi
# Two reviews in one session: the one that the report names is checked.
FIRST=$TS; report; manifest; mv "$SCRATCH/manifest.json" "$SCRATCH/kept"
newrepo two; echo a > "$R/two/n.md"; save "$R/two"; echo b > "$R/two/n.md"; setup "$R/two" ""
jq -n '{status: "complete"}' > "$SCRATCH/reports/r.json"; manifest; says "the second review is verified" 0 .
check "APPROVE on the second" "$(gate "$(printf 'Level: full, run %s; not run: none\nVerdict: APPROVE\n' "$TS")")" "0 "
check "APPROVE on the first, which has no manifest" "$(gate "$(printf 'Level: full, run %s; not run: none\nVerdict: APPROVE\n' "$FIRST")")" "0 block"
setup "$M" "nowhere"; check "APPROVE after a target that was not found" "$RC $(gate 'Verdict: APPROVE')" "5 0 block"

echo "== review-verify-manifest: CLAUDE.md"
# cm REPO WITH_CLAUDE_MD: a repository whose one function changes, with its report.
cmrepo() {
    newrepo "$1"; mkdir -p "$R/$1/src"
    [ -z "$2" ] || printf 'rules\n' > "$R/$1/CLAUDE.md"
    [ "$2" != ignored ] || printf 'CLAUDE.md\n' > "$R/$1/.gitignore"
    printf 'package a\n\nfunc F() int {\n\treturn 0\n}\n' > "$R/$1/src/x.go"; save "$R/$1"
    printf 'package a\n\nfunc F() int {\n\treturn 1\n}\n' > "$R/$1/src/x.go"
    setup "$R/$1" ""; bash "$S/review-tiers.sh" --env "$RUN" >/dev/null 2>&1
}
cmreport() {
    jq -n '{status: "complete", findings: [], claude_md: [],
      reviewed: [{file: "src/x.go", symbol: "F", line: 4, checked: "callers accept a one here"}]} | '"${1:-.}" > "$SCRATCH/reports/r1.json"
    manifest; verify
}
cmrepo cm0 ""; cmreport; says "no CLAUDE.md on the touched paths: not applicable" 0 'not applicable, no CLAUDE.md on the touched paths'
cmreport '.claude_md = [{path: "CLAUDE.md", status: "current", line: "invented"}]'
says "an invented entry changes nothing" 0 'not applicable, no CLAUDE.md on the touched paths'
cmrepo cm1 yes
cmreport '.claude_md = [{path: "CLAUDE.md", status: "needs-update", finding: "F-1"}]'; says "needs-update with a finding" 0 .
cmreport '.claude_md = [{path: "CLAUDE.md", status: "needs-update"}]'; says "needs-update without a finding" 1 'needs a `finding`'
cmrepo cm2 ignored
cmreport; says "a CLAUDE.md that git ignores is not required in the working tree" 0 'not applicable, no CLAUDE.md on the touched paths'

echo "== review-verify-manifest: names"
newrepo odd; O=$R/odd; mkdir -p "$O/d é"; printf 'gone\n' > "$O/d é/gone f.sh"; printf 'a\n' > "$O/old name.sh"; save "$O"
rm "$O/d é/gone f.sh"; git -C "$O" mv "old name.sh" "new name.sh"; printf 'f() {\n:\n}\n' > "$O/d é/n w.sh"; printf 'a\0b' > "$O/b in"
printf 'import sys\nsys.exit(9)\n' > "$O/json.py"
setup "$O" ""; check "spaces, accents, a deletion, a rename, a binary, a trap" \
    "$RC $(jq -c '[.files[]|[.path,.class,.hunks,.symbols]]|sort' "$SCRATCH/facts.json")" \
    '0 [["b in","binary",0,[]],["d é/gone f.sh","code",1,[]],["d é/n w.sh","code",1,["f"]],["json.py","code",1,[]],["new name.sh","rename",0,[]]]'

echo "== on-compact: the /ktn-issues run of this session"
HK=$PLUG/hooks; KS=$R/state; KD=$KS/ktn-issues/o-r; mkdir -p "$KD"
check "hooks.json calls it after a compaction only" \
    "$(jq -r '.hooks.SessionStart[] | .matcher + " " + .hooks[0].command' "$HK/hooks.json")" 'compact "${CLAUDE_PLUGIN_ROOT}"/hooks/scripts/on-compact.sh'
[ -x "$HK/scripts/on-compact.sh" ] && ok "on-compact.sh executable" || bad "on-compact.sh executable"
# compacted SESSION: CTX is what Claude reads, RAW what the hook printed.
compacted() {
    RAW=$(printf '{"session_id":"%s","source":"compact"}' "$1" | XDG_STATE_HOME=$KS /bin/bash "$HK/scripts/on-compact.sh" 2>&1); RC=$?
    CTX=$(printf '%s' "$RAW" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)
}
has() { case "$CTX" in *"$2"*) ok "$1" ;; *) bad "$1" "no [$2] in: $CTX$RAW" ;; esac; }
hasnt() { case "$CTX" in *"$2"*) bad "$1" "$CTX" ;; *) ok "$1" ;; esac; }
row() { printf '%s\trule\t%s\t-\t%s\t\t\t%s\n' "$1" "$2" "$3" "${4:-n}"; }
compacted s1; check "no run: silent" "$RC:$RAW" "0:"
printf 'SESSION=s1\nARGS=--all-kinds\nWRAPPER=heavy $(touch %s/pwned) --\nLINTER_BIN=/x/base-abc\n' "$KD" > "$KD/run.env"
compacted s1; has "a run without a ledger is sent to the inventory" "phase 1"
{ printf 'number\tkind\tverdict\tprecedent\tstate\tcommit\ttrain\tnote\n'; row 11 lazy closed-lazy; row 12 legitimate red "a \"quoted\" shape"
  row 13 obsolete closed-obsolete; row 14 legitimate needs-info; row 15 n/a deferred; row 16 legitimate shipped; row 17 legitimate judged; } > "$KD/ledger.tsv"
compacted s1
has "the settings come back" 'LINTER_BIN=/x/base-abc'
has "a value is printed as it is" 'WRAPPER=heavy $(touch'; [ -e "$KD/pwned" ] && bad "run.env is not run" || ok "run.env is not run"
has "each state is counted" "7 issues: closed-lazy 1, red 1, closed-obsolete 1, needs-info 1, deferred 1, shipped 1, judged 1"
has "an open issue is listed" "$(row 12 legitimate red 'a "quoted" shape')"
has "only the open ones are" "Without a final state: 2"; hasnt "a final issue is not listed" "$(row 14 legitimate needs-info)"
has "the skill folder is named" "$PLUG/skills/ktn-issues"
compacted s2; check "the run of another session: silent" "$RC:$RAW" "0:"
sed 's/$/\r/' "$KD/run.env" > "$KD/crlf" && mv "$KD/crlf" "$KD/run.env"; compacted s1; has "CRLF run.env" "LINTER_BIN=/x/base-abc"
printf 'SESSION=s1\nARGS=--triage-only\n' > "$KD/run.env"; compacted s1; has "triage only: a legitimate verdict is final" "Without a final state: 1"
row 1 lazy closed-lazy > "$KD/ledger.tsv"; compacted s1; check "every issue final: silent" "$RC:$RAW" "0:"
i=1; while [ $i -le 60 ]; do row $i legitimate red "$(printf '%0900d' 0)"; i=$((i+1)); done > "$KD/ledger.tsv"; compacted s1
has "a long ledger is cut" "40 more are only in the file."; [ "${#CTX}" -lt 8000 ] && ok "and stays short" || bad "and stays short" "${#CTX}"
printf '11\trule\tlegitimate\t-\tred\t\t\ta\033[31mred\007 title\n' > "$KD/ledger.tsv"; compacted s1
has "control characters are dropped" "a[31mred title"
printf '11\trule\tlegitimate\t-\tred\t\t\tb\302\23331mred \342\200\256title é\n' > "$KD/ledger.tsv"; compacted s1
has "so are the C1 range and the direction marks" "b31mred title é"
printf 'SESSION=s1\nARGS=--triage-only\n' > "$KD/run.env"; row 7 n/a judged > "$KD/ledger.tsv"; compacted s1
check "triage only: a selected defect is final once judged" "$RC:$RAW" "0:"
row 7 lazy judged > "$KD/ledger.tsv"; compacted s1; has "triage only: a lazy verdict still waits for its closure" "Without a final state: 1"
# Several runs of one session: the newest open one in full, the others named.
K2=$KS/ktn-issues/o-second; mkdir -p "$K2" "$KS/ktn-issues/aside/o-third"
printf 'SESSION=s1\nARGS=\n' > "$KD/run.env"; cp "$KD/run.env" "$K2/run.env"; cp "$KD/run.env" "$KS/ktn-issues/aside/o-third/run.env"
touch -t 202601010000 "$KD/run.env"
row 1 legitimate red > "$KD/ledger.tsv"; row 2 lazy closed-lazy > "$K2/ledger.tsv"; compacted s1
has "a newer finished run does not hide an older open one" "RUN UNDER WAY — $KD"; hasnt "and is not named" "$K2"
row 2 legitimate red > "$K2/ledger.tsv"; compacted s1
has "two open runs: the newest in full" "RUN UNDER WAY — $K2"; has "the other by its folder" "Another open run of this session: $KD"
hasnt "a run put aside is not shown" "o-third"
rm -rf "$K2"; compacted s1; hasnt "one open run: no other is named" "Another open run"
check "unreadable input" "$(printf 'no json' | XDG_STATE_HOME=$KS /bin/bash "$HK/scripts/on-compact.sh" 2>&1; echo $?)" 0
check "without jq" "$(printf '{}' | PATH=$R/nojq bash "$HK/scripts/on-compact.sh"; echo $?)" 0

echo
echo "kodflow-review: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
