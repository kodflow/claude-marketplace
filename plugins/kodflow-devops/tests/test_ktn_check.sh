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
# macOS: TMPDIR ends in a slash and /var is a link, the script prints neither
BOX="$(cd "$BOX" && pwd -P)"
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
    "version "*) [ "${STUB_VERSION:-}" = hang ] && sleep 30
        [ "${STUB_VERSION:-}" = crash ] && { echo "panic: boom"; exit 2; }
        echo "${STUB_VERSION:-ktn-linter version 1.54.0}" ;;
    "upgrade --check") echo "Checking for updates..."; [ "${STUB_UPGRADE:-}" = hang ] && sleep 30
        echo "${STUB_UPGRADE:-Already up to date: 1.54.0}"; exit "${STUB_UPGRADE_RC:-0}" ;;
    "license status")
        case "${STUB_LICENSE:-}" in
            hang) sleep 30 ;;
            crash) echo "panic: boom"; exit 2 ;;
            late) echo "Status:  valid (verified today)"; sleep 30 ;;
            unenrolled) echo "No licence on this machine (/x)."; echo 'Run `ktn-linter license create` to enrol.'; exit 0 ;;
        esac
        if [ "${STUB_LICENSE:-valid}" = valid ]; then echo "Status:  valid (verified today)"
        else echo "Status:  absent"; echo "Reason:  no licence on this machine"; echo 'Run `ktn-linter license create` to enrol.'; fi
        exit 0 ;;
    "hook doctor")
        case "${STUB_DOCTOR:-0}" in
            0) echo '{"ok":true,"defects":[],"hosts":[{"host":"claude","installed":true,"entries":[]}]}'; exit 0 ;;
            1) echo '{"ok":false,"defects":[{"code":"missing_entry"}],"hosts":[]}'; exit 1 ;;
            unreadable) echo '{"ok":false,"defects":[{"code":"unreadable_file","message":"cannot read it"}],"hosts":[]}'; exit 1 ;;
            crash) echo "panic: boom"; exit 90 ;;
            hang) sleep 30 ;;
            *) echo "unknown command"; exit 40 ;;
        esac ;;
    "daemon status")
        case "${STUB_DAEMON:-0}" in
            0) echo '{"code":0,"level":"healthy","degraded":[],"detail":"ok"}'; exit 0 ;;
            hang) sleep 30; exit 0 ;;
            crash) echo "panic: boom"; exit 2 ;;
            mute) exit 0 ;;
            *) echo '{"code":1,"level":"lease-free","degraded":[],"detail":"no user daemon runs"}'; exit 1 ;;
        esac ;;
esac
STUB
cat > "$BIN/claude" <<'STUB'
#!/bin/sh
if [ "$1 $2" = "mcp get" ]; then
    [ "${STUB_MCP:-1}" = 1 ] && { printf 'ktn-linter:\n  Status: %s\n' "${STUB_STATUS:-✔ Connected}"; exit 0; }
    # like a probe that starts the server it tests
    [ "$STUB_MCP" = child ] && { sleep 31.7 & echo $! > "$STUB_PIDS"; sleep 31.7; }
    [ "$STUB_MCP" = crash ] && { echo "Segmentation fault"; exit 139; }
    [ "$STUB_MCP" = error ] && { echo "Error: cannot read the configuration"; exit 1; }
    echo 'No MCP server named "ktn-linter".'; exit 1
