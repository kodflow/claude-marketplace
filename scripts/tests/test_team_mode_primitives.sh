#!/usr/bin/env bash
# team-mode-primitives.sh: run as a script it prints the runtime mode, sourced
# it prints nothing and defines the functions. HOME is a throwaway folder.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
script="$root/plugins/kodflow-workflow/skills/_shared/scripts/team-mode-primitives.sh"
home="$(mktemp -d "${TMPDIR:-/tmp}/team-mode-test.XXXXXX")"
trap 'rm -rf "$home"' EXIT
pass=0
fail=0
check() {
  local name="$1"
  shift
  if "$@"; then pass=$((pass + 1)); echo "ok   $name"; else fail=$((fail + 1)); echo "FAIL $name"; fi
}
is_mode() { case "$1" in TEAMS_TMUX | TEAMS_INPROCESS | SUBAGENTS) return 0 ;; *) return 1 ;; esac; }
run_mode() { env -u CLAUDE_CONFIG_DIR -u CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS HOME="$home" bash "$script" 2>/dev/null; }
# shellcheck disable=SC2016
run_sourced() { env -u CLAUDE_CONFIG_DIR HOME="$home" bash -c '. "$1"; type detect_runtime_mode >/dev/null && echo defined' _ "$script" 2>/dev/null; }

out="$(run_mode)"
check "run as a script it prints one mode ($out)" is_mode "$out"
check "run as a script it prints one line" test "$(run_mode | wc -l | tr -d ' ')" = 1
check "teams switched off: SUBAGENTS" test "$out" = SUBAGENTS
check "sourced it prints only what the caller asks" test "$(run_sourced)" = defined

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
