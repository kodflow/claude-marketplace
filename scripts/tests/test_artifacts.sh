#!/bin/bash
# ============================================================================
# test_artifacts.sh - artifacts.sh against throwaway repositories
# ============================================================================
# /plan, /challenge and /refine find a subject's files with this one script. The
# same argument must name the same files from the root, a subfolder, a linked
# work tree (where the ignored plans are absent) and a folder without git.
# ============================================================================

set -u

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/plugins/kodflow-workflow/skills/plan/scripts/artifacts.sh"
# The interpreter under test: the macOS job sets /bin/bash (3.2).
RUN="${ARTIFACTS_BASH:-bash}"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/my home" GIT_CONFIG_NOSYSTEM=1
unset CLAUDE_CONFIG_DIR GIT_DIR GIT_WORK_TREE
mkdir -p "$HOME"
pass=0; fail=0

check() { # name expected actual
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else
        fail=$((fail + 1)); printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"; fi
}
find_files() { # name exit-code dir argument...: runs it, checks the exit code
    local name=$1 want=$2 dir=$3; shift 3
    (cd "$dir" && "$RUN" "$SRC" "$@" > "$T/out" 2> "$T/err"); check "$name: exit code" "$want" "$?"
    [ "$want" = 2 ] || check "$name: nothing on stderr" "" "$(cat "$T/err")"
}
key() { sed -n "s/^$1: //p" "$T/out"; }
is() { check "$1: $2" "$3" "$(key "$2")"; } # name KEY expected
at() { touch -t "$1" "$2"; }                # YYYYMMDDhhmm file

R="$T/my repo"; C="$R/.claude"
mkdir -p "$R/src/deep" "$C/plans/.history" "$C/goals/.history" "$C/contexts" "$C/issues"
git -C "$R" init -q; git -C "$R" symbolic-ref HEAD refs/heads/main
printf '.claude/plans/\n.claude/goals/\n' > "$R/.gitignore"
echo a > "$R/src/deep/a"
printf '# research\n' > "$C/contexts/pay.md"
printf -- '---\nslug: slow-pay\nbranch: "fix/12-pay"   # the branch\n---\nbranch: main\n' > "$C/issues/slow-pay.md"
printf 'no front matter\nbranch: main\n' > "$C/issues/loose.md"
git -C "$R" add -A
git -C "$R" -c user.name=t -c user.email=t@example.com commit -qm one
printf '# Plan\n' > "$C/plans/pay.md"; at 202601021200 "$C/plans/pay.md"

# --- from the root, then from a subfolder -----------------------------------
find_files "slug" 0 "$R" pay
check "slug: the seven keys, in order" "ROOT SLUG PLAN CONTEXT GOAL ISSUE GOAL_NEWER " "$(sed 's/: .*//' "$T/out" | tr '\n' ' ')"
is "slug" ROOT "$R"; is "slug" SLUG pay; is "slug" PLAN "$C/plans/pay.md"
is "slug" CONTEXT "$C/contexts/pay.md"; is "slug" GOAL ""; is "slug" GOAL_NEWER 0
is "slug: a branch: line outside the front matter does not count" ISSUE ""
# A long path is one word: after `KEY=` the secret filter of kodflow-hooks masks it.
check "slug: a space parts the key from the path" 1 "$(grep -c '^PLAN: /' "$T/out")"
find_files "subfolder" 0 "$R/src/deep" pay
is "subfolder" ROOT "$R"; is "subfolder" PLAN "$C/plans/pay.md"

# --- the contract, older then newer than its plan ---------------------------
printf '## CONTEXT\n' > "$C/goals/pay.md"; at 202601011200 "$C/goals/pay.md"
find_files "older contract" 0 "$R" pay
is "older contract" GOAL "$C/goals/pay.md"; is "older contract" GOAL_NEWER 0
at 202601031200 "$C/goals/pay.md"
find_files "newer contract" 0 "$R" pay; is "newer contract" GOAL_NEWER 1
printf '## CONTEXT\n' > "$C/goals/alone.md"
find_files "contract without a plan" 0 "$R" alone
is "contract without a plan" GOAL "$C/goals/alone.md"; is "contract without a plan" GOAL_NEWER 0

# --- a path argument ---------------------------------------------------------
find_files "plan path from a subfolder" 0 "$R/src/deep" .claude/plans/pay.md
is "plan path from a subfolder" SLUG pay; is "plan path from a subfolder" PLAN "$C/plans/pay.md"
find_files "contract path" 0 "$T" "$C/goals/pay.md"
is "contract path" ROOT "$R"; is "contract path" PLAN "$C/plans/pay.md"; is "contract path" GOAL "$C/goals/pay.md"
printf '# Elsewhere\n' > "$R/src/other plan.md"
find_files "any other file" 0 "$R/src" "other plan.md"
is "any other file" PLAN "$R/src/other plan.md"; is "any other file" SLUG "other plan"; is "any other file" ROOT "$R"
find_files "a path that names no file" 3 "$R" docs/pay.md; is "a path that names no file" PLAN ""
find_files "a path without its extension" 0 "$R/src/deep" .claude/plans/pay
is "a path without its extension" SLUG pay; is "a path without its extension" PLAN "$C/plans/pay.md"
find_files "an absolute path without its extension" 0 "$T" "$C/goals/pay"
is "an absolute path without its extension" GOAL "$C/goals/pay.md"

# --- the most recent plan, a name with a space, history left out -------------
printf '# Plan\n' > "$C/plans/two words.md"; at 202601051200 "$C/plans/two words.md"
printf '# Old\n' > "$C/plans/.history/old.md"
find_files "most recent" 0 "$R" -
is "most recent" SLUG "two words"; is "most recent" PLAN "$C/plans/two words.md"
find_files "name with a space" 0 "$R/src" "two words"; is "name with a space" PLAN "$C/plans/two words.md"
find_files "history" 3 "$R" old

