#!/bin/bash
# test_root_gate.sh — the delegation gate: code in a git repository is
# produced by subagents; the main thread triages, dispatches, reviews, merges. Every case feeds on-tool.sh (or
# on-stop.sh) the JSON the harness would send and asserts on the exit code,
# the one channel the gate answers on.
#
# The distinction under test is a single field: a PreToolUse payload carries
# agent_id only when the call comes from inside a subagent. A payload without
# one is the main thread, which keeps every permission (it is also the
# workstation's sysadmin) except producing code in a git repository.
set -u
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
S=$ROOT/plugins/kodflow-hooks/hooks/scripts
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export CLAUDE_PROJECT_DIR=$T/repo HOME=$T/home TMPDIR=$T/tmp CLAUDE_CONFIG_DIR=$T/home/.claude
unset KODFLOW_ROOT CLAUDE_CODE_ENABLE_TODO_TOOLS CLAUDE_CODE_TASK_LIST_ID   # inherited values would change what is asserted
mkdir -p "$T/repo" "$T/home/.claude" "$T/tmp/sp"
cd "$T" || exit 1
git -C "$T/repo" init -q -b feat/root
git -C "$T/repo" config user.email t@example.invalid; git -C "$T/repo" config user.name t
printf 'x\n' > "$T/repo/a.txt"; git -C "$T/repo" add a.txt; git -C "$T/repo" commit -qm "chore: seed"

pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n       %s\n' "$1" "$2"; }

# payload TOOL INPUT-fragment [EXTRA-fragment] → the JSON the harness sends
payload() {
    local extra=${3:-}; [ -n "$extra" ] || extra='{}'   # bash 3.2 misreads ${3:-{\}}
    jq -n -c --arg tool "$1" --arg cwd "$T/repo" --arg sp "$T/tmp/sp" \
        --argjson ti "$2" --argjson extra "$extra" \
        '{session_id:"sess-root",hook_event_name:"PreToolUse",tool_name:$tool,cwd:$cwd,scratchpad_dir:$sp,tool_use_id:"t1",tool_input:$ti} + $extra'
}
# run JSON [ENV-assignment...] → sets RC, ERR
run() { local json=$1; shift; ERR=$(printf '%s' "$json" | env "$@" bash "$S/on-tool.sh" 2>&1 >/dev/null); RC=$?; }
expect_rc() { [ "$RC" -eq "$2" ] && ok "$1" || bad "$1" "rc=$RC err=${ERR:0:300}"; }

cmd()  { payload Bash "$(jq -n -c --arg c "$1" '{command:$c}')" "${2:-}"; }
file() { payload "${2:-Write}" "$(jq -n -c --arg f "$1" '{file_path:$f,content:"x"}')" "${3:-}"; }
AGENT='{"agent_id":"agt_01","agent_type":"general-purpose"}'
SRC=$T/repo/src/main.rs
CFG=$T/home/.claude

OUTSIDE=$T/etc/app.conf; mkdir -p "$T/etc"
# a worktree's .git is a file, not a directory: the walk must see it too
WT=$T/wt; mkdir -p "$WT/pkg"; printf 'gitdir: %s\n' "$T/repo/.git/worktrees/wt" > "$WT/.git"

echo "== writes inside a git work tree are refused"
run "$(file "$SRC")";                                       expect_rc "Write in a repo denied (new subdirectory)" 2
run "$(file "$T/repo/a.txt" Edit)";                         expect_rc "Edit in a repo denied" 2
run "$(file "$T/repo/a.txt" MultiEdit)";                    expect_rc "MultiEdit in a repo denied" 2
run "$(payload NotebookEdit "$(jq -n -c --arg f "$T/repo/n.ipynb" '{notebook_path:$f}')")"
expect_rc "NotebookEdit in a repo denied (notebook_path)" 2
run "$(file "$WT/pkg/x.go")";                               expect_rc "a worktree (gitdir file) is a repo too" 2
run "$(file "src/rel.go")";                                 expect_rc "a relative path is resolved against cwd" 2
run "$(file "$T/etc/../repo/sneak.go")";                    expect_rc "a .. path that lands in a repo denied" 2

echo "== writes outside repositories are allowed: the main thread is the sysadmin"
run "$(file "$OUTSIDE")";                                   expect_rc "Write outside a repo allowed" 0
run "$(file "$HOME/.local/bin/tool" Edit)";                 expect_rc "Edit in ~/.local/bin allowed" 0
run "$(file "$T/repo/../etc/x.conf")";                      expect_rc "a .. path that leaves the repo allowed" 0
for f in "$CFG/projects/-home-x/memory/MEMORY.md" "$CFG/settings.json" "$CFG/settings.local.json" "$CFG/CLAUDE.md" "$HOME/CLAUDE.md"; do
    run "$(file "$f" Edit)"; expect_rc "allowed: ${f#"$T"/}" 0
