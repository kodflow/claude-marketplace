#!/bin/bash
# test_scope.sh — the Command scope advice of on-tool.sh (#155, lib/scope.sh):
# a kodflow-specialists subagent's shell call is compared with the families
# its own definition declares, the Plan review inspection commands counted.
# Outside, the call still exits 0 and carries one additionalContext line;
# inside, nothing is printed. Never a refusal, never a rewritten command, and
# every miss (no definition, no scope, no jq, a broken file, the switch off)
# is silence. The payload is tests/fixtures/specialist-bash.jsonl, the shape
# PreToolUse Bash carries from inside a plugin subagent. The definitions are
# the shipped ones of kodflow-specialists, installed as the CLI lays them out.
# bash 3.2-safe: macOS CI runs it with /bin/bash.
set -u
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
S=$ROOT/plugins/kodflow-hooks/hooks/scripts/on-tool.sh
FX=$ROOT/plugins/kodflow-hooks/tests/fixtures/specialist-bash.jsonl
SH=${HOOK_SHELL:-bash}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export CLAUDE_PROJECT_DIR=$T/repo HOME=$T/home TMPDIR=$T/tmp CLAUDE_CONFIG_DIR=$T/home/.claude
unset KODFLOW_SCOPE KODFLOW_ROOT KODFLOW_MOD KODFLOW_FABLE
CFG=$CLAUDE_CONFIG_DIR
SID=sess-scope
SD=$CFG/kodflow/sessions/$SID
mkdir -p "$T/repo" "$CFG/plugins" "$T/tmp/sp"
cd "$T" || exit 1

pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n       %s\n' "$1" "$2"; }
check() { if [ "$2" = yes ]; then ok "$1"; else bad "$1" "${3:-}"; fi; }
# Not a case inside $( ): bash 3.2 misreads its `)`.
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

# The shipped definitions first, then a fake copy holding test-only agents
FAKE=$T/fake
mkdir -p "$FAKE/agents"
printf -- '---\nname: fake-glob\n---\n\n## Command scope\n\n- `Bash(g?:*)`\n\n## Role\n' > "$FAKE/agents/fake-glob.md"
printf '{"version":2,"plugins":{"kodflow-specialists@kodflow":[{"scope":"user","installPath":"%s"},{"scope":"user","installPath":"%s"}]}}\n' \
    "$ROOT/plugins/kodflow-specialists" "$FAKE" > "$CFG/plugins/installed_plugins.json"

# call COMMAND [AGENT_TYPE] [AGENT_ID] → OUT the hook's stdout, RC its exit code
# Each call is a new subagent unless AGENT_ID is given: the advice is said
# once per agent and command.
N=0
call() {
    N=$((N+1))
    jq -c --arg c "$1" --arg t "${2:-kodflow-specialists:developer-specialist-go}" --arg a "${3-agent$N}" \
            --arg sid "$SID" --arg cwd "$T/repo" --arg sp "$T/tmp/sp" \
            '.payload | .tool_input.command = $c | .agent_type = $t | .agent_id = $a
             | .session_id = $sid | .cwd = $cwd | .scratchpad_dir = $sp
             | if $a == "" then del(.agent_id) else . end' "$FX" | "$SH" "$S" >"$T/out" 2>"$T/err"
    RC=$?
    OUT=$(cat "$T/out")
}
advice() { printf '%s' "$1" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null; }
silent() {   # $1 label, $2 command, $3.. call args
    local l=$1 c=$2; shift 2
    call "$c" "$@"
    check "$l" "$([ "$RC" = 0 ] && [ -z "$(advice "$OUT")" ] && echo yes)" "rc=$RC out=$OUT"
}
outside() {  # $1 label, $2 command, $3 what the advice must name, $4.. call args
    local l=$1 c=$2 want=$3 a; shift 3
    call "$c" "$@"
    a=$(advice "$OUT")
    check "$l" "$([ "$RC" = 0 ] && has "$a" "COMMAND SCOPE" && has "$a" "$want" && echo yes)" "rc=$RC advice=$a"
}

echo "-- in scope: nothing said"
silent "go vet ./... (Bash(go:*))" "go vet ./..."
silent "git log with global options walked past" "git -C $T/repo --no-pager log --oneline -3"
silent "rtk prefix walked past" "rtk git diff HEAD~1"
silent "env prefix and VAR= walked past" "GOFLAGS=-mod=readonly env GOPROXY=off go test ./..."
silent "grep, piped into ls" "grep -rn foo . | ls"
silent "cd then go, plumbing ignored" "cd $T/repo && echo start && go build ./..."
silent "Plan review inspection: git cat-file" "git cat-file -p HEAD:go.mod"
silent "Plan review inspection: gh pr view" "gh pr view 12 --json title"
silent "Plan review inspection: neutralised git archive" "git -c filter.lfs.smudge= -c filter.lfs.process= -c filter.lfs.required=false archive --format=tar -o $T/tmp/sp/tree.tar HEAD"
silent "Plan review inspection: python3 -m tarfile extract" "python3 -m tarfile --filter data -e $T/tmp/sp/tree.tar $T/tmp/sp/tree"
silent "a command word the reader cannot see is not reported" 'c=go; $c vet'

