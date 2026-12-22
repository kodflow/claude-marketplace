# /hunt --resume — rebuild everything from the ledger

The resume path is also the path of every pass boundary: root relaunches each
role with a context rebuilt from the ledger, never from its own memory. If
this module works, a `/clear` in the middle of a hunt costs a few minutes.

```text
/hunt --resume <slug>
```

---

## 1. Ownership

- `hunt-ledger init <slug>` takes over the slug in `active.json` with this
  session's process identity (the nearest `claude` ancestor); it refuses
  (exit 1) while the recorded owner process is still alive and is not this
  session (same pid, start time and boot). Two sessions never drive one hunt.
  It keeps `created` and the state, and rebuilds `status.json`.
- Preflight runs again (`SKILL.md` phase 0) — the machine may have changed
  since; the budget is recomputed and recorded.
- `hunt-ledger rebuild <slug>` — `status.json` rebuilt from the whole ledger,
  rewritten in the current format if the format changed.

## 2. Repositories back to a known state

First: if the ledger has no `start`, the approval was never recorded, and every
script refuses the scope. Show the approval screen of `SKILL.md`, Phase 1, again; on
**start**, run Phase 2 from step 1 and leave the rest of this module. Never write
that event without the answer: `scope.json` may have changed since.

Then: if the ledger has no `pass-start` and one `owned` repository has no
`tip-after`, the start was never finished, whatever stopped it. Run
`hunt-git <slug> <repo> abort integ` for each integration worktree that exists,
then Phase 2 of `SKILL.md` again from step 2 (every step may be repeated; the
`label` events of step 1 too, when they are missing), and leave the rest of this
module.

Otherwise, per `owned` repository, in the integration worktree and every hunt
worktree:

1. abort any rebase, cherry-pick or merge in progress —
   `hunt-git <slug> <repo> abort integ` for the integration worktree, which also
   puts it back on `hunt/<slug>`,
   `abort <name>` for the others;
2. reset `hunt/<slug>` to the SHA of the last `tip-after`
   (`hunt-git <slug> <repo> reset-tip <sha>`, refused unless that SHA is an
   ancestor of the tip); a `tip-before` with no `tip-after` is an integration
   that never happened. Exception: a `tip-before` written for `sync-base` (`issues`
   empty) with no `tip-after` — do not reset. Run `sync-base` again (it changes nothing when the
   base is already in). Exit 0: go on from step 4 of `convergence.md` §1. Any other
   exit: append `pause` as its step 3 says, no `tip-after`, and stop here. The old tip is no longer an ancestor, so `reset-tip` and
   `bundle-restore` both refuse it;
3. if the branch is missing, `hunt-git <slug> <repo> bundle-restore`
   recreates it at the head of the verified bundle (`tip.bundle`, or
   `tip-<repo>.bundle` when the scope has several repositories), then
   `hunt-git <slug> <repo> integ-init <base>` re-attaches the integration
   worktree. If it exists but does not match, `bundle-restore` refuses to move
   it and only fetches the bundle's objects: `reset-tip <bundle sha>` when that
   SHA is an ancestor, otherwise the user decides;
4. when the tip is the SHA of the last `tip-after` and no `bundle` event of this
   repository has that `sha`, the session stopped between the two: run
   `hunt-git <slug> <repo> bundle` and append `bundle`.

## 3. Worktrees: resume or discard

Every `$HUNT_WORKTREES/<repo>-hunt-<slug>-*` (default
`~/Projects/.worktrees`, `<repo>` the basename of the scope's `path`) is
classified from the ledger:

| Worktree | Ledger says | Decision |
|----------|-------------|----------|
| `fix-<N>` | open `claim`, commits beyond the tip | **resume** — the fixer continues there |
| `fix-<N>` | issue integrated or released | discard |
| `ver-<seq>` | finding without `confirmed`/`rejected` | discard; launch a fresh verifier |
| `sha-<k>` | pass not ended | discard; the hunter replays the cells without a verdict |
| integration | — | keep |
| unknown | not in the ledger | report it, do not delete it |

Discard with `hunt-git <slug> <repo> worktree-remove <name>`.

## 4. Processes and queue

- Stop the hunt's leftover jobs: with the host's `lourd`, each job runs in a
  transient `run-*.scope` unit; the unit names no slug, so stop only those
  whose processes run in this hunt's worktrees (`systemctl --user status
  'run-*.scope'`). Queue records and job temporary directories of dead pids are purged by the
  next `hunt-queue` start; nothing to do by hand.
- Forge intents without their done: `hunt-forge … issue-find-nonce <nonce>`
  for each, then append the missing `forge-done` or allow the retry.

## 5. Follow

Run `hunt-ledger rules <slug> --on --project <project directory>` again: it adds
only what is missing. Re-arm Monitor on `hunt-status <slug> --watch --since <seq>`
(`timeout_ms` 1800000), `<seq>` being that of the last line received, or the seq the
previous watch started from, or after a `/clear` the seq the rebuild started from, and re-install the watchdog
with `hunt-status --install-watchdog` — always on resume: the unit names the
script by its absolute path, which changes with every plugin update.

Append `resume` (`from_seq`: the seq the rebuild started from) **only when the
hunt may run again**: the event moves a `paused` hunt back to `hunting`. A
hunt whose pause reason still holds stays paused, with no `resume`.

## 6. Roles

From the ledger, for each role that was alive (`agent` without `agent-end`):

1. **by id first** — SendMessage to the recorded agent id with "resume from
   seq <n>: <its open work>";
2. no answer, or the id is unknown to this session → a **fresh** agent, never
   named, with a brief rebuilt from the ledger: its open claim or pass, the
   cells without a verdict, the failing witnesses, the decisions taken.

A role is relaunched only when idle in the ledger's eyes (no open claim, no
`tip-before` without `tip-after` after step 2).

## 7. States

| State at resume | Continue with |
|-----------------|---------------|
| `hunting` | dispatch per `roles.md` |
| `paused` | show the reason; resume only once it is resolved (`permission`: an allow rule added; `disk`: space freed; `cap`: counter ≤ threshold; `user`: the named cause is solved, `auth` or `sync-base` exits 0) |
| `frozen`, `final-pass` | `convergence.md` §1–2 — the frozen SHA must still be the tip, else back to hunting |
| `pushing` | `hunt-push <slug>` again — it is idempotent on what it already pushed and the MRs it already opened |
| `awaiting-merge` | check the MRs (`convergence.md` §4) |
| `done` | offer teardown |