done
# `link/..` goes to the parent of what the link points at, not to that of the link
mkdir -p "$T/repo/deep/sub" "$T/etc/sub"
ln -s "$T/repo/deep/sub" "$T/etc/in"; ln -s "$T/etc/sub" "$T/etc/out"; ln -s "$T/nowhere" "$T/etc/dead"
run "$(file "$T/etc/in/../code.go")";                       expect_rc "link/.. outside that lands in a repo denied" 2
printf '%s' "$ERR" | grep -q 'repo/deep/code.go' && ok "the refusal names the real place" || bad "real place" "$ERR"
run "$(file "$T/etc/in/../new/code.go")";                   expect_rc "link/.. to a new folder of a repo denied" 2
run "$(jq -n -c --argjson p "$(file ../code.go)" --arg c "$T/etc/in" '$p + {cwd:$c}')"
expect_rc "a relative .. from a linked cwd that lands in a repo denied" 2
run "$(payload NotebookEdit "$(jq -n -c --arg f "$T/etc/in/../n.ipynb" '{notebook_path:$f}')")"
expect_rc "NotebookEdit through link/.. into a repo denied" 2
run "$(file "$T/etc/out/../x.conf")";                       expect_rc "link/.. that stays outside allowed" 0
run "$(file "$T/etc/sub/../new/x.conf")";                   expect_rc "a .. path to a new folder outside allowed" 0
run "$(file "$T/etc/dead/../x.conf")";                      expect_rc "a dead link before .. counts as inside a repo" 2
run "$(file "$T/etc/sub/../dead/x.conf")";                  expect_rc "a dead link after .. counts as inside a repo" 2
run "$(file "$T/etc/missing/../x.conf")";                   expect_rc ".. after a folder that does not exist counts as inside a repo" 2
printf '%s' "$ERR" | grep -q 'cannot be resolved' && ok "the refusal says why" || bad "unresolved reason" "$ERR"
if [ "$(id -u)" -ne 0 ]; then
    mkdir -p "$T/etc/shut/sub"; chmod 000 "$T/etc/shut"
    run "$(file "$T/etc/sub/../shut/sub/x.conf")";          expect_rc "a folder nobody may enter counts as inside a repo" 2
    chmod 755 "$T/etc/shut"
fi
run "$(file "$T/etc/in/../code.go" Write "$AGENT")";        expect_rc "a subagent is not judged on it" 0
# without `..`: the write follows the link just the same
run "$(file "$T/etc/in/code.go")";                          expect_rc "a link outside that leads into a repo denied" 2
printf '%s' "$ERR" | grep -q 'repo/deep/sub/code.go' && ok "the refusal names where the link leads" || bad "real place of a link" "$ERR"
run "$(file "$T/etc/in/new/dir/code.go")";                  expect_rc "a new folder behind that link denied" 2
run "$(file "$T/etc/in/code.go" Edit)";                     expect_rc "Edit behind that link denied" 2
run "$(jq -n -c --argjson p "$(file code.go)" --arg c "$T/etc/in" '$p + {cwd:$c}')"
expect_rc "a relative path from a linked cwd in a repo denied" 2
run "$(file "$T/etc/out/x.conf")";                          expect_rc "a link that stays outside allowed" 0
run "$(file "$T/etc/sub/new/x.conf")";                      expect_rc "a new folder in no repo allowed" 0
run "$(file "$T/etc/dead/x.conf")";                         expect_rc "a dead link counts as inside a repo" 2
printf '%s' "$ERR" | grep -q 'cannot be resolved' && ok "the refusal of a dead link says why" || bad "dead link reason" "$ERR"
run "$(file "$T/etc/in/code.go" Write "$AGENT")";           expect_rc "a subagent writes behind that link" 0
# the file itself is a link
mkdir -p "$T/etc/far"; ln -s "$T/repo/a.txt" "$T/etc/one"; ln -s one "$T/etc/two"; ln -s ../repo/new.go "$T/etc/new"
ln -s "$T/etc/far/x.conf" "$T/etc/free"; ln -s loop "$T/etc/loop"; ln -s "$T/nowhere/x/../f" "$T/etc/lost"
run "$(file "$T/etc/one" Edit)";                            expect_rc "a linked file that leads into a repo denied" 2
printf '%s' "$ERR" | grep -q 'repo/a.txt' && ok "the refusal names the linked file" || bad "real place of a linked file" "$ERR"
run "$(file "$T/etc/two" Edit)";                            expect_rc "a link to a link into a repo denied" 2
run "$(file "$T/etc/new")";                                 expect_rc "a relative link to a file not yet in the repo denied" 2
run "$(file "$T/etc/out/../one")";                          expect_rc "a linked file typed with .. denied" 2
run "$(file "$T/etc/free")";                                expect_rc "a linked file that stays outside allowed" 0
run "$(file "$T/etc/loop")";                                expect_rc "a link to itself counts as inside a repo" 2
run "$(file "$T/etc/lost")";                                expect_rc "a link through a missing folder and .. counts as inside a repo" 2
run "$(file "$T/etc/one" Edit "$AGENT")";                   expect_rc "a subagent writes through a linked file" 0
rm -rf "$T/etc/far" "$T/etc/one" "$T/etc/two" "$T/etc/new" "$T/etc/free" "$T/etc/loop" "$T/etc/lost"
mkdir -p "$T/repo/.claude/plans"; ln -s "$T/repo/.claude" "$T/etc/dot"
run "$(file "$T/etc/dot/plans/p.md")";                      expect_rc "a note of the repo reached by a link outside allowed" 0
run "$(file "$T/etc/dot/plans/p.sh")";                      expect_rc "a script beside that note denied" 2
rm -rf "$T/repo/.claude/plans" "$T/etc/dot"
rm -rf "$T/repo/deep" "$T/etc/in" "$T/etc/out" "$T/etc/dead" "$T/etc/sub" "$T/etc/shut"
# a configuration folder that is a link into a repository of settings
mkdir -p "$T/repo/dots/plans" "$T/repo/dots/agents"; ln -s "$T/repo/dots" "$T/etc/cfg"
run "$(file "$T/etc/cfg/settings.json" Edit)" CLAUDE_CONFIG_DIR="$T/etc/cfg";              expect_rc "settings of a linked config allowed" 0
run "$(file "$T/etc/cfg/projects/p/memory/n.md")" CLAUDE_CONFIG_DIR="$T/etc/cfg";          expect_rc "memory of a linked config allowed" 0
run "$(file "$T/etc/cfg/plans/p.md")" CLAUDE_CONFIG_DIR="$T/etc/cfg";                      expect_rc "a plan of a linked config allowed" 0
run "$(file "$T/etc/cfg/agents/a.md")" CLAUDE_CONFIG_DIR="$T/etc/cfg";                     expect_rc "other files of a linked config denied" 2
ln -s "$T/repo/dots/agents" "$T/repo/dots/plans/link"
run "$(file "$T/etc/cfg/plans/link/a.md")" CLAUDE_CONFIG_DIR="$T/etc/cfg";                 expect_rc "a link out of its plans denied" 2
rm -rf "$T/repo/dots" "$T/etc/cfg"
# memory and configuration stay writable even when the config dir is a repo
git -C "$CFG" init -q
run "$(file "$CFG/projects/-home-x/memory/note.md")";       expect_rc "memory inside a repo still allowed" 0
run "$(file "$CFG/settings.json" Edit)";                    expect_rc "settings inside a repo still allowed" 0
run "$(file "$CFG/agents/x.md")";                           expect_rc "other files of that repo denied" 2
mkdir -p "$CFG/agents/deep" "$CFG/projects/p/memory"; ln -s "$CFG/agents/deep" "$CFG/projects/p/memory/link"
run "$(file "$CFG/projects/p/memory/link/../x.md")";        expect_rc "link/.. under memory/ refused in that repo" 2
run "$(file "$CFG/projects/p/memory/link/x.md")";           expect_rc "a link under memory/ into that repo denied" 2
ln -s "$CFG/agents/x.md" "$CFG/projects/p/memory/file.md"
run "$(file "$CFG/projects/p/memory/file.md")";             expect_rc "a linked file under memory/ into that repo denied" 2
mkdir "$CFG/projects/p/memory/real"; ln -s real "$CFG/projects/p/memory/near"
run "$(file "$CFG/projects/p/memory/near/x.md")";           expect_rc "a link that stays under memory/ allowed" 0
ln -s "$T/etc" "$CFG/projects/p/memory/away"
run "$(file "$CFG/projects/p/memory/away/x.md")";           expect_rc "a link under memory/ that leaves every repo allowed" 0
mkdir -p "$CFG/projects/q" "$CFG/kept"; ln -s "$CFG/kept" "$CFG/projects/q/memory"
run "$(file "$CFG/projects/q/memory/n.md")";                expect_rc "a memory folder that is itself a link allowed" 0
ln -s "$CFG/agents/x.md" "$CFG/kept/file.md"
run "$(file "$CFG/projects/q/memory/file.md")";             expect_rc "a linked file under it denied" 2
rm -rf "$CFG/projects/q" "$CFG/kept"
run "$(file "$CFG/agents/../settings.json" Edit)";          expect_rc "a settings path holding .. refused in that repo" 2
rm -rf "$CFG/agents" "$CFG/projects/p"
rm -rf "$CFG/.git"

