#!/usr/bin/env bash
# ktn-check.sh [--root DIR] [--confirmed] — read-only diagnostic of the ktn-linter stack.
#
# Prints ONE JSON object and writes nothing. Exit 0 healthy, 1 drift, 2 usage
# (or jq missing), 3 not a Go project. The skill runs the commands of
# `actions`; this script never does. --confirmed: the user wants the stack in a
# project without Go, so phases and mcp are read there too (`go` stays false).
#
# {root, go, binary{path,version,dev,legacy,hook_client,upgrade_check,outdated},
#  license{exit,status,reason,action}, phases{file,active,source,scope,scope_source,problems},
#  hooks{exit,...hook doctor --json}, daemon{exit,...daemon status --json},
#  mcp{registered,connected,status,via_super_claude,waiting_for_licence},
#  warnings[], actions[{id,run,command,why}]}
#
# `run` is "auto" (the skill runs it), "ask" (after the user's yes) or "tell"
# (said to the user, never run). A command's text is read, not its exit code,
# where the exit code lies: `license status` exits 0 without a licence. A probe
# that times out, crashes or gives no known answer is told, never repaired.
# Bash 3.2, BSD tools, jq. KTN_CHECK_TIMEOUT bounds each probe (default 20 s).
set -u

TIMEOUT="${KTN_CHECK_TIMEOUT:-20}"
ROOT_ARG=""
CONFIRMED=0

while [ $# -gt 0 ]; do
    case "$1" in
        --root) [ $# -ge 2 ] || { echo "ktn-check.sh: --root needs a folder" >&2; exit 2; }; ROOT_ARG="$2"; shift 2 ;;
        --confirmed) CONFIRMED=1; shift ;;
        -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "ktn-check.sh: unknown argument: $1" >&2; exit 2 ;;
    esac
done
command -v jq >/dev/null 2>&1 || { echo "ktn-check.sh: jq is required" >&2; exit 2; }
if [ -n "$ROOT_ARG" ] && [ ! -d "$ROOT_ARG" ]; then echo "ktn-check.sh: not a folder: $ROOT_ARG" >&2; exit 2; fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/ktn-check.XXXXXX") || exit 2
trap 'rm -rf "$WORK"' EXIT INT TERM

# end_group PID: stop what is left of the process group that PID leads
end_group() {
    kill -0 -- "-$1" 2>/dev/null || return 0
    kill -- "-$1" 2>/dev/null
    sleep 0.2
    kill -9 -- "-$1" 2>/dev/null
    return 0
}

# bounded SECONDS CMD... — output on stdout, the command's exit code (124 on timeout).
# Each probe leads a process group of its own (set -m), so that a server it
# starts to test it ends with it.
bounded() {
    local secs="$1" out pid killer rc
    shift
    out="$WORK/bounded.$$.$RANDOM"
    set -m
    "$@" >"$out" 2>&1 </dev/null &
    pid=$!
    ( sleep "$secs"; end_group "$pid" ) >/dev/null 2>&1 &
    killer=$!
    disown "$killer"        # bash 3.2 prints a line for a job that it sees killed
    wait "$pid" 2>/dev/null
    rc=$?
    set +m
    end_group "$killer"
    end_group "$pid"
    cat "$out"
    rm -f "$out"
    case "$rc" in 143|137) rc=124 ;; esac
    return "$rc"
}

# --- the project ------------------------------------------------------------
START="${ROOT_ARG:-$(pwd)}"
START=$(cd "$START" && pwd)
# The project: the git root. When git does not answer (no repository, or one
# owned by another user), the nearest folder that holds a .git, else START.
if ! WORKSPACE=$(git -C "$START" rev-parse --show-toplevel 2>/dev/null); then
    WORKSPACE="$START"
    while [ ! -e "$WORKSPACE/.git" ] && [ "$WORKSPACE" != "/" ]; do WORKSPACE=$(dirname "$WORKSPACE"); done
    [ -e "$WORKSPACE/.git" ] || WORKSPACE="$START"
fi

