# Deterministic tiers — reading the tool table (Phase 3)

`review-tiers.sh` runs the tools and writes `$DET/_table.tsv` plus one `.out` file
per command. This file says what a row means and what to do with it. The table goes
into the report as the script printed it: never type an exit code or a count.

## What ran

- Linters of each language in the diff, on the changed files where the tool accepts
  paths; the project's `make lint` in addition, unless its recipe edits files.
- Scanners for infrastructure, containers, CI, SQL and wire schemas, when the diff
  holds such a file.
- Static security and secret scans on the whole tree: a sink can live outside the diff
  and be reached from it. gitleaks reads the reviewed commits only. No scanner sends a
  finding or a secret off the machine.
- Dependency scans, when a lockfile or a manifest changed.
- The project's build and its existing tests, with a longer time limit.

`REVIEW_TOOL_TIMEOUT` and `REVIEW_TEST_TIMEOUT` (seconds) change the limits. Exit 124
is the limit reached: the row is `failed`, never dropped. The table appears once every
tool has ended: none, or an empty one, means a run cut short, to start again. A host without `timeout` or
`gtimeout` runs the tool without a limit and its `.out` ends with `UNBOUNDED`.

## The four states

| State | Means | Effect |
|---|---|---|
| `ran` | exit 0 | clean for what this tool checks, and nothing more |
| `failed` | exit other than 0 | read the `.out`: its findings are blocking candidates. When the tool itself broke (no configuration, no network), say that it checked nothing |
| `absent` | not installed, or not allowed to run. A tool that an earlier run executed keeps its row | the dimension is unverified; name the tool. Not a pass |
| `na` | nothing of that kind in the diff | not applicable |

The row `tree` is not a tool: `same`, or `changed` when a file moved after the setup, in
the diff or not (the reason names it). Then no row speaks for the reviewed commit, and the
verifier refuses the approval: run the setup and the tools again. New files that the build
or the tests leave do not count. A file "not in this sparse checkout" was not seen by any
tool: run the command it names first.

An absent tool lowers the confidence its dimension can reach. When that dimension can
hold a CRITICAL and nothing replaced the tool, the verdict is INCONCLUSIVE.

A red test, build or linter: check whether it was already red at `$BASE` before you
blame the change (the project's CI on the base, or a separate worktree). Say which.

## From an output to a finding

1. Read each `.out` of a `failed` row and take file, line, rule and message.
2. Write the finding with the fields of `dispatch.md` (The brief), the tool named in
   `evidence`, confidence 90 or more: a rule, a line and an exit code ground it.
3. A reviewer reported the same place and the same defect: keep the reviewer's text,
   add the tool to its evidence, confidence +10 (100 at most).
4. Only the tool saw it: it stays, on its own.
5. A reviewer's finding on a line that a relevant tool read and found clean: note it.
   It is evidence, not a refutation; most tools do not look for that defect.

Secrets found by a scanner are masked before they reach the report.

An external reviewer, when its tool is there: `tiers.md`.