echo "== the commands /project gives for a new repository pass with the user's exception"
NEWP=$T/code/newproj; mkdir -p "$NEWP"; git -C "$NEWP" init -q
# block N → the Nth bash block of github.md § CREATE, its placeholders filled
block() {
    awk -v want="$1" '/^### CREATE/ { s = 1; next } s && /^### / { exit }
        s && /^```bash$/ { n++; f = 1; next } f && /^```$/ { f = 0; next } f && n == want' \
        "$ROOT/plugins/kodflow-workflow/skills/project/github.md" \
        | sed -e "s#<CODE_HOME>#$T/code#g" -e 's#<owner>#acme#g' -e 's#<name>#newproj#g' \
              -e 's#<private|public>#private#g' -e 's#<one line>#a tool#g'
}
for n in 1 2; do
    B=$(block $n)
    case "$B" in *git*) ok "block $n is found" ;; *) bad "block $n" "not found in github.md" ;; esac
    run "$(cmd "$B")";                                      expect_rc "block $n passes" 0
done
run "$(cmd "$(printf '%s\n' "$B" | sed 's/^ROOT_OK=1 //')")"; expect_rc "block 2 without the prefix is refused" 2
run "$(cmd "true && ROOT_OK=1 git -C $NEWP push -u origin main")"; expect_rc "the prefix after && has no effect" 2

echo "== session notes: .claude/{contexts,plans,goals}/*.md pass from the main thread"
for k in contexts plans goals; do
    run "$(file "$T/repo/.claude/$k/a.md")";                expect_rc "$k/a.md passes" 0
    run "$(file "$T/repo/.claude/$k/a.md" Edit)";           expect_rc "Edit of $k/a.md passes" 0
