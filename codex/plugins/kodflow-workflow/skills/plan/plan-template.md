# The format of a plan

One file, `.claude/plans/<slug>.md`. `/challenge`, `/refine` and the plan review
read these fields and headings by name: keep them, in this order. A section with
nothing to say holds `none`; `Contradictions` is left out when there is none.

````markdown
---
slug: <slug>
status: draft
review: none
risk: low
context: <absolute path, or none>
issue: <path or URL, or none>
---

# Plan: <title>

## Overview
<two or three sentences: the state today, the approach chosen>

## Scope
In: <paths this work may change>
Out: <what must not be touched>

## Decisions
| # | Question | Answer | Decided by | Why |
|---|----------|--------|------------|-----|
| D1 | <question> | <answer> | user | <reason> |

## Constraints
- C-NNN MUST <the rule, verbatim>: <how the plan respects it>
- Models: <the line of step 4 of the skill, resolved>

## Steps

### S1 — <title>
- Files: `<path>` (create), `<path>` (change), `<path>` (delete)
- Change: <what, on which named symbol; the test that fails first>
- Verify: `<one command>` → <expected result>
- Depends on: none

## Acceptance
| # | Criterion | Command | Expected | Tag |
|---|-----------|---------|----------|-----|
| A1 | <binary statement> | `<one command>` | <result> | [final-state] |

## Rollback
<how to come back, and what cannot be undone>

## Risks
| Risk | Mitigation |
|------|------------|
| <risk> | <what the plan does about it> |

## Contradictions
- <document, `file:line`>: <what it says, what the plan does, which one changes>

## Planning notes
- Files examined: `<file:line>`, <what it does>
- Conventions: <what the code of this project always does>
- Traps: <what would surprise the person who implements this>
````

## Values

| Field | Values |
|-------|--------|
| `status` | `draft`, `approved`. A plan rewritten by a debate stays `approved`: the user asked for the debate, answered its questions and types the /goal line. `/plan --goal` puts it back to `draft`, as its step 3 says |
| `review` | `none`, `review`, `challenge:converged`, `challenge:rewritten-unreviewed`, `challenge:review-incomplete` |
| `risk` | `low`, `medium`, `high` (data, access, a public contract, a hard rollback), `critical` (a loss that cannot be undone) |
| `Decided by` | `user`, `plan` |
| `Tag` | `[current-state]`: read-only and true today, run while planning. `[final-state]`: true once the work is done |

## Rules

- `S` labels are never renumbered nor reused. A step added later takes the next
  number; its place is given by `Depends on`.
- A step is one change with its own verification, small enough to commit alone.
- Every answer the user gives is a row of `Decisions`, decided by `user`.
- Quote code only where the exact text matters: a signature, a format, a tricky
  block.
- A command is one line that can be run as it stands, from the root of the
  repository, with paths relative to it: no redirection to a file, no `;`,
  nothing destructive. To count, use `test "$(grep -RIn 'x' src | wc -l)" -eq 0`.
- Steps with no shared file and no dependency may run in parallel, each writer in
  its own worktree, on the agent and tier of `../_shared/model-policy.md`.
  A shared file (a manifest, a lock file, a configuration) makes them
  sequential.
- `Planning notes` stays the last section; `/challenge` adds `## Debate record`
  after it.