# The phase file sits beside the nearest go.mod or go.work at or above START
# (up to the git root), else at the project root.
GOMOD_DIR="$WORKSPACE"
GO_SIGNALS=0
d="$START"
while :; do
    if [ -f "$d/go.mod" ] || [ -f "$d/go.work" ]; then GOMOD_DIR="$d"; GO_SIGNALS=1; break; fi
    { [ "$d" = "$WORKSPACE" ] || [ -e "$d/.git" ] || [ "$d" = "/" ]; } && break
    d=$(dirname "$d")
done
# Git answers at any depth: the tracked files still on disk, then those not
# added yet. Where git does not answer, find looks four levels down.
go_files() {
    git -C "$WORKSPACE" ls-files -z "$@" -- go.mod '*/go.mod' go.work '*/go.work' '*.go' \
        ':(exclude,glob)**/vendor/**' ':(exclude,glob)**/node_modules/**' \
        ':(exclude,glob)**/build/**' ':(exclude,glob)**/dist/**' 2>/dev/null |
        while IFS= read -r -d '' f; do
            if [ -f "$WORKSPACE/$f" ]; then echo "$f"; break; fi
        done
}
if [ "$GO_SIGNALS" -eq 0 ]; then
    hit=$(go_files)
    [ -n "$hit" ] || hit=$(go_files --others --exclude-standard)
    [ -n "$hit" ] || git -C "$WORKSPACE" rev-parse --show-toplevel >/dev/null 2>&1 ||
        hit=$(find "$WORKSPACE" -mindepth 1 -maxdepth 4 \
        \( -name vendor -o -name node_modules -o -name .git -o -name dist -o -name build \) -prune -o \
        -type f \( -name go.mod -o -name go.work -o -name '*.go' \) -print 2>/dev/null | head -1)
    [ -n "$hit" ] && GO_SIGNALS=1
fi
if [ "$GO_SIGNALS" -eq 0 ]; then
    for marker in Gopkg.toml .golangci.yml .golangci.yaml BUILD.bazel WORKSPACE.bazel; do
        [ -e "$WORKSPACE/$marker" ] || continue
        case "$marker" in
            BUILD.bazel|WORKSPACE.bazel)
                grep -qE 'go_(library|binary|test|module)' "$WORKSPACE/$marker" 2>/dev/null || continue ;;
        esac
        GO_SIGNALS=1; break
    done
fi

GO=$([ "$GO_SIGNALS" -eq 1 ] && echo true || echo false)
[ "$CONFIRMED" -eq 0 ] || GO_SIGNALS=1

ACTIONS="$WORK/actions.ndjson"
WARNINGS="$WORK/warnings.txt"
: >"$ACTIONS"
: >"$WARNINGS"
# action ID RUN COMMAND WHY
action() { jq -nc --arg id "$1" --arg run "$2" --arg command "$3" --arg why "$4" \
    '{id:$id,run:$run,command:$command,why:$why}' >>"$ACTIONS"; }
warn() { printf '%s\n' "$1" >>"$WARNINGS"; }
clip() { head -c 600; }

# --- the binary -------------------------------------------------------------
BIN=$(command -v ktn-linter 2>/dev/null || true)
LEGACY=false
if [ -z "$BIN" ]; then
    LEGACY_BIN=$(command -v project-linter 2>/dev/null || true)
    [ -n "$LEGACY_BIN" ] && LEGACY=true
