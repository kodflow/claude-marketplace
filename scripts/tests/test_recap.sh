#!/bin/bash
# ============================================================================
# test_recap.sh - recap.sh against fixture sessions
# ============================================================================
# /recap prints what this script reads, so a wrong read is a wrong table the
# user trusts at a glance. Each case plants a session directory and checks
# the field the table is built from: who acts, what is blocked, which epics
# are open, which subagents run and on which branch, and whether `seen`
# tells an unchanged table from a changed one.
# ============================================================================

set -u

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/plugins/kodflow-workflow/skills/recap/scripts/recap.sh"
# The interpreter under test: the macOS job sets /bin/bash (3.2), so every
# call below runs recap.sh with it rather than whichever bash PATH finds.
RUN="${RECAP_BASH:-bash}"
pass=0; fail=0

check() { # name expected actual
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"
    fi
}

cfg="$(mktemp -d)"
trap 'rm -rf "$cfg"' EXIT
s="$cfg/kodflow/sessions/sess-1"
mkdir -p "$s"

# A worktree on a GitHub remote, for the branch lookup.
wt="$cfg/wt"
git init -q -b feat/x "$wt"
git -C "$wt" remote add origin "git@github.com:acme/widgets.git"

cat > "$s/tasks.json" <<'JSON'
{"version":2,"next_id":9,"next_epic":4,"active":{"main":2},
 "epics":[{"id":1,"agent":"main","title":"Done epic","touched":10},
          {"id":2,"agent":"main","title":"Active","touched":30},
          {"id":3,"agent":"main","title":"Other","touched":20},
          {"id":9,"agent":"sub-a","title":"Not mine","touched":99}],
 "tasks":[{"id":"1","agent":"main","epic":1,"subject":"old","status":"completed"},
          {"id":"2","agent":"main","epic":2,"subject":"go needed","status":"waiting","assignee":"human"},
          {"id":"3","agent":"main","epic":2,"subject":"live","status":"in_progress","worker":"impl","worker_id":"a-impl-1",
           "description":"see https://github.com/acme/widgets/pull/57 and acme/other#3"},
          {"id":"4","agent":"main","epic":3,"subject":"orphan","status":"in_progress","worker":"gone","worker_id":"a-gone-1",
           "full_subject":"Merge https://github.com/acme/widgets/pull/58 today","description":"after acme/other#3"},
          {"id":"5","agent":"main","epic":2,"subject":"next","status":"pending","blockedBy":["3"]},
          {"id":"6","agent":"main","epic":2,"subject":"free","status":"pending","blockedBy":["1"]},
          {"id":"7","agent":"main","epic":2,"subject":"dropped","status":"deleted"},
          {"id":"8","agent":"sub-a","epic":9,"subject":"theirs","status":"in_progress"}]}
JSON
# Start times are recent: past 12 hours without a stop, an agent is not running.
now="$(date +%s)"
cat > "$s/agents.json" <<JSON
{"agents":{"a-impl-1":{"type":"impl","started":$((now - 300)),"stopped":null,"epic":2},
           "a-gone-1":{"type":"gone","started":$((now - 300)),"stopped":$((now - 200)),"epic":3},
           "a-idle-1":{"type":"idle","started":$((now - 300)),"stopped":null,"epic":3},
           "a-gone-2":{"type":"gone","started":$((now - 100)),"stopped":null,"epic":3}}}
JSON
printf '{"agents":{"a-impl-1":{"paths":["%s"]}}}\n' "$wt" > "$s/worktrees.json"

out="$(CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state sess-1)"
q() { printf '%s' "$out" | jq -r "$1"; }

