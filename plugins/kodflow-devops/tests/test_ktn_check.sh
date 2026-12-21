#!/usr/bin/env bash
# test_ktn_check.sh — skills/ktn/scripts/ktn-check.sh against a stub ktn-linter.
#
# The stub answers from environment variables; nothing real is read or written.
# HOME is a throwaway folder and CLAUDE_CONFIG_DIR is unset.
#
#   ./tests/test_ktn_check.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHECK="$ROOT/skills/ktn/scripts/ktn-check.sh"

PASS=0
FAIL=0
ok() { printf '  ok    %s\n' "$1"; PASS=$((PASS + 1)); }
ko() { printf '  FAIL  %s\n        %s\n' "$1" "$2"; FAIL=$((FAIL + 1)); }
is() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1" "expected [$3], got [$2]"; fi; }

BOX="$(mktemp -d "${TMPDIR:-/tmp}/ktn-check-tests.XXXXXX")"
trap 'rm -rf -- "$BOX"' EXIT INT TERM
unset CLAUDE_CONFIG_DIR
export HOME="$BOX/home"; mkdir -p "$HOME"

# A Go project, and a folder with no Go in it
PROJ="$BOX/proj"; mkdir -p "$PROJ/.git"; printf 'module x\n' > "$PROJ/go.mod"
NOGO="$BOX/nogo"; mkdir -p "$NOGO/.git"

# The stub binaries
BIN="$BOX/bin"; mkdir -p "$BIN"
cat > "$BIN/ktn-linter" <<'STUB'
#!/bin/sh
case "$1 $2" in
    "version "*) echo "${STUB_VERSION:-ktn-linter version 1.54.0}" ;;
    "upgrade --check") echo "Checking for updates..."; echo "${STUB_UPGRADE:-Already up to date: 1.54.0}" ;;
    "license status")
        if [ "${STUB_LICENSE:-valid}" = valid ]; then echo "Status:  valid (verified today)"
        else echo "Status:  absent"; echo "Reason:  no licence on this machine"; echo 'Run `ktn-linter license create` to enrol.'; fi
        exit 0 ;;
    "hook doctor")
        case "${STUB_DOCTOR:-0}" in
            0) echo '{"ok":true,"defects":[],"hosts":[{"host":"claude","installed":true,"entries":[]}]}'; exit 0 ;;
            1) echo '{"ok":false,"defects":[{"code":"missing_entry"}],"hosts":[]}'; exit 1 ;;
            *) echo "unknown command"; exit 40 ;;
        esac ;;
    "daemon status")
        case "${STUB_DAEMON:-0}" in
            0) echo '{"code":0,"level":"healthy","degraded":[],"detail":"ok"}'; exit 0 ;;
            hang) sleep 30; exit 0 ;;
            *) echo '{"code":1,"level":"lease-free","degraded":[],"detail":"no user daemon runs"}'; exit 1 ;;
        esac ;;
esac
STUB
cat > "$BIN/claude" <<'STUB'
#!/bin/sh
if [ "$1 $2" = "mcp get" ]; then
    if [ "${STUB_MCP:-1}" = 1 ]; then echo "ktn-linter: connected"; exit 0; fi
    echo 'No MCP server named "ktn-linter".'; exit 1