done
run "$(file "$T/repo/.claude/plans/.history/x.md")";        expect_rc "a subfolder of plans/ passes" 0
run "$(file ".claude/contexts/rel.md")";                    expect_rc "a relative note path passes" 0
run "$(file "src/../.claude/contexts/rel.md")";             expect_rc "a note path holding .. refused" 2
run "$(file "$T/repo/.claude/contexts/../../src/a.md")";    expect_rc "contexts/../../src/a.md refused" 2
run "$(file "$T/repo/.claude/contexts/a.go")";              expect_rc "contexts/a.go refused" 2
run "$(file "$T/repo/.claude/issues/a.md")";                expect_rc ".claude/issues/a.md refused" 2
run "$(file "$T/repo/.claude/contexts.md")";                expect_rc ".claude/contexts.md refused" 2
run "$(file "$T/repo/.claude/plans/a.md" Write "$AGENT")";  expect_rc "a subagent writes a note too" 0
run "$(file "$T/repo/.claude/contexts/a.go")"
printf '%s' "$ERR" | grep -q '.claude/contexts' && ok "a refusal near a notes folder names the folders" || bad "refusal hint" "$ERR"
run "$(file "$SRC")"
printf '%s' "$ERR" | grep -q 'Notes are the exception' && bad "no hint far from the folders" "$ERR" || ok "no hint for an ordinary source path"
mkdir -p "$T/repo/.claude" "$T/repo/src"
rm -rf "$T/repo/.claude/contexts" "$T/repo/.claude/plans"
ln -s "$T/repo/src" "$T/repo/.claude/contexts"
run "$(file "$T/repo/.claude/contexts/a.md")";              expect_rc "a linked notes folder leading to src/ refused" 2
rm -f "$T/repo/.claude/contexts"; mkdir -p "$T/repo/.claude/plans" "$T/elsewhere/sub"
ln -s "$T/elsewhere/sub" "$T/repo/.claude/plans/link"
run "$(file "$T/repo/.claude/plans/link/../README.md")";      expect_rc "link/.. under plans/ refused" 2
rm -f "$T/repo/.claude/plans/link"
printf 'x\n' > "$T/repo/src/real.go"
ln -s "$T/repo/src/real.go" "$T/repo/.claude/plans/b.md"
run "$(file "$T/repo/.claude/plans/b.md")";                 expect_rc "a linked note file leading to code refused" 2
rm -rf "$T/repo/.claude/plans"
N=$T/repo/.claude/contexts/nested; W=$T/repo/.claude/contexts/wt
mkdir -p "$N/.git" "$N/src" "$N/.claude/plans" "$W/docs" "$T/repo/.claude/plans/x"
printf 'gitdir: %s\n' "$T/repo/.git/worktrees/wt" > "$W/.git"
for p in "$N/CLAUDE.md" "$N/src/README.md" "$W/README.md" "$W/docs/x.md"; do
    run "$(file "$p")";                                     expect_rc "a repository inside a notes folder: ${p#"$T/repo/"} refused" 2
done
run "$(file "$N/.claude/plans/a.md")";                      expect_rc "the notes of that repository pass" 0
run "$(file "$T/repo/.claude/plans/x/.git/hooks/a.md")";    expect_rc "a path inside a .git folder refused" 2
run "$(file "$T/repo/.git/.claude/plans/a.md")";            expect_rc ".git/.claude/plans/a.md refused" 2
run "$(file "$T/repo/pkg/.claude/plans/a.md")";             expect_rc "pkg/.claude/plans/a.md refused, not at the root" 2
run "$(file "$T/repo/.claude/plans/x/a.md")";               expect_rc "a plain note still passes" 0
mkdir -p "$T/conf/.claude/.git"
run "$(file "$T/conf/.claude/contexts/a.md")";              expect_rc "a .claude folder that is itself a repository keeps its notes" 0
run "$(file "$T/conf/.claude/agents/a.md")";                expect_rc "its other files refused" 2
rm -rf "$T/repo/.claude" "$T/repo/src" "$T/conf"

echo "== a plugin's root-write-allow, where the repository enables it"
# A kodflow plugin installed with a root-write-allow; repo enables it, repo2 does not.
PL=$T/plugcache/kodflow-demo; mkdir -p "$PL" "$CFG/plugins"
printf '# comment\ndocs/adr/feedback/**\ndocs/anim/**\n/abs/**\n../up/**\n' > "$PL/root-write-allow"
OTHER=$T/plugcache/other-demo; mkdir -p "$OTHER"; printf 'notes/**\n' > "$OTHER/root-write-allow"
jq -n --arg p "$PL" --arg o "$OTHER" '{version:2,plugins:{"kodflow-demo@kodflow":[{scope:"user",installPath:$p}],
    "other-demo@elsewhere":[{scope:"user",installPath:$o}]}}' > "$CFG/plugins/installed_plugins.json"
mkdir -p "$T/repo/.claude"
printf '{"enabledPlugins":{"kodflow-demo@kodflow":true,"other-demo@elsewhere":true}}\n' > "$T/repo/.claude/settings.json"
REPO2=$T/repo2; mkdir -p "$REPO2"; git -C "$REPO2" init -q
run "$(file "$T/repo/docs/adr/feedback/20261030-120000-run-guard-ab12.md")"; expect_rc "enabled here: an allowed glob is writable" 0
run "$(file "$T/repo/docs/anim/sources/x/y.md")";           expect_rc "enabled here: ** crosses directories" 0
run "$(file "$T/repo/docs/other.md")";                      expect_rc "enabled here: a path no glob matches denied" 2
run "$(file "$T/repo/node_modules/pkg/docs/anim/x.md")";    expect_rc "a glob matches from the root only (node_modules/…/docs/anim denied)" 2
run "$(file "$T/repo/src/../docs/anim/n.md")";              expect_rc "a .. path that comes back into the glob denied" 2
mkdir -p "$T/repo/docs/anim" "$T/repo/src/deep"; ln -s "$T/repo/src/deep" "$T/repo/docs/anim/link"
run "$(file "$T/repo/docs/anim/link/../main.rs")";          expect_rc "link/.. under an allowed glob denied" 2
run "$(file "$T/repo/docs/anim/link/main.rs")";             expect_rc "a link under an allowed glob into the code denied" 2
printf '%s' "$ERR" | grep -q 'repo/src/deep/main.rs' && ok "the refusal names the code behind it" || bad "real place under a glob" "$ERR"
ln -s ../../src/main.rs "$T/repo/docs/anim/file.md"
run "$(file "$T/repo/docs/anim/file.md")";                  expect_rc "a linked file under an allowed glob denied" 2
mkdir -p "$T/repo/docs/anim/real"; ln -s real "$T/repo/docs/anim/near"
run "$(file "$T/repo/docs/anim/near/x.md")";                expect_rc "a link that stays under the glob allowed" 0
ln -s "$T/etc" "$T/repo/docs/anim/away"
run "$(file "$T/repo/docs/anim/away/x.md")";                expect_rc "a link under the glob that leaves every repo allowed" 0
rm -rf "$T/repo/docs/anim/file.md" "$T/repo/docs/anim/real" "$T/repo/docs/anim/near" "$T/repo/docs/anim/away"
ln -s "$T/repo/docs" "$T/etc/docs"
run "$(file "$T/etc/docs/anim/x.md")";                      expect_rc "an allowed glob reached by a link outside allowed" 0
run "$(file "$T/etc/docs/other.md")";                       expect_rc "beside that glob, by the same link, denied" 2
rm -f "$T/etc/docs"
rm -f "$T/repo/docs/anim/link"; rm -rf "$T/repo/src"
run "$(file "$T/repo/docs/anim/../../src/main.rs")";        expect_rc "a .. path out of the glob denied" 2
run "$(file "$T/repo/notes/a.md")";                         expect_rc "a plugin of another marketplace grants nothing" 2
run "$(file "$REPO2/docs/anim/x.md")";                      expect_rc "enabled in repo, a write in repo2 denied" 2
mkdir -p "$REPO2/.claude"; printf '{"enabledPlugins":{"kodflow-demo@kodflow":false}}\n' > "$REPO2/.claude/settings.json"
run "$(file "$REPO2/docs/anim/x.md")";                      expect_rc "installed but disabled in repo2 denied" 2
printf '{"enabledPlugins":{"kodflow-demo@kodflow":true}}\n' > "$REPO2/.claude/settings.local.json"
run "$(file "$REPO2/docs/anim/x.md")";                      expect_rc "settings.local.json enabling it wins over settings.json" 0
printf '{"enabledPlugins":{"kodflow-demo@kodflow":false}}\n' > "$REPO2/.claude/settings.local.json"
printf '{"enabledPlugins":{"kodflow-demo@kodflow":true}}\n' > "$REPO2/.claude/settings.json"
run "$(file "$REPO2/docs/anim/x.md")";                      expect_rc "settings.local.json disabling it wins over settings.json" 2
printf 'not json' > "$REPO2/.claude/settings.local.json"
run "$(file "$REPO2/docs/anim/x.md")";                      expect_rc "an unreadable settings file refuses" 2
rm -f "$REPO2/.claude/settings.local.json"
NOJQ=$T/nojq; mkdir -p "$NOJQ"
for b in bash git cat env mkdir dirname sed tr date printf grep head cut awk sort wc ls rm mv basename id uname tail tee; do
    w=$(command -v "$b" 2>/dev/null) && [ -n "$w" ] && ln -sf "$w" "$NOJQ/$b"