fi
VERSION=""; DEV=false; HOOK_CLIENT="absent"; UPGRADE_TEXT=""; OUTDATED=false
if [ -n "$BIN" ]; then
    VERSION=$(bounded "$TIMEOUT" "$BIN" version); VRC=$?
    if [ "$VRC" -eq 0 ]; then VERSION=$(printf '%s\n' "$VERSION" | head -1); else VERSION=""; fi
    case "$VERSION" in *dev*) DEV=true ;; esac
    p="$BIN"
    while [ -L "$p" ]; do
        t=$(readlink "$p")
        case "$t" in /*) p="$t" ;; *) p="$(dirname "$p")/$t" ;; esac
    done
    if [ -x "$(dirname "$p")/ktn-hook" ]; then HOOK_CLIENT="present"; else HOOK_CLIENT="missing"; fi
    if [ -z "$VERSION" ]; then
        action binary tell "ktn-linter version" "no version (exit $VRC): a dev build cannot be told from a release, so no upgrade"
    elif [ "$DEV" = false ]; then
        UPGRADE_TEXT=$(bounded "$TIMEOUT" "$BIN" upgrade --check); URC=$?
        UPGRADE_TEXT=$(printf '%s' "$UPGRADE_TEXT" | clip)
        if [ "$URC" -ne 0 ]; then
            warn "upgrade check failed (exit $URC): $(printf '%s' "$UPGRADE_TEXT" | tr '\n' ' ')"
        else
            case "$UPGRADE_TEXT" in
                *[Uu]p\ to\ date*|"") ;;
                *) OUTDATED=true ;;
            esac
        fi
    else
        warn "dev build of ktn-linter: no upgrade is offered over it"
    fi
fi

if [ -z "$BIN" ]; then
    action binary auto "read install.md" "ktn-linter is not installed (an old project-linter does not count)"
elif [ -n "$VERSION" ] && [ "$DEV" = false ] && { [ "$OUTDATED" = true ] || [ "$HOOK_CLIENT" = missing ]; }; then
    if [ "$HOOK_CLIENT" = missing ]; then why="ktn-hook is missing beside ktn-linter"; else why="a newer release exists"; fi
    action binary auto "ktn-linter upgrade" "$why"
fi

# --- the licence: its text is read, never its exit code ---------------------
LICENSE_JSON=null
LICENSE_VALID=false
if [ -n "$BIN" ]; then
    LTEXT=$(bounded "$TIMEOUT" "$BIN" license status); LRC=$?
    LSTATUS=$(printf '%s\n' "$LTEXT" | sed -n 's/^Status:[[:space:]]*//p' | head -1)
    LREASON=$(printf '%s\n' "$LTEXT" | sed -n 's/^Reason:[[:space:]]*//p' | head -1)
    LACTION=$(printf '%s\n' "$LTEXT" | grep -E 'Run `' | head -1)
    # Without a licence it prints no status, only what to run. 124 and more: a timeout or a crash.
    LICENSE_READ=true
    if [ "$LRC" -ge 124 ] || [ -z "$LSTATUS$LACTION" ]; then LICENSE_READ=false; fi
    case "$LSTATUS" in valid*) if [ "$LRC" -eq 0 ]; then LICENSE_VALID=true; else LICENSE_READ=false; fi ;; esac
    [ "$LICENSE_READ" = true ] || { LSTATUS=""; LREASON=""; LACTION=""; }
    LICENSE_JSON=$(jq -nc --argjson rc "$LRC" --arg s "$LSTATUS" --arg r "$LREASON" --arg a "$LACTION" \
        '{exit:$rc,status:(if $s=="" then null else $s end),reason:(if $r=="" then null else $r end),action:(if $a=="" then null else $a end)}')
    if [ "$LICENSE_READ" = false ]; then
        action license tell "ktn-linter license status" "the licence could not be read (exit $LRC): $(printf '%s' "$LTEXT" | clip)"
    elif [ "$LICENSE_VALID" = false ]; then
        action license tell "${LACTION:-ktn-linter license status}" "the licence is not valid: enrolment is the user's"
    fi
fi

# --- the phase file ----------------------------------------------------------
PHASES_JSON=null
if [ "$GO_SIGNALS" -eq 1 ]; then
    PFILE="$GOMOD_DIR/.ktn-linter.yaml"
    LEGACY_FILE=false
    if [ ! -f "$PFILE" ] && [ -f "$GOMOD_DIR/.project-linter.yaml" ]; then PFILE="$GOMOD_DIR/.project-linter.yaml"; LEGACY_FILE=true; fi
    ENABLED=""; DISABLED=""; HAS_E=0; HAS_D=0; MAXP=0; SCOPE=""
    if [ -f "$PFILE" ]; then
        while IFS="$(printf '\t')" read -r key value; do
            case "$key" in
                enabled) ENABLED="$value" ;;
                disabled) DISABLED="$value" ;;
                has_e) HAS_E="$value" ;;
                has_d) HAS_D="$value" ;;
                maxp) MAXP="$value" ;;
                scope) SCOPE="$value" ;;
            esac
        done <<EOF