check "state names the session"            "sess-1"              "$(q .session)"
check "open epics, latest touched first"   "2 3"                 "$(q '[.epics[].id] | join(" ")')"
check "the active epic is marked"          "true"                "$(q '.epics[0].active')"
check "done/total ignores deleted tasks"   "0/4"                 "$(q '.epics[0] | "\(.done)/\(.total)"')"
check "open main tasks only"               "2 3 4 5 6"           "$(q '[.tasks[].id] | join(" ")')"
check "a human task waits on the user"     "user"                "$(q '.tasks[] | select(.id=="2") | .who')"
check "a running worker is alive"          "true"                "$(q '.tasks[] | select(.id=="3") | .worker_alive')"
check "a stopped worker blocks its task"   "true"                "$(q '.tasks[] | select(.id=="4") | .blocked')"
check "a same-type agent is not the worker" "false"              "$(q '.tasks[] | select(.id=="4") | .worker_alive')"
check "nor does it take the worker's task" "null"                "$(q '.agents[] | select(.id=="a-gone-2") | .task')"
check "an open blocker blocks"             "3"                   "$(q '.tasks[] | select(.id=="5") | .waits_on | join(" ")')"
check "a completed blocker does not"       "false"               "$(q '.tasks[] | select(.id=="6") | .blocked // false')"
check "PRs named in a description"         "acme/other#3 acme/widgets#57" \
      "$(q '[.tasks[] | select(.id=="3") | .prs[] | "\(.repo)#\(.number)"] | join(" ")')"
check "and in the whole of a cut title"    "acme/other#3 acme/widgets#58" \
      "$(q '[.tasks[] | select(.id=="4") | .prs[] | "\(.repo)#\(.number)"] | join(" ")')"
check "running subagents only"             "a-gone-2 a-idle-1 a-impl-1"   "$(q '[.agents[].id] | sort | join(" ")')"
check "a subagent's task"                  "3"                   "$(q '.agents[] | select(.id=="a-impl-1") | .task')"
check "a subagent without a task"          "null"                "$(q '.agents[] | select(.id=="a-idle-1") | .task')"
check "worktree branch and GitHub repo"    "feat/x acme/widgets" \
      "$(q '.agents[] | select(.id=="a-impl-1") | .worktrees[0] | "\(.branch) \(.repo)"')"

# An epic closed with task_focus(close=true) (closed_at a finite number above
# 0) is left out with its tasks, a blocker filed in it is settled, and so is a
# deleted one; 1e999 is not a close.
ccfg="$(mktemp -d)"; c="$ccfg/kodflow/sessions/sess-closed"; mkdir -p "$c"
cat > "$c/tasks.json" <<'JSON'
{"version":2,"active":{"main":1},
 "epics":[{"id":1,"agent":"main","title":"Shut","touched":10,"closed_at":50},
          {"id":2,"agent":"main","title":"Open","touched":20,"closed_at":1e999}],
 "tasks":[{"id":"1","agent":"main","epic":1,"subject":"left","status":"pending"},
          {"id":"2","agent":"main","epic":2,"subject":"after shut","status":"pending","blockedBy":["1"]},
          {"id":"3","agent":"main","epic":2,"subject":"after drop","status":"pending","assignee":"human","blockedBy":["4"]},
          {"id":"4","agent":"main","epic":2,"subject":"dropped","status":"deleted"}]}
JSON
oc="$(CLAUDE_CONFIG_DIR="$ccfg" "$RUN" "$SRC" state sess-closed)"; rm -rf "$ccfg"
check "a closed epic is left out"          "2"     "$(printf '%s' "$oc" | jq -r '[.epics[].id] | join(" ")')"
check "nor is a closed epic active"        "false" "$(printf '%s' "$oc" | jq -r '.epics[0].active')"
check "its tasks are left out"             "2 3"   "$(printf '%s' "$oc" | jq -r '[.tasks[].id] | join(" ")')"
check "a blocker in a closed epic is settled" "" "$(printf '%s' "$oc" | jq -r '.tasks[] | select(.id=="2") | .waits_on // [] | join(" ")')"
check "a deleted blocker is settled"       ""      "$(printf '%s' "$oc" | jq -r '.tasks[] | select(.id=="3") | .waits_on // [] | join(" ")')"

# An agent started 13 hours ago and never stopped: its session was killed.
mkdir -p "$cfg/kodflow/sessions/dead"
cat > "$cfg/kodflow/sessions/dead/tasks.json" <<'JSON'
{"version":2,"active":{"main":1},"epics":[{"id":1,"agent":"main","title":"E","touched":10}],
 "tasks":[{"id":"1","agent":"main","epic":1,"subject":"held","status":"in_progress","worker":"impl","worker_id":"a-dead"}]}