# --- a linked work tree: ignored files are in the main checkout only ---------
git -C "$R" worktree add -q "$T/linked tree" -b fix/12-pay
find_files "work tree, by the research file" 0 "$T/linked tree" .claude/contexts/pay.md
is "work tree, by the research file" ROOT "$R"; is "work tree, by the research file" PLAN "$C/plans/pay.md"
is "work tree, by the research file" CONTEXT "$T/linked tree/.claude/contexts/pay.md"
find_files "work tree" 0 "$T/linked tree/src" pay
is "work tree" ROOT "$R"; is "work tree" PLAN "$C/plans/pay.md"; is "work tree" GOAL "$C/goals/pay.md"
is "work tree: the issue of its own branch" ISSUE "$T/linked tree/.claude/issues/slow-pay.md"
find_files "work tree, most recent" 0 "$T/linked tree" -; is "work tree, most recent" SLUG "two words"
mkdir -p "$T/linked tree/.claude/plans"; printf '# Mine\n' > "$T/linked tree/.claude/plans/pay.md"
find_files "work tree with its own plan" 0 "$T/linked tree" pay
is "work tree with its own plan" ROOT "$T/linked tree"
is "work tree with its own plan" PLAN "$T/linked tree/.claude/plans/pay.md"
is "work tree with its own plan: not the other place's contract" GOAL ""

# --- nothing found -----------------------------------------------------------
find_files "nothing" 3 "$T/linked tree" unknown
is "nothing" ROOT "$T/linked tree"; is "nothing" PLAN ""
is "nothing: the issue is still named" ISSUE "$T/linked tree/.claude/issues/slow-pay.md"
check "nothing: the newest plans, the work tree first" \
    "$T/linked tree/.claude/plans/pay.md|$C/plans/two words.md|$C/plans/pay.md|" "$(key RECENT | tr '\n' '|')"
for n in 1 2 3 4; do printf '# Plan\n' > "$C/plans/more-$n.md"; done
find_files "nothing, many plans" 3 "$R" unknown; check "nothing, many plans: five at most" 5 "$(key RECENT | wc -l | tr -d ' ')"
find_files "found" 0 "$R" pay; check "found: no list of plans" "" "$(key RECENT)"

# --- no git repository: /search wrote in the configuration folder ------------
mkdir -p "$T/plain" "$HOME/.claude/contexts"
find_files "no repository, no plan" 3 "$T/plain" -; is "no repository, no plan" ROOT "$T/plain"
check "no repository, no plan: no list" "" "$(key RECENT)"
printf '# research\n' > "$HOME/.claude/contexts/tls.md"
find_files "no repository" 0 "$T/plain" tls
is "no repository" ROOT "$T/plain"; is "no repository" CONTEXT "$HOME/.claude/contexts/tls.md"; is "no repository" ISSUE ""
find_files "no repository, by the research file" 0 "$T/plain" "$HOME/.claude/contexts/tls.md"
is "no repository, by the research file" ROOT "$T/plain"
mkdir -p "$T/config/contexts" "$T/plain/.claude/plans"
printf '# research\n' > "$T/config/contexts/tls.md"; printf '# Plan\n' > "$T/plain/.claude/plans/tls.md"
export CLAUDE_CONFIG_DIR="$T/config"
find_files "no repository, a plan in the folder" 0 "$T/plain" tls
is "no repository, a plan in the folder" PLAN "$T/plain/.claude/plans/tls.md"
is "no repository, another configuration folder" CONTEXT "$T/config/contexts/tls.md"
mkdir -p "$T/plain/.claude/contexts"; printf '# old\n' > "$T/plain/.claude/contexts/tls.md"
find_files "no repository, an old research file in the folder" 0 "$T/plain" tls
is "no repository, the configuration folder comes first" CONTEXT "$T/config/contexts/tls.md"
mkdir -p "$T/bare"; ln -s "$T/config" "$T/config link"
for conf in "$T/config" "$T/config/" "$T/config link"; do
    CLAUDE_CONFIG_DIR=$conf
    find_files "the research file of $conf" 0 "$T/bare" "$T/config/contexts/tls.md"
    is "the research file of $conf" PLAN ""; is "the research file of $conf" ROOT "$T/bare"
    is "the research file of $conf" CONTEXT "$T/config/contexts/tls.md"
done
find_files "that research file, a plan in the folder" 0 "$T/plain" "$T/config/contexts/tls.md"
is "that research file, a plan in the folder" PLAN "$T/plain/.claude/plans/tls.md"
is "that research file, a plan in the folder" CONTEXT "$T/config/contexts/tls.md"
mkdir -p "$T/other/contexts"; printf '# Plan\n' > "$T/other/contexts/tls.md"
find_files "a contexts folder of nobody" 0 "$T/bare" "$T/other/contexts/tls.md"
is "a contexts folder of nobody: the file is the plan" PLAN "$T/other/contexts/tls.md"
unset CLAUDE_CONFIG_DIR

# --- usage, and an argument that is never run --------------------------------
find_files "no argument" 2 "$R"
find_files "two arguments" 2 "$R" pay two
find_files "empty argument" 2 "$R" ""
find_files "an option" 2 "$R" --help
find_files "a path that is not Markdown" 2 "$R" ../../etc/passwd
find_files "two lines" 2 "$R" "$(printf 'pay\nPLAN=/x')"
# shellcheck disable=SC2016  # the text must reach the script as it is
find_files "shell text" 3 "$R" 'x'\''; touch INJECTED; $(touch INJECTED)'
check "shell text: nothing is run" "" "$(find "$T" -name INJECTED)"

echo "artifacts: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
