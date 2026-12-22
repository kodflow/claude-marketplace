#!/bin/bash
# test_print.sh — the typed commands on-user.sh answers itself
# (UserPromptExpansion, lib/print.sh): what is printed, what still goes to
# Claude, and where the kodflow-workflow plugin is found.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
SH_BIN=${HOOK_SHELL:-bash}
unset CLAUDE_CONFIG_DIR CLAUDE_PROJECT_DIR KODFLOW_PRINT KODFLOW_LANG
export HOME=$T/home; mkdir -p "$HOME/.claude/plugins" "$T/proj" "$T/tmp"
pass=0 fail=0
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); printf 'FAIL %s\n%s\n' "$1" "$(printf '%s' "${2:-}" | head -c 600)"; }
check() { if [ "$2" = yes ]; then ok; else bad "$1" "${3:-}"; fi; }

HOOK=$ROOT/plugins/kodflow-hooks/hooks/scripts/on-user.sh
VIEW=$ROOT/plugins/kodflow-workflow/skills/flow/scripts/flow-view.sh
run() { # command args → OUT (the hook's stdout), TXT (the reason)
    OUT=$(jq -n -c --arg n "$1" --arg a "$2" --arg cwd "$T/proj" '{session_id:"s1", hook_event_name:"UserPromptExpansion",
        cwd:$cwd, expansion_type:"slash_command", command_name:$n, command_args:$a, command_source:"plugin", prompt:"/\($n) \($a)"}' \
        | TMPDIR=$T/tmp "$SH_BIN" "$HOOK" 2>/dev/null); RC=$?
    TXT=$(printf '%s' "$OUT" | jq -r 'select(.decision == "block") | .reason' 2>/dev/null)
}
# An empty text would be found in anything.
holds() { [ -n "$1" ] || { echo no; return; }; case "$TXT" in *"$1"*) echo yes ;; *) echo no ;; esac; }
# Functions, not a case inside "$( )": bash 3.2 cannot parse that one.
lacks() { case "$TXT" in *"$1"*) echo no ;; *) echo yes ;; esac; }
view() { # the stored text, empty when the script fails
    local o; o=$(bash "$VIEW" "$@") && printf '%s' "$o"
}
silent() { # name command args: nothing printed, the skill runs
    run "$2" "$3"; check "$1" "$([ -z "$OUT" ] && [ "$RC" = 0 ] && echo yes)" "$OUT"
}

W=kodflow-workflow
for v in "|map" "--path|path" "--artifacts|artifacts" "--hooks|hooks" "--agents|agents"; do
    run $W:flow "${v%%|*}"
    check "flow ${v%%|*} is printed as stored" "$(holds "$(view "${v##*|}")")" "$OUT"
done
run $W:flow "--ascii  --path"; check "--ascii in either order" "$(holds "$(view path --ascii)")" "$OUT"
run $W:flow plan;              check "a card" "$(holds "## /plan")" "$OUT"
check "the text says Claude did not see it" "$(holds "KODFLOW_PRINT=off")" "$TXT"
KODFLOW_LANG=fr; export KODFLOW_LANG; run $W:flow plan; unset KODFLOW_LANG
check "in French too" "$(holds "Claude n'a pas été appelé")" "$TXT"