JSON
printf '{"agents":{"a-dead":{"type":"impl","started":%s,"stopped":null,"epic":1},"a-odd":{"type":"x","started":"soon"}}}\n' \
    "$((now - 46800))" > "$cfg/kodflow/sessions/dead/agents.json"
od="$(CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state dead)"
check "an agent of 13 hours is not running" "0"    "$(printf '%s' "$od" | jq '.agents | length')"
check "it is counted as stale"             "2"     "$(printf '%s' "$od" | jq '.stale_agents')"
check "its task is blocked"                "true"  "$(printf '%s' "$od" | jq '.tasks[0].blocked')"
check "and says its worker is stale"       "true"  "$(printf '%s' "$od" | jq '.tasks[0].worker_stale')"
check "a live worker is not stale"         "false" "$(q '.tasks[] | select(.id=="3") | .worker_stale // false')"

# A task file of 300 KB: more than Linux takes in one argument.
mkdir -p "$cfg/kodflow/sessions/big"
jq -n -c '("x" * 450) as $d | {version:2, active:{main:1}, epics:[{id:1, agent:"main", title:"Big", touched:1}],
    tasks:[range(1; 601) | {id:tostring, agent:"main", epic:1, subject:"t", status:"pending", description:$d}]}' \
    > "$cfg/kodflow/sessions/big/tasks.json"
check "the big fixture is over 300 KB" "yes" "$([ "$(wc -c < "$cfg/kodflow/sessions/big/tasks.json")" -gt 300000 ] && echo yes)"
ob="$(CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state big 2>/dev/null)"; rc=$?
check "a big task list exits 0"            "0"     "$rc"
check "a big task list is read whole"      "600"   "$(printf '%s' "$ob" | jq '.tasks | length')"

# A long session: Claude Code cuts an injected output of about 30,000 characters.
# Epic 1 is active; 2 holds only pending tasks; 3 as well, but one is the user's.
mkdir -p "$cfg/kodflow/sessions/long"
jq -n -c '{version:2, active:{main:1}, epics:[range(1; 4) | {id:., agent:"main", title:"Epic \(.)", touched:.}],
    tasks:[range(1; 301) | {id:tostring, agent:"main", epic:(. % 3 + 1), subject:"a subject of the usual thirty", description:"text",
                            status:(if . <= 100 then "completed" else "pending" end)}
           | if .id == "200" then .assignee = "human" else . end]}' > "$cfg/kodflow/sessions/long/tasks.json"
os="$(CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state long)"
check "a session of 300 tasks stays under 25,000 bytes" "yes" "$([ "$(printf '%s' "$os" | wc -c)" -lt 25000 ] && echo yes)"
check "an idle epic of pending tasks is a count" "0 66" "$(printf '%s' "$os" | jq -r '"\([.tasks[] | select(.epic == 2)] | length) \(.epics[] | select(.id == 2) | .pending)"')"
check "with no word of blocked when none waits" "null" "$(printf '%s' "$os" | jq -r '.epics[] | select(.id == 2) | .blocked')"
jq -c '(.tasks[] | select(.id == "202" or .id == "205") | .blockedBy) = ["199"]' "$cfg/kodflow/sessions/long/tasks.json" > "$cfg/t" && mv "$cfg/t" "$cfg/kodflow/sessions/long/tasks.json"
check "and how many of them wait on another task" "66 2" "$(CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state long | jq -r '.epics[] | select(.id == 2) | "\(.pending) \(.blocked)"')"
check "the active epic keeps its tasks"    "67 null" "$(printf '%s' "$os" | jq -r '"\([.tasks[] | select(.epic == 1)] | length) \(.epics[] | select(.id == 1) | .pending)"')"
check "so does an epic with a task of the user" "user" "$(printf '%s' "$os" | jq -r '.tasks[] | select(.id == "200") | .who')"