$(awk '
            function tok(v,   n, a, i, t, out) {
                gsub(/[\[\]"'"'"']/, "", v); sub(/#.*/, "", v); n = split(v, a, ",")
                out = ""
                for (i = 1; i <= n; i++) { t = a[i]; gsub(/^[ \t]+|[ \t]+$/, "", t); if (t != "") out = out (out == "" ? "" : ",") tolower(t) }
                return out
            }
            /^[A-Za-z_]/ {
                key = $0; sub(/:.*/, "", key); val = $0; sub(/^[^:]*:[ \t]*/, "", val)
                inph = (key == "phases"); cur = ""
                if (key == "max_phase") maxp = 1
                if (key == "review_scope") { gsub(/["'"'"' \t]/, "", val); sub(/#.*/, "", val); scope = val }
                next
            }
            inph && /^[ \t]+(enabled|disabled):/ {
                k = $0; sub(/:.*/, "", k); gsub(/[ \t]/, "", k); cur = k
                v = $0; sub(/^[^:]*:[ \t]*/, "", v)
                if (k == "enabled") he = 1; else hd = 1
                t = tok(v)
                if (t != "") { if (k == "enabled") en = en (en == "" ? "" : ",") t; else di = di (di == "" ? "" : ",") t }
                next
            }
            inph && cur != "" && /^[ \t]*-[ \t]/ {
                v = $0; sub(/^[ \t]*-[ \t]*/, "", v); t = tok(v)
                if (t != "") { if (cur == "enabled") en = en (en == "" ? "" : ",") t; else di = di (di == "" ? "" : ",") t }
            }
            END {
                printf "enabled\t%s\ndisabled\t%s\nhas_e\t%d\nhas_d\t%d\nmaxp\t%d\nscope\t%s\n", en, di, he + 0, hd + 0, maxp + 0, scope
            }' "$PFILE")
EOF
    fi
    PROBLEMS=""
    addp() { PROBLEMS="$PROBLEMS $1"; }
    [ "$LEGACY_FILE" = true ] && addp legacy-file-name
    [ "$MAXP" -eq 1 ] && addp legacy-max-phase
    [ "$HAS_E" -eq 1 ] && [ "$HAS_D" -eq 1 ] && addp mutex-violation
    # Tokens to numbers, in NORM: addp must run in this shell, not in a $(...)
    norm() {
        local t n
        NORM=""
        set -f                  # a `*` of the file is a token, not the files of this folder
        for t in $(printf '%s' "$1" | tr ',' ' '); do
            case "$t" in
                [1-9]) n="$t" ;;
                structural) n=1 ;; signatures|signature) n=2 ;; logic) n=3 ;; performance|perf) n=4 ;;
                modern) n=5 ;; style) n=6 ;; comment|comments) n=7 ;; tests|test) n=8 ;; health) n=9 ;;
                [0-9]*) addp "out-of-range"; continue ;;
                *) addp "invalid-alias"; continue ;;
            esac
            NORM="$NORM $n"
        done
        set +f
    }
    norm "$ENABLED"; NE="$NORM"
    norm "$DISABLED"; ND="$NORM"
    if [ "$HAS_E" -eq 1 ]; then ACTIVE="$NE"
    elif [ "$HAS_D" -eq 1 ]; then
        ACTIVE=""
        for n in 1 2 3 4 5 6 7; do case " $ND " in *" $n "*) ;; *) ACTIVE="$ACTIVE $n" ;; esac; done
    else ACTIVE=" 1 2 3 4 5 6 7"; fi
    ACTIVE=$(printf '%s' "$ACTIVE" | tr ' ' '\n' | sort -un | tr '\n' ' ')
    SCOPE_SOURCE=yaml
    case "$SCOPE" in
        diff|full) ;;
        "") SCOPE="diff"; SCOPE_SOURCE="default" ;;
        *) addp invalid-review-scope; SCOPE="diff"; SCOPE_SOURCE="default" ;;
    esac
    PSOURCE=default
    if [ "$HAS_E" -eq 1 ] || [ "$HAS_D" -eq 1 ]; then PSOURCE=yaml; fi
    PHASES_JSON=$(jq -nc --arg file "$( [ -f "$PFILE" ] && echo "$PFILE" || echo "")" --arg active "$ACTIVE" \
        --arg source "$PSOURCE" --arg scope "$SCOPE" --arg ss "$SCOPE_SOURCE" --arg problems "$PROBLEMS" --arg dir "$GOMOD_DIR" \
        '{file:(if $file=="" then null else $file end), folder:$dir, active:($active|split(" ")|map(select(.!="")|tonumber)),
          source:$source, scope:$scope, scope_source:$ss, problems:($problems|split(" ")|map(select(.!="")))}')
