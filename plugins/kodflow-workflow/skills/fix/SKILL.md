---
name: fix
description: 'Open a defect as a tracked issue: observed, expected, steps and scope, plus a branch
  named after it. Without steps it is filed as an unreproduced report, never with invented
  ones. Run again to add what was learned.'
when_to_use: 'When existing behaviour is wrong: a crash, a wrong result, a regression, a
  flaky test. For something new use kodflow-workflow:feature; to find the cause use kodflow-review:debug.'
argument-hint: <what is broken> [--no-branch] [--local] [--status]
model: inherit
effort: medium
allowed-tools:
- Bash(git status:*)
- Bash(git show:*)
- Bash(git diff:*)
- Bash(git log:*)
- Bash(git rev-parse:*)
- Bash(git ls-files:*)
- Bash(gh repo view:*)
- Bash(gh issue list:*)
- Bash(gh issue view:*)
- Bash(glab issue list:*)
- Bash(glab issue view:*)
- Bash(jq:*)
- Bash(bash "${CLAUDE_PLUGIN_ROOT}"/skills/_shared/scripts/detect-tracker.sh:*)
- Bash(date:*)
- Bash(ls:*)
- Read(**/*)
- Glob(**/*)
- Grep(**/*)
- Write(.claude/issues/*.md)
- Edit(.claude/issues/*.md)
- mcp__github__*
- mcp__gitlab__*
- AskUserQuestion
- Skill(*)
- Agent(*)
- mcp__context7__*
- WebFetch(*)
---

# /fix — open a defect, keep the trail

$ARGUMENTS

Same machinery as `/feature`, one hard difference: **steps are never
invented.** A report without them is filed as "not yet reproduced".

Read `../_shared/tracker.md` before acting — destination, ledger, comments and
branches are defined there and shared with `/feature`.

---

## Arguments

| Pattern | Action |
|---------|--------|
| `<description>` | Open (or extend) the defect and cut its branch |
| `--no-branch` | Record it, do not touch git |
| `--local` | Force a local draft; do not contact any forge |
| `--status` | Show what is tracked, change nothing |
| `--help` | Print the help block and stop |

## --help

```
════════════════════════════════════════════════════════════════
  /fix — open a defect, keep the trail
════════════════════════════════════════════════════════════════

Usage: /fix <what is broken> [options]

  --no-branch   record only, no git
  --local       local draft, never contact a forge
  --status      show what is tracked, change nothing
  --help        this help

A defect needs: observed · expected · steps · scope.
Missing steps are never invented: the report is filed as
"not yet reproduced", with no fix branch until a later run adds them.

Chain:  /fix → /kodflow-review:debug → the fix, or /kodflow-workflow:plan
        when the fix is arguable
════════════════════════════════════════════════════════════════
```

**If the arguments contain `--help`:** print it and STOP.

---

## Phases

### 0 — Locate

```bash
bash "${CLAUDE_PLUGIN_ROOT}"/skills/_shared/scripts/detect-tracker.sh
```

Destination per `../_shared/tracker.md` §1; existing-subject check per §3.
**Search the forge for an open issue with a similar symptom before creating** —
duplicate bug reports are worse than duplicate features, because two people then
investigate the same thing without knowing.

Found, and the same subject → ask first whether someone could exploit it
(phase 1), then phase 4. When they could and the existing issue is public, post
no detail there: the details go to the private route of phase 1.
Not found → phase 1.

### 1 — Make the defect reproducible

Required before anything is published:

| | |
|---|---|
| **Observed** | what actually happens, quoted — the error, the wrong value, the trace |
| **Expected** | what should happen instead, and what says so (spec, test, docs, prior behaviour) |
| **Steps** | the shortest sequence that shows it |
| **Scope** | version/commit, environment, how often it reproduces |

Fill what you can from the repository yourself — `git log`, the failing test, the
error string — rather than asking for what you can read.

**Steps are the blocker.** If you cannot state how to see the failure, ask once
with `AskUserQuestion`, then:

- Still nothing → open it anyway, titled as a **report**, with a
  `## Not yet reproduced` section naming exactly what is missing. Do **not**
  fabricate steps, and do not silently drop the field. Cut no fix branch (phase 5)
  until a later run adds the steps.
- Intermittent → say so with the observed rate. "Fails about 1 run in 5 under
  `-race`" is a reproduction. "Sometimes fails" is not.

**Could someone exploit this** (authentication bypass, injection, data exposure,
remote crash)? Then do not open a public issue. GitHub: propose a private
vulnerability report or a draft security advisory. GitLab: `glab issue create
--confidential`, or the API call of `../_shared/tracker.md` §1 with
`--data-urlencode "confidential=true"`; the MCP `create_issue` tool has no such
field, so never use it here. Read the issue back and check that `confidential`
is true. Neither route available: `--local`, and tell the user. The branch name
and the commit message must not describe the flaw. The ledger must not describe
it either: use a neutral slug and title, keep only the link to the private
report, and do not commit it before the fix is published. With `--local`, write
the draft outside the repository, or check that git ignores it.

**Do not diagnose here.** The cause belongs to `kodflow-review:debug`, which will not accept a
fix without proving one. A guess written into the issue body reads as fact to
everyone who comes after.

### 1.5 — Is it actually a defect?

**Normed domain first** (`../_shared/standards.md`): "expected" is what the
clause says at the version in force, quoted with spec, version and clause, not
what the code did before. With the source unavailable the report is BLOCKED and
put to the user, not filed on memory.

**Mandatory whenever the defect touches a technology with an installed
specialist.** Route with `../_shared/specialists.md`; dispatch every match in one
message.

This is the highest-value check this skill makes. A large share of bug reports
describe behaviour that is documented, intended, or a known constraint — and a
report filed against documented behaviour costs whoever picks it up a full
investigation to reach the manual.

```
A defect is about to be reported. Judge it in <your technology>.

Observed:  <verbatim>
Expected:  <verbatim, and what says so>
Steps:     <verbatim>
Version:   <the version or commit>

Answer:
1. Is the observed behaviour actually documented or intended in this version?
   Cite the documentation either way — "this is documented" and "this
   contradicts the documentation" are equally useful, and both need a source.
2. Is it a known issue in this version? Check the release notes and the
   tracker before anyone re-investigates it.
3. Does the expectation itself hold? Sometimes the expectation is the bug.

Return `consulted` and `unverified`. Do not diagnose the cause — that is
`kodflow-review:debug`'s job and it will not accept a fix without proving one.
```

Acting on the answer:

- **documented behaviour** → do not open a defect. Say what the documentation
  says, and offer `/feature` if the user wants it changed.
- **known issue** → open it with the upstream reference, so nobody re-derives it.
- **contradicts the documentation** → open it with that citation. A report
  carrying the line it violates is one a maintainer can act on immediately.

The specialist judges the *symptom*, never the cause. A diagnosis written into
the body before `kodflow-review:debug` proved one reads as fact to everyone after.

### 2 — Show it before publishing

```
⏸  Open a defect on <destination>
   Title  : <title>
   Labels : <labels or "none">
   Visible: <public | private | internal>
   Redacted: <replacements, or "none">
   Reproduced: yes | no — <what is missing>
   Body   : <N> lines

   <the body>

   [1] open it   [2] show me the exact payload   [3] cancel
```

Nothing is created before an explicit yes.

### 3 — Create

Per `../_shared/tracker.md` §1, then the ledger at `.claude/issues/<slug>.md`
with `kind: fix` and a first `### <date> — reported` section. For an exploitable
defect, the ledger follows phase 1: neutral, link only, not committed.

### 4 — Extend (re-run)

The defect is already tracked. Append what this run learned:

- a narrower reproduction
- a ruled-out hypothesis — **worth recording**; it stops the next person
  re-walking it
- the root cause, once `kodflow-review:debug` has actually proven one
- a related failure that turns out to be the same defect

Show the comment and the issue it goes to, and wait for a yes, as in phase 2.
Then post it, and add a dated ledger section. Nothing new → say so and stop.

**Exploitable defect:** the reproduction, the root cause and every other detail
go to the private report of phase 1, never to a public issue. The ledger section
holds the date and the link to that report, nothing else, and is not committed
before the fix is published.

When a root cause is confirmed, say plainly in the comment what was believed
before and what replaced it. A trail that quietly drops a wrong hypothesis
teaches nobody.

### 5 — Branch

Per `../_shared/tracker.md` §4: `fix/<iid>-<slug>`. A report filed as "not yet
reproduced" gets no branch until a later run adds the steps. Refuse over a dirty tree (the notes under `.claude/contexts`, `.claude/plans` and
`.claude/goals` do not make it dirty) —
especially here, where the uncommitted work may be the very thing that broke it.

### 6 — Hand off

Print: `/kodflow-review:debug "<observed>, ledger .claude/issues/<slug>.md"`, with
`, issue #<iid>` and `, branch <branch>` added only when they exist, and `, not yet
reproduced: find the steps first` for a report without steps. On the user's go,
invoke it with the Skill tool under that full name and the same text
(`Skill(skill="kodflow-review:debug", args="…")`). If
`kodflow-review` is not installed, say so and describe the first step: reproduce,
then isolate. Once the cause is proven, run this skill again to record it.

| State | Next |
|-------|------|
| cause proven, fix obvious | on the user's go, dispatch the subagent on `<branch>`; with no branch (`--no-branch`), first ask which one to use or to create |
| cause proven, fix arguable | `/kodflow-workflow:plan`, then `/challenge` or `/refine` |

`kodflow-review:debug` enforces no-fix-without-root-cause. Send it there rather
than patching the symptom from here.

---

## Guardrails

Everything in `../_shared/tracker.md` §5, plus:

| Action | Status |
|--------|--------|
| Invent reproduction steps | **FORBIDDEN** — mark `Not yet reproduced` |
| Write a diagnosis as fact before `kodflow-review:debug` proved it | **FORBIDDEN** |
| Start a correction before the cause is proven and the user has said go | **FORBIDDEN** |
| Drop a ruled-out hypothesis from the trail | **FORBIDDEN** — it has value |
| Open a duplicate without searching | **FORBIDDEN** |
| Publish an exploitable defect in a public issue | **FORBIDDEN** |
| Publish without consulting the specialists the technology matched | **FORBIDDEN** |
| Open a defect against behaviour a specialist showed is documented | **FORBIDDEN** — offer /feature |
| Accept a technology claim with an empty `consulted` list | **FORBIDDEN** |
| Branch over a dirty tree (the notes under `.claude/contexts`, `.claude/plans`, `.claude/goals` excepted) | **FORBIDDEN** |