done
ERR=$(printf '%s' "$(file "$T/repo/docs/anim/x.md")" | env PATH="$NOJQ" bash "$S/on-tool.sh" 2>&1 >/dev/null); RC=$?
expect_rc "without jq the hook stays out of the way (no exception, no crash)" 0
run "$(file "$T/repo/.git/config")";                        expect_rc "never into .git" 2
run "$(file "$T/repo/docs/anim/x.md" Write "$AGENT")";      expect_rc "a subagent is not gated at all" 0
rm -rf "$T/repo/.claude" "$CFG/plugins" "$REPO2"

echo "== a subagent is never gated"
run "$(file "$SRC" Write "$AGENT")";                        expect_rc "a Write in a repo from a subagent allowed" 0
run "$(cmd 'git push origin feat/x' "$AGENT")";             expect_rc "git push from a subagent allowed" 0
run "$(cmd 'gh pr create --fill' "$AGENT")";                expect_rc "gh pr create from a subagent allowed" 0
run "$(payload mcp__github__push_files '{}' "$AGENT")";     expect_rc "a forge write from a subagent allowed" 0

echo "== a subagent's push guard reads the branch of the shell's own cwd"
# CLAUDE_PROJECT_DIR is a checkout on the default branch; the subagent's cwd is
# a linked worktree on a feature branch (and, second, on the default branch).
PG=$T/pg; mkdir -p "$PG"
git -C "$PG" init -q -b main; git -C "$PG" config user.email t@example.invalid; git -C "$PG" config user.name t
git -C "$PG" commit -q --allow-empty -m "chore: seed"
git -C "$PG" worktree add -q -b feat/y "$T/pgwt" 2>/dev/null
pgcmd() { jq -n -c --arg c "$1" --arg cwd "$2" --arg sp "$T/tmp/sp" \
    '{session_id:"sess-pg",hook_event_name:"PreToolUse",tool_name:"Bash",cwd:$cwd,scratchpad_dir:$sp,tool_use_id:"t1",agent_id:"agt_02",agent_type:"general-purpose",tool_input:{command:$c}}'; }
run "$(pgcmd 'git push' "$T/pgwt")" CLAUDE_PROJECT_DIR="$PG";   expect_rc "bare git push from a feature worktree allowed" 0
run "$(pgcmd 'git push' "$PG")" CLAUDE_PROJECT_DIR="$PG";       expect_rc "bare git push from the default branch still denied" 2
run "$(pgcmd "git --git-dir=$PG/.git push" "$T/pgwt")" CLAUDE_PROJECT_DIR="$PG";   expect_rc "--git-dir=<default-branch repo> push from a feature worktree denied" 2
run "$(pgcmd "git --git-dir $PG/.git push" "$T/pgwt")" CLAUDE_PROJECT_DIR="$PG";    expect_rc "--git-dir <default-branch repo> push denied" 2
run "$(pgcmd "GIT_DIR=$PG/.git git push" "$T/pgwt")" CLAUDE_PROJECT_DIR="$PG";      expect_rc "GIT_DIR=<default-branch repo> push denied" 2
run "$(pgcmd "git -C $PG push" "$T/pgwt")" CLAUDE_PROJECT_DIR="$PG";                expect_rc "-C <default-branch repo> push denied" 2
git -C "$PG" worktree remove --force "$T/pgwt" 2>/dev/null

echo "== the denial says what to do"
run "$(file "$SRC")"
for w in 'repository' 'subagent' 'SendMessage' 'worktree' 'PR' 'ROOT_OK=1'; do
    printf '%s' "$ERR" | grep -q "$w" && ok "the reason names: $w" || bad "reason: $w" "$ERR"
