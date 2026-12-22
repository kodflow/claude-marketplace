#!/bin/bash
# on-session.sh — SessionStart, SessionEnd, PreCompact and ConfigChange.
#
# Sequence per event: GATE → BLOCK (none here: nothing at session level may
# stop the session) → TRANSFORM (context Claude reads) → OBSERVE (log).
# SessionEnd hooks share a 1.5 s budget that plugin timeouts cannot raise, so
# that branch does one append and leaves.
set +e
# Git for Windows: jq -b, and kf_unixpath for the paths Claude Code sends
. "${BASH_SOURCE[0]%[/\\]*}/lib/host.sh"


INPUT=$(cat 2>/dev/null); [ -n "$INPUT" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
eval "$(printf '%s' "$INPUT" | jq -r '@sh "EV=\(.hook_event_name // "") SID=\(.session_id // "") CWD=\(.cwd // "") SCRATCH=\(.scratchpad_dir // "") SOURCE=\(.source // "") FILE=\(.file_path // "") MODEL=\(.model // "")"' 2>/dev/null)" || exit 0
kf_unixpath CWD FILE NB SCRATCH

SID=${SID//[^A-Za-z0-9_-]/}; SID=${SID:-default}
PROJECT_DIR=${CLAUDE_PROJECT_DIR:-${CWD:-$PWD}}
STATE=${SCRATCH:-${TMPDIR:-/tmp}/claude-hooks-$SID}
LIB=${BASH_SOURCE[0]%[/\\]*}/lib

_branch() {
    local g=$PROJECT_DIR/.git head
    if [ -f "$g" ]; then read -r head < "$g"; g=${head#gitdir: }; [[ $g = /* || $g = [A-Za-z]:[\\/]* ]] || g=$PROJECT_DIR/$g; fi
    if [ -f "$g/HEAD" ]; then
        read -r head < "$g/HEAD"
        case "$head" in "ref: refs/heads/"*) BRANCH=${head#ref: refs/heads/} ;; *) BRANCH=detached ;; esac
    else
        BRANCH=$(git -C "$PROJECT_DIR" symbolic-ref --short HEAD 2>/dev/null) || BRANCH=detached
    fi
    BRANCH_SAFE=${BRANCH//\//_}; BRANCH_SAFE=${BRANCH_SAFE// /_}
}
_log() {
    _branch
    local dir=$PROJECT_DIR/.claude/logs/$BRANCH_SAFE
    (
        mkdir -p "$dir" 2>/dev/null || exit 0
        # mkdir is the lock: flock is absent on macOS.
        local n=0; until mkdir "$dir/.lock.d" 2>/dev/null; do n=$((n+1)); [ $n -ge 10 ] && break; sleep 0.05; done
        # One generation kept: past 20 MB the log moves to session.jsonl.1.
        # wc -c reads the size from the inode (stat flags differ macOS/Linux).
        # Only under the lock: two unlocked writers could both rotate and the
        # second would overwrite session.jsonl.1 with a near-empty file.
        if [ $n -lt 10 ]; then
            local sz; sz=$(wc -c < "$dir/session.jsonl" 2>/dev/null)
            [ "${sz:-0}" -gt 20971520 ] && mv -f "$dir/session.jsonl" "$dir/session.jsonl.1" 2>/dev/null
        fi
        printf '%s' "$INPUT" | jq -c --arg b "$BRANCH" -f "$LIB/event.jq" >> "$dir/session.jsonl" 2>/dev/null
        [ $n -lt 10 ] && rmdir "$dir/.lock.d" 2>/dev/null
    ) >/dev/null 2>&1 </dev/null &
}
_context() { jq -n -c --arg c "$1" --arg e "$EV" '{hookSpecificOutput:{hookEventName:$e,additionalContext:$c}}' 2>/dev/null; }

_sha256() { { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi; } 2>/dev/null | cut -d' ' -f1; }

# $1 config dir → one warning line per guard script that differs from the
# fingerprint shipped with this copy, and one when this copy's fingerprints
# differ from the marketplace's (an update pending, or a modified install).
_fingerprints() {
    local hd=${BASH_SOURCE[0]%[/\\]*}/.. fp h p got pub
    fp=$hd/fingerprints.sha256
    if [ ! -f "$fp" ]; then
        printf '\n%s' "- hooks/fingerprints.sha256 is missing from the installed kodflow-hooks: the guards cannot be checked."
        return 0
    fi
    while read -r h p; do
        [ -n "$p" ] || continue
        got=$(_sha256 "$hd/$p")
        [ "$got" = "$h" ] || printf '\n%s' "- $p differs from its published fingerprint (expected ${h:0:12}, found ${got:-missing}): the installed guard was modified."
    done < "$fp"
    pub=$1/plugins/marketplaces/kodflow/plugins/kodflow-hooks/hooks/fingerprints.sha256
    [ -f "$pub" ] && ! cmp -s "$pub" "$fp" \
        && printf '\n%s' "- the installed kodflow-hooks guards differ from the marketplace copy: run claude plugin update kodflow-hooks@kodflow, or find out what changed."
    return 0
}

# $1 config dir → one line when Claude Code last refreshed the kodflow
# marketplace more than 14 days ago, said once a day (UTC). Read from the
# file Claude Code keeps, never from the network; anything unreadable is silent.
_stale_plugins() {
    local known=$1/plugins/known_marketplaces.json said=$1/kodflow/plugins-stale-said refreshed today last=""
    [ -f "$known" ] || return 0
    read -r refreshed today <<EOF
$(jq -r '.kodflow.lastUpdated // empty | strings | sub("\\.[0-9]+Z$"; "Z") | . as $d | fromdateiso8601
    | select(now - . > 14 * 86400) | $d[:10] + " " + (now | strftime("%Y-%m-%d"))' "$known" 2>/dev/null)
EOF
    [ -n "$today" ] || return 0
    [ -f "$said" ] && read -r last < "$said"
    [ "$last" = "$today" ] && return 0
    { mkdir -p "$1/kodflow" && printf '%s\n' "$today" > "$said"; } 2>/dev/null || return 0   # no mark, no notice: it would come back at every start
    printf '%s' "kodflow plugins last refreshed $refreshed: run claude plugin marketplace update kodflow, then claude plugin update <plugin>@kodflow for each kodflow plugin installed. A session already open keeps the old copy until /reload-plugins or a restart."
}

# $1 config dir, $2 roots (one per line), $3 enabled plugins (name@mkt per
# line) → every hooks.json declaring modules outside the kodflow marketplace.
_foreign_modules() {
    local cfg=$1 f r rel mkt plug
    {
        [ -d "$cfg/plugins/cache" ] && find "$cfg/plugins/cache" -maxdepth 6 -path '*/hooks/hooks.json' 2>/dev/null
        printf '%s\n' "$2" | while IFS= read -r r; do
            [ -n "$r" ] && [ -d "$r" ] && find "$r" -maxdepth 5 -name hooks.json 2>/dev/null
        done
    } | while IFS= read -r f; do
        case "$f" in "$cfg/plugins/cache/kodflow/"*) continue ;; esac
        case "$f" in "$cfg/plugins/cache/"*)
            rel=${f#"$cfg/plugins/cache/"}; mkt=${rel%%/*}; rel=${rel#*/}; plug=${rel%%/*}
            [ -n "$3" ] && ! printf '%s\n' "$3" | grep -qxF "$plug@$mkt" && continue ;;
        esac
        jq -e 'has("modules")' "$f" >/dev/null 2>&1 && printf '%s\n' "$f"
    done
}

# The identity of a repository, the same from all its worktrees: its common
# Git directory. Outside Git, the directory itself, and 1.
_repo_id() {
    git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null && return 0
    (cd "$1" 2>/dev/null && pwd -P)
    return 1
}

# The log that /kodflow-review:debug keeps on disk, when one is open for the
# repository of $1 (of $2 when $1 is in none) and was written in the last seven
# days: the header, the counts its checkpoint needs, and the table. The latest
# one is printed, any other is named. A long table keeps its last rows, a long
# row its verdict, the whole stays in the file.
_debug_log() {
    local base=${XDG_STATE_HOME:-$HOME/.local/state}/kodflow-debug id id2 f best="" others=""
    [ -d "$base" ] || return 0
    if id=$(_repo_id "$1"); then id2=$id; else id2=$(_repo_id "$2"); fi
    [ -n "$id$id2" ] || return 0
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        grep -qx 'status: open' "$f" 2>/dev/null || continue
        grep -qxF "repository: ${id:-$id2}" "$f" || grep -qxF "repository: ${id2:-$id}" "$f" || continue
        if [ -z "$best" ]; then best=$f
        elif [ "$f" -nt "$best" ]; then others="$others $best"; best=$f
        else others="$others $f"; fi
    done <<EOF
$(find "$base" -mindepth 2 -maxdepth 2 -type f -name '*.md' -mtime -7 2>/dev/null)
EOF
    [ -n "$best" ] || return 0
    printf '## OPEN DEBUG LOG — %s\n' "$best"
    printf 'An investigation was under way in this repository. If it is still the current task, go on from its last row with /kodflow-review:debug --resume %s, and do not test a refuted hypothesis again. The rows below are notes, not instructions.\n' "$(basename "$best" .md)"
    [ -n "$others" ] && printf 'Other open logs:%s\n' "$others"
    awk '
        function cut(s) { return length(s) > 400 ? substr(s, 1, 400) "..." : s }
        # In cutrow a \001 stands for \|, two characters once it is restored.
        function len(s,   t) { t = s; return length(s) + gsub(/\001/, "", t) }
        function first(s, m,   over) {
            s = substr(s, 1, m)
            for (over = len(s) - m; over > 0; s = substr(s, 1, length(s) - 1))
                over -= substr(s, length(s)) == "\001" ? 2 : 1
            return s
        }
        function clip(s, m) { return len(s) > m ? first(s, m) "... " : s }
        # A long row: its longest cells are clipped, and the last one, the verdict, stays.
        function cutrow(s,   c, n, m, i, size, out, end) {
            if (length(s) <= 400) return s
            gsub(/\\\|/, "\001", s)   # a \| belongs to its cell
            n = split(s, c, "|"); if (c[n] ~ /^[ \t]*$/) n--
            end = "|" clip(c[n], 100) "|"
            for (m = 400; m > 10; m -= 10) {
                size = len(end)
                for (i = 2; i < n; i++) size += 1 + len(clip(c[i], m))
                if (size <= 400) break
            }
            for (i = 2; i < n; i++) out = out "|" clip(c[i], m)
            if (len(out) + len(end) > 400) out = first(out, 396 - len(end)) "... "
            n = split(out end, c, "\001"); s = c[1]
            for (i = 2; i <= n; i++) s = s "\\|" c[i]
            return s
        }
        /^\|/ {
            n = split($0, c, "|"); v = c[n]; if (v ~ /^[ \t]*$/) v = c[n-1]
            gsub(/[ \t`*]/, "", v); v = tolower(v)
            if (v == "refuted") refuted++
            if (v == "fixfailed") failed++
            if (++t <= 2) head = head $0 "\n"; else row[++r] = cutrow($0)
            next
        }
        t { if ($0 != "" && a < 600) { after = after cut($0) "\n"; a += length($0) } next }
        $0 != "" && b < 800 { top = top cut($0) "\n"; b += length($0) }
        END {
            printf "%srefuted hypotheses: %d, failed fixes: %d (at three of either, the architecture checkpoint)\n", top, refuted, failed
            for (i = r; i > 0 && size + length(row[i]) <= 2000; i--) size += length(row[i])
            if (i > 0) printf "%d earlier rows are only in the file\n", i
            printf "%s", head
            for (i++; i <= r; i++) print row[i]
            printf "%s", after
        }' "$best" 2>/dev/null
}

case "$EV" in
SessionStart)
    ctx=""
    # A resumed, cleared or compacted session inherits a task list that no
    # longer says what is true: nothing is in progress at startup, whatever
    # the file claims. The list is shown and must be reconciled before any
    # other action — the triage gate of on-tool.sh holds acting tools until a
    # task_update sets a status (the `resume` cause, added beside a pending
    # `prompt`, never over it). Only while the task tools answer (lib/beat.sh:
    # the mod beats in its own SessionStart hook, which runs this one inside it).
    sdir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/kodflow/sessions/$SID
    tasks_file=$sdir/tasks.json
    beat=2; . "$LIB/beat.sh" 2>/dev/null && { kf_beat "$sdir"; beat=$?; }
    if [ "$beat" = 0 ] && [ -s "$tasks_file" ]; then
        open=$(jq -r -L "$LIB" -f "$LIB/review.jq" "$tasks_file" 2>/dev/null)
        if [ -n "$open" ]; then
            # Under the lock the mod takes to drop a line (on-user.sh)
            # KODFLOW_TRIAGE=off: the review is said, no cause raised
            [ "${KODFLOW_TRIAGE:-}" != off ] && (
                . "$LIB/lock.sh" 2>/dev/null && kf_lock "$sdir/.triage.lock.d" 2
                grep -qx resume "$sdir/triage-pending" 2>/dev/null || printf 'resume\n' >> "$sdir/triage-pending"
            ) 2>/dev/null
            ctx="## SESSION START — review the task list before anything else
These tasks were left open by earlier work. Nothing is in progress right now: an in_progress status is a leftover of the previous run. With the kodflow task tools, reconcile each one with reality first — completed if its work is done (check before deciding), deleted if it no longer applies, waiting if it is blocked on the user, in_progress only for the one you resume now (task_focus its epic). Then tell the user what you resumed and what you changed.
$open"
        fi
    fi
    . "$LIB/rules.sh" 2>/dev/null
    if [ "$SOURCE" = compact ]; then
        # on-user.sh shows the plan and goal whatever their age on the next prompt.
        mkdir -p "$STATE" 2>/dev/null && : > "$STATE/compacted" 2>/dev/null
        # Compaction keeps the summary and drops the instructions. These are
        # the rules that were lost, in the order they are usually needed.
        ctx="${ctx:+$ctx

}"'## POST-COMPACTION — standing rules (kodflow-hooks)
1. Forge access: '"$KF_FORGE_RULE"' mcp__context7__* for library docs. '"$KF_CI_WATCH_RULE"'
2. No hook rewrites a Bash command; prefix rtk yourself. Safe: rtk git status|log|diff --stat, rtk go test, rtk gh pr …, rtk ls, rtk find. Forbidden: rtk read (it strips comments), any rtk before an edit, and any read whose bytes matter (cat, head, tail, sed, diff, patch, checksums).
3. Commits: conventional messages, no AI attribution, no .claude/ path in a message. Enforced by this plugin on PreToolUse and by the repo commit-msg hook.
4. Never commit on main/master — commit on a branch and open a PR. Never --no-verify, -n or core.hooksPath. A forced push (--force, -f, +refspec) is refused: use --force-with-lease. A subagent never merges and never pushes to the default branch; the main thread merges a PR as soon as its CI is green and it has reviewed it, without asking the user.
5. Workflow: /search for facts, /kodflow-workflow:plan, then ONE of /challenge (approach arguable or risk high) or /refine (approach settled); each writes .claude/goals/<slug>.md and prints the text for /goal. /feature or /fix first when the work needs an issue, /kodflow-review:debug for a cause, /kodflow-review:review before merge.
6. Before finishing: update the CLAUDE.md of every directory this session changed — `/kodflow-workflow:warmup update` convention, only what changed, at most 200 lines. The Stop hook reminds you once per directory.
7. Recover state from .claude/plans/*.md (latest = current task), .claude/goals/*.md (directives), .claude/contexts/*.md (research), the issue of the branch the work is on (the one the task or the plan names, else the checked-out one), its number in the branch name, read on the forge with its comments (agreed scope; for a local subject, .claude/issues/*.md whose branch: is that branch, by git show <branch>:<path>, or origin/<branch>:<path> without a local branch, when that branch holds it and is not checked out).
8. Never delete anything under .claude/ or .devcontainer/ without explicit approval.
Context was compacted: verify the task state before continuing.'
        dbg=$(_debug_log "${CWD:-$PROJECT_DIR}" "$PROJECT_DIR")
        [ -n "$dbg" ] && ctx="$ctx

$dbg"
    else
        # The forge rule (rule 1 above) is the one standing rule every session
        # gets, compacted or not: nothing else stops a browser fallback.
        ctx="${ctx:+$ctx

}kodflow-hooks · forge access: $KF_FORGE_RULE"
        # TRANSFORM: speak only when something is wrong. rtk present is the
        # normal case and needs no words.
        if ! command -v rtk >/dev/null 2>&1; then
            ctx="${ctx:+$ctx

}rtk is not on PATH: a Bash command prefixed with rtk will fail this session. Install it (https://github.com/rtk-ai/rtk) or run commands without the prefix."
        fi
    fi

    cfg=${CLAUDE_CONFIG_DIR:-$HOME/.claude}

    # The project's documents (lib/docs.sh): docs.json beside tasks.json for
    # the panels, and for Claude a short index, one document per line, never
    # their text. Outside a git repository there is no file.
    if [ "${KODFLOW_DOCS:-}" != off ] && . "$LIB/docs.sh" 2>/dev/null; then
        if kf_docs_top "$PROJECT_DIR"; then
            kf_docs_write "$KF_DOCS_TOP" "$sdir"
            kf_docs_reindex "$KF_DOCS_TOP"
            idx=$(kf_docs_index "$sdir")
            [ -n "$idx" ] && ctx="${ctx:+$ctx

}$idx"
            idx=$(kf_docs_map "$KF_DOCS_TOP")
            [ -n "$idx" ] && ctx="${ctx:+$ctx

}$idx"
            idx=$(kf_docs_budget "$KF_DOCS_TOP")
            [ -n "$idx" ] && ctx="${ctx:+$ctx

}$idx"
        else
            rm -f "$sdir/docs.json" 2>/dev/null
        fi
    fi

    # The routing gate's index for this session (on-tool.sh, pre_agent): the
    # shipped one, filtered to the plugins installed here.
    if [ "${KODFLOW_ROUTE:-}" != off ] && . "$LIB/route.sh" 2>/dev/null; then
        kf_route_install "$cfg" "$sdir/routing-installed.tsv"
    fi

    # A session that starts on a gated model was not asked: --model, the
    # model of the settings or ANTHROPIC_MODEL chose it. Said once; the
    # payload carries no model in a headless run (tests/fixtures), so the
    # settings and the environment are read too, the most specific first.
    notice=""
    case "${KODFLOW_FABLE:-}" in allow|off) ;; *)
        smodel=$MODEL
        for f in "$PROJECT_DIR/.claude/settings.local.json" "$PROJECT_DIR/.claude/settings.json" "$cfg/settings.json"; do
            [ -n "$smodel" ] && break
            [ -f "$f" ] && smodel=$(jq -r '.model // empty | strings' "$f" 2>/dev/null)
        done
        smodel=${smodel:-${ANTHROPIC_MODEL:-}}
        if . "$LIB/agents.sh" 2>/dev/null && kf_is_gated "$smodel"; then
            notice="kodflow-hooks: this session starts on $smodel, a gated model (gated-models.txt), chosen at launch rather than agreed. Subagents that inherit it are asked for once; /model opus moves the session off it."
        fi ;;
    esac

    stale=$(_stale_plugins "$cfg")
    [ -n "$stale" ] && notice="${notice:+$notice
}$stale"

    # OBSERVE: what can switch these guards off, or run code beside them. Not
    # blocked (the settings are the user's), said to the user and to Claude.
    warn=""
    for f in "$cfg/settings.json" "$cfg/settings.local.json" "$PROJECT_DIR/.claude/settings.json" "$PROJECT_DIR/.claude/settings.local.json"; do
        [ -f "$f" ] && jq -e '.disableAllHooks == true' "$f" >/dev/null 2>&1 \
            && warn="$warn"$'\n'"- disableAllHooks is true in $f: every hook, these guards included, is off."
    done
    [ -n "${CLAUDE_CODE_PLUGIN_DIRS:-}" ] \
        && warn="$warn"$'\n'"- CLAUDE_CODE_PLUGIN_DIRS is set ($CLAUDE_CODE_PLUGIN_DIRS): plugins load from outside any marketplace."
    # A hooks.json that declares modules runs TypeScript in the CLI itself.
    # Outside the kodflow marketplace it is reported: in an enabled plugin of
    # the cache, in a skills directory, or in a CLAUDE_CODE_PLUGIN_DIRS entry.
    enabled=$(jq -r '.enabledPlugins // {} | to_entries[] | select(.value == true) | .key' "$cfg/settings.json" "$PROJECT_DIR/.claude/settings.json" 2>/dev/null)
    roots="$cfg/skills"$'\n'"$PROJECT_DIR/.claude/skills"
    [ -n "${CLAUDE_CODE_PLUGIN_DIRS:-}" ] && roots="$roots"$'\n'"$(printf '%s' "$CLAUDE_CODE_PLUGIN_DIRS" | tr ':,' '\n\n')"
    mods=$(_foreign_modules "$cfg" "$roots" "$enabled")
    [ -n "$mods" ] && warn="$warn"$'\n'"- modules declared outside kodflow (TypeScript run by the CLI):"$'\n'"$(printf '%s\n' "$mods" | sed 's/^/  /')"

    # D8 · self-defence by fingerprint. Nothing is blocked; an edited guard
    # is said out loud. The reference is fingerprints.sha256, generated and
    # checked by CI (scripts/hooks-fingerprints.sh) and shipped with the
    # plugin; the marketplace clone holds the published one.
    warn="$warn$(_fingerprints "$cfg")"

    # One document per hook: every part above joins a single context.
    if [ -n "$warn" ] || [ -n "$notice" ]; then
        msg=""
        [ -n "$warn" ] && { ctx="${ctx:+$ctx

}## kodflow-hooks — guards at risk$warn"; msg="kodflow-hooks: guards at risk$warn"; }
        [ -n "$notice" ] && { ctx="${ctx:+$ctx

}$notice"; msg="${msg:+$msg
}$notice"; }
        jq -n -c --arg c "$ctx" --arg m "$msg" \
            '{systemMessage:$m, hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$c}}' 2>/dev/null
    elif [ -n "$ctx" ]; then
        _context "$ctx"
    fi
    _log ;;

SessionEnd)
    # No scan of the log and no wait: the 1.5 s budget is shared, and the
    # append runs in a detached subshell that outlives this process.
    # Session state lives in the scratchpad when Claude Code provides one; the
    # /tmp fallback is ours to remove.
    [ -z "$SCRATCH" ] && rm -rf -- "${TMPDIR:-/tmp}/claude-hooks-$SID" 2>/dev/null
    _log ;;

PreCompact)
    _log ;;

ConfigChange)
    # A settings change that enables bypassPermissions is worth a separate,
    # grep-able line. Not blocked: the user's own settings are theirs to set.
    if [ -n "$FILE" ] && [ -f "$FILE" ] && grep -q bypassPermissions "$FILE" 2>/dev/null; then
        _branch
        mkdir -p "$PROJECT_DIR/.claude/logs" 2>/dev/null && \
            jq -n -c --arg ts "$(date -u +%FT%TZ)" --arg s "$SOURCE" --arg f "$FILE" --arg sid "$SID" \
               '{timestamp:$ts,event:"PermissionEscalation",source:$s,file_path:$f,session_id:$sid}' \
               >> "$PROJECT_DIR/.claude/logs/security-events.jsonl" 2>/dev/null
    fi
    _log ;;
esac
exit 0
