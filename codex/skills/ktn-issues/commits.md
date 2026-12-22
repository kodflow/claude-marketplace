# /ktn-issues — commits and history

One commit per issue, each with `Fixes #N`, the commits of one train on one
branch, each train its own PR. The history is the review artefact: a reviewer reads one commit and sees one
issue, its red case, its fix and its control — nothing else.

---

## Branches

- One branch per train (`fix/issues-<train>-<date>`), cut from the fetched base
  branch of phase 0 — `origin/develop` when the target has a `develop` branch,
  else its default branch — in a worktree of the train, where only its keeper
  works (Roles table of `SKILL.md`). A train that measures over the
  soft review ceiling is split at an issue boundary into two branches, never
  pushed whole.
- Parallel agents each work in a worktree and branch of their own, cut from the
  same base. The keeper cherry-picks their single commit onto its train branch in
  issue-number order. Never let two agents commit to the same branch.

## The commit

```
fix(<rule-or-area>): <what is now true, in one line> (#N)

<the precise case, the condition added, the control and what it proves>

Fixes #N
```

Exactly one issue per commit, and one commit per issue: no "and also #M", no
issue spread over three commits. Open equivalents fixed by the same change get
their own `Fixes #M` line in that commit only when the change is literally the
same; otherwise they get their own commit.

## Fixups from the review round

The review round (`gate.md`) will find too-wide exemptions — plan on it. Its
fixes, made by the train's keeper, belong to the commit of the issue they
correct, not to a "review fixes" commit at the end:

```bash
git commit --fixup=<sha of the issue's commit>
# once every fixup is in:
GIT_SEQUENCE_EDITOR=: git rebase -i --autosquash <base>
```

### Avoiding autosquash conflicts

Fixups of **different** commits that edit the same lines conflict when they are
folded: count lines (a rule total in the README, a row in `CLAUDE.md`), a shared
fixture both issues appended to, the same registry list. Before the review round
starts:

- Keep each issue's fixture in a file of its own (`fix.md` §2).
- When several commits must edit one count line, have each edit it in its own
  commit, and keep fixups away from that line: a fixup that changes a count is
  split so the count edit lands in the last commit touching the line.
- **Trial autosquash** on a throwaway branch first; resolve or re-cut fixups
  there, never on the train branch mid-rebase:

```bash
git switch -c trial-autosquash
GIT_SEQUENCE_EDITOR=: git rebase -i --autosquash <base>   # conflicts show here
git switch - && git branch -D trial-autosquash
```

## Every commit checks alone

After the autosquash, run the target's local check on each commit — a bisect
that lands on a commit that does not build is a broken history:

```bash
git rebase --exec '<wrapper> <local check command>' <base>
```

The command is the narrow one from preflight (phase 0, row 3), scoped to the
packages that commit touches; for ktn-linter that is `gofmt`, `go vet` and
`GOMAXPROCS=2 go test -p 1 -count=1` on those packages, never Bazel and never the
repository-wide pattern. The wrapper is the host's heavy-work wrapper when one is
named. A commit that fails is fixed in place (`git commit --amend` during the
stopped rebase), then `git rebase --continue`.

The whole suite is not run here: the train's PR runs it in CI, and a red it
reports that is not in `$STATE/baseline-red.txt` is the run's to explain.