echo "-- outside: advice, call goes on"
outside "tar is outside the Go specialist's scope" "tar tf go.mod" "tar"
outside "a pipe's second command is read" "go list ./... | xz -3" "xz"
outside "git commit: a subform outside, named with its verb" "git commit -m x" "git commit"
outside "gh pr create is not gh pr view" "gh pr create --fill" "gh pr"
outside "nested bash -c is read" "bash -c 'curl -s https://example.org'" "curl"
outside "several are named once each" "awk 1 go.mod; awk 2 go.mod; tar tf x" ": awk, tar. Fine if the brief allowed it"
call "make test && runcap go test"; out=$OUT
a=$(advice "$out")
check "every outside command is named" "$(has "$a" "make, runcap" && echo yes)" "$a"
check "the advice names the agent and blocks nothing" "$(has "$a" "kodflow-specialists:developer-specialist-go" && has "$a" "nothing blocked" && echo yes)" "$a"
check "the inspection commands are said to be included" "$(has "$a" "Plan review inspection included" && echo yes)" "$a"
check "one JSON document on stdout" "$([ "$(printf '%s\n' "$out" | grep -c .)" = 1 ] && printf '%s' "$out" | jq -e . >/dev/null 2>&1 && echo yes)" "$out"
check "nothing on stderr" "$([ ! -s "$T/err" ] && echo yes)" "$(cat "$T/err")"
check "journal line written with the commands" "$(tail -n 1 "$SD/scope.jsonl" 2>/dev/null | jq -e '.outside | test("make")' >/dev/null 2>&1 && echo yes)"
check "the journal does not keep the command line" "$(grep -c 'runcap go test' "$SD/scope.jsonl" 2>/dev/null | grep -qx 0 && echo yes)"

echo "-- said once per agent and command"
call "xz -1 go.mod" kodflow-specialists:developer-specialist-go same1
check "first time: said" "$(has "$(advice "$OUT")" ": xz. Fine" && echo yes)" "$OUT"
call "xz -2 go.mod" kodflow-specialists:developer-specialist-go same1
check "second time, same agent: silent" "$([ "$RC" = 0 ] && [ -z "$(advice "$OUT")" ] && echo yes)" "$OUT"
call "xz -2 go.mod | zstd -1" kodflow-specialists:developer-specialist-go same1
check "a new command of the same agent: only it is said" "$(has "$(advice "$OUT")" ": zstd. Fine" && echo yes)" "$OUT"
call "xz -1 go.mod" kodflow-specialists:developer-specialist-go other1
check "another agent is told again" "$(has "$(advice "$OUT")" ": xz. Fine" && echo yes)" "$OUT"
check "the journal keeps every call" "$([ "$(grep -c '"agent_id":"same1"' "$SD/scope.jsonl")" = 3 ] && echo yes)"
call "tar -C github-secret f" kodflow-specialists:developer-executor-correctness
check "an argument is never copied into the advice" "$(has "$(advice "$OUT")" ": tar. Fine" && ! grep -q github-secret "$SD/scope.jsonl" && echo yes)" "$OUT"

echo "-- an existing guard still wins and the advice rides with a notice"
call "git push --force origin feat"
check "a forced push is still refused (exit 2)" "$([ "$RC" = 2 ] && echo yes)" "rc=$RC"
call "git log -1 && od -c go.mod"
check "a git line that passes the guards carries the advice" "$([ "$RC" = 0 ] && has "$(advice "$OUT")" ": od. Fine" && echo yes)" "rc=$RC out=$OUT"

echo "-- Plan review mode: the local text readers"
silent "Plan review inspection: cat" "cat go.mod"
silent "Plan review inspection: sed -n" "sed -n 1,5p go.mod"
silent "Plan review inspection: git ls-files past -c core.fsmonitor=false" "git -c core.fsmonitor=false ls-files"
silent "Plan review inspection: git show piped into sed -n" "git -c core.fsmonitor=false --no-pager show HEAD:go.mod | sed -n 1,5p"
outside "Plan review inspection: sed -i stays outside" "sed -i s/a/b/ go.mod" "sed"
# The parenthesis after `sed -n` names the sed commands it forbids, and the
# prose after it names option values: none of them is a command family.
outside "Plan review inspection: a sed command it forbids (w) is not a family" "w" ": w."
outside "Plan review inspection: a sed command it forbids (r) is not a family" "r x" ": r."
outside "Plan review inspection: a single prose word after it (archive) is not a family" "archive x" ": archive."
outside "Plan review inspection: an option value (core.filemode) is not a family" "core.filemode" ": core.filemode."
silent "Plan review inspection: a two-word form after the parenthesis still counts (git ls-tree)" "git ls-tree HEAD -- go.mod"
silent "Plan review inspection: tail, wc and readlink still count" "tail -n 3 go.mod | wc -l; readlink go.mod"

