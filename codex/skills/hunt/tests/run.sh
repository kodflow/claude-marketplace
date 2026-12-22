#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2012  # bash -c bodies are single-quoted on purpose
# run.sh — unit tests of the /hunt scripts (plugins/kodflow-workflow/bin/hunt-*).
# Plain bash, a throwaway HOME under mktemp, no network: the forge is the
# `local` fake, the remote a bare repository, no lourd, no systemctl.
#
#   bash plugins/kodflow-workflow/skills/hunt/tests/run.sh
#
# Exit 0 when every check passes.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
BIN=$(cd "$HERE/../../../bin" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME=$T/home
mkdir -p "$HOME"
unset DBUS_SESSION_BUS_ADDRESS DISPLAY WAYLAND_DISPLAY HUNT_TOKENS HUNT_SLUG HUNT_REPO \
      CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID HUNT_PUSH_TOKEN XDG_CONFIG_HOME
export HUNT_LOURD="" HUNT_NO_SYSTEMCTL=1 HUNT_WORKTREES=$T/wt HUNT_OWNER_PID=$$
export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid \
       GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
export PATH="$BIN:$PATH"
S=$HOME/.local/state/hunt

pass=0 fail=0
ok()  { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n       %s\n' "$1" "${2:-}"; }
check() { local name=$1; shift; if "$@" >/dev/null; then ok "$name"; else bad "$name" "$*"; fi; }

DEFAULT_SCOPE='{"matrix":["c1","c2"],"thresholds":{"cap":3,"resume_at":2}}'
approve() { # SLUG — the `start` event that binds scope.json to its approval
  hunt-ledger append "$1" start "{\"scope_sha256\":\"$(sha256sum "$S/$1/scope.json" | cut -d' ' -f1)\"}" >/dev/null
}
new_hunt() { # SLUG [SCOPE_JSON]
  mkdir -p "$S/$1"
  printf '%s\n' "${2:-$DEFAULT_SCOPE}" >"$S/$1/scope.json"
  hunt-ledger init "$1" >/dev/null
}
lines() { hunt-ledger read "$1" | wc -l | tr -d ' '; }

echo "== hunt-ledger"
new_hunt conc
for w in 1 2 3 4 5 6 7 8; do
  ( for i in 1 2 3 4 5 6 7 8 9 10; do
      hunt-ledger append conc agent "{\"id\":\"w$w\",\"role\":\"r$i\"}" >/dev/null || echo FAIL >>"$T/conc.err"
    done ) &
done
wait
if [[ -e $T/conc.err ]]; then bad "8 writers append without error" "$(wc -l <"$T/conc.err") failures"; else ok "8 writers append without error"; fi
check "80 lines, each a JSON object" test "$(jq -cR 'fromjson? | objects' "$S/conc/ledger.jsonl" | wc -l)" -eq 80
check "every line ends with a newline" test "$(tail -c 1 "$S/conc/ledger.jsonl" | od -An -c | tr -d ' ')" = '\n'
check "seq is gapless 1..80" test "$(jq -s '[.[].seq] == [range(1; 81)]' "$S/conc/ledger.jsonl")" = true
check "status.seq follows the ledger" test "$(jq .seq "$S/conc/status.json")" -eq 80

big=$(head -c 5000 /dev/zero | tr '\0' x)
hunt-ledger append conc finding "{\"summary\":\"$big\"}" >/dev/null 2>&1
check "a line over 4096 bytes is refused (exit 1)" test $? -eq 1
check "the refused line was not written" test "$(lines conc)" -eq 80
edge=$(head -c 4000 /dev/zero | tr '\0' y)
check "a line under 4096 bytes is accepted" hunt-ledger append conc finding "{\"summary\":\"$edge\"}"

new_hunt pay
mkdir -p "$S/pay-core" "$S/payroll"; cp "$S/pay/scope.json" "$S/pay-core/"; cp "$S/pay/scope.json" "$S/payroll/"
hunt-ledger init pay-core >/dev/null 2>"$T/near.err"
check "a slug that extends another hunt's with a dash is refused" test $? -eq 1
check "  and the refusal names that hunt" grep -q "'pay'" "$T/near.err"
check "a slug that only starts alike is accepted" hunt-ledger init payroll
check "a hunt registers again under its own slug" hunt-ledger init pay
hunt-ledger append pay state '{"to":"done"}' >/dev/null; hunt-ledger owner pay --release >/dev/null
check "once the first hunt is released the slug is free" hunt-ledger init pay-core
hunt-ledger init pay >/dev/null 2>&1
check "a slug that is the start of another hunt's is refused" test $? -eq 1
# Two hunts registered side by side before the check existed.
hunt-ledger append pay-core agent '{"id":"a"}' >/dev/null
jq -c '.hunts += [(.hunts[] | select(.slug == "pay-core") | .slug = "pay")]' "$S/active.json" >"$T/act" && cp "$T/act" "$S/active.json"
check "a registered hunt is resumed beside one with a near slug" hunt-ledger init pay-core
: >"$S/pay-core/ledger.jsonl"
hunt-ledger init pay-core >/dev/null 2>&1
check "  but not once its ledger is empty: that is a new hunt" test $? -eq 1

new_hunt torn
for k in start agent state; do hunt-ledger append torn "$k" '{"to":"hunting"}' >/dev/null; done
printf '{"seq":4,"ts":1,"ki' >>"$S/torn/ledger.jsonl"
check "read skips an unterminated tail" test "$(lines torn)" -eq 3
check "read --since returns what follows" test "$(hunt-ledger read torn --since 2 | jq -r .kind)" = state
hunt-ledger append torn pause '{"reason":"user"}' >/dev/null
check "the next append heals the tail and takes seq 4" \
  test "$(hunt-ledger read torn | jq -s '[.[].seq] == [1,2,3,4] and .[3].kind == "pause"')" = true
check "the healed ledger has no broken line" test "$(jq -cR 'fromjson? | objects' "$S/torn/ledger.jsonl" | wc -l)" -eq 4
check "a pause sets the state and its reason" test "$(jq -r '"\(.state)/\(.pause.reason)"' "$S/torn/status.json")" = paused/user
check "notify_failed is set without a display bus" test "$(jq .notify_failed "$S/torn/status.json")" = true

hunt-ledger append torn converged '{}' >/dev/null 2>&1
check "converged is refused without the hunt-push token" test $? -eq 1
HUNT_PUSH_TOKEN=forged hunt-ledger append torn push '{}' >/dev/null 2>&1
check "push is refused with a forged token" test $? -eq 1
printf 'secret\n' >"$S/torn/.push-token"
HUNT_PUSH_TOKEN=forged hunt-ledger append torn converged '{}' >/dev/null 2>&1
check "converged is refused when the token does not match" test $? -eq 1
check "converged is accepted with hunt-push's token" env HUNT_PUSH_TOKEN=secret hunt-ledger append torn converged '{}'
rm -f "$S/torn/.push-token"

new_hunt wit
rec='{"repo":"r","cell":"c1","cmd":"sh -c '"'"'exit 1'"'"'","n":3}'
wh=$(hunt-ledger witness wit "$rec")
check "witness stores a record under the hash it prints" \
  test "$(sha256sum "$S/wit/witness/$wh.json" | cut -d' ' -f1)" = "$wh" -a "$(jq -r .cell "$S/wit/witness/$wh.json")" = c1
check "the same witness twice is one file, nothing left behind" \
  bash -c '[[ $(hunt-ledger witness wit "$0") == "$1" && $(ls -A "$2" | wc -l) -eq 1 ]]' "$rec" "$wh" "$S/wit/witness"
hunt-ledger witness wit '["not","an","object"]' >/dev/null 2>&1
check "a witness that is not an object is refused (exit 2)" test $? -eq 2

echo "== slots and counter"
new_hunt cap '{"matrix":["c1"],"thresholds":{"cap":2,"resume_at":1}}'
for i in 1 2 3 4 5 6; do ( hunt-ledger append cap slot "{\"finding\":$i,\"repo\":\"r\"}" >/dev/null 2>&1 && echo "$i" >>"$T/slots.ok" ) & done
wait
check "6 concurrent slots with cap 2: exactly 2 granted" test "$(wc -l <"$T/slots.ok")" -eq 2
hunt-ledger append cap slot '{"finding":7,"repo":"r"}' >/dev/null 2>&1
check "a slot past the cap exits 1" test $? -eq 1
hunt-ledger append cap forge-done '{"op":"issue-create","repo":"r","issue":11,"nonce":"a"}' >/dev/null
hunt-ledger append cap forge-done '{"op":"issue-create","repo":"r","issue":12,"nonce":"b"}' >/dev/null
check "issues created on reserved slots keep the counter at 2" test "$(jq .counter.open "$S/cap/status.json")" -eq 2
hunt-ledger append cap label '{"repo":"r","issue":11,"label":"hunt:fixed-local"}' >/dev/null
hunt-ledger append cap label '{"repo":"r","issue":11,"label":"fixed-local"}' >/dev/null
check "a fixed-local label frees one place, once" test "$(jq .counter.open "$S/cap/status.json")" -eq 1
check "a slot is granted again below the cap" hunt-ledger append cap slot '{"finding":8,"repo":"r"}'
hunt-ledger append cap decision '{"repo":"r","issue":12,"title":"keep or drop","question":"?"}' >/dev/null
check "a decision leaves the counter and is listed" \
  test "$(jq -c '[.counter.open, (.decisions | map(.issue))]' "$S/cap/status.json")" = '[1,[12]]'
check "status.json equals a rebuild" test "$(jq -S . "$S/cap/status.json")" = "$(hunt-ledger rebuild cap | jq -S .)"

echo "== active.json"
for s in a1 a2 a3 a4 a5 a6; do mkdir -p "$S/$s"; echo '{"matrix":[]}' >"$S/$s/scope.json"; done
for s in a1 a2 a3 a4 a5 a6; do hunt-ledger init "$s" >/dev/null & done
wait
check "6 concurrent inits keep 6 entries" \
  test "$(jq '[.hunts[].slug | select(startswith("a"))] | length' "$S/active.json")" -eq 6
check "an entry carries owner.proc and created" \
  test "$(jq '[.hunts[] | select(.slug == "a1") | (.owner.proc.pid > 0 and .created > 0)] == [true]' "$S/active.json")" = true
mkdir -p "$S/a8"; echo '{"matrix":[]}' >"$S/a8/scope.json"
CLAUDE_CODE_SESSION_ID=sess-1 hunt-ledger init a8 >/dev/null
check "init records the session that owns the hunt" \
  test "$(jq -r '.hunts[] | select(.slug == "a8") | .owner.session' "$S/active.json")" = sess-1
mkdir -p "$S/a7"; echo '{"matrix":[]}' >"$S/a7/scope.json"
sleep 30 & live=$!
HUNT_OWNER_PID=$live hunt-ledger init a7 >/dev/null
hunt-ledger init a7 >/dev/null 2>&1
check "init refuses a slug held by another live owner" test $? -eq 1
kill "$live"; wait "$live" 2>/dev/null
check "init takes over once that owner is gone" hunt-ledger init a7
hunt-ledger owner a1 --set-state frozen
check "owner --set-state reaches status and active.json" \
  test "$(jq -r .state "$S/a1/status.json")/$(jq -r '.hunts[] | select(.slug == "a1") | .state' "$S/active.json")" = frozen/frozen
hunt-ledger owner a1 --set-state bogus >/dev/null 2>&1
check "owner --set-state refuses an unknown state (exit 2)" test $? -eq 2
hunt-ledger owner a2 --set-state "done"; hunt-ledger owner a2 --release
check "release of a done hunt removes its entry" test "$(jq '[.hunts[] | select(.slug == "a2")] | length' "$S/active.json")" -eq 0

echo "== hunt-queue"
export HUNT_TOKENS=2
cat >"$T/job.sh" <<'JOB'
#!/usr/bin/env bash
# job.sh NAME SECONDS: records start/end and the concurrency it saw.
exec 9>>"$JOBDIR/count.lock"
flock 9; n=$(( $(cat "$JOBDIR/count" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$JOBDIR/count"
echo "$n" >>"$JOBDIR/seen"; echo "start $1 $(date +%s%N)" >>"$JOBDIR/log"; flock -u 9
sleep "$2"
flock 9; n=$(( $(cat "$JOBDIR/count") - 1 )); echo "$n" >"$JOBDIR/count"
echo "end $1 $(date +%s%N)" >>"$JOBDIR/log"; flock -u 9
JOB
chmod +x "$T/job.sh"
export JOBDIR=$T/jobs
mkdir -p "$JOBDIR"
for i in 1 2 3 4 5; do hunt-queue --label "n$i" --wait 60 -- "$T/job.sh" "n$i" 0.6 & done
wait
check "5 normal jobs, 2 tokens: never more than 2 at once" test "$(sort -n "$JOBDIR/seen" | tail -n 1)" -le 2
check "5 normal jobs all ran" test "$(grep -c '^end' "$JOBDIR/log")" -eq 5
check "queue records are removed on exit" test -z "$(ls "$HOME/.cache/hunt/queue")"

rm -f "$JOBDIR"/*
hunt-queue --exclusive --label x1 --wait 30 -- "$T/job.sh" x1 3 &
xpid=$!
sleep 1
hunt-queue --label blocked --wait 1 -- "$T/job.sh" blocked 0 2>/dev/null
check "a normal job cannot start while an exclusive one holds every token (75)" test $? -eq 75
wait "$xpid"
check "the exclusive job ran" grep -q '^end x1' "$JOBDIR/log"

rm -f "$JOBDIR"/*
hunt-queue --label m1 --wait 30 -- "$T/job.sh" m1 2 &
hunt-queue --label m2 --wait 30 -- "$T/job.sh" m2 2 &
sleep 0.7
hunt-queue --exclusive --label early --wait 1 -- "$T/job.sh" early 0 2>/dev/null
check "an exclusive job waits for all tokens (times out while 2 run)" test $? -eq 75
hunt-queue --exclusive --label x2 --wait 30 -- "$T/job.sh" x2 0
wait
last_end=$(awk '/^end m/ { print $3 }' "$JOBDIR/log" | sort -n | tail -n 1)
x_start=$(awk '/^start x2/ { print $3 }' "$JOBDIR/log")
check "the exclusive job started after both normal jobs ended" test "$x_start" -gt "$last_end"

new_hunt q; approve q
HUNT_SLUG=nohunt hunt-queue -- true 2>/dev/null
check "a hunt job without its scope.json is refused (exit 1)" test $? -eq 1
rm -f "$JOBDIR"/*
hunt-queue --exclusive --label hold --wait 30 -- "$T/job.sh" hold 3 &
hpid=$!
sleep 1
HUNT_SLUG=q hunt-queue --label late --wait 1 -- true 2>/dev/null
rc=$?
check "queue timeout exits 75" test "$rc" -eq 75
check "the timed-out record stays with state timeout" \
  test "$(jq -rs '[.[] | select(.label == "late") | .state] | first' "$HOME"/.cache/hunt/queue/*.json)" = timeout
check "a queue-timeout event reaches the ledger" test "$(hunt-ledger read q | jq -r 'select(.kind == "queue-timeout") | .label')" = late
wait "$hpid"
HUNT_SLUG=q hunt-queue --label after -- true
check "a dead job's record is purged at the next start" test -z "$(ls "$HOME/.cache/hunt/queue")"
check "a finished job leaves a job event" test "$(hunt-ledger read q | jq -r 'select(.kind == "job") | .label')" = after
HUNT_SLUG=q hunt-queue -- sh -c 'test -d "$HUNT_JOB_TMP" && echo "$HUNT_JOB_TMP"' >"$T/jobtmp"
check "each job gets its own temporary directory, removed after" \
  bash -c '[[ -s $0 && ! -e $(cat "$0") ]]' "$T/jobtmp"
hunt-queue --deadline 1 -- sleep 5
HUNT_SLUG=nohunt HUNT_TOKENS=7 hunt-queue --slug q --repo r1 --tokens 2 --label opts -- \
  sh -c 'echo "$HUNT_SLUG $HUNT_REPO $HUNT_TOKENS"' >"$T/opts" 2>&1
check "--slug, --repo and --tokens win over the variables" test "$(cat "$T/opts")" = "q r1 2"
check "the job of --slug is in that hunt's ledger" test "$(hunt-ledger read q | jq -r 'select(.label == "opts") | .kind')" = job
hunt-queue --slug q --log "$S/q/logs/w.log" -- sh -c 'echo out; echo err >&2; exit 3' >"$T/caller" 2>&1
check "--log keeps the command's exit code" test $? -eq 3
check "--log takes stdout and stderr, the caller sees neither" \
  test "$(paste -sd ' ' "$S/q/logs/w.log")/$(wc -c <"$T/caller")" = "out err/0"
for f in "$S/q/ledger.jsonl" "$S/q/logs/../scope.json" "$HOME/elsewhere.log" "$S/q/logs"; do
  hunt-queue --slug q --log "$f" -- true >/dev/null 2>&1
  check "--log refuses ${f#"$HOME"/} (exit 2)" test $? -eq 2
done
check "the refused logs left the hunt's files alone" bash -c 'hunt-ledger scope-check q && [[ -s $0 && ! -e $HOME/elsewhere.log ]]' "$S/q/ledger.jsonl"
hunt-queue --deadline 1 -- sleep 5
check "--deadline kills a job that overruns (124)" test $? -eq 124
unset HUNT_TOKENS

echo "== hunt-git"
R=$T/repo
git init -q -b main "$R"
printf 'a\nb\nc\n' >"$R/f"
git -C "$R" add f && git -C "$R" commit -q -m base
git init -q --bare "$T/origin.git"
git -C "$R" remote add origin "$T/origin.git"
git -C "$R" push -q origin main
mkdir -p "$S/g"
jq -n --arg p "$R" '{topic:"demo", matrix:[{id:"c1", repo:"r"}], thresholds:{cap:3},
  repos:{r:{path:$p, forge:"local", owned:true, base:"main", mr_target:"main"}}}' >"$S/g/scope.json"
hunt-ledger init g >/dev/null
hunt-git g r tip >/dev/null 2>&1
check "scripts refuse a scope not yet approved (exit 1)" test $? -eq 1
hunt-forge g r auth >/dev/null 2>&1
check "hunt-forge auth is refused before start (exit 1)" test $? -eq 1
approve g
check "hunt-forge auth answers once the scope is approved" hunt-forge g r auth
check "integ-init creates the integration worktree on hunt/g" hunt-git g r integ-init main
base_tip=$(hunt-git g r tip)
check "worktree-add fix-1 cuts the flat branch hunt-fix/g/1" hunt-git g r worktree-add fix-1 hunt/g
check "the fix branch exists" git -C "$R" show-ref --verify --quiet refs/heads/hunt-fix/g/1
printf 'a\nB1\nc\n' >"$T/wt/repo-hunt-g-fix-1/f"
check "commit in a hunt worktree" hunt-git g r commit fix-1 "fix: b (#1)"
hunt-git g r worktree-add fix-2 "$base_tip" >/dev/null
printf 'a\nB2\nc\n' >"$T/wt/repo-hunt-g-fix-2/f"
hunt-git g r commit fix-2 "fix: b differently (#2)" >/dev/null
check "integrate fast-forwards the tip" hunt-git g r integrate hunt-fix/g/1
tip1=$(hunt-git g r tip)
check "the tip moved" test "$tip1" != "$base_tip"
check "files names what changed between two tips" test "$(hunt-git g r files "$base_tip" "$tip1")" = f
hunt-git g r files "$base_tip" no-such-commit >/dev/null 2>&1
check "files refuses an unknown revision (exit 1)" test $? -eq 1
hunt-git g r files "$base_tip" >/dev/null 2>&1
check "files needs both commits (exit 2)" test $? -eq 2
hunt-git g r integrate hunt-fix/g/2 >/dev/null 2>&1
check "a conflicting integration fails (exit 1)" test $? -eq 1
check "after it, the tip is unchanged (all or nothing)" test "$(hunt-git g r tip)" = "$tip1"
check "the integration worktree is clean, on hunt/g, nothing in progress" bash -c '
  w=$0; [[ -z $(git -C "$w" status --porcelain) ]] && [[ $(git -C "$w" symbolic-ref --short HEAD) == hunt/g ]] \
  && [[ ! -d $(git -C "$w" rev-parse --absolute-git-dir)/rebase-merge ]]' "$T/wt/repo-hunt-g"
hunt-git g r worktree-add sha-1 "$tip1" >/dev/null
check "sha-<k> worktrees are detached" test "$(git -C "$T/wt/repo-hunt-g-sha-1" symbolic-ref -q HEAD || echo detached)" = detached
check "worktree-remove" bash -c 'hunt-git g r worktree-remove sha-1 && [[ ! -e $0 ]]' "$T/wt/repo-hunt-g-sha-1"
check "witness-branch names a witness commit hunt-w/g/<N>" \
  bash -c '[[ $(hunt-git g r witness-branch 7 "$0") == hunt-w/g/7 ]] && hunt-git g r witness-branch 7 "$0"' "$tip1"
hunt-git g r witness-branch 7 "$base_tip" >/dev/null 2>&1
check "witness-branch never moves an existing branch (exit 1)" test $? -eq 1
check "branch-delete removes a hunt-w branch" \
  bash -c 'hunt-git g r branch-delete hunt-w/g/7 && ! git -C "$0" show-ref --quiet refs/heads/hunt-w/g/7' "$R"
hunt-git g r branch-delete main >/dev/null 2>&1
check "branch-delete refuses a branch outside the hunt" test $? -eq 1
check "bundle writes a verified tip.bundle" bash -c 'hunt-git g r bundle >/dev/null && git bundle list-heads "$0" | grep -q hunt/g' "$S/g/tip.bundle"
check "reset-tip back to an ancestor" bash -c 'hunt-git g r reset-tip "$0" >/dev/null && [[ $(hunt-git g r tip) == "$0" ]]' "$base_tip"
hunt-git g r reset-tip "$(git -C "$T/wt/repo-hunt-g-fix-2" rev-parse HEAD)" >/dev/null 2>&1
check "reset-tip refuses a SHA that is not an ancestor" test $? -eq 1
mkdir -p "$S/b"; jq '.repos.r.remote = "origin"' "$S/g/scope.json" >"$S/b/scope.json"
hunt-ledger init b >/dev/null; approve b
hunt-git b r integ-init main >/dev/null
echo extra >"$T/wt/repo-hunt-b/extra"; hunt-git b r commit integ "feat: extra" >/dev/null
hunt-git b r worktree-remove integ
hunt-git b r branch-delete hunt/b >/dev/null 2>&1
check "branch-delete refuses hunt/<slug> neither pushed nor bundled" test $? -eq 1
check "branch-delete accepts hunt/<slug> once bundled" bash -c 'hunt-git b r bundle >/dev/null && hunt-git b r branch-delete hunt/b'
check "bundle-restore recreates hunt/<slug> at the bundle's head" \
  bash -c '[[ $(hunt-git b r bundle-restore) == $(git bundle list-heads "$0" | cut -d" " -f1) ]] && hunt-git b r bundle-restore' "$S/b/tip.bundle"
hunt-git b r integ-init main >/dev/null
echo more >"$T/wt/repo-hunt-b/more"; hunt-git b r commit integ "feat: more" >/dev/null
hunt-git b r bundle-restore >/dev/null 2>&1
check "bundle-restore never moves an existing, different branch" test $? -eq 1
hunt-git b r worktree-remove integ

echo "== hunt-git sync-base"
git init -q -b main "$T/up"
printf 'a\nb\nc\n' >"$T/up/f"
git -C "$T/up" add f && git -C "$T/up" commit -q -m base
git clone -q --bare "$T/up" "$T/up.git"
git clone -q "$T/up.git" "$T/sync"
git -C "$T/up" remote add origin "$T/up.git"
upstream() { # FILE CONTENT — a colleague's commit on the remote base
  printf '%b' "$2" >"$T/up/$1"; git -C "$T/up" add "$1"
  git -C "$T/up" commit -q -m "upstream: $1"; git -C "$T/up" push -q origin main
}
mkdir -p "$S/s"
jq -n --arg p "$T/sync" '{topic:"sync", matrix:["c1"], thresholds:{cap:3},
  repos:{r:{path:$p, forge:"local", owned:true, base:"main", mr_target:"main"}}}' >"$S/s/scope.json"
hunt-ledger init s >/dev/null; approve s
upstream g 'new\n'
hunt-git s r integ-init main >/dev/null
synced=$(hunt-git s r sync-base)
check "a hunt cut from a stale local base starts on the remote one" \
  test "$synced" = "$(git -C "$T/up" rev-parse main)" -a "$(hunt-git s r tip)" = "$synced"
SW=$T/wt/sync-hunt-s
echo mine >"$SW/mine"; hunt-git s r commit integ "fix: mine" >/dev/null
tip=$(hunt-git s r tip)
check "an unmoved base changes nothing and prints the tip" test "$(hunt-git s r sync-base)" = "$tip"
upstream h 'other\n'
synced=$(hunt-git s r sync-base)
check "a moved base: only the hunt's commit is on top of it" \
  test "$(git -C "$T/sync" log --format=%s "$(git -C "$T/up" rev-parse main)..$synced")" = "fix: mine"
check "the previous tip was bundled first" test "$(git bundle list-heads "$S/s/tip.bundle" | cut -d' ' -f1)" = "$tip"
check "run twice, the second changes nothing" test "$(hunt-git s r sync-base)" = "$synced"
printf 'a\nMINE\nc\n' >"$SW/f"; hunt-git s r commit integ "fix: f" >/dev/null
tip=$(hunt-git s r tip)
upstream f 'a\nTHEIRS\nc\n'
hunt-git s r sync-base >/dev/null 2>"$T/sync.err"
check "a conflicting base exits 1" test $? -eq 1
check "the conflict names the file" grep -q '(f)' "$T/sync.err"
check "after it, the tip and its clean worktree are back" bash -c '
  [[ $(hunt-git s r tip) == "$1" && -z $(git -C "$0" status --porcelain) \
     && $(git -C "$0" symbolic-ref --short HEAD) == hunt/s && $(git -C "$0" rev-parse HEAD) == "$1" ]]' "$SW" "$tip"
echo dirty >"$SW/dirty"
hunt-git s r sync-base >/dev/null 2>&1
check "sync-base refuses a dirty worktree" test $? -eq 1
rm -f "$SW/dirty"

# A git that kills its caller (kill -9) right after the call $KILL_AT names.
mkdir -p "$T/shim"
cat >"$T/shim/git" <<SH
#!/usr/bin/env bash
"$(command -v git)" "\$@"; rc=\$?
case " \$* " in *"\$KILL_AT"*) kill -9 "\$PPID" ;; esac
exit \$rc
SH
chmod +x "$T/shim/git"
killed_at() { # WORDS COMMAND... — the command, killed after the git call that holds WORDS
  local at=$1; shift
  ( KILL_AT=$at PATH="$T/shim:$PATH" "$@" >/dev/null 2>&1; exit $? ) 2>/dev/null
}
printf 'a\nTHEIRS\nc\n' >"$SW/f"; hunt-git s r commit integ "fix: f again" >/dev/null
hunt-git s r reset-tip "$(git -C "$SW" rev-parse HEAD~2)" >/dev/null   # the conflicting commits go
n=0
for at in " checkout -q --detach " " rebase -q " " checkout -q hunt/s " " reset -q --hard "; do
  n=$((n + 1)); upstream "k$n" "$n\n"
  killed_at "$at" hunt-git s r sync-base
  check "sync-base killed after$at" test $? -eq 137
  hunt-git s r abort integ >/dev/null 2>&1
  check "  abort integ, then sync-base, end on the remote base" bash -c '
    synced=$(hunt-git s r sync-base) && [[ $(hunt-git s r tip) == "$synced" ]] \
      && git -C "$0" merge-base --is-ancestor "$1" "$synced" && [[ $(git -C "$0" symbolic-ref --short HEAD) == hunt/s ]]' \
    "$SW" "$(git -C "$T/up" rev-parse main)"
done

git -C "$SW" checkout -q --detach && echo half >"$SW/f"
check "abort integ clears what a half-done checkout left" hunt-git s r abort integ
check "  and the worktree is clean, on its branch" test -z "$(git -C "$SW" status --porcelain)" -a "$(git -C "$SW" symbolic-ref --short HEAD)" = hunt/s

# Two hunts of one clone that sync at the same moment.
mkdir -p "$S/t"; cp "$S/s/scope.json" "$S/t/scope.json"; hunt-ledger init t >/dev/null; approve t
hunt-git t r integ-init main >/dev/null
rm -f "$T/sync.fail"
for n in 1 2 3 4 5; do
  upstream "p$n" "$n\n"
  hunt-git s r sync-base >/dev/null 2>&1 || echo s >>"$T/sync.fail" & a=$!
  hunt-git t r sync-base >/dev/null 2>&1 || echo t >>"$T/sync.fail" & b=$!
  wait "$a" "$b"
done
check "two hunts sync at once, five times, without a failure" test ! -e "$T/sync.fail"

# Another hunt fetches a rewritten base between the checks and the move: the
# commits of this one, which the base held a moment before, stay on its branch.
git clone -q --bare "$T/up.git" "$T/race.git"; git clone -q "$T/race.git" "$T/race"
mkdir -p "$S/race"
jq -n --arg p "$T/race" '{topic:"race", matrix:["c1"], thresholds:{cap:3},
  repos:{r:{path:$p, forge:"local", owned:true, base:"main", mr_target:"main"}}}' >"$S/race/scope.json"
hunt-ledger init race >/dev/null; approve race
hunt-git race r integ-init main >/dev/null
RW=$T/wt/race-hunt-race
echo kept >"$RW/kept"; hunt-git race r commit integ "fix: kept" >/dev/null
kept=$(hunt-git race r tip)
rewritten=$(git -C "$T/race" commit-tree -p "$kept^" -m "rewritten base" "$kept^^{tree}")
merged=$(git -C "$T/race" commit-tree -p "$kept" -m "upstream, after the merge" "$kept^{tree}")
git -C "$T/race" push -q origin "$merged:refs/heads/main"
mkdir -p "$T/shim2"
cat >"$T/shim2/git" <<SH
#!/usr/bin/env bash
"$(command -v git)" "\$@"; rc=\$?
case " \$* " in *" merge-base --is-ancestor $kept "*) "$(command -v git)" -C "$T/race" update-ref refs/remotes/origin/main $rewritten ;; esac
exit \$rc
SH
chmod +x "$T/shim2/git"
PATH="$T/shim2:$PATH" hunt-git race r sync-base >/dev/null 2>&1
check "the base was rewritten during sync-base" test "$(git -C "$T/race" rev-parse origin/main)" = "$rewritten"
check "a base rewritten during sync-base drops no commit of the hunt" \
  git -C "$T/race" merge-base --is-ancestor "$kept" "$(hunt-git race r tip)"

# The hunt starts on the remote base whatever the local branch holds.
git -C "$T/up" push -q origin main:develop
start_on() { # SLUG BASE — a hunt on a fresh clone whose local main holds a private commit
  mkdir -p "$S/$1"; jq --arg p "$T/$1" --arg b "$2" '.repos.r.path = $p | .repos.r.base = $b' "$S/s/scope.json" >"$S/$1/scope.json"
  hunt-ledger init "$1" >/dev/null; approve "$1"
  git -C "$T/$1" commit -q --allow-empty -m "private, never pushed"
  hunt-git "$1" r integ-init "$2" >/dev/null 2>&1
}
git clone -q "$T/up.git" "$T/ahead"; start_on ahead main
check "a local base ahead: its unpushed commit stays out" test "$(hunt-git ahead r tip)" = "$(git -C "$T/up" rev-parse main)"
git clone -q "$T/up.git" "$T/apart"; upstream z 'z\n'; start_on apart main
check "a local base that diverged: the tip is the remote base" test "$(hunt-git apart r tip)" = "$(git -C "$T/up" rev-parse main)"
git clone -q "$T/up.git" "$T/remote-only"; start_on remote-only develop
check "a base that exists only on the remote" test "$(hunt-git remote-only r tip)" = "$(git -C "$T/up.git" rev-parse develop)"
git -C "$T/ahead" remote set-url origin "$T/gone.git"
hunt-git ahead r worktree-remove integ; hunt-git ahead r bundle >/dev/null; hunt-git ahead r branch-delete hunt/ahead
hunt-git ahead r integ-init main >/dev/null 2>&1
check "integ-init fails when the remote cannot be read" test $? -eq 1
check "  and creates no branch" test -z "$(git -C "$T/ahead" branch --list 'hunt/*')"

echo "== hunt-forge (local)"
n1=$(hunt-forge g r issue-create --title "bug one" --body "observed / expected" --nonce n-1 --label hunt:g)
n1b=$(hunt-forge g r issue-create --title "bug one" --body "observed / expected" --nonce n-1 --label hunt:g)
check "issue-create is idempotent on its nonce" test "$n1" = 1 -a "$n1b" = 1
check "issue-find-nonce finds it" test "$(hunt-forge g r issue-find-nonce n-1)" = 1
hunt-forge g r issue-find-nonce n-none >/dev/null
check "issue-find-nonce exits 1 when absent" test $? -eq 1
check "the body carries hunt-nonce" bash -c 'hunt-forge g r issue-list | jq -e ".[0].body | contains(\"hunt-nonce: n-1\")" >/dev/null'
hunt-forge g r issue-label 1 --add hunt:fixed-local
check "issue-label adds" test "$(hunt-forge g r issue-list --label hunt:fixed-local | jq length)" -eq 1
hunt-forge g r issue-create --title x >/dev/null 2>&1
check "issue-create without --nonce is a usage error" test $? -eq 2
mkdir -p "$S/dead"
jq -n '{matrix:[], repos:{r:{forge:"gitlab", api_url:"https://127.0.0.1:9/api/v4", project:"a/b", token_env:"DEAD_TOKEN"}}}' >"$S/dead/scope.json"
hunt-ledger init dead >/dev/null; approve dead
DEAD_TOKEN=x hunt-forge dead r issue-create --title t --body b --nonce n-1 >/dev/null 2>&1
check "a failed nonce lookup creates nothing (exit 3, not a blind create)" test $? -eq 3
DEAD_TOKEN=x hunt-forge dead r issue-find-nonce n-1 >/dev/null 2>&1
check "issue-find-nonce tells a failed lookup (3) from an absent issue (1)" test $? -eq 3

echo "== hunt-push"
hunt-push g >/dev/null 2>&1
check "hunt-push refuses without a pass (exit 1)" test $? -eq 1
check "no converged event after a refusal" test -z "$(hunt-ledger read g | jq -r 'select(.kind == "converged")')"
hunt-git g r integrate hunt-fix/g/1 >/dev/null
printf 'a\nB1\nc\nd\n' >"$T/wt/repo-hunt-g-fix-1/f"
hunt-git g r commit fix-1 "fixup! fix: b (#1)" >/dev/null
hunt-git g r integrate hunt-fix/g/1 >/dev/null
frozen=$(hunt-git g r tip)
hunt-ledger append g forge-done '{"op":"issue-create","repo":"r","issue":1,"nonce":"n-1"}' >/dev/null
hunt-ledger append g pass-start "{\"n\":1,\"sha\":{\"r\":\"$frozen\"},\"cells_total\":1}" >/dev/null
hunt-push g >/dev/null 2>&1
check "hunt-push refuses while a cell has no verdict and the counter is not 0" test $? -eq 1
hunt-ledger append g verdict '{"pass":1,"cell":"c1","repo":"r","result":"clean","witness":"h"}' >/dev/null
hunt-ledger append g codex '{"repo":"r","issue":1,"result":"pending"}' >/dev/null
hunt-ledger append g label '{"repo":"r","issue":1,"label":"fixed-local"}' >/dev/null
hunt-push g >/dev/null 2>&1
check "hunt-push refuses while a Codex review is pending" test $? -eq 1
hunt-ledger append g codex '{"repo":"r","issue":1,"result":"done"}' >/dev/null
check "hunt-push pushes once converged" hunt-push g
pushed=$(git -C "$T/origin.git" rev-parse refs/heads/hunt/g 2>/dev/null)
check "the remote has hunt/g" test -n "$pushed"
check "the pushed tree is the frozen tree" git -C "$R" diff --quiet "$frozen" "$pushed"
check "the fixup! commit was squashed" test "$(git -C "$R" log --format=%s main.."$pushed" | grep -c fixup)" -eq 0
check "converged, push and mr-opened are in the ledger" \
  test "$(hunt-ledger read g | jq -rs '[.[] | select(.kind | IN("converged","push","mr-opened")) | .kind] | join(",")')" = converged,push,mr-opened
check "the MR closes the fixed issue" grep -q 'Closes #1' <(jq -r .body "$S/g/forge-local/r/mrs/1.json")
check "the issue moved to hunt:fixed" test "$(hunt-forge g r issue-list | jq -r '.[0].labels | index("hunt:fixed") != null')" = true
check "state is awaiting-merge" test "$(jq -r .state "$S/g/status.json")" = awaiting-merge
check "a second hunt-push is idempotent" hunt-push g
check "still one MR" test "$(ls "$S/g/forge-local/r/mrs" | wc -l)" -eq 1
check "hunt-push leaves no push token behind" test ! -e "$S/g/.push-token"
hunt-push g --repin >/dev/null 2>&1
check "--repin with no dependency has nothing to do" test $? -eq 0

echo "== hunt-push (killed after the push)"
mkdir -p "$S/kp"; cp "$S/g/scope.json" "$S/kp/scope.json"; hunt-ledger init kp >/dev/null; approve kp
hunt-git kp r integ-init main >/dev/null; KW=$T/wt/repo-hunt-kp
echo 1 >"$KW/k"; hunt-git kp r commit integ "fix: k" >/dev/null
echo 2 >"$KW/k"; hunt-git kp r commit integ "fixup! fix: k" >/dev/null
hunt-ledger append kp pass-start "{\"n\":1,\"sha\":{\"r\":\"$(hunt-git kp r tip)\"},\"cells_total\":1}" >/dev/null
hunt-ledger append kp verdict '{"pass":1,"cell":"c1","repo":"r","result":"clean"}' >/dev/null
killed_at " reset -q --hard " hunt-push kp
check "hunt-push killed while it moves hunt/<slug>" test $? -eq 137
check "  run again, it exits 0" hunt-push kp
check "  the branch is on the pushed commit, and one MR is open" \
  test "$(hunt-git kp r tip) $(ls "$S/kp/forge-local/r/mrs" | wc -l)" = "$(git -C "$T/origin.git" rev-parse refs/heads/hunt/kp) 1"
mkdir -p "$S/kq"; cp "$S/g/scope.json" "$S/kq/scope.json"; hunt-ledger init kq >/dev/null; approve kq
hunt-git kq r integ-init main >/dev/null; KW=$T/wt/repo-hunt-kq
echo 1 >"$KW/k"; hunt-git kq r commit integ "fix: k" >/dev/null
echo 2 >"$KW/k"; hunt-git kq r commit integ "fixup! fix: k" >/dev/null
hunt-ledger append kq pass-start "{\"n\":1,\"sha\":{\"r\":\"$(hunt-git kq r tip)\"},\"cells_total\":1}" >/dev/null
hunt-ledger append kq verdict '{"pass":1,"cell":"c1","repo":"r","result":"clean"}' >/dev/null
killed_at " checkout -q -f " hunt-push kq
check "hunt-push killed before it moves hunt/<slug>, then run again" hunt-push kq
check "  the branch is on the pushed commit" \
  test "$(hunt-git kq r tip) $(git -C "$KW" symbolic-ref --short HEAD)" = "$(git -C "$T/origin.git" rev-parse refs/heads/hunt/kq) hunt/kq"

echo "== hunt-push (a dependency and its consumer)"
for r in lib app; do
  git init -q -b main "$T/$r"
  echo "$r" >"$T/$r/README"
  git -C "$T/$r" add README && git -C "$T/$r" commit -q -m base
  git init -q --bare "$T/$r.git"
  git -C "$T/$r" remote add origin "$T/$r.git"
  git -C "$T/$r" push -q origin main
done
mkdir -p "$S/m"
jq -n --arg l "$T/lib" --arg a "$T/app" '{topic:"two repos", matrix:["c1"], thresholds:{cap:3},
  repos:{lib:{path:$l, forge:"local", owned:true, base:"main", mr_target:"main", go:{module:"example.com/lib"}},
         app:{path:$a, forge:"local", owned:true, base:"main", mr_target:"main", depends_on:["lib"],
              repin:{cmd:["sh","-c","echo {dep.go.module}@{sha} >dep.pin"], env:{}}}}}' >"$S/m/scope.json"
hunt-ledger init m >/dev/null; approve m
hunt-git m lib integ-init main >/dev/null; hunt-git m app integ-init main >/dev/null
fl=$(hunt-git m lib tip); fa=$(hunt-git m app tip)
hunt-ledger append m pass-start "{\"n\":1,\"sha\":{\"lib\":\"$fl\",\"app\":\"$fa\"},\"cells_total\":1}" >/dev/null
hunt-ledger append m verdict '{"pass":1,"cell":"c1","result":"clean"}' >/dev/null
check "hunt-push converges on two repositories" hunt-push m
check "the dependency is pushed before its consumer" \
  test "$(hunt-ledger read m | jq -rs '[.[] | select(.kind == "push") | .repo] | join(",")')" = lib,app
check "the consumer is re-pinned on the dependency's pushed SHA" \
  test "$(git -C "$T/app.git" show "hunt/m:dep.pin")" = "example.com/lib@$fl"
check "the consumer's MR is a draft waiting for the dependency" \
  test "$(jq -r '"\(.draft) \(.title | test("waits for the merge of lib"))"' "$S/m/forge-local/app/mrs/1.json")" = "true true"
hunt-push m --repin >/dev/null 2>&1
check "--repin is refused without the dependency's merge SHA" test $? -eq 1
git -C "$T/lib" commit -q --allow-empty -m merge && msha=$(git -C "$T/lib" rev-parse HEAD)
hunt-ledger append m merged '{"repo":"lib","mr":1,"merge_sha":"'"$msha"'"}' >/dev/null
check "--repin re-pins on the merge SHA and pushes" hunt-push m --repin
check "the pushed consumer pins the merge SHA" test "$(git -C "$T/app.git" show "hunt/m:dep.pin")" = "example.com/lib@$msha"
check "repin and push events are in the ledger" \
  test "$(hunt-ledger read m | jq -rs '[.[] | select(.kind == "repin" or (.kind == "push" and .repin == true)) | .kind] | join(",")')" = repin,push

echo "== hunt-push (a waived cell, a ledger over 128 KiB)"
mkdir -p "$S/w"
jq -n --arg p "$R" '{topic:"waived", matrix:[{id:"c1", repo:"r"}, {id:"c2", repo:"r"}], thresholds:{cap:3},
  repos:{r:{path:$p, forge:"local", owned:true, base:"main", mr_target:"main"}}}' >"$S/w/scope.json"
hunt-ledger init w >/dev/null; approve w
hunt-git w r integ-init main >/dev/null
hunt-ledger append w pass-start "{\"n\":1,\"sha\":\"$(hunt-git w r tip)\",\"cells_total\":2}" >/dev/null
hunt-ledger append w verdict '{"pass":1,"cell":"c1","repo":"r","result":"clean"}' >/dev/null
hunt-ledger append w verdict '{"pass":1,"cell":"c2","repo":"r","result":"waived","issue":5}' >/dev/null
hunt-push w >/dev/null 2>"$T/w.err"
check "a waived cell whose issue waits for nothing is refused" test $? -eq 1
check "the refusal names the cell" grep -q 'c2.*waived' "$T/w.err"
hunt-ledger append w decision '{"repo":"r","issue":5,"title":"keep or drop","question":"?"}' >/dev/null
hunt-ledger append w label '{"repo":"r","issue":5,"label":"reopened"}' >/dev/null
hunt-ledger append w label '{"repo":"r","issue":5,"label":"fixed-local"}' >/dev/null
hunt-push w >/dev/null 2>&1
check "a decision taken since no longer waives the cell" test $? -eq 1
hunt-ledger append w label '{"repo":"r","issue":5,"label":"hunt:off-topic"}' >/dev/null
hunt-ledger append w closed '{"repo":"r","issue":5,"since_sha":"abc"}' >/dev/null
hunt-push w >/dev/null 2>&1
check "nor does an issue closed since" test $? -eq 1
hunt-ledger append w decision '{"repo":"r","issue":5,"title":"keep or drop","question":"?"}' >/dev/null
hunt-ledger append w label '{"repo":"r","issue":5,"label":"hunt:needs-decision"}' >/dev/null
# Fixed, then a decision asked on it: not to be closed.
hunt-ledger append w label '{"repo":"r","issue":6,"label":"fixed-local"}' >/dev/null
hunt-ledger append w decision '{"repo":"r","issue":6,"title":"x","question":"?"}' >/dev/null
hunt-ledger append w label '{"repo":"r","issue":7,"label":"hunt:fixed-local"}' >/dev/null
# A verdict of another pass: the gate leaves it out, the text of the MR too.
hunt-ledger append w verdict '{"pass":2,"cell":"c1","repo":"r","result":"waived","issue":9}' >/dev/null
from=$(hunt-ledger read w | tail -n 1 | jq .seq)
jq -cn --argjson f "$from" '$f + range(1; 1201) | {seq:., ts:1, kind:"job", label:"witness c1 with a label of a usual length",
  rc:0, exclusive:false, waited_ms:0, run_ms:10, concurrency:1}' >>"$S/w/ledger.jsonl"
hunt-ledger rebuild w >/dev/null
check "the ledger is larger than one argument may be" test "$(wc -c <"$S/w/ledger.jsonl")" -gt 131072
check "hunt-push pushes with a waived cell and a long ledger" hunt-push w
check "the MR lists the waived issue as not fixed, and does not close it" \
  bash -c 'b=$(jq -r .body "$0"); grep -q "Not fixed" <<<"$b" && grep -q "Issue #5:" <<<"$b" && ! grep -qiE "(clos|fix|resolv)[a-z]*:? +#5" <<<"$b"' "$S/w/forge-local/r/mrs/1.json"
check "a verdict of another pass adds nothing to the MR" \
  test "$(jq -r .body "$S/w/forge-local/r/mrs/1.json" | grep -c 'Issue #9:')" = 0
check "it closes the fixed issue, not the one that waits for a decision since" \
  test "$(jq -r .body "$S/w/forge-local/r/mrs/1.json" | grep '^Closes' | paste -sd ' ' -)" = "Closes #7"

echo "== scope bound to its approval"
mkdir -p "$S/sb"
jq -n --arg p "$R" '{matrix:["c1"], repos:{r:{path:$p, forge:"local", owned:true, base:"main",
  env:{FOO:"bar", LD_PRELOAD:"/nonexistent.so", PATH:"/nowhere"}}}}' >"$S/sb/scope.json"
hunt-ledger init sb >/dev/null
hunt-ledger append sb start "{\"scope_sha256\":\"$(sha256sum "$S/sb/scope.json" | cut -d' ' -f1)\"}" >/dev/null
check "the approved scope passes scope-check" hunt-ledger scope-check sb
check "a job gets the scope's env but never LD_PRELOAD or PATH from it" \
  env HUNT_SLUG=sb HUNT_REPO=r hunt-queue -- /bin/sh -c '[ "$FOO" = bar ] && [ -z "${LD_PRELOAD:-}" ] && [ "$PATH" != /nowhere ]'
jq '.repos.r.forge = "gitlab" | .repos.r.api_url = "https://elsewhere.invalid"' "$S/sb/scope.json" >"$T/sb.json" && mv "$T/sb.json" "$S/sb/scope.json"
for c in "hunt-forge sb r issue-list" "hunt-git sb r tip" "hunt-push sb" "env HUNT_SLUG=sb hunt-queue -- true"; do
  $c >/dev/null 2>&1
  check "an edit after approval stops: $c (exit 1)" test $? -eq 1
done
hunt-ledger append sb scope-update "{\"scope_sha256\":\"$(sha256sum "$S/sb/scope.json" | cut -d' ' -f1)\"}" >/dev/null
check "a scope-update with the new hash approves the edit" hunt-ledger scope-check sb

echo "== hunt-ledger rules"
P=$T/proj; mkdir -p "$P/.claude"; F=$P/.claude/settings.local.json
new_hunt r1; new_hunt r2; approve r2
hunt-ledger rules r1 --on --project "$P" >/dev/null 2>&1
check "rules --on before the approval is refused and writes nothing" test $? -eq 1 -a ! -e "$F"
approve r1
printf '%s\n' '{"env":{"A":"1"},"permissions":{"allow":["Bash(ls:*)"],"deny":["Bash(git push:*)"]}}' >"$F"
cp "$F" "$T/before.json"
check "rules --on" hunt-ledger rules r1 --on --project "$P"
check "it adds the missing deny and allow rules, once, and keeps the rest" test "$(jq -c '
  [.env.A, (.permissions.deny | sort), (.permissions.allow | length), (.permissions.allow | index("Bash(hunt-queue:*)") != null)]' "$F")" \
  = '["1",["Bash(git -C:*)","Bash(git -c:*)","Bash(git push:*)"],7,true]'
cp "$F" "$T/on.json"
check "a second --on changes nothing" bash -c 'hunt-ledger rules r1 --on --project "$0" && cmp "$1" "$2"' "$P" "$F" "$T/on.json"
hunt-ledger rules r2 --on --project "$P" >/dev/null
hunt-ledger rules r1 --off 2>/dev/null
check "--off leaves the rules while another hunt uses the project" cmp "$F" "$T/on.json"
hunt-ledger rules r2 --off
check "the last --off gives back the user's file, their own deny rule included" \
  test "$(jq -S . "$F")" = "$(jq -S . "$T/before.json")"
check "--off with nothing recorded does nothing" hunt-ledger rules r2 --off
printf '{"permissions":' >"$F"
hunt-ledger rules r1 --on --project "$P" >/dev/null 2>&1
check "an unreadable settings file is refused and left alone" test $? -eq 1 -a "$(cat "$F")" = '{"permissions":'
rm -f "$F"
hunt-ledger rules r1 --on --project "$P" >/dev/null
check "--on creates the file when the project has none" test "$(jq '.permissions.deny | length' "$F")" -eq 3
hunt-ledger rules r1 --off
check "--off removes a file it created and nobody else filled" test ! -e "$F" -a ! -e "$S/r1/rules.json"

echo "== hunt-status"
check "the table renders" bash -c 'hunt-status g | grep -q "Compteur"'
check "no rules, no Permissions line" bash -c '! hunt-status g | grep -q "Permissions"'
printf '{}' >"$S/g/rules.json"
check "rules still in place are shown" bash -c 'hunt-status g | grep -q "Permissions.*rules g --off"'
rm -f "$S/g/rules.json"
check "--json is status.json" test "$(hunt-status g --json | jq -S .)" = "$(jq -S . "$S/g/status.json")"
watched() { # FILE [--all] — what --watch prints for one job, one finding, one tip-after
  HUNT_WATCH_INTERVAL=0.2 hunt-status wit --watch ${2:+"$2"} >"$1" & local w=$!
  sleep 1
  hunt-ledger append wit job '{"label":"quiet","rc":0}' >/dev/null
  hunt-ledger append wit finding '{"repo":"r","cell":"c1","summary":"loud"}' >/dev/null
  hunt-ledger append wit verdict '{"cell":"c1","result":"clean"}' >/dev/null
  hunt-ledger append wit tip-after '{"repo":"r","sha":"abc"}' >/dev/null
  sleep 1.5; kill "$w"; wait "$w" 2>/dev/null
}
watched "$T/watch"
check "--watch prints a finding and a tip-after, not the job nor the verdict" \
  test "$(awk '{ print $2 }' "$T/watch" | paste -sd ' ' -)" = "finding tip-after"
watched "$T/watch-all" --all
check "--watch --all prints every event" \
  test "$(awk '{ print $2 }' "$T/watch-all" | paste -sd ' ' -)" = "job finding verdict tip-after"
seq0=$(hunt-ledger read wit | tail -n 1 | jq .seq)
hunt-ledger append wit finding '{"repo":"r","cell":"c1","summary":"between two watches"}' >/dev/null
HUNT_WATCH_INTERVAL=0.2 hunt-status wit --watch --since "$seq0" >"$T/watch-since" & w=$!
sleep 1; kill "$w"; wait "$w" 2>/dev/null
check "--watch --since prints what came between two watches" grep -q 'between two watches' "$T/watch-since"
hunt-status wit --watch --since x >/dev/null 2>&1
check "--since wants a seq (exit 2)" test $? -eq 2
mkdir -p "$S/v99"; echo '{"matrix":[]}' >"$S/v99/scope.json"
cp "$HERE/fixtures/status-v99.json" "$S/v99/status.json"
hunt-status v99 >/dev/null 2>&1
check "an unknown format version is refused" test $? -eq 1
cp "$HERE/fixtures/status-torn.json" "$S/v99/status.json"
hunt-status v99 >/dev/null 2>&1
check "a torn status.json is refused" test $? -eq 1
cp "$HERE/fixtures/status-v1.json" "$S/v99/status.json"
check "the v1 fixture renders" bash -c 'hunt-status v99 | grep -q "Décisions"'
shape='def shape: [paths | select(all(.[]; type == "string")) | join(".")]
         | map(select(test("^(pause|busy|codex\\.by_issue)\\.") | not)) | sort; shape'
check "the v1 fixture has the shape hunt-ledger writes" \
  test "$(jq -c "$shape" "$HERE/fixtures/status-v1.json")" = "$(jq -c "$shape" "$S/g/status.json")"
check "the v1 fixture is at most 16 KiB" test "$(wc -c <"$HERE/fixtures/status-v1.json")" -le 16384
check "--install-watchdog writes a service and a timer" \
  bash -c 'hunt-status --install-watchdog >/dev/null && [[ -f $HOME/.config/systemd/user/hunt-watchdog.timer ]] \
           && grep -q -- "--watchdog" "$HOME/.config/systemd/user/hunt-watchdog.service"'
check "--remove-watchdog removes them" \
  bash -c 'hunt-status --remove-watchdog && [[ ! -e $HOME/.config/systemd/user/hunt-watchdog.timer ]]'
mkdir -p "$S/wd"; echo "$DEFAULT_SCOPE" >"$S/wd/scope.json"
sleep 30 & gone=$!
HUNT_OWNER_PID=$gone hunt-ledger init wd >/dev/null
hunt-ledger owner wd --set-state hunting
kill "$gone"; wait "$gone" 2>/dev/null
before=$(jq -r '.hunts[] | select(.slug == "wd") | .beat' "$S/active.json")
hunt-status --watchdog
check "the watchdog flags a dead owner with a stall event" \
  test "$(hunt-ledger read wd | jq -r 'select(.kind == "stall") | .reason')" = owner-dead
check "the watchdog stamps watch but never beat" \
  test "$(jq -r '.hunts[] | select(.slug == "wd") | "\(.beat) \(.watch > 0)"' "$S/active.json")" = "$before true"
hunt-status --watchdog
check "a second watchdog run does not repeat the stall" test "$(hunt-ledger read wd | jq -c 'select(.kind == "stall")' | wc -l)" -eq 1

echo
printf '%d passed, %d failed\n' "$pass" "$fail"
[[ $fail -eq 0 ]]