# GitLab: every subgroup kept, the login dropped, links to merge requests read.
g="$cfg/kodflow/sessions/lab"; mkdir -p "$g"
gl="$cfg/wt-gl"; git init -q -b feat/y "$gl"
login="bot:not-a-token"
git -C "$gl" remote add origin "https://${login}@gitlab.example.com/acme/core/api.git"
un="$cfg/wt-un"; git init -q -b feat/z "$un"
git -C "$un" remote add origin "ssh://git@code.example.com:2222/acme/tool.git"
no="$cfg/wt-no"; git init -q -b feat/n "$no"
cat > "$g/tasks.json" <<'JSON'
{"version":2,"active":{"main":1},"epics":[{"id":1,"agent":"main","title":"Lab","touched":10}],
 "tasks":[{"id":"1","agent":"main","epic":1,"subject":"mr","status":"in_progress",
           "description":"https://gitlab.example.com/acme/core/api/-/merge_requests/12 then https://github.com/acme/widgets/pull/57"}]}
JSON
printf '{"agents":{"a-1":{"type":"impl","started":%s,"stopped":null}}}\n' "$now" > "$g/agents.json"
printf '{"agents":{"a-1":{"paths":["%s","%s","%s"]}}}\n' "$gl" "$un" "$no" > "$g/worktrees.json"
ol="$(CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state lab)"
check "a GitLab worktree has its forge, host and project" "gitlab gitlab.example.com acme/core/api -" \
      "$(printf '%s' "$ol" | jq -r '.agents[0].worktrees[0] | "\(.forge) \(.host) \(.project) \(if .repo == "" then "-" else .repo end)"')"
check "an unknown forge is named so"       "unknown code.example.com acme/tool" \
      "$(printf '%s' "$ol" | jq -r '.agents[0].worktrees[1] | "\(.forge) \(.host) \(.project)"')"
check "a worktree with no remote"          "none" "$(printf '%s' "$ol" | jq -r '.agents[0].worktrees[2].forge')"
check "no login in the state"              "0"    "$(printf '%s' "$ol" | grep -c 'not-a-token')"
check "a merge request link is read"       "gitlab gitlab.example.com acme/core/api 12" \
      "$(printf '%s' "$ol" | jq -r '.tasks[0].prs[] | select(.forge == "gitlab") | "\(.forge) \(.host) \(.repo) \(.number)"')"
check "a GitHub link keeps its shape"      '{"repo":"acme/widgets","number":57}' \
      "$(printf '%s' "$ol" | jq -c '.tasks[0].prs[] | select(.forge == null)')"