echo "-- scopes read from the definitions"
outside "executor-correctness: go test is not in its scope" "go test ./..." "go test" kodflow-specialists:developer-executor-correctness
silent "executor-correctness: a read-only search is (grep -rn)" "grep -rn x ." kodflow-specialists:developer-executor-correctness
silent "executor-correctness: go vet is" "go vet ./..." kodflow-specialists:developer-executor-correctness
silent "systemd: a prose bullet's leading forms count (grep -n)" "grep -n Type= $T/tmp/sp/x.txt" kodflow-specialists:domain-specialist-systemd
outside "systemd: a form the bullet forbids after its list does not (sed -i)" "sed -i s/a/b/ $T/tmp/sp/x.txt" "sed" kodflow-specialists:domain-specialist-systemd

echo "-- a family word is never a glob"
touch "$T/go"
outside "Bash(g?:*) does not cover go, even with a file named go here" "go vet ./..." ": go. Fine" kodflow-specialists:fake-glob
rm -f "$T/go"

echo "-- a long line is never read: same cost as any caller"
big=$(awk 'BEGIN { for (i = 0; i < 4350; i++) printf "line %05d of a large heredoc body, nothing to run here at all\n", i }')
long="cat > $T/tmp/sp/big.txt <<'EOF'
$big
EOF"
check "the line is a 272 kB heredoc, over 8192 characters (${#long})" "$([ ${#long} -gt 270000 ] && echo yes)"
t0=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000'); call "$long" general-purpose; t1=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000')
gp=$((t1-t0))
t0=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000'); call "$long"; t1=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000')
sp=$((t1-t0))
check "a 272 kB heredoc from a specialist: rc 0, no advice" "$([ "$RC" = 0 ] && [ -z "$(advice "$OUT")" ] && echo yes)" "rc=$RC"
check "within the general-purpose time (${sp} ms vs ${gp} ms)" "$([ "$sp" -le $((gp * 3 / 2 + 300)) ] && echo yes)"
KF_SCOPE_MAX_CMD=100000000 call "tar tf x # $(printf '%9000s' '')"
check "the cap is the only reason: under a raised cap the same kind of line is read" "$(has "$(advice "$OUT")" ": tar. Fine" && echo yes)" "$OUT"

echo "-- silence on every miss"
silent "main thread (no agent_id)" "tar tf x" kodflow-specialists:developer-specialist-go ""
silent "a non-specialist subagent" "tar tf x" general-purpose
silent "a bare name is not trusted to be the plugin's" "tar tf x" developer-specialist-go
silent "an agent with no Command scope section" "tar tf x" kodflow-specialists:data-specialist-postgres
silent "an unknown specialist" "tar tf x" kodflow-specialists:nosuch
silent "a name that is not a file name" "tar tf x" "kodflow-specialists:../x"
KODFLOW_SCOPE=off silent "KODFLOW_SCOPE=off" "tar tf x"
mkdir -p "$CFG/kodflow"; echo off > "$CFG/kodflow/scope-mode"
silent "scope-mode file off" "tar tf x"
rm -f "$CFG/kodflow/scope-mode"
printf '{not json' > "$CFG/plugins/installed_plugins.json"
silent "unreadable installed_plugins.json" "tar tf x"
printf '{"version":2,"plugins":{"kodflow-specialists@kodflow":[{"installPath":"%s"}]}}\n' "$T/broken" > "$CFG/plugins/installed_plugins.json"
mkdir -p "$T/broken/agents"; printf '\000\001garbage' > "$T/broken/agents/developer-specialist-go.md"
silent "a definition that is not markdown" "tar tf x"
chmod 000 "$T/broken/agents/developer-specialist-go.md"
silent "an unreadable definition" "tar tf x"
chmod 644 "$T/broken/agents/developer-specialist-go.md"
PATH_SAVE=$PATH
mkdir -p "$T/nojq"; for b in bash sh cat tr date mkdir awk sed grep head printf; do p=$(command -v $b) && ln -sf "$p" "$T/nojq/$b"; done
out=$(jq -c '.payload | .tool_input.command = "tar tf x"' "$FX" | PATH=$T/nojq "$SH" "$S" 2>/dev/null); RC=$?
PATH=$PATH_SAVE
check "no jq: exit 0, nothing printed" "$([ "$RC" = 0 ] && [ -z "$out" ] && echo yes)" "rc=$RC out=$out"

echo "-- the command is never rewritten"
check "no updatedInput anywhere in the hook" "$(grep -c 'updatedInput' "$ROOT/plugins/kodflow-hooks/hooks/scripts/lib/scope.sh" | grep -qx 0 && echo yes)"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" = 0 ]
