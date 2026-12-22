#!/bin/bash
# ============================================================================
# recap.sh - The session's work, as one JSON document, for /recap
# Usage: recap.sh state [<session-id>]
#        recap.sh watch [<session-id>] [<seconds>]
#        recap.sh seen  <session-id> [<rendered table>]   (else stdin)
# Exit 0 = answered · 2 = usage · 3 = jq missing
# ============================================================================
# /recap draws a table the user reads in ten seconds. The model must not
# reconstruct it from memory of the conversation: the task list and the
# subagents live in files kodflow-hooks writes, and this script reads them.
#
#   state  open epics and their open tasks (main agent only; an epic closed
#          with task_focus(close=true) and its tasks left out), who has
#          to act on each, the running subagents, and the branch, forge and
#          project of each one's worktree, so the skill can look up its PR or
#          MR and the CI. Kept short, since Claude Code cuts a long injected
#          output: an epic the table collapses gives a count, and a task leaves
#          out its empty fields. It becomes what `watch` compares against,
#          unless a watch is running: that one has not said its changes yet.
#   watch  for the Monitor tool: compares the state every <seconds> (30), and
#          every 5 minutes the requests the state names, read with gh or glab
#          (a script cannot call the forge MCP). Prints nothing while nothing
#          moves, else one line per change. Runs until it is stopped.
#   seen   reads the rendered table (third argument, else stdin) and
#          prints `new` or `same` against the previous call for this
#          session, then remembers it. A loop iteration with nothing new
#          prints one line, not the table.
#
# Files, under <config>/kodflow/sessions/<session>/ (<config> being
# CLAUDE_CONFIG_DIR or ~/.claude), all optional:
#   tasks.json      the kodflow-hooks task list, version 2 (v1 tolerated)
#   agents.json     subagents: {agents: {<id>: {type, started, stopped, epic}}}
#   worktrees.json  {agents: {<id>: {paths: [...]}}}
#   recap-last      written here: the fingerprint `seen` compares against
#   recap-rows      written here: the rows the user last saw, for `watch`
#   recap-requests  written here: the requests `watch` last read
#   recap-watch     written here: the process id of the running `watch`
#
# Read-only on every other file. Bash 3.2 (macOS /bin/bash) safe.
# ============================================================================

set -u

command -v jq >/dev/null 2>&1 || { echo '{"error":"jq not found"}'; exit 3; }

cmd="${1:-}"
sid="${2:-}"
table="${3:-}"
base="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/kodflow/sessions"

# An unsubstituted ${CLAUDE_SESSION_ID} (an older engine, a copy pasted by
# hand) arrives literally. Fall back on the session whose task list moved
# last: on a single-session machine it is this one, and `state` names it so
# the reader can tell.
case "$sid" in
    ''|*'$'*|*'{'*|*/*) sid="" ;;
esac
if [ -z "$sid" ] && [ -d "$base" ]; then
    # shellcheck disable=SC2012 # session ids are UUIDs; ls -t is the portable mtime sort
    newest="$(ls -t "$base"/*/tasks.json 2>/dev/null | head -1)"
    [ -n "$newest" ] && sid="$(basename "$(dirname "$newest")")"
fi
dir="$base/$sid"

json_or_empty() { # file -> its JSON on one line, or {} when absent or malformed
    local j=""
    [ -f "$1" ] && j="$(jq -c -s 'if length == 1 and .[0] then .[0] else {} end' "$1" 2>/dev/null)"
    [ -n "$j" ] || j='{}'
    printf '%s\n' "$j"
}

# A subagent whose session was killed never gets a stop time. Same rule as
# `live_ids` in kodflow-hooks lib/epics.jq: change both together.
# shellcheck disable=SC2016 # jq variables
live_def='def live($now): (.stopped == null) and ((.started | type) == "number") and .started >= $now - 43200;'