fi

# --- hooks, daemon ------------------------------------------------------------
HOOKS_JSON=null
DAEMON_JSON=null
if [ -n "$BIN" ]; then
    HOUT=$(bounded "$TIMEOUT" "$BIN" hook doctor --json); HRC=$?
    if printf '%s' "$HOUT" | jq -e . >/dev/null 2>&1; then
        HOOKS_JSON=$(printf '%s' "$HOUT" | jq -c --argjson rc "$HRC" '{exit:$rc} + (if type=="object" then del(.hosts[]?.entries, .git) else {} end)')
    else
        HOOKS_JSON=$(jq -nc --argjson rc "$HRC" --arg t "$(printf '%s' "$HOUT" | clip)" '{exit:$rc,text:$t}')
    fi
    if [ "$HRC" -eq 40 ]; then
        [ -n "$VERSION" ] && [ "$DEV" = false ] && action binary auto "ktn-linter upgrade" "hook doctor exits 40: this binary predates hook install"
        [ "$DEV" = true ] && warn "hook doctor exits 40 on a dev build: it predates hook install"
    elif [ "$HRC" -ne 0 ]; then
        # `hook install` repairs neither a hooks path nor a file it cannot read,
        # and an answer that names no defect names no remedy.
        read_defects() { printf '%s' "$HOOKS_JSON" | jq -r "[.defects[]? | objects | select((.code == \"hooks_path\" or .code == \"unreadable_file\") == $1) | \"\(.code): \(.message // \"\")\"] | join(\"; \")" 2>/dev/null; }
        FIXABLE=$(read_defects false); UNFIXABLE=$(read_defects true)
        [ -z "$FIXABLE" ] || action hooks auto "ktn-linter hook install" "$FIXABLE"
        [ -z "$UNFIXABLE" ] || action hooks tell "ktn-linter hook doctor" "$UNFIXABLE"
        [ -n "$FIXABLE$UNFIXABLE" ] ||
            action hooks tell "ktn-linter hook doctor" "hook doctor exits $HRC: $(printf '%s' "$HOUT" | clip)"
    fi
    DOUT=$(bounded "$TIMEOUT" "$BIN" daemon status --json); DRC=$?
    if printf '%s' "$DOUT" | jq -e . >/dev/null 2>&1; then
        DAEMON_JSON=$(printf '%s' "$DOUT" | jq -c --argjson rc "$DRC" '{exit:$rc} + (if type=="object" then . else {} end)')
    else
        DAEMON_JSON=$(jq -nc --argjson rc "$DRC" --arg t "$(printf '%s' "$DOUT" | clip)" '{exit:$rc,text:$t}')
    fi
    # Only a report that names a level says how the daemon is
    if [ "$DRC" -ge 124 ] || ! printf '%s' "$DOUT" | jq -e 'type == "object" and ('"$DRC"' == 0 or (.level | type) == "string")' >/dev/null 2>&1; then
        action daemon tell "ktn-linter daemon status" "daemon status gave no report (exit $DRC): $(printf '%s' "$DOUT" | clip)"
    elif [ "$DRC" -ne 0 ]; then
        DWHY=$(printf '%s' "$DAEMON_JSON" | jq -r '.detail // .text // "the daemon is not healthy"')
        action daemon auto "ktn-linter daemon ensure" "$DWHY"
    fi
fi