done
[ "$(printf '%s\n' "$ERR" | wc -l)" -le 8 ] && ok "the reason is short" || bad "reason length" "$ERR"

echo "== Bash: everything but repository production is allowed"
for c in 'sg ai -c "sudo apt update && sudo apt upgrade -y"' 'sudo systemctl restart nginx' 'apt install -y jq' \
         'nmcli dev wifi list' 'install -m755 bin/x ~/.local/bin/x' 'rm -rf /tmp/x' 'cp a b' 'mv a b' 'mkdir -p x' \
         'echo x > /etc/app.conf' 'ls >> log.txt' 'curl -o f https://x' 'some-unknown-tool --flag' 'npm install' \
         'python3 -c "print(1)"' 'sed -i s/a/b/ /etc/hosts' 'git status' 'git log --oneline -5' 'git fetch -q origin' \
         'git diff HEAD' 'git pull --ff-only' 'git checkout main' 'git stash' 'git reset HEAD~1' 'git merge-base a b' \
         'git worktree list' 'git worktree remove ../w' 'gh pr view 3' 'gh pr checks 3 --watch' 'gh pr list' \
         'gh api repos/o/r/pulls/1' 'go test ./...' 'make test' 'echo "git log"' 'grep -rn "pr create" .' \
         'claude plugin update kodflow-hooks@kodflow'; do
    run "$(cmd "$c")"; expect_rc "allowed: $c" 0
done

echo "== merging is allowed, with no question and no token"
run "$(cmd 'gh pr merge 12 --squash --delete-branch')";          expect_rc "gh pr merge allowed" 0
run "$(cmd 'glab mr merge 4')";                                  expect_rc "glab mr merge allowed" 0
run "$(payload mcp__github__merge_pull_request '{}')";            expect_rc "GitHub MCP merge allowed" 0
run "$(payload mcp__gitlab__merge_merge_request '{}')";           expect_rc "GitLab MCP merge allowed" 0

echo "== Bash: the git and forge operations that produce into a repository are refused"
G=git
for c in "$G commit -m 'feat: x'" "$G push origin main" "$G rebase main" "$G cherry-pick abc" "$G merge main" \
         "$G am < p.patch" "$G apply p.diff" "$G revert HEAD" "$G reset --hard origin/main" "$G reset -q --hard" \
         "$G worktree add ../w -b x" 'gh pr create --fill' 'gh -R o/r pr create -t x' 'glab mr create'; do
    run "$(cmd "$c")"; expect_rc "denied: $c" 2
done

echo "== wrapped forms are found anywhere on the line"
for c in "cd /x && $G commit -m 'feat: x'" "$G -C /x push" "$G -c user.name=x commit -m y" "env GIT_X=1 $G push" \
         "bash -c \"$G commit -m x\"" "sudo $G push" "$G status; $G merge main" "ls | xargs $G apply" \
         "$G --no-pager rebase -i main" "$G status"$'\n'"$G push" 'true && gh pr create --fill'; do
    run "$(cmd "$c")"; expect_rc "denied: $c" 2
done
run "$(cmd "$G commit -m x")"
printf '%s' "$ERR" | grep -q "$G commit" && ok "the reason names the operation" || bad "reason: op" "$ERR"

echo "== forge MCP tools"
run "$(payload mcp__github__pull_request_read '{}')";             expect_rc "GitHub MCP read allowed" 0
run "$(payload mcp__github__add_issue_comment '{}')";             expect_rc "GitHub MCP comment allowed" 0
run "$(payload mcp__github__pull_request_review_write '{}')";     expect_rc "GitHub MCP review allowed" 0
run "$(payload mcp__github__issue_write '{}')";                   expect_rc "GitHub MCP issue allowed" 0
run "$(payload mcp__github__create_or_update_file '{}')";        expect_rc "GitHub MCP file write denied" 2
run "$(payload mcp__github__push_files '{}')";                   expect_rc "GitHub MCP push denied" 2
run "$(payload mcp__github__create_branch '{}')";                expect_rc "GitHub MCP branch denied" 2
run "$(payload mcp__github__create_pull_request '{}')";          expect_rc "GitHub MCP PR creation denied" 2
run "$(payload mcp__gitlab__create_merge_request '{}')";         expect_rc "GitLab MCP MR creation denied" 2
run "$(payload mcp__GitKraken__git_commit '{}')";                expect_rc "GitKraken commit denied" 2
run "$(payload mcp__github__some_future_write '{}')";            expect_rc "an unclassified forge tool is denied" 2

echo "== the escapes"
run "$(cmd "ROOT_OK=1 $G commit -m 'fix: x'")";     expect_rc "ROOT_OK=1 opts the line out" 0
run "$(cmd "NO_RTK= ROOT_OK=1 $G push")";           expect_rc "ROOT_OK=1 after another prefix" 0
run "$(cmd "$G push ROOT_OK=1")";                   expect_rc "ROOT_OK=1 elsewhere on the line is not a hatch" 2
run "$(cmd "$G push")" KODFLOW_ROOT=off;            expect_rc "KODFLOW_ROOT=off disables the session (Bash)" 0
run "$(file "$SRC")" KODFLOW_ROOT=off;              expect_rc "KODFLOW_ROOT=off covers the edit tools" 0
run "$(payload mcp__github__push_files '{}')" KODFLOW_ROOT=off; expect_rc "KODFLOW_ROOT=off covers the forge tools" 0
run "$(cmd "$G commit -m x" '{"permission_mode":"plan"}')"
expect_rc "plan mode is untouched" 0
run "$(file "$SRC" Write '{"permission_mode":"plan"}')"
expect_rc "plan mode is untouched for the edit tools" 0