# watch: silent while nothing moves, one line per change, the forge read with
# gh and glab (stand-ins here, answering what the test wrote).
bin="$cfg/bin"; mkdir -p "$bin"
cat > "$bin/gh" <<'SH'
#!/bin/sh
[ -f "$FAKE/down" ] && exit 1
cat "$FAKE/gh.json"
SH
cat > "$bin/glab" <<'SH'
#!/bin/sh
[ -f "$FAKE/down" ] && exit 1
echo "$*" >> "$FAKE/glab.args"
case "$2" in list) echo '[{"iid":12}]' ;; view) cat "$FAKE/glab.json" ;; esac
SH
chmod +x "$bin/gh" "$bin/glab"
echo '{"number":57,"state":"OPEN","isDraft":false,"statusCheckRollup":[{"status":"IN_PROGRESS","conclusion":""}]}' > "$bin/gh.json"
echo '{"iid":12,"state":"opened","draft":true,"head_pipeline":{"status":"running"}}' > "$bin/glab.json"
wout="$cfg/watch.out"
seenline() { # pattern: waits up to 15 s for it in the watch output
    i=0
    while [ "$i" -lt 75 ]; do grep -q -- "$1" "$wout" && { echo yes; return; }; i=$((i + 1)); sleep 0.2; done
    echo no
}
start_watch() {
    FAKE="$bin" PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" RECAP_FORGE_EVERY=1 "$RUN" "$SRC" watch lab "${1:-1}" > "$wout" 2>/dev/null &
    wpid=$!
}
start_watch
i=0; while [ "$i" -lt 75 ] && [ ! -s "$g/recap-requests" ]; do i=$((i + 1)); sleep 0.2; done
sleep 2
check "watch: silent while nothing moves"  ""     "$(cat "$wout")"
sed 's/"in_progress"/"waiting"/' "$g/tasks.json" > "$g/t" && mv "$g/t" "$g/tasks.json"
check "watch: a changed task, on one line" "yes"  "$(seenline '^RECAP #1 in_progress -> waiting | user | Lab 0/1 | mr$')"
check "watch: then the counts"             "yes"  "$(seenline '^RECAP counts: user 1, blocked 0, running 0$')"
echo '{"number":57,"state":"OPEN","isDraft":false,"statusCheckRollup":[{"status":"COMPLETED","conclusion":"FAILURE"}]}' > "$bin/gh.json"
check "watch: a GitHub CI that turns red"  "yes"  "$(seenline '^RECAP request github.com/acme/widgets number 57: #57 en cours -> #57 rouge$')"
: > "$bin/down"; sleep 3; rm -f "$bin/down"
echo '{"iid":12,"state":"opened","draft":false,"head_pipeline":{"status":"success"}}' > "$bin/glab.json"
check "watch: a GitLab CI that turns green" "yes" "$(seenline '^RECAP request gitlab.example.com/acme/core/api branch feat/y: #12 brouillon en cours -> #12 vert$')"
check "watch: an outage is not a change"   "0"    "$(grep -c '?' "$wout")"
check "watch: glab gets the full address"  "yes"  "$(grep -q -- '-R https://gitlab.example.com/acme/core/api' "$bin/glab.args" && echo yes)"
kill "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null
# A forge silent at the first reading: its first answer is said, once.
rm -f "$g/recap-requests"; : > "$bin/down"; start_watch
seenline 'CI not followed' >/dev/null; sleep 1.5; rm -f "$bin/down"
check "watch: a forge that comes back is said" "yes" "$(seenline '^RECAP request github.com/acme/widgets number 57: ? -> #57 rouge$')"
sleep 2.5
check "watch: and only once" "1" "$(grep -c 'widgets number 57' "$wout")"
kill "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null
# The same project and number on two hosts are two requests.
cp "$g/tasks.json" "$g/tasks.keep"; rm -f "$g/recap-requests"
jq -c '.tasks[0].description = "https://a.example.com/x/y/-/merge_requests/12 https://b.example.com/x/y/-/merge_requests/12"' "$g/tasks.keep" > "$g/tasks.json"
start_watch
i=0; while [ "$i" -lt 75 ] && [ ! -s "$g/recap-requests" ]; do i=$((i + 1)); sleep 0.2; done
check "watch: one key a host" "a.example.com/x/y b.example.com/x/y" "$(cut -d' ' -f1 "$g/recap-requests" | grep x/y | paste -sd' ' -)"
kill "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null
mv "$g/tasks.keep" "$g/tasks.json"
# What moves between two watches is said by the next one.
sed 's/"waiting"/"completed"/' "$g/tasks.json" > "$g/t" && mv "$g/t" "$g/tasks.json"
start_watch
check "watch: a change made while it was down" "yes" "$(seenline '^RECAP #1 waiting -> closed')"
kill "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null
# A state read while a watch runs prints a table or not (--help): the watch
# still says the change.
printf '%s\n' '{"version":2,"epics":[{"id":1,"title":"R"}],"tasks":[{"id":"1","epic":1,"subject":"r","status":"pending"}]}' > "$g/tasks.json"
start_watch 3
i=0; while [ "$i" -lt 75 ] && ! grep -q '"R"' "$g/recap-rows"; do i=$((i + 1)); sleep 0.2; done
sed 's/"pending"/"waiting"/' "$g/tasks.json" > "$g/t" && mv "$g/t" "$g/tasks.json"
CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state lab >/dev/null
check "watch: a state read in between hides nothing" "yes" "$(seenline '^RECAP #1 pending -> waiting')"
kill "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null
sed 's/"waiting"/"pending"/' "$g/tasks.json" > "$g/t" && mv "$g/t" "$g/tasks.json"
CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state lab >/dev/null
check "state: with the watch stopped it is the reference" "pending" "$(jq -r '.tasks[0].state' "$g/recap-rows")"
printf '%s\n' "$$" > "$g/recap-watch"
sed 's/"pending"/"waiting"/' "$g/tasks.json" > "$g/t" && mv "$g/t" "$g/tasks.json"
CLAUDE_CONFIG_DIR="$cfg" bash "$SRC" state lab >/dev/null
check "state: a number taken over by another process is no watch" "waiting" "$(jq -r '.tasks[0].state' "$g/recap-rows")"
check "watch: every line fits 300 characters" "0" "$(awk 'length > 300' "$wout" | grep -c .)"