# --- the MCP entry: judged by what Claude Code knows, not by a file ------------
MCP_JSON=null
if [ "$GO_SIGNALS" -eq 1 ]; then
    CONF="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
    VIA=false
    if [ -f "$CONF/mcp.json" ] && jq -e '(.mcpServers["ktn-linter"]? // .servers["ktn-linter"]?) != null' "$CONF/mcp.json" >/dev/null 2>&1; then VIA=true; fi
    REG=null; CONNECTED=null; MSTATUS=""
    if command -v claude >/dev/null 2>&1; then
        MSTATUS=$(bounded "$TIMEOUT" claude mcp get ktn-linter); MRC=$?
        MSTATUS=$(printf '%s' "$MSTATUS" | clip)
        # Absent only when it says so: a timeout or a crash leaves the registration unknown
        if [ "$MRC" -eq 0 ]; then REG=true
        else
            case "$MRC $MSTATUS" in
                124*) action mcp tell "claude mcp get ktn-linter" "no answer within $TIMEOUT s" ;;
                "1 "*[Nn]o\ MCP\ server*) REG=false ;;
                *) action mcp tell "claude mcp get ktn-linter" "no usable answer (exit $MRC): $MSTATUS" ;;
            esac
        fi
        # A server that is declared may still wait for an approval, or fail to start
        LINE=$(printf '%s\n' "$MSTATUS" | sed -n 's/^[[:space:]]*Status:[[:space:]]*//p' | head -1)
        if [ "$REG" = true ] && [ -n "$LINE" ]; then
            case "$LINE" in
                *[Nn]ot\ connected*) CONNECTED=false ;;
                *[Cc]onnected*) CONNECTED=true ;;
                *) CONNECTED=false ;;
            esac
            [ "$CONNECTED" = true ] || action mcp tell "claude mcp get ktn-linter" "$LINE"
        fi
    else
        warn "claude is not on PATH: the MCP registration cannot be judged"
    fi
    WAITING=false
    if [ "$REG" = false ] && [ "$VIA" = false ]; then
        if [ "$LICENSE_VALID" = true ]; then
            action mcp ask "claude mcp add ktn-linter --scope user -- ktn-linter serve" \
                "Claude Code does not know the ktn-linter server; ask first, then restart the session"
        else
            WAITING=true
        fi
    fi
    MCP_JSON=$(jq -nc --argjson reg "$REG" --argjson connected "$CONNECTED" --arg st "$MSTATUS" --argjson via "$VIA" --argjson waiting "$WAITING" \
        '{registered:$reg,connected:$connected,status:(if $st=="" then null else $st end),via_super_claude:$via,waiting_for_licence:$waiting}')
fi

# --- the report ---------------------------------------------------------------
BINARY_JSON=$(jq -nc --arg path "${BIN:-}" --arg v "$VERSION" --argjson dev "$DEV" --argjson legacy "$LEGACY" \
    --arg hc "$HOOK_CLIENT" --arg up "$UPGRADE_TEXT" --argjson out "$OUTDATED" \
    '{path:(if $path=="" then null else $path end),version:(if $v=="" then null else $v end),dev:$dev,legacy:$legacy,
      hook_client:$hc,upgrade_check:(if $up=="" then null else $up end),outdated:$out}')

jq -n --arg root "$WORKSPACE" --argjson go "$GO" \
    --argjson binary "$BINARY_JSON" --argjson license "$LICENSE_JSON" --argjson phases "$PHASES_JSON" \
    --argjson hooks "$HOOKS_JSON" --argjson daemon "$DAEMON_JSON" --argjson mcp "$MCP_JSON" \
    --rawfile warnings "$WARNINGS" --slurpfile actions "$ACTIONS" \
    '{root:$root,go:$go,binary:$binary,license:$license,phases:$phases,hooks:$hooks,daemon:$daemon,mcp:$mcp,
      warnings:($warnings|split("\n")|map(select(.!=""))),actions:$actions}'

if [ "$GO_SIGNALS" -eq 0 ]; then exit 3; fi
if [ -s "$ACTIONS" ] || printf '%s' "$PHASES_JSON" | jq -e '.problems|length>0' >/dev/null 2>&1; then exit 1; fi
exit 0