echo "== the rest of the hook still applies behind the gate"
run "$(cmd "$G commit --no-verify -m 'feat: x'" "$AGENT")"; expect_rc "a subagent still meets the git guard" 2
run "$(file "$T/repo/node_modules/x.js" Edit "$AGENT")";     expect_rc "a subagent still meets the protected paths" 2
run "$(file "$OUTSIDE.lock")";                               expect_rc "the main thread still meets the protected paths" 2
run "$(payload WebSearch '{"query":"x"}')";                    expect_rc "a tool the gate does not know leaves at once" 0
run "$(payload Agent '{"prompt":"x"}')";                       expect_rc "dispatching is allowed" 0

echo "== the gate fails open"
printf 'not json' | bash "$S/on-tool.sh" >/dev/null 2>&1
[ $? -eq 0 ] && ok "a malformed payload exits 0" || bad "malformed payload" "it did not exit 0"
printf '' | bash "$S/on-tool.sh" >/dev/null 2>&1
[ $? -eq 0 ] && ok "an empty payload exits 0" || bad "empty payload" "it did not exit 0"
run "$(payload Bash '{}')";                         expect_rc "a Bash call with no command allowed" 0
run "$(payload Write '{}')";                        expect_rc "a Write with no path allowed" 0
printf '%s' "$(file "$SRC")" | env PATH=/nonexistent /bin/bash "$S/on-tool.sh" >/dev/null 2>&1
[ $? -eq 0 ] && ok "no jq on PATH fails open" || bad "no jq" "it did not exit 0"
run "$(jq -n -c --arg cwd "$T/repo" --arg c "$G push" '{session_id:"sess-root",hook_event_name:"PostToolUse",tool_name:"Bash",cwd:$cwd,tool_input:{command:$c}}')"
expect_rc "a PostToolUse is out of scope" 0
run "$(file "$SRC" Write '{"agent_id":""}')";       expect_rc "an empty agent_id is the main thread" 2
run "$(file "$SRC" Write '{"agent_id":null}')";     expect_rc "a null agent_id is the main thread" 2

echo "== the cost of the discipline is countable"
L=$T/repo/.claude/logs/feat_root/session.jsonl
sleep 0.6; rm -f "$L"
run "$(file "$SRC")"
run "$(cmd "$G push")"
run "$(jq -n -c --arg cwd "$T/repo" '{session_id:"sess-root",hook_event_name:"PostToolUse",tool_name:"Agent",cwd:$cwd,tool_input:{description:"port the guard",subagent_type:"general-purpose"}}')"
sleep 0.6
[ "$(grep -c '"root_guard":"deny"' "$L" 2>/dev/null)" = 2 ] \
    && ok "each denial is one tagged line in the log" || bad "deny count" "$(cat "$L" 2>/dev/null)"
[ "$(grep -c '"root_guard":"dispatch"' "$L" 2>/dev/null)" = 1 ] \
    && ok "each dispatch is one tagged line in the log" || bad "dispatch count" "$(tail -1 "$L" 2>/dev/null)"
run "$(cmd 'gh pr merge 12 --squash')"
run "$(payload mcp__github__merge_pull_request '{"owner":"o","repo":"r","pullNumber":12}')"
sleep 0.6
[ "$(grep -c '"root_guard":"merge"' "$L" 2>/dev/null)" = 2 ] \
    && ok "a main-thread merge (shell or MCP) is journaled, not refused" || bad "merge journal" "$(tail -2 "$L" 2>/dev/null)"

echo "== Stop · an epic in progress needs a subagent"
MS=$CFG/kodflow/sessions/sess-root; mkdir -p "$MS"
stop() { OUT=$(jq -n -c --arg cwd "$T/repo" --arg sp "$T/tmp/sp" '{session_id:"sess-root",hook_event_name:"Stop",cwd:$cwd,scratchpad_dir:$sp,stop_hook_active:false}' \
    | env "$@" bash "$S/on-stop.sh" 2>/dev/null); rm -f "$T/tmp/sp/stop-count"; }
producing() { printf '%s' "$OUT" | jq -e '.hookSpecificOutput.additionalContext | test("no subagent on their epic")' >/dev/null 2>&1; }
# The rule speaks once per set of tasks and covered epics: a case that judges
# a new situation on its own starts from a clean record
fresh() { rm -f "$T/tmp/sp/stop-said"; }
printf '%s' '{"version":2,"active":{"main":3},"epics":[{"id":3,"agent":"main","title":"Rules"},{"id":4,"agent":"main","title":"Other"}],"tasks":[
  {"id":"1","agent":"main","epic":3,"subject":"Port the gate","status":"in_progress"},
  {"id":"2","agent":"main","epic":4,"subject":"Later","status":"pending"},
  {"id":"3","agent":"a1","epic":0,"subject":"Sub","status":"in_progress"}]}' > "$MS/tasks.json"
rm -f "$MS/agents.json"; stop
producing && printf '%s' "$OUT" | grep -q ': #1 (' \
    && ok "a main task in progress with no subagent on its epic is flagged" || bad "stop: no subagent" "$OUT"
printf '%s' "$OUT" | grep -q 'carry on yourself if it is not code in a repository' \
    && ok "the reminder admits work outside a repository" || bad "stop: outside repo" "$OUT"