fi
STUB
mkdir -p "$BOX/ktnbin"; mv "$BIN/ktn-linter" "$BOX/ktnbin/ktn-linter"; printf '#!/bin/sh\n' > "$BOX/ktnbin/ktn-hook"
chmod +x "$BIN"/* "$BOX/ktnbin"/*
BASEPATH="/usr/bin:/bin"

# run <path-dirs> <project> [env...] -> JSON in $BOX/out.json, exit in $RC
run() {
    local dirs="$1" proj="$2"; shift 2
    env PATH="$dirs:$BASEPATH" KTN_CHECK_TIMEOUT=2 "$@" bash "$CHECK" --root "$proj" > "$BOX/out.json" 2> "$BOX/err.txt"
    RC=$?
}
q() { jq -r "$1" "$BOX/out.json"; }
ids() { jq -r '[.actions[].id]|join(",")' "$BOX/out.json"; }

echo "a healthy stack (the daemon answers)"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DAEMON=0
is "exit 0" "$RC" "0"
is "no action" "$(ids)" ""
is "the binary version is read" "$(q .binary.version)" "ktn-linter version 1.54.0"
is "the hook client is found beside the binary" "$(q .binary.hook_client)" "present"
is "the phases default to 1-7" "$(q '.phases.active|join(",")')" "1,2,3,4,5,6,7"
is "Claude Code knows the MCP server" "$(q .mcp.registered)" "true"

echo "no binary"
run "$BIN" "$PROJ"
is "exit 1" "$RC" "1"
is "the action is the install recipe" "$(ids)" "binary"
is "nothing else is run" "$(q '.hooks')" "null"

echo "a dev build"
run "$BOX/ktnbin:$BIN" "$PROJ" "STUB_VERSION=ktn-linter version dev" STUB_DOCTOR=40
is "dev is flagged" "$(q .binary.dev)" "true"
is "no upgrade is offered over it" "$(ids)" ""
is "a warning says so" "$(q '.warnings|length')" "2"

echo "hook doctor exits 40 (a binary that predates hook install)"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DOCTOR=40
is "the binary is upgraded first" "$(ids)" "binary"
is "the exit code is kept" "$(q .hooks.exit)" "40"

echo "hook doctor reports defects"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DOCTOR=1
is "hook install is the action" "$(ids)" "hooks"

echo "a newer release"
run "$BOX/ktnbin:$BIN" "$PROJ" "STUB_UPGRADE=Update available: 1.60.0"
is "the binary is upgraded" "$(ids)" "binary"

echo "no licence"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_LICENSE=none STUB_MCP=0
is "the licence is told, never run" "$(q '[.actions[]|select(.id=="license")|.run]|join(",")')" "tell"
# shellcheck disable=SC2016
is "the licence action is the one license status printed" "$(q '.license.action')" 'Run `ktn-linter license create` to enrol.'
is "mcp install waits for the licence" "$(q .mcp.waiting_for_licence)" "true"
is "no mcp action" "$(q '[.actions[]|select(.id=="mcp")]|length')" "0"

echo "the MCP server is unknown to Claude Code"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_MCP=0
is "the action is claude mcp add, after a yes" "$(q '[.actions[]|select(.id=="mcp")|.run+" "+.command]|join(",")')" \
    "ask claude mcp add ktn-linter --scope user -- ktn-linter serve"
mkdir -p "$HOME/.claude"; printf '{"mcpServers":{"ktn-linter":{"command":"ktn-linter"}}}' > "$HOME/.claude/mcp.json"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_MCP=0
is "a server declared in the super-claude file needs no action" "$(q '[.actions[]|select(.id=="mcp")]|length')" "0"
is "and says where it comes from" "$(q .mcp.via_super_claude)" "true"
rm -f "$HOME/.claude/mcp.json"

echo "a silent daemon"
START=$(date +%s)
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DAEMON=hang
END=$(date +%s)
is "the probe is bounded" "$([ $((END - START)) -lt 10 ] && echo bounded)" "bounded"
is "daemon ensure is the action" "$(ids)" "daemon"

echo "a daemon that is unhealthy"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DAEMON=1
is "its own words are the reason" "$(q '.actions[0].why')" "no user daemon runs"

echo "the phase file"
printf 'version: 1\nphases:\n  enabled: [1, structural, 3]\nreview_scope: full\n' > "$PROJ/.ktn-linter.yaml"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DAEMON=0
is "an inline list with an alias" "$(q '.phases.active|join(",")')" "1,3"
is "review_scope is read" "$(q .phases.scope)" "full"
is "from the file" "$(q .phases.scope_source)" "yaml"
printf 'phases:\n  disabled:\n    - 6\n    - comment\n' > "$PROJ/.ktn-linter.yaml"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DAEMON=0
is "disabled removes from 1-7" "$(q '.phases.active|join(",")')" "1,2,3,4,5"
printf 'phases:\n  enabled: [1]\n  disabled: [2]\nmax_phase: 3\nreview_scope: difff\n' > "$PROJ/.ktn-linter.yaml"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DAEMON=0
is "problems are named" "$(q '.phases.problems|sort|join(",")')" "invalid-review-scope,legacy-max-phase,mutex-violation"
is "a phase problem is drift" "$RC" "1"
rm -f "$PROJ/.ktn-linter.yaml"
mkdir -p "$PROJ/sub/deep"
run "$BOX/ktnbin:$BIN" "$PROJ/sub/deep" STUB_DAEMON=0
is "the phase file sits beside the nearest go.mod" "$(q .phases.folder)" "$PROJ"

echo "not a Go project"
run "$BOX/ktnbin:$BIN" "$NOGO" STUB_DAEMON=0
is "exit 3" "$RC" "3"
is "go is false" "$(q .go)" "false"
is "phases and mcp are not applicable" "$(q '[.phases,.mcp]|map(.==null)|all')" "true"
is "the machine-level state is still reported" "$(q .hooks.ok)" "true"

echo "usage"
run "$BIN" "$BOX/does-not-exist"
is "a missing folder is exit 2" "$RC" "2"
run "$BIN" "$PROJ" --nothing
bash "$CHECK" --nothing >/dev/null 2>&1; is "an unknown flag is exit 2" "$?" "2"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