# No session id, or one the engine did not substitute: the newest task list.
touch "$s/tasks.json"
check "literal \${CLAUDE_SESSION_ID} falls back" "sess-1" \
      "$(CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state '${CLAUDE_SESSION_ID}' | jq -r .session)"

# No files at all: an empty answer, not a failure.
empty="$(mktemp -d)"
check "no session: source none"            "none" \
      "$(CLAUDE_CONFIG_DIR="$empty" "$RUN" "$SRC" state | jq -r .source)"
rm -rf "$empty"

check "a session with no task file: source none" "none" \
      "$(CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state sess-unknown | jq -r .source)"

# A malformed task file reads as empty.
mkdir -p "$cfg/kodflow/sessions/bad"; echo 'not json' > "$cfg/kodflow/sessions/bad/tasks.json"
check "malformed tasks.json reads as empty" "0" \
      "$(CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state bad | jq '.tasks | length')"

# A forge that does not answer costs one time limit a round, not one a request.
slow="$cfg/slow"; mkdir -p "$slow" "$cfg/kodflow/sessions/slow"
cat > "$slow/gh" <<'SH'
#!/bin/sh
echo call >> "$FAKE/calls"
exec sleep 30
SH
chmod +x "$slow/gh"
printf '%s\n' '{"version":2,"epics":[{"id":1,"title":"S"}],"tasks":[{"id":"1","epic":1,"subject":"s","status":"pending","description":"a/b#1 a/b#2 a/b#3"}]}' \
    > "$cfg/kodflow/sessions/slow/tasks.json"
FAKE="$slow" PATH="$slow:$PATH" CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" watch slow 1 >/dev/null 2>&1 &
spid=$!
sleep 14
kill "$spid" 2>/dev/null; wait "$spid" 2>/dev/null
check "watch: a silent host is asked once a round" "1" "$(wc -l < "$slow/calls" | tr -d ' ')"

# No request at the first reading: the one that appears later is said, once.
late="$cfg/kodflow/sessions/late"; mkdir -p "$late"
printf '%s\n' '{"version":2,"epics":[{"id":1,"title":"L"}],"tasks":[{"id":"1","epic":1,"subject":"l","status":"pending"}]}' > "$late/tasks.json"
FAKE="$bin" PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" RECAP_FORGE_EVERY=1 "$RUN" "$SRC" watch late 1 > "$wout" 2>/dev/null &
wpid=$!
i=0; while [ "$i" -lt 25 ] && [ ! -f "$late/recap-requests" ]; do i=$((i + 1)); sleep 0.2; done
jq -c '.tasks[0].description = "https://github.com/acme/widgets/pull/57"' "$late/tasks.json" > "$late/t" && mv "$late/t" "$late/tasks.json"
check "watch: a request that appears after an empty reading is said" "yes" "$(seenline '^RECAP request github.com/acme/widgets number 57: #57 rouge$')"
sleep 2.5
check "watch: that one once too" "1" "$(grep -c 'widgets number 57' "$wout")"
kill "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null

# seen: first call new, same table same, changed table new, stdin too.
t1='| Qui | Tâche |
| toi | #2 go |'
check "seen: first table is new"     "new"  "$(CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" seen sess-1 "$t1")"
check "seen: same table is same"     "same" "$(CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" seen sess-1 "$t1")"
check "seen: same table on stdin"    "same" "$(printf '%s\n' "$t1" | CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" seen sess-1)"
check "seen: a changed cell is new"  "new"  "$(CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" seen sess-1 "$t1 vert")"

CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" bogus >/dev/null 2>&1
check "unknown command exits 2"      "2"    "$?"

printf 'recap.sh: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