stop; producing && bad "stop: repeat" "$OUT" || ok "the same set is not flagged again on the next turn"
printf '{"agents":{"a1":{"type":"general-purpose","started":%s,"stopped":null,"epic":3}}}' "$(date +%s)" > "$MS/agents.json"
stop; producing && bad "stop: covered" "$OUT" || ok "a running subagent on the epic covers it"
printf '{"agents":{"a1":{"type":"general-purpose","started":%s,"stopped":%s,"epic":3}}}' "$(date +%s)" "$(date +%s)" > "$MS/agents.json"
stop; producing && ok "once its subagent stops, the same task is flagged again, once" || bad "stop: stopped again" "$OUT"
stop; producing && bad "stop: stopped repeat" "$OUT" || ok "and not on the turn after"
printf '{"agents":{"a1":{"type":"general-purpose","started":%s,"stopped":null,"epic":4}}}' "$(date +%s)" > "$MS/agents.json"
stop; producing && bad "stop: other epic, unchanged" "$OUT" || ok "a subagent on another epic leaves the same state: not said twice in a row"
fresh; stop; producing && ok "a subagent on another epic does not cover it (from a clean record: flagged)" || bad "stop: other epic" "$OUT"
fresh; printf '{"agents":{"a1":{"type":"general-purpose","started":%s,"stopped":null,"epic":3}}}' "$(( $(date +%s) - 50000 ))" > "$MS/agents.json"
stop; producing && ok "a subagent started over 12 h ago does not cover it" || bad "stop: stale" "$OUT"
printf '{"agents":{"a1":{"type":"forgejo-cluster","started":%s,"stopped":null,"epic":4}}}' "$(date +%s)" > "$MS/agents.json"
jq '.tasks[0] += {worker:"forgejo-cluster",worker_id:"a1"}' "$MS/tasks.json" > "$MS/t" && mv "$MS/t" "$MS/tasks.json"
stop; producing && bad "stop: tied" "$OUT" || ok "a task tied to its running subagent (worker=) is covered, whatever its epic"
printf '{"agents":{"a1":{"type":"forgejo-cluster","started":%s,"stopped":%s,"epic":4}}}' "$(date +%s)" "$(date +%s)" > "$MS/agents.json"
stop; ! producing && printf '%s' "$OUT" | grep -q ': #1 (subagent stopped' && ok "a task tied to a stopped subagent is flagged once, as stopped, not as unattended" || bad "stop: tied stopped" "$OUT"
rm -f "$MS/agents.json"; fresh
stop KODFLOW_ROOT=off; producing && bad "stop: off" "$OUT" || ok "KODFLOW_ROOT=off skips the rule"
printf '%s' '{"version":2,"active":{"main":3},"epics":[{"id":3,"agent":"main","title":"Rules"}],"tasks":[
  {"id":"1","agent":"main","epic":3,"subject":"Await the OK","status":"waiting"}]}' > "$MS/tasks.json"
stop; producing && bad "stop: waiting" "$OUT" || ok "a task waiting on the user is not production"
printf 'garbage' > "$MS/tasks.json"; printf 'garbage' > "$MS/agents.json"
stop; [ "$(printf '%s' "$OUT" | jq -s 'length' 2>/dev/null)" = 1 ] && ! producing \
    && ok "malformed files: one document, no flag" || bad "stop: malformed" "$OUT"

echo "== UserPromptSubmit · the directive says code is delegated"
# The task directive and state ride only while the mod beats (lib/beat.sh)
user() { mkdir -p "$MS"; date +%s > "$MS/mod-beat"; OUT=$(jq -n -c --arg cwd "$T/repo" --arg sp "$T/tmp/sp" '{session_id:"sess-root",hook_event_name:"UserPromptSubmit",cwd:$cwd,scratchpad_dir:$sp,prompt:"hi"}' \
    | env "$@" bash "$S/on-user.sh" 2>/dev/null); C=$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null); }
printf '%s' '{"version":2,"active":{"main":2},
  "epics":[{"id":1,"agent":"main","title":"api-gateway","touched":5},{"id":2,"agent":"main","title":"SDK status-line","touched":9}],
  "tasks":[{"id":"1","agent":"main","epic":1,"subject":"Fix daemon","status":"pending"},
           {"id":"3","agent":"main","epic":2,"subject":"Freeze golden renders now","status":"in_progress"},
           {"id":"5","agent":"main","epic":0,"subject":"Loose","status":"pending"}]}' > "$MS/tasks.json"
# Touched now, order kept: an epic idle for 24 h would add a line of its own
jq -c --argjson n "$(date +%s)" '.epics |= map(.touched += $n)' "$MS/tasks.json" > "$MS/t" && mv -f "$MS/t" "$MS/tasks.json"
user
printf '%s' "$C" | grep -q 'dispatch a subagent' && printf '%s' "$C" | grep -q 'do not write it' \
    && ok "the directive sends the work to a subagent" || bad "directive" "$C"
printf '%s' "$C" | grep -q 'subject (create, update): 30 characters max' \
    && ok "the directive announces the 30-character subject limit" || bad "subject limit" "$C"
printf '%s' "$C" | grep -q 'Epics: active #2' && [ "${#C}" -lt 1000 ] \
    && ok "with the epic state it stays under 1000 characters (${#C})" || bad "directive size" "${#C}: $C"
user KODFLOW_ROOT=off
printf '%s' "$C" | grep -q 'do not write it' && bad "directive off" "$C" || ok "KODFLOW_ROOT=off drops the reviewer line"
printf '%s' "$C" | grep -q 'TRIAGE' && ok "the triage directive stays when the gate is off" || bad "triage off" "$C"
OUT=$(jq -n -c --arg cwd "$T/repo" '{session_id:"sess-root",hook_event_name:"SubagentStart",cwd:$cwd,agent_id:"a9",agent_type:"general-purpose"}' | bash "$S/on-agent.sh" 2>/dev/null)
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.additionalContext | test("own git worktree") and test("PR")' >/dev/null 2>&1 \
    && ok "a subagent is told to work in its own worktree and deliver a PR" || bad "subagent context" "$OUT"
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.additionalContext | test("Files that git ignores or does not track") and test("no git add and no commit")' >/dev/null 2>&1 \
    && ok "untracked files are edited in the main checkout, never committed" || bad "untracked exception" "$OUT"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