fi
STUB
mkdir -p "$BOX/ktnbin"; mv "$BIN/ktn-linter" "$BOX/ktnbin/ktn-linter"; printf '#!/bin/sh\n' > "$BOX/ktnbin/ktn-hook"
chmod +x "$BIN"/* "$BOX/ktnbin"/*
# jq may live elsewhere (Homebrew): it alone is added, not its folder
mkdir -p "$BOX/tools"; printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v jq)" > "$BOX/tools/jq"; chmod +x "$BOX/tools/jq"
BASEPATH="$BOX/tools:/usr/bin:/bin"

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
run "$BIN" "$PROJ" STUB_MCP=0
is "no server is offered before the licence is known" "$(ids) $(q .mcp.waiting_for_licence)" "binary true"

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
is "hook install is the action" "$(q '.actions[]|.id+" "+.run')" "hooks auto"
for state in unreadable crash hang; do
    run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DOCTOR="$state"
    is "hook doctor, $state: told, nothing is installed" "$(q '.actions[]|.id+" "+.run')" "hooks tell"
done

echo "a newer release"
run "$BOX/ktnbin:$BIN" "$PROJ" "STUB_UPGRADE=Update available: 1.60.0"
is "the binary is upgraded" "$(ids)" "binary"

echo "the upgrade check fails"
run "$BOX/ktnbin:$BIN" "$PROJ" "STUB_UPGRADE=Error: dial tcp: no such host" STUB_UPGRADE_RC=1
is "offline: no upgrade" "$(ids) $(q .binary.outdated) $RC" " false 0"
is "offline: a warning with the text" "$(q '.warnings[0]|test("upgrade check failed.*no such host")')" "true"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_UPGRADE=hang
is "a silent check: no upgrade" "$(ids) $(q .binary.outdated)" " false"

echo "a version that cannot be read may be a dev build"
for state in hang crash; do
    run "$BOX/ktnbin:$BIN" "$PROJ" STUB_VERSION="$state" "STUB_UPGRADE=Update available: 1.60.0" STUB_DOCTOR=40
    is "version, $state: told, no upgrade" "$(q '.actions[]|.id+" "+.run') $(q .binary.version) $RC" "binary tell null 1"
done

echo "a server that is declared and not usable"
run "$BOX/ktnbin:$BIN" "$PROJ" "STUB_STATUS=⏸ Pending approval"
is "pending: told, exit 1" "$(q '.actions[]|.id+" "+.run+" "+.why') $RC" "mcp tell ⏸ Pending approval 1"
is "pending: registered, not connected" "$(q '"\(.mcp.registered) \(.mcp.connected)"')" "true false"
run "$BOX/ktnbin:$BIN" "$PROJ" "STUB_STATUS=✘ Failed to connect"
is "failed: told" "$(ids)" "mcp"

echo "a probe that times out leaves no process"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_MCP=child STUB_PIDS="$BOX/pids"
is "the probe is told, never taken for an absent server" "$(q '.actions[]|.id+" "+.run')" "mcp tell"
sleep 0.3
is "its child is gone" "$(kill -0 "$(cat "$BOX/pids")" 2>/dev/null && echo alive || echo gone)" "gone"
is "nothing is printed on the side" "$(cat "$BOX/err.txt")" ""

echo "a probe of the MCP server that fails says nothing of its registration"
for state in crash error; do
    run "$BOX/ktnbin:$BIN" "$PROJ" STUB_MCP="$state"
    is "mcp get, $state: told, no server is offered" "$(q '.actions[]|.id+" "+.run') $(q .mcp.registered) $(q .mcp.waiting_for_licence)" "mcp tell null false"
done

echo "a licence that cannot be read is not an absent one"
for state in hang crash late; do
    run "$BOX/ktnbin:$BIN" "$PROJ" STUB_LICENSE="$state" STUB_MCP=0
    is "license status, $state: told as not read, no server is offered" \
        "$(q '[.actions[]|.id+" "+.run+" "+.command+" "+(.why|test("could not be read")|tostring)]|join(",")') $(q .license.status)" \
        "license tell ktn-linter license status true null"
done
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_LICENSE=unenrolled
# shellcheck disable=SC2016
is "no licence, in the words of the current release: enrolment is told" "$(q '.actions[]|.command+" "+(.why|test("not valid")|tostring)')" 'Run `ktn-linter license create` to enrol. true'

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
is "it is told, nothing is started" "$(q '.actions[]|.id+" "+.run+" "+.command')" "daemon tell ktn-linter daemon status"
for state in crash mute; do
    run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DAEMON="$state"
    is "daemon status, $state: told, nothing is started" "$(q '.actions[]|.id+" "+.run') $RC" "daemon tell 1"
done

echo "a daemon that is unhealthy"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DAEMON=1
is "its own words are the reason" "$(q '.actions[0].why')" "no user daemon runs"
is "daemon ensure is the action" "$(q '.actions[]|.id+" "+.run+" "+.command')" "daemon auto ktn-linter daemon ensure"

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
printf 'phases:\n  enabled: [structual, 12, 3]\n' > "$PROJ/.ktn-linter.yaml"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DAEMON=0
is "an unknown alias and a number out of range are named" "$(q '.phases.problems|sort|join(",")') $(q '.phases.active|join(",")') $RC" "invalid-alias,out-of-range 3 1"
printf 'phases:\n  disabled: [10]\n' > "$PROJ/.ktn-linter.yaml"
run "$BOX/ktnbin:$BIN" "$PROJ" STUB_DAEMON=0
is "under disabled too" "$(q '.phases.problems|join(",")') $RC" "out-of-range 1"
printf 'phases:\n  enabled: ["*"]\n' > "$PROJ/.ktn-linter.yaml"
mkdir -p "$BOX/three"; : > "$BOX/three/3"
(cd "$BOX/three" && env PATH="$BOX/ktnbin:$BIN:$BASEPATH" bash "$CHECK" --root "$PROJ") > "$BOX/out.json"
is "a star is an unknown alias, not a file of the folder" "$(q '.phases.problems|join(",")') $(q '.phases.active|length')" "invalid-alias 0"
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
env PATH="$BOX/ktnbin:$BIN:$BASEPATH" STUB_MCP=0 bash "$CHECK" --root "$NOGO" --confirmed > "$BOX/out.json"; RC=$?
is "confirmed by the user: phases and mcp are read, go stays false" "$(q '"\(.go) \(.phases.folder) "')$(ids) $RC" "false $NOGO mcp 1"

echo "one root for every step"
mkdir -p "$PROJ/other"; printf '#!/bin/sh\necho "fatal: detected dubious ownership" >&2\nexit 128\n' > "$BIN/git"; chmod +x "$BIN/git"
run "$BOX/ktnbin:$BIN" "$PROJ/other"
is "from a subfolder where git refuses to answer: the project" "$(q .root) $(q .phases.folder)" "$PROJ $PROJ"
rm -f "$BIN/git"

echo "Go files that do not make a Go project"
GEN="$BOX/gen"; git init -q "$GEN"
mkdir -p "$GEN/dist/x" "$GEN/a/build" "$GEN/out"; printf 'out/\n' > "$GEN/.gitignore"
for f in dist/x/g.go a/build/g.go out/g.go; do printf 'package x\n' > "$GEN/$f"; done
run "$BOX/ktnbin:$BIN" "$GEN"
is "generated and ignored code only: exit 3" "$RC" "3"

echo "the uninstall block of SKILL.md"
awk '/^```bash$/ { on = 1; next } /^```$/ { on = 0 } on' "$ROOT/skills/ktn/SKILL.md" | sed "s#<root>#$BOX/mcp#g" > "$BOX/block.sh"
mkdir -p "$BOX/mcp" "$BOX/elsewhere"
printf '// mine\n{"mcpServers":{"ktn-linter":{},"a":{}}}\n' > "$BOX/mcp/mcp.json"; cp "$BOX/mcp/mcp.json" "$BOX/before"
printf '{"mcpServers":{"ktn-linter":{},"a":{"command":"x"}}}' > "$BOX/elsewhere/real.json"; chmod 640 "$BOX/elsewhere/real.json"
ln -s ../elsewhere/real.json "$BOX/mcp/.mcp.json"
echo mine > "$BOX/elsewhere/real.json.new"
bash "$BOX/block.sh" > "$BOX/block.out" 2>&1
is "a file of the user beside it stays" "$(cat "$BOX/elsewhere/real.json.new")" "mine"
is "a file jq cannot read stays as it is" "$(cmp -s "$BOX/before" "$BOX/mcp/mcp.json" && echo same)" "same"
is "and is named" "$(grep -c 'NOT CHANGED.*mcp/mcp.json' "$BOX/block.out")" "1"
is "the other server stays, behind the link" "$(jq -c .mcpServers "$BOX/elsewhere/real.json")" '{"a":{"command":"x"}}'
is "the link and the mode too" "$([ -L "$BOX/mcp/.mcp.json" ] && find "$BOX/elsewhere" -name real.json -perm 640 | wc -l | tr -d ' ')" "1"
is "no file is left over" "$(find "$BOX/mcp" "$BOX/elsewhere" -type f | wc -l | tr -d ' ')" "3"

echo "the install block of install.md"
awk '/^```bash$/ { on = 1; next } /^```$/ { on = 0 } on' "$ROOT/skills/ktn/install.md" > "$BOX/install.sh"
DL="$BOX/dl"; mkdir -p "$DL/bin" "$DL/new" "$DL/target"
for f in ktn-linter ktn-hook; do printf '#!/bin/sh\necho new\n' > "$DL/new/$f"; done
tar -czf "$DL/a.tar.gz" -C "$DL/new" ktn-linter ktn-hook
cat > "$DL/bin/curl" <<'STUB'
#!/bin/sh
case "$2" in
    *latest) echo '{"tag_name":"v9"}' ;;
    *checksums.txt) for a in linux_amd64 linux_arm64 darwin_amd64 darwin_arm64; do
        echo "$( (sha256sum "$DL/a.tar.gz" 2>/dev/null || shasum -a 256 "$DL/a.tar.gz") | awk '{print $1}')  ktn-linter_$a.tar.gz"; done > "$4" ;;
    *) cp "$DL/a.tar.gz" "$4" ;;
esac
STUB
# shellcheck disable=SC2016
printf '#!/bin/sh\ncase "$*" in *"${FAIL_ON:-none}") exit 1 ;; esac\nexec /bin/%s "$@"\n' mv > "$DL/bin/mv"
# shellcheck disable=SC2016
printf '#!/bin/sh\ncase "$*" in *"${FAIL_CP:-none}") exit 1 ;; esac\nexec /bin/%s "$@"\n' cp > "$DL/bin/cp"
chmod +x "$DL/bin"/* "$DL/new"/*
old_pair() { rm -rf "$DL/target"; mkdir "$DL/target"; for f in ktn-linter ktn-hook; do printf '#!/bin/sh\necho old\n' > "$DL/target/$f"; chmod 755 "$DL/target/$f"; done; }
install() { env PATH="$DL/bin:$DL/target:$BASEPATH" DL="$DL" "$@" bash "$BOX/install.sh" > "$BOX/install.out" 2>&1 </dev/null; RC=$?; }
pair() { echo "$("$DL/target/ktn-linter") $("$DL/target/ktn-hook") $(find "$DL/target" -mindepth 1 | wc -l | tr -d ' ')"; }
if [ "$(uname -s)" = Linux ] || [ "$(uname -s)" = Darwin ]; then
    old_pair; install A=1
    is "both binaries are replaced" "$RC $(pair)" "0 new new 2"
    old_pair; install FAIL_ON=target/ktn-hook
    is "the second one cannot be put in place: the old pair is back" "$RC $(pair)" "1 old old 2"
    is "and it is said" "$(grep -c 'INSTALL FAILED: the previous state is back' "$BOX/install.out")" "1"
    old_pair; install FAIL_CP=/ktn-hook
    is "a copy that fails changes nothing" "$RC $(pair)" "1 old old 2"
fi

echo "usage"
run "$BIN" "$BOX/does-not-exist"
is "a missing folder is exit 2" "$RC" "2"
run "$BIN" "$PROJ" --nothing
bash "$CHECK" --nothing >/dev/null 2>&1; is "an unknown flag is exit 2" "$?" "2"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