run $W:flow --help;    check "a help given as a table" "$(holds '| `--artifacts` |')" "$OUT"
check "the help table alone" "$([ "$(lacks '## ')" = yes ] && lacks '```')" "$TXT"
run $W:challenge --help; check "a help given as a block" "$(holds "this help")" "$OUT"
check "the help block without its fence" "$(lacks '```')" "$TXT"
for s in "$ROOT"/plugins/kodflow-workflow/skills/*/SKILL.md; do
    grep -Eq '^\| *`--help` *\||^## --help$|`--help`.*print this table' "$s" || continue
    n=$(basename "$(dirname "$s")"); run "$W:$n" --help
    check "$n --help is printed" "$([ "$(printf '%s\n' "$TXT" | wc -l)" -gt 5 ] && echo yes)" "$OUT"
done

run $W:plan --help; check "a help table named by a sentence" "$(holds '| `--auto` |')" "$OUT"

# The message never reaches Claude: the triage cause UserPromptSubmit raised
# for it goes, the older ones stay, and what is said once is kept for later.
S=$HOME/.claude/kodflow/sessions/s1; mkdir -p "$S"
submit() {
    date +%s > "$S/mod-beat"
    # On stdin: Git Bash rewrites an argument that starts with / as a path.
    printf '%s' "$1" | jq -R -s -c --arg cwd "$T/proj" '{session_id:"s1", hook_event_name:"UserPromptSubmit", cwd:$cwd, prompt:.}' \
        | TMPDIR=$T/tmp "$SH_BIN" "$HOOK" 2>/dev/null
}
submit "/flow" >/dev/null
check "the prompt raises a triage cause" "$([ "$(grep -c '^prompt ' "$S/triage-pending")" = 1 ] && echo yes)"
run $W:flow ""; check "printing takes it back" "$([ ! -e "$S/triage-pending" ] && echo yes)" "$(cat "$S/triage-pending" 2>/dev/null)"
printf 'prompt 1-1-1\nresume\n' > "$S/triage-pending"; submit "/flow --path" >/dev/null; run $W:flow --path
check "an older cause stays" "$([ "$(cat "$S/triage-pending")" = "prompt 1-1-1
resume" ] && echo yes)" "$(cat "$S/triage-pending")"
printf 'prompt 1-1-1\n' > "$S/triage-pending"; submit "/flow" >/dev/null
mkdir "$S/.triage.lock.d" && ln -s 1.1 "$S/.triage.lock.d/owner"
run $W:flow ""
check "without the lock nothing is printed: Claude gets the message" "$([ -z "$OUT" ] && [ "$RC" = 0 ] && echo yes)" "$OUT"
check "without the lock no cause is rewritten" "$([ "$(grep -c '^prompt ' "$S/triage-pending")" = 2 ] && echo yes)" "$(cat "$S/triage-pending")"
rm -f "$S/.triage.lock.d/owner"; rmdir "$S/.triage.lock.d"
printf 'prompt 1-1-1\nresume\n' > "$S/triage-pending"
submit "/flow where do I start" >/dev/null; run $W:flow "where do I start"
check "a command left to Claude keeps its cause" "$([ "$(grep -c '^prompt ' "$S/triage-pending")" = 2 ] && echo yes)"
echo "kodflow cleanup: kept x" > "$S/cleanup-notices"
submit "/kodflow-workflow:plan --help" >/dev/null
check "a cleanup notice waits for the next prompt" "$([ -s "$S/cleanup-notices" ] && echo yes)"
check "which gets it" "$(submit "go on" | grep -q 'kept x' && echo yes)"
rm -rf "$S"

silent "free text goes to Claude"         $W:flow "where do I start"
silent "one unknown word goes to Claude"  $W:flow nosuchskill
silent "--check goes to Claude"           $W:flow --check
silent "--all is too long for a hook"     $W:flow --all
silent "two views go to Claude"           $W:flow "--path --hooks"
silent "--help with a request goes to Claude" $W:plan "add --help to the tool"
silent "a glob is not expanded"           $W:flow "*"
silent "another skill runs"               $W:plan "do it"
silent "another plugin is left alone"     kodflow-review:review --help
silent "a bare name is left alone"        flow ""
silent "no path out of the skills"        "$W:../../x" --help
silent "an unknown skill"                 $W:nosuch --help
KODFLOW_PRINT=off; export KODFLOW_PRINT
silent "KODFLOW_PRINT=off"                $W:flow ""
unset KODFLOW_PRINT

# The matcher keeps the hook off every other command.
check "the hook is wired on kodflow-workflow only" \
    "$(jq -r '.hooks.UserPromptExpansion | length == 1 and .[0].matcher == "^kodflow-workflow:" and (.[0].hooks[0].command | endswith("on-user.sh"))' \
        "$ROOT/plugins/kodflow-hooks/hooks/hooks.json" | sed 's/true/yes/')"

# Installed from the cache: each plugin at its revision, no sibling directory.
C=$T/cache/kodflow; mkdir -p "$C/kodflow-hooks/r1" "$C/$W/old/skills/flow" "$C/$W/new"
cp -R "$ROOT/plugins/kodflow-hooks/hooks" "$C/kodflow-hooks/r1/hooks"
cp -R "$ROOT/plugins/$W/skills" "$C/$W/new/skills"
: > "$C/$W/old/.orphaned_at"
HOOK=$C/kodflow-hooks/r1/hooks/scripts/on-user.sh
silent "kodflow-workflow not installed"   $W:flow ""
jq -n --arg o "$C/$W/old" --arg n "$C/$W/new" '{version:2, plugins:{"kodflow-workflow@kodflow":[{installPath:$o},{installPath:$n}]}}' \
    > "$HOME/.claude/plugins/installed_plugins.json"
run $W:flow --path; check "found through installed_plugins.json" "$(holds "$(view path)")" "$OUT"

printf 'print: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
