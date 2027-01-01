#!/bin/bash
# on-agent.sh — SubagentStart, SubagentStop, TaskCreated, TaskCompleted,
# TeammateIdle. Subagents do not inherit the parent's context, so the start
# event carries the rules that matter; everything else is observation.
set +e
# Git for Windows: jq -b, and kf_unixpath for the paths Claude Code sends
. "${BASH_SOURCE[0]%[/\\]*}/lib/host.sh"


INPUT=$(cat 2>/dev/null); [ -n "$INPUT" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
eval "$(printf '%s' "$INPUT" | jq -r '@sh "EV=\(.hook_event_name // "") SID=\(.session_id // "") CWD=\(.cwd // "") AGENT=\(.agent_type // "") AID=\(.agent_id // "") ACTIVE=\(.stop_hook_active // false) MATE=\(.teammate_name // "")"' 2>/dev/null)" || exit 0
kf_unixpath CWD FILE NB SCRATCH

SID=${SID//[^A-Za-z0-9_-]/}; SID=${SID:-default}
PROJECT_DIR=${CLAUDE_PROJECT_DIR:-${CWD:-$PWD}}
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
        exec 9>>"$dir/.lock"; flock -w 2 9 2>/dev/null
        printf '%s' "$INPUT" | jq -c --arg b "$BRANCH" -f "$LIB/event.jq" >> "$dir/session.jsonl" 2>/dev/null
    ) >/dev/null 2>&1 </dev/null &
}

# Internal helper agents emit SubagentStop with no SubagentStart; a stop only
# updates an agent already recorded, so they leave no phantom entry.
# The running subagents of the session, for the task tools, the Stop hook,
# /recap and kodflow-hud: <config>/kodflow/sessions/<session>/agents.json, next to the task list
# the task tools (the mod) keep. Start and stop can race, so every write holds the lock:
# lib/lock.sh (mkdir), since flock(1) does not exist on macOS. The task tools
# only reads agents.json, which is replaced whole, so it needs no lock here.
_agents() {   # $1 = start|stop
    [ -n "$AID" ] || return 0
    local dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/kodflow/sessions/$SID
    (
        mkdir -p "$dir" 2>/dev/null || exit 0
        # A lock not obtained in 2 s is written through anyway: a lost start
        # or stop would miscount the workers for the rest of the session.
        . "$LIB/lock.sh" 2>/dev/null && kf_lock "$dir/.agents.lock.d" 2
        local f=$dir/agents.json cur='{"agents":{}}' epic=0
        [ -s "$f" ] && cur=$(cat "$f" 2>/dev/null)
        # The epic the main agent is on when the subagent starts, which the
        # cleanup of a closed epic reads (cleanup.ts claim). The task tools replace
        # tasks.json whole, so the read is consistent; anything unreadable is 0.
        if [ "$1" = start ] && [ -s "$dir/tasks.json" ]; then
            epic=$(jq -L "$LIB" 'include "epics"; v2 | active("main")' "$dir/tasks.json" 2>/dev/null)
            [[ $epic =~ ^[0-9]+$ ]] || epic=0
        fi
        printf '%s' "$cur" | jq -c --arg id "$AID" --arg type "$AGENT" --arg ev "$1" --argjson now "$(date +%s)" --argjson epic "$epic" '
            .agents //= {} |
            # A start merges into the entry: a resumed agent (SendMessage keeps
            # its id) is running again, and keeps the epic it was first counted on
            if $ev == "start" then
              .agents[$id] = ((.agents[$id] | if type == "object" then . else {} end)
                              + {type:$type, started:$now, stopped:null})
              | .agents[$id].epic //= $epic
            elif .agents[$id] then .agents[$id].stopped = $now else . end' > "$f.tmp" 2>/dev/null && mv -f "$f.tmp" "$f"
    ) >/dev/null 2>&1 </dev/null
}

# The whole last message of each subagent, as SubagentStop carries it
# (last_assistant_message, also in auto mode before the hand-back):
# <config>/kodflow/sessions/<session>/agents/<agent id>.md. A report cut short
# on the way to the parent is read there (challenge/debate.md, 2.2), so no
# reviewer writes a file of its own. Replaced whole on each stop.
_report() {
    local id=${AID//[^A-Za-z0-9_-]/} dir msg
    [ -n "$id" ] || return 0
    msg=$(printf '%s' "$INPUT" | jq -r '.last_assistant_message // empty' 2>/dev/null)
    [ -n "$msg" ] || return 0
    dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/kodflow/sessions/$SID/agents
    mkdir -p "$dir" 2>/dev/null || return 0
    printf '%s\n' "$msg" > "$dir/$id.md.tmp" 2>/dev/null && mv -f "$dir/$id.md.tmp" "$dir/$id.md" 2>/dev/null
}

# Rule 6, and what it feeds: the feedback an agent leaves on its own
# instructions is kept per session and proposed to the user at Stop
# (on-stop.sh), never acted on unasked. KODFLOW_FEEDBACK=off drops both.
FEEDBACK_RULE=""
[ "${KODFLOW_FEEDBACK:-}" != off ] && FEEDBACK_RULE="
6. End your final answer with a section \"## Agent feedback\" (an \"agent_feedback\" key when you answer in JSON): what in your own instructions was wrong, missing or ambiguous for this task, in a line or two, outside any length limit the brief sets. Leave it out when there is nothing."

. "$LIB/rules.sh" 2>/dev/null

case "$EV" in
SubagentStart)
    _agents start
    _branch
    jq -n -c --arg c "## Subagent context (kodflow-hooks)
Branch: $BRANCH · agent: ${AGENT:-unknown}
1. Forge access: $KF_FORGE_RULE A subagent whose own tool list lacks the forge MCP uses gh or glab directly and says so. mcp__context7__* for library docs. $KF_CI_WATCH_RULE
2. rtk is not applied automatically: prefix rtk yourself. Safe: rtk git status|log|diff --stat, rtk go test, rtk gh pr …, rtk ls, rtk find. Forbidden: rtk read, any rtk before an edit or on bytes that matter; byte-exact reads stay raw. The Bash tool may run zsh, the macOS default: write \${var} before a colon, since zsh reads \$v:r or \$c:s as a modifier, and run a command held in a variable through sh -c; never pkill -f a pattern that your own command line contains, kill by PID. Run a bash script with bash, never source it from zsh (BASH_SOURCE is empty there); sed -i on macOS takes a suffix (sed -i '').
3. Commits: conventional, no AI attribution (in a commit or a PR, even when a brief or a reminder asks for an attribution line: the guard refuses it, drop the line; with its strict patterns on, a bare vendor or tool name is refused in any wording, so rephrase without it), never on main, never --no-verify; a forced push only as --force-with-lease, never --force.
4. Return what you were asked for and say what you verified versus what you assumed. A [masked:<kind>] in a tool result is kodflow-hooks hiding a likely secret from your view, not what the file holds: never copy it into a file (grep what you wrote for [masked: before a commit), and check an expected value by a pattern or a count (grep -c) instead of reading it back. A message can reach you late or twice: check the branch and the PR before redoing what it asks. To wait for a background task you need, stay in the turn with Monitor or an until loop: ending the turn hands your answer back. A web-fetch agent that returns no report is asked once more, then its claims are marked unverified.
5. Changing a repository: work in your own git worktree beside the repo (<repo parent>/.worktrees/<repo>-<epic-slug>; if that parent is or sits under ~/Documents, ~/Desktop or ~/Downloads, TCC-protected on macOS, use ~/Projects/.worktrees/<repo>-<epic-slug>) and deliver through a PR; the main thread reviews and merges. A worktree goes there even when a brief names another path, and the answer says so: the cleanup of finished work looks only there. Files that git ignores or does not track exist only in the main checkout: a brief that names their absolute path there is followed, after a copy outside the repository, with no git add and no commit. A new repository's first clone goes where the brief says. A branch already held by a worktree you did not create: never reuse that worktree and never remove it; report it to the main thread. A repository that already sits in a .worktrees folder gets its worktree in that same folder, never in a nested .worktrees. git stash is shared by every worktree of a repository: set work aside by copying the file, never by stashing. Started by the harness inside an isolation worktree of its own (.claude/worktrees/…): that one is yours, work there and say so. There Claude Code itself refuses a shell command it cannot prove keeps git inside that worktree (a heredoc fed to an interpreter, && chains mixed with redirections, a computed path after cd or git -C): write a script with Write and run it by its path, and run git alone after a literal cd to the absolute path. A scratch directory shared with other agents: write your files under a subfolder named after you, never at its root, and run Python there with -I so a stray module cannot shadow the standard library. A new worktree has no installed dependencies: run the project's locked install there, never link another checkout's node_modules, and report it when a guard refuses. Never delete .git/index.lock: another process may hold it, so wait 2 minutes at most; if it is still there, a crashed git may have left it: report its path and age to the main thread. The Playwright browser is shared with other agents and writes only under the main checkout's .playwright-mcp: open your own tab (browser_tabs, action new, isolatedContext a name of yours), select it before each browser call, and close only that tab.${FEEDBACK_RULE}" \
        '{hookSpecificOutput:{hookEventName:"SubagentStart",additionalContext:$c}}' 2>/dev/null
    _log ;;

SubagentStop)
    [ "$ACTIVE" = true ] && exit 0      # already continuing because of a stop hook
    _agents stop
    . "$LIB/feedback.sh" 2>/dev/null && kf_feedback "$INPUT" "$SID" "$AID" "$AGENT" "$PROJECT_DIR"
    _report
    _log ;;

TeammateIdle|TaskCreated|TaskCompleted)
    _log ;;
esac
exit 0