# Forge, host and project of a worktree's remote, tab-separated: the rules of
# _shared/scripts/detect-tracker.sh, every subgroup kept, the login dropped.
remote_of() {
    local url host path
    url="$(git -C "$1" remote get-url origin 2>/dev/null)"
    case "$url" in
        *://*) url="${url#*://}"; host="${url%%/*}"; path="${url#"$host"}"; path="${path#/}"
               host="${host##*@}"; host="${host%%:*}" ;;
        *:*)   host="${url%%:*}"; path="${url#*:}"; path="${path#/}"
               case "$host" in */*) host="" ;; *) host="${host##*@}" ;; esac ;;
        *)     host="" ;;
    esac
    [ -n "$host" ] || { printf 'none\t\t'; return 0; }
    path="${path%/}"; path="${path%.git}"
    case "$host" in
        github.com) printf 'github\t%s\t%s' "$host" "$path" ;;
        *gitlab*)   printf 'gitlab\t%s\t%s' "$host" "$path" ;;
        *)          printf 'unknown\t%s\t%s' "$host" "$path" ;;
    esac
}

state_json() {
    now="$(date +%s)"
    # Branch and remote of every running subagent's worktree: one TSV
    # line per path, joined into the JSON below.
    wt_tsv=""
    while IFS="$(printf '\t')" read -r agent path; do
        if [ -z "$agent" ] || [ ! -d "$path" ]; then continue; fi
        branch="$(git -C "$path" branch --show-current 2>/dev/null)"
        wt_tsv="${wt_tsv}${agent}	${path}	${branch}	$(remote_of "$path")
"
    done <<EOF
$({ json_or_empty "$dir/agents.json"; json_or_empty "$dir/worktrees.json"; } | jq -r -s --argjson now "$now" "$live_def"'
    (.[0].agents // {}) as $ag | (.[1].agents // {}) | to_entries[]
    | select(.value | type == "object") | .key as $a
    | select($ag[$a] | type == "object" and live($now))
    | (.value.paths // [])[] | select(type == "string") | "\($a)\t\(.)"' 2>/dev/null)
EOF

    # The files go through stdin: one argument holds 128 KiB at most on Linux.
    { json_or_empty "$dir/tasks.json"; json_or_empty "$dir/agents.json"; } | jq -c -s \
        --arg sid "$sid" --argjson now "$now" --arg wt "$wt_tsv" \
        --arg src "$([ -f "$dir/tasks.json" ] && echo files || echo none)" \
        "$live_def"'
    def obj: if type == "object" then . else {} end;
    def arr: if type == "array" then . else [] end;
    # GitHub PRs a description, or the whole of a cut title, names by URL or owner/repo#N, GitLab MRs by URL.
    def prs: [ (. // "") | tostring
               | (scan("github\\.com/([\\w.-]+/[\\w.-]+)/pull/([0-9]+)"),
                  scan("(?<![\\w/])([\\w.-]+/[\\w.-]+)#([0-9]+)"))
               | {repo: .[0], number: (.[1] | tonumber)} ]
             + [ (. // "") | tostring
               | scan("https?://(?:[^/\\s@]*@)?([\\w.-]+(?::[0-9]+)?)/([\\w./-]+?)/-/merge_requests/([0-9]+)")
               | {forge: "gitlab", host: .[0], repo: .[1], number: (.[2] | tonumber)} ] | unique;

    .[1] as $a | (.[0] | obj) as $t
    # v1 kept one epic per agent in a dict; only the main agent matters here.
    | ($t.epics | if type == "object"
                  then [to_entries[] | (.value | obj) + {agent: .key}]
                  else arr end
       | map(obj | select((.agent // "main") == "main" and (.id | type) == "number"))) as $all
    # closed_at a finite number above 0: closed (kodflow-hooks lib/epics.jq)
    | def closed: (.closed_at) as $c | ($c | type) == "number" and ($c | isinfinite | not) and $c > 0;
      [$all[] | select(closed) | .id] as $shut
    | [$all[] | select(closed | not)] as $epics
    | (($t.active | obj).main // ($t.epics | obj).main.id? // 0) as $active0
    | (if any($shut[]; . == $active0) then 0 else $active0 end) as $active
    | ($t.tasks | arr | map(obj | select((.agent // "main") == "main"))) as $every
    | [$every[] | (.epic // 0) as $e | select(any($shut[]; . == $e) | not)] as $tasks
    | ($a | obj | .agents | obj | to_entries | map(select(.value | type == "object"))) as $known
    | [$known[] | select(.value.stopped == null and (.value | live($now) | not))
       | {id: .key, type: (.value.type // "?")}] as $stale
    | ($known
       | map(select(.value | live($now))
             | {id: .key, type: (.value.type // "?"), epic: (.value.epic // 0),
                since_min: ((($now - (.value.started // $now)) / 60) | floor)})) as $running
    | ($wt | split("\n") | map(select(length > 0) | split("\t")
       | {agent: .[0], path: .[1], branch: .[2], forge: .[3], host: .[4], project: .[5],
          repo: (if .[3] == "github" then .[5] else "" end)})) as $wts
    # The worker_id is the identity when the task has one: another agent of
    # the same type is not the worker, and a stopped worker stays stopped.
    # The name stands in only for a task stored without it.
    | def holds($w; $wid; $agent):
        if $wid != "" then $agent.id == $wid else $agent.type == $w or $agent.id == $w end;
      def alive($w; $wid): any($running[] as $r | holds($w; $wid; $r); .);
      # settled: completed, or filed in a closed epic (a deleted task is gone)
      def done_ids: [$every[] | (.epic // 0) as $e | select(.status == "completed" or .status == "deleted" or any($shut[]; . == $e)) | .id | tostring];
      done_ids as $done
    | {
        session: $sid,
        source: $src,
        epics: [ $epics[] | .id as $id
                 | [$tasks[] | select((.epic // 0) == $id and .status != "deleted")] as $et
                 | select(any($et[]; .status != "completed") or ($id == $active and ($et | length) == 0))
                 | {id, title: (.title // ""), active: ($id == $active),
                    done: ([$et[] | select(.status == "completed")] | length),
                    total: ($et | length), touched: (.touched // 0)} ]
               | sort_by(-.touched),
        tasks: [ $tasks[]
                 | select(.status != "completed" and .status != "deleted")
                 | (.worker // "") as $w | (.worker_id // "") as $wid
                 | ([(.blockedBy // [])[] | tostring] - $done) as $waits_on
                 | {id: (.id | tostring), epic: (.epic // 0), subject: (.subject // ""),
                    status, parent: (.parent // null), ref: (.ref // null),
                    worker: (if $w == "" then null else $w end),
                    worker_alive: (if $w == "" then null else alive($w; $wid) end),
                    worker_stale: ($w != "" and .status == "in_progress" and (alive($w; $wid) | not)
                                   and any($stale[]; holds($w; $wid; .))),
                    waits_on: $waits_on,
                    prs: ([.full_subject, .description | . // "" | tostring] | join("\n") | prs),
                    who: (if .assignee == "human" or .status == "waiting" then "user" else "agent" end),
                    blocked: (($w != "" and (alive($w; $wid) | not) and .status == "in_progress")
                              or ($waits_on | length) > 0) } ],
        agents: [ $running[] | .id as $id | .type as $ty
                  | . + {task: (first($tasks[] | select(.status == "in_progress"
                                   and (.worker // "") != "" and holds(.worker; .worker_id // ""; {id: $id, type: $ty}))
                                   | .id | tostring) // null),
                         worktrees: [$wts[] | select(.agent == $id) | del(.agent)]} ],
        stale_agents: ($stale | length)
      }'
}

# The state as the skill reads it. An epic that is not active and whose open
# tasks are all `pending`, none of them the user's, is one row of the table: a
# count on the epic replaces its tasks, with how many of them wait on another
# task (`blocked`, absent when none). A task leaves out what is null, false or
# empty, `worker_alive` aside: false there means a stopped worker.
compact() {
    jq -c '([.epics[] | select(.active | not) | .id]) as $idle
        | (.tasks | group_by(.epic) | map(select(any(.[]; .status != "pending" or .who == "user") | not)
           | {epic: .[0].epic, n: length, b: (map(select(.blocked)) | length)} | select(.epic as $e | any($idle[]; . == $e)))) as $flat
        | .epics |= map(.id as $i | (first($flat[] | select(.epic == $i)) // null) as $f
                        | if $f then . + {pending: $f.n} + (if $f.b > 0 then {blocked: $f.b} else {} end) else . end)
        | .tasks |= map(select(.epic as $e | any($flat[]; .epic == $e) | not)
                        | with_entries(select(.key == "worker_alive" and .value == false
                                              or (.value | IN(null, false, []) | not))))'
}

watching() { # 0 when a watch of this session runs
    local p args; p="$(cat "$dir/recap-watch" 2>/dev/null)"
    case "$p" in ''|*[!0-9]*) return 1 ;; esac
    kill -0 "$p" 2>/dev/null || return 1
    # The number may have gone to another process since; without a ps that
    # takes these options, believe it.
    args="$(ps -p "$p" -o args= 2>/dev/null)" || return 0
    case "$args" in ''|*'recap.sh watch'*) return 0 ;; *) return 1 ;; esac
}

state() {
    local st; st="$(state_json)" || return 1
    printf '%s' "$st" | compact || return 1
    if [ -d "$dir" ] && ! watching; then
        printf '%s' "$st" | rows > "$dir/recap-rows" 2>/dev/null
        rm -f "$dir/recap-requests" 2>/dev/null
    fi
    return 0
}

# --- watch -----------------------------------------------------------------
# What the table shows, without what moves by itself (since_min, touched).
rows() {
    jq -c '
    def shown: (if .status == "in_progress" and .blocked and .worker_alive == false then "in_progress, worker stopped" else .status end)
        + (if (.waits_on | length) > 0 then ", waits on " + (.waits_on | map("#" + .) | join(" ")) else "" end);
    .epics as $ep
    | { tasks: [ .tasks[] | .epic as $e | (first($ep[] | select(.id == $e)) // {title: "", done: 0, total: 0}) as $x
                 | {id, state: shown, who: (if .who == "user" then "user" else "agent " + (.worker // "main") end),
                    subject, epic: $x.title} ],
        epics: [ $ep[] | {id, title, done, total, active} ],
        agents: ([.agents[] | select(.task == null) | .type] | group_by(.) | map({type: .[0], n: length})),
        counts: { user: ([.tasks[] | select(.who == "user")] | length),
                  blocked: ([.tasks[] | select(.blocked)] | length),
                  running: ([.tasks[] | select(.status == "in_progress" and (.blocked | not))] | length) } }'
}

# Two `rows` documents on stdin, old then new: one line per change, then the
# counts. Nothing when they are equal.
changes() {
    jq -r -s '
    .[0] as $o | .[1] as $n
    | def cut($k): gsub("[\\n\\r\\t]"; " ") | if length > $k then .[:$k - 1] + "…" else . end;
      def epic($t): (first($n.epics[] | select(.title == $t)) // null) as $e
        | if $e then " | \($e.title | cut(40)) \($e.done)/\($e.total)" elif $t != "" then " | \($t | cut(40))" else "" end;
      [ ($n.tasks[] | . as $t | (first($o.tasks[] | select(.id == $t.id)) // null) as $b
         | select($b != $t)
         | "RECAP #\(.id) \($b.state // "absent" | cut(60)) -> \(.state | cut(60)) | \(.who | cut(40))" + epic(.epic) + " | \(.subject | cut(60))"),
        ($o.tasks[] | . as $t | select(any($n.tasks[]; .id == $t.id) | not)
         | "RECAP #\(.id) \(.state | cut(60)) -> closed" + epic(.epic) + " | \(.subject | cut(60))"),
        ($n.epics[] | . as $e | (first($o.epics[] | select(.id == $e.id)) // null) as $b
         | select($b != $e)
         | "RECAP epic \(.title | cut(40)) \(.done)/\(.total)" + (if .active then " active" else "" end)),
        ($o.epics[] | . as $e | select(any($n.epics[]; .id == $e.id) | not) | "RECAP epic \(.title | cut(40)) closed"),
        ([$o.agents[].type, $n.agents[].type] | unique[] | . as $ty
         | (first($o.agents[] | select(.type == $ty) | .n) // 0) as $x
         | (first($n.agents[] | select(.type == $ty) | .n) // 0) as $y
         | select($x != $y) | "RECAP agents without a task: \($ty | cut(60)) \($x) -> \($y)")
      ] as $l
    | if ($l | length) == 0 then empty else
        $l[:12][],
        (if ($l | length) > 12 then "RECAP \(($l | length) - 12) more changes: type /kodflow-workflow:recap for the full table" else empty end),
        "RECAP counts: user \($n.counts.user), blocked \($n.counts.blocked), running \($n.counts.running)"
      end'
}

# One forge call, ten seconds at most. macOS ships no timeout(1).
limited() {
    if command -v timeout >/dev/null 2>&1; then timeout 10 "$@" </dev/null 2>/dev/null; return; fi
    "$@" </dev/null 2>/dev/null &
    local p=$! k rc
    ( sleep 10; kill "$p" ) >/dev/null 2>&1 &
    k=$!
    wait "$p"; rc=$?
    kill "$k" 2>/dev/null
    return "$rc"
}

# shellcheck disable=SC2016 # jq variables
ci_def='def github_ci: (.statusCheckRollup // []) as $c
    | if ($c | length) == 0 then "aucune"
      elif any($c[]; (.conclusion // .state // "") | IN("FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE")) then "rouge"
      elif any($c[]; (.status != null and .status != "COMPLETED") or ((.state // "") | IN("PENDING", "EXPECTED"))) then "en cours"
      else "vert" end;
  def gitlab_ci: (.head_pipeline.status // "none")
    | if . == "success" then "vert" elif IN("failed", "canceled") then "rouge"
      elif IN("none", "manual", "skipped") then "aucune" else "en cours" end;
  def line($n; $draft; $ci): "#\($n) \(if .state | ascii_downcase | IN("open", "opened") then (if $draft then "brouillon " else "" end) + $ci else .state | ascii_downcase end)";'

github_view() { # repo number
    local out
    out="$(limited gh pr view "$2" -R "$1" --json number,state,isDraft,statusCheckRollup)" || return
    printf '%s' "$out" | jq -r "$ci_def"' line(.number; .isDraft; github_ci)' 2>/dev/null
}
gitlab_view() { # host project number
    local out
    out="$(limited glab mr view "$3" -R "https://$1/$2" --output json)" || return
    printf '%s' "$out" | jq -r "$ci_def"' line(.iid; .draft; gitlab_ci)' 2>/dev/null
}

# The requests a state names, one line each: key<TAB>text, the key with its host:
# two forges can hold the same project and number. The text is `?`
# when the forge did not answer, `none` when the branch has no open request.
# A host whose call times out (124 from timeout(1), 143 from the kill) gets no
# other call in this round. A call that only fails does not count: a wrong
# number must not silence the other requests of its host.
requests() {
    printf '%s' "$1" | jq -r '
        [ (.agents[].worktrees[] | select((.forge | IN("github", "gitlab")) and .branch != "" and .project != "")
           | [.forge, .host, .project, "branch", .branch]),
          (.tasks[].prs[] | [.forge // "github", .host // "github.com", .repo, "number", (.number | tostring)]) ]
        | unique | .[:20][] | join("\u001f")' 2>/dev/null |
    { down=" "
    while IFS="$(printf '\037')" read -r forge host project kind ref; do
        got="" n="$ref" rc=0
        case "$down" in *" $host "*) printf '%s/%s %s %s\t?\n' "$host" "$project" "$kind" "$ref"; continue ;; esac
        if [ "$kind" = branch ]; then
            case "$forge" in
                github) list="$(limited gh pr list -R "$project" --head "$ref" --state open --json number)" ;;
                gitlab) list="$(limited glab mr list -R "https://$host/$project" --source-branch "$ref" --output json)" ;;
            esac
            rc=$?
            n="$(printf '%s' "$list" | jq -r 'if type == "array" then (.[0].number // .[0].iid // "none") else empty end' 2>/dev/null)"
        fi
        case "$n" in
            "")   ;;
            none) got=none ;;
            *)    case "$forge" in
                      github) got="$(github_view "$project" "$n")" ;;
                      gitlab) got="$(gitlab_view "$host" "$project" "$n")" ;;
                  esac
                  rc=$? ;;
        esac
        [ -n "$got" ] || got="?"
        case "$rc" in 124|143) down="$down$host " ;; esac
        printf '%s/%s %s %s\t%s\n' "$host" "$project" "$kind" "$ref" "$got"
    done; }
}

# Compare with the last reading. A request the forge did not give keeps its
# last known text: an outage is not a change. One that had none is said when the
# forge first answers. Nothing is said at the first reading, even when it found no
# request: from the next one on, a request that appears is a change.
requests_changes() { # new text; the old one is in recap-requests, else in $old_req
    local file="$dir/recap-requests" old="$old_req" known="$old_read"
    [ -f "$file" ] && { old="$(cat "$file")"; known=1; }
    old_read=1
    old_req="$(printf '%s\n%s\n%s\n' "$old" "--" "$1" | awk -F'\t' '
        $0 == "--" { new = 1; next } $1 == "" { next }
        !new { was[$1] = $0; next }
        $2 == "?" && ($1 in was) { print was[$1]; next } { print }')"
    if [ -n "$known" ]; then
        printf '%s\n%s\n%s\n' "$old" "--" "$old_req" | awk -F'\t' '
            $0 == "--" { new = 1; next } $1 == "" { next }
            !new { text[$1] = $2; next }
            ($1 in text) && text[$1] != $2 { print "RECAP request " substr($1, 1, 120) ": " text[$1] " -> " $2; next }
            !($1 in text) && $2 != "?" && $2 != "none" { print "RECAP request " substr($1, 1, 120) ": " $2 }'
    fi
    [ -d "$dir" ] && printf '%s\n' "$old_req" > "$file" 2>/dev/null
}

watch_state() {
    local every="${1:-30}" st new old="" text out last=0 told="" now_s
    case "$every" in ''|*[!0-9]*|0) every=30 ;; esac
    local forge_every="${RECAP_FORGE_EVERY:-300}"
    old_req="" old_read=""
    # No trap to remove it: bash then prints a line when the watch is stopped.
    [ -d "$dir" ] && printf '%s\n' "$$" > "$dir/recap-watch" 2>/dev/null
    while :; do
        st="$(state_json 2>/dev/null)"
        new="$(printf '%s' "$st" | rows 2>/dev/null)"
        if [ -n "$new" ]; then
            [ -s "$dir/recap-rows" ] && old="$(cat "$dir/recap-rows")"
            if [ -n "$old" ] && [ "$old" != "$new" ]; then
                out="$(printf '%s\n%s\n' "$old" "$new" | changes 2>/dev/null)"
                [ -n "$out" ] && printf '%s\n' "$out"
            fi
            old="$new"
            [ -d "$dir" ] && printf '%s\n' "$new" > "$dir/recap-rows" 2>/dev/null
            now_s="$(date +%s)"
            if [ $((now_s - last)) -ge "$forge_every" ]; then
                last="$now_s"
                text="$(requests "$st")"
                if [ -n "$text" ]; then
                    if [ -z "$told" ] && ! printf '%s\n' "$text" | awk -F'\t' '$2 != "?" { ok = 1 } END { exit !ok }'; then
                        told=1; echo "RECAP CI not followed: gh or glab is missing or did not answer"
                    fi
                    requests_changes "$text"
                elif [ -z "$old_read" ] && [ ! -f "$dir/recap-requests" ]; then
                    requests_changes ""
                fi
            fi
        fi
        sleep "$every"
        # Whoever read the lines is gone: do not outlive it.
        [ "$PPID" -le 1 ] || kill -0 "$PPID" 2>/dev/null || return 0
    done
}

seen() {
    [ -n "$sid" ] || { echo new; return 0; }
    mkdir -p "$dir" 2>/dev/null
    if [ -n "$table" ]; then input() { printf '%s\n' "$table"; }; else input() { cat; }; fi
    if command -v shasum >/dev/null 2>&1; then sum="$(input | shasum -a 256 | cut -d' ' -f1)"
    else sum="$(input | sha256sum | cut -d' ' -f1)"; fi
    last="$(cat "$dir/recap-last" 2>/dev/null)"
    printf '%s\n' "$sum" > "$dir/recap-last" 2>/dev/null
    if [ "$sum" = "$last" ]; then echo same; else echo new; fi
}

case "$cmd" in
    state) state ;;
    watch) watch_state "$table" ;;
    seen)  seen ;;
    *) echo "usage: recap.sh state|watch|seen [<session-id>]" >&2; exit 2 ;;
esac
