# Techniques by symptom

Read the one section that matches the symptom. Run every command that writes in
the disposable copy; read-only Git commands run in the repository. Check a
flag with the tool's own help when it is refused.

- [1. Flaky test, intermittent failure](#1-flaky-test-intermittent-failure)
- [2. Race, wrong order](#2-race-wrong-order)
- [3. Hang, deadlock](#3-hang-deadlock)
- [4. It worked before](#4-it-worked-before)
- [5. Works here, fails there](#5-works-here-fails-there)
- [6. Wrong value, no exception](#6-wrong-value-no-exception)
- [7. Leak, growth](#7-leak-growth)
- [8. Slowness](#8-slowness)

## 1. Flaky test, intermittent failure

**First command:** measure the failure rate p before changing anything.

```bash
n=50; f=0; i=0
while [ $i -lt $n ]; do <reproduction> >"run-$i.log" 2>&1 || f=$((f+1)); i=$((i+1)); done
echo "$f failures in $n runs"
```

- Go: `-count=1` in the loop, or a cached pass is counted as a run.
- Then compare three rates: the test alone, its whole package, its package in
  random order. Go: `go test -run '^TestX$' -count=50`, `go test -count=50`,
  `go test -count=50 -shuffle=on` (it prints the seed; `-shuffle=<seed>` replays
  it). pytest: `--count=50` needs pytest-repeat; with pytest-randomly installed
  the order is already random, `-p no:randomly` restores the file order.
- No failure at all: add load (`go test -cpu 1,2,8`, several copies at once).

**It proves:** fails alone, the cause is inside the test or its code. Fails only
with the others, either a neighbour leaves state behind or both want the same live
resource (port, file, database). Two hypotheses: halve the set of neighbours until
one remains, then run the pair one after the other, and at the same time.

**How many green runs accept a fix:** n such that (1-p)^n < 0.01.

| p | 50% | 20% | 10% | 5% | 1% |
|---|---|---|---|---|---|
| green runs | 7 | 21 | 44 | 90 | 459 |

p is itself an estimate. With fewer than about 10 failures seen, use the lower
plausible rate: 5 failures in 50 runs is compatible with 4%, so 113 runs, not 44.

**It does not prove** the cause: a rate that drops after a change may come from
the timing the change altered. **False lead:** a retry or a longer timeout turns
the test green and leaves the defect.

## 2. Race, wrong order

**First command:** the detector, on the reproduction, several times.

- Go: `go test -race -count=20 ./<package>` (needs cgo, and a C compiler outside macOS).
- C, C++: build everything with `-fsanitize=thread -g -O1`, then run. Libraries
  built without the flag cause missed races and false reports.

**It proves:** a report names two conflicting accesses and their stacks. That is
a defect; whether it is *this* defect still needs the test in both directions.
**It does not prove** absence: only the code that ran is checked, and a wrong
order between correctly locked steps is not a data race.

1. List each piece of shared state, who reads it, who writes it, and what orders
   those accesses (lock, channel, transaction, join). A blank cell is a hypothesis.
2. Widen the window: a temporary delay on ONE side, between the two accesses.
   The predicted interleaving should now fail nearly every time. Move the delay
   to the other side: the failure should go away or change as predicted.
3. Remove the delay. It proves an interleaving; it never fixes one.

**False lead:** a log line or a debugger that makes the failure vanish. It
changed the timing, not the cause.

## 3. Hang, deadlock

**First command:** dump all stacks twice, 10 s apart, with a tool that leaves the
process alive. Same stacks: blocked. Different stacks: a loop, or only slow.

| Runtime | Command |
|---|---|
| Go, with `net/http/pprof` | `curl -s 'http://<host>/debug/pprof/goroutine?debug=2'` |
| Go, without | the `dlv` command below |
| Python | `py-spy dump --pid <pid>` (root for a process that is not a child) |
| JVM | `jcmd <pid> Thread.print -l`, or `jstack -l <pid>` |
| Native | `gdb -p <pid> -batch -ex 'thread apply all bt'` |

```bash
# the last n answers "kill the process?": it stays alive
printf 'goroutines -t\nquit\nn\n' | dlv attach <pid> --allow-non-terminal-interactive=true
```

SIGQUIT in Go prints every goroutine once and kills the process: use it for a
single dump. For a hung test, `go test -timeout 30s` prints them the same way.

**It proves:** who waits, and where. Build the wait-for list: thread, what it
holds, what it waits for. A cycle is a deadlock. No cycle: look for a missing
wake-up, or a peer that never answers (a network call without a timeout).
**It does not prove** who should have released it: that is in the code path that
returned early. **False lead:** the many idle workers parked in a pool.

## 4. It worked before

**First command:** `git bisect`, on the machine that shows the bug. It needs Git
history, so the worker runs it in its own worktree, not in the copy.

```bash
git bisect start <bad> <good>
git bisect run /path/outside/the/tree/check.sh
git bisect reset
```

- `check.sh` exits 0 for good, 1 for bad, 125 when the commit cannot be tested:
  `make || exit 125`. An exit code above 127 stops the bisection.
- Keep the script and the new test outside the tree: older commits lack them.
- The bug needs the uncommitted diff: start from a clean worktree and let the
  script put the diff in and take it out, so that the next checkout is not blocked:

  ```bash
  git apply --index "$DIFF" || exit 125      # DIFF: made once, outside the tree (below)
  <reproduction>; rc=$?
  git apply --index -R "$DIFF" || exit 128   # stops the bisection: clean the worktree first
  exit $rc
  ```

  `git diff --binary HEAD` leaves out the files that git does not follow. When the
  reproduction needs some (a fixture, a local configuration), name each one in the
  brief. The script copies each one in just before the reproduction; right after it, and
  before the diff comes out, it takes those out, and those only:
  `git checkout -q -- "$f" 2>/dev/null || rm -f -- "$f"`. An older commit may follow a file
  of that name: this puts its own text back, where a plain removal would block the next
  checkout.

- Verify both ends by hand first. An intermittent bug needs enough runs per
  commit (section 1), or one lucky pass sends the search the wrong way.

**It proves:** the first commit where the check fails. **It does not prove** that
the commit is wrong: it may only uncover an older defect. **False lead:** no
commit is guilty because a dependency, an image or the data changed: section 5.

## 5. Works here, fails there

**First command:** the same listing on both sides, then `diff`: tool and
dependency versions, architecture (`uname -m`), `locale`, `date +%Z`, `ulimit -a`,
the names of the environment variables (never paste their values: they hold secrets).

Then the usual suspects: file-name case, line endings, a file present here but
not committed (`git status --short --ignored`), CPU count and memory limit, clock, DNS.

Change ONE difference at a time, on the side that works, until it fails.
**It proves:** a single difference that turns the failure on. **It does not
prove** why: follow it to the line that depends on it. **False lead:** aligning
everything at once. It works, and nobody knows which difference mattered.

## 6. Wrong value, no exception

**First command:** print the wrong value where it is seen, then one step upstream,
with its type and unit, until you reach the first place where it is wrong.

- On a long path, start in the middle: a right value there puts the fault downstream.
- Assert the invariant at each boundary (parse, store, load, convert, send). The
  first assertion that fails is the fault's address.
- Try the edge inputs: empty, zero, negative, maximum, non-ASCII, end of month.

**It proves:** the step that turns a right value into a wrong one. **It does not
prove** that this step is at fault: its input may break a contract it relies on.
**False lead:** a stale cache or an old build. Change a visible string first, to
be sure the code you read is the code that runs.

## 7. Leak, growth

**First command:** two heap profiles under a steady load, a known interval apart,
then their difference.

- Go: `curl -so a.pb 'http://<host>/debug/pprof/heap?gc=1'`, later `b.pb`, then
  `go tool pprof -top -base a.pb b.pb`. Compare the goroutine count too.
- Python: `tracemalloc.start()`, two `take_snapshot()`, `b.compare_to(a, 'lineno')`.
- JVM: `jcmd <pid> GC.class_histogram`, twice.
- Node: start with `--heapsnapshot-signal=SIGUSR2`, send the signal twice, compare
  the snapshots in the browser's developer tools.
- Descriptors on Linux: `ls /proc/<pid>/fd | wc -l`, twice.

**It proves:** which allocation site grows. **It does not prove** who keeps the
reference: look for the map, list, listener or timer that is never emptied.
**False lead:** a cache that fills then stops, or resident memory the runtime has
not returned yet. Growth must continue after the warm-up.

## 8. Slowness

**First command:** a profile, before any hypothesis.

- Go: `go test -run '^$' -bench <name> -cpuprofile cpu.out`, then
  `go tool pprof -top cpu.out`; on a server `/debug/pprof/profile?seconds=30`.
- Python: `py-spy record --duration 30 -o profile.svg --pid <pid>`. Node: `node --cpu-prof <script>`.
- JVM: `jcmd <pid> JFR.start duration=60s filename=rec.jfr`.
- CPU idle while it is slow: it waits. Go: `/debug/pprof/block` and `mutex` (off
  until the program sets their rate). Database: `EXPLAIN` on the slow query, and
  the number of queries per request.

**It proves:** where the time goes. **It does not prove** that the hot spot can be
avoided. Compare before and after on the same machine with the same input:
`benchstat old.txt new.txt` from at least 10 runs each (`-count=10`), or
`hyperfine --warmup 3 '<before>' '<after>'`. **False lead:** one timing of each.
