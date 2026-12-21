# Reference

One card per installed skill. `/flow <skill>` prints the matching card and
nothing else. Every `then` and `after` here was checked against the file that
claims it — a skill merely mentioning another in a table is not an edge.

Index, by lane:

| Lane | Skills |
|------|--------|
| open | `/project` `/feature` `/fix` |
| load | `/warmup` |
| research | `/search` |
| design | `/plan` `/challenge` `/refine` |
| verify | `/review` `/debug` `/lint` `/hunt` `/ktn-issues` |
| ship | `/adr` |
| keep | `/learn` `/docs` `/improve` |
| observe | `/recap` |
| machine | `/audit` `/update` `/ktn` `/infra` `/usage` |

`/goal` appears in every route and is **not** a skill — see the last card.

---

## /project

`kodflow-workflow` · opus · **Resolve the workspace, record C-NNN constraints**

**Type** `/kodflow-workflow:project [name] | --constraint "<rule>" | --sync | --status | --owner <org>`

| | |
|---|---|
| reads | the whole conversation, re-read at Phase 4 · an existing `## Constraints` section · `gh api user/orgs` |
| writes | `CLAUDE.md` `## Constraints` (append-only `C-NNN`) · `.claude/constraints.md` on overflow · `.gitignore` · the bootstrap tree. **CREATE only** also makes the repo and the first commit on `main`; ADOPT checks out and pulls, CLONE clones — neither commits. |
| after | nothing — this is an entry point |
| then | `/warmup` (automatic, on adopt or clone) · `/adr` (automatic, when a supersede is architectural) |
| gate | Phase 2 is a four-way switch — adopt, clone, create, **conflict**. A conflicting directory is a dead stop: never overwritten, never re-initialised. A dirty or detached tree stops before any checkout. |
| loop | `--sync` re-reads the conversation and honestly reports "no new constraints" |

A rule that lives only in chat dies at the next `/clear`. `C-NNN` carries a
verifier, so `/warmup`, `/plan`, `/refine` and `/review` can all read it back —
and a review cites the ID when a diff breaks one.

---

## /warmup

`kodflow-workflow` · inherit · **Brief the repository, or refresh its CLAUDE.md files**

**Type** `/kodflow-workflow:warmup [update [path] [--dry-run]] | [--constraints]`

| | |
|---|---|
| reads | one script's facts, collected before Claude answers: state, manifests, commands, active areas, unfinished plans, constraints · then only what they leave open |
| writes | nothing by default. `update` proposes the `CLAUDE.md` files to refresh, create or split, and writes the ones you accept |
| after | `/project` · the `Stop` hook, which names the directories you changed |
| then | `/search` · `/plan`, which starts from the same facts · `/review` · `/goal` |
| gate | two disjoint modes off the first word. The brief reads and stops; only `update` writes, and `update --dry-run` does not. |

---

## /search

`kodflow-workflow` · opus · **Answer from sources, and keep the facts for a plan**

**Type** `/search <query> | --append <query> | --refresh <topic> | --status | --list | --clear`

| | |
|---|---|
| reads | `~/.claude/docs/`, listed with today's freshness · then official documentation on the web |
| writes | the answer in the chat · `.claude/contexts/<slug>.md` for a plan or for three facts or more, in `~/.claude/contexts/` outside a repository · the documents the web confirmed or corrected, back into `~/.claude/docs/` |
| after | `/warmup` |
| then | `/plan` |
| gate | no web only when the question is conceptual and every matched document is fresh. Otherwise one web call, parallel agents, or `deep-research` when the sources should disagree. |

`verified:` plus a category TTL decides the weight of a local document: fresh is
citable, stale is a hypothesis to confirm, expired is not evidence. This is the
loop that stops the base rotting.

---

## /plan

`kodflow-workflow` · opus · **Design a validated plan before any code**

**Type** `/kodflow-workflow:plan <description> [--context[=<slug>]] [--goal [--fast]] [--auto]`

| | |
|---|---|
| reads | the context named by `--context` · the constraint ledger · the codebase, through one Explore agent per open question (four at most) |
| writes | `.claude/plans/<slug>.md`, the only file `/plan` writes; what exploration found goes in its `## Planning notes` section. On normed work, the conformance matrix is appended to the context file. |
| after | `/search` |
| then | `/review` (the plan gate) · `/refine` · `/adr` · `/challenge` |
| gate | **Your approval is the end**: ExitPlanMode when plan mode is on, one question otherwise. `--auto` skips the design question, never the approval. `/plan` does not implement. |

`--goal` chains the gate then the contract. `--goal --fast` skips the gate for a
plan too small to argue about.

---

## /challenge

`kodflow-workflow` · opus · **Debate a plan, emit a validated directive**

**Type** `/challenge <slug|file|description> [--rounds N] [--no-codex] [--dry-run]`

| | |
|---|---|
| reads | `.claude/plans/<slug>.md`, or the most recent plan when you name none |
| writes | `.claude/goals/<slug>.md` · the plan, rewritten in place between rounds |
| after | `/plan` · `/feature` · `/fix` |
| then | type the `/goal` line it prints |
| gate | a script validates the directive before you see it: length, an unticked task list, a runnable check per criterion, no vague verbs. A directive that would let a run claim success at 60% does not ship. |
| loop | at most three rounds. The plan is **rewritten** between them, not defended. |

The panel is never generic: three contradictory lenses — architecture,
scepticism, operations — plus every installed specialist whose technology the
plan actually touches. An objection resting on an unverified version claim is
marked, not accepted.

---

## /refine

`kodflow-workflow` · opus · **Turn a plan or a sentence into a binary contract**

**Type** `/refine <slug> | "<description>"`

| | |
|---|---|
| reads | COMPILE: the plan, and the context its header names. DESCRIBE: your sentence and the repository. |
| writes | `.claude/goals/<slug>.md`, in the format of `/challenge`, checked by the same validator |
| after | `/plan` · `/search` · `/review` (via the review-fixes plan) |
| then | type the `/goal` line it prints |
| gate | the validator rejects vague verbs. Acceptance criteria must be binary and paired one-to-one with a verifier, so "fix ça" cannot reach the goal state. |

Compiling adds no criterion and no scope: a gap found on the way is reported to
you, not filled. No agent runs. The 4000-character ceiling is a hard tool limit,
and `/refine` aims for the shortest contract that survives, never pads to fill it.

---

## /feature

`kodflow-workflow` · opus · **Open feature work as a tracked issue and a branch**

**Type** `/feature <what the feature is> [--no-branch] [--local] [--status]`

| | |
|---|---|
| reads | the tracker detection, then the branch, then the ledger, to find whether this subject already exists |
| writes | `.claude/issues/<slug>.md` (committed, append-only) · a GitLab or GitHub issue, or a note store entry · a branch named after the issue |
| after | nothing — an entry point |
| then | `/search` · `/kodflow-workflow:plan` · every matched specialist |
| loop | run it again on the same subject and it appends a comment. The original understanding is never rewritten. |

---

## /fix

`kodflow-workflow` · opus · **Open a defect as a tracked issue and cut its branch**

**Type** `/fix <what is broken> [--no-branch] [--local] [--status]`

| | |
|---|---|
| reads | the same tracker resolution as `/feature` |
| writes | `.claude/issues/<slug>.md` with `kind: fix` · an issue or note · a branch · a `## Not yet reproduced` section naming exactly what is missing |
| after | nothing — an entry point |
| then | `/kodflow-review:debug` · `/plan` · specialists (mandatory when the technology matches) |
| gate | a defect without steps is filed as « not yet reproduced », never with invented steps, and gets no fix branch until a later run adds them. |
| gate | a specialist verdict of "documented behaviour" ends the run having created nothing, and hands you to `/feature`. |

---

## /review

`kodflow-review` · opus lead, per-role producers · **Evidence-bound review**

**Type** `/kodflow-review:review [<PR#>|!<MR>|<branch>|<path>|--staged] [--deep] [--loop [N]] [--plan <slug>] [--comment] [--full [--merge]]`

| | |
|---|---|
| reads | the diff, fixed by a script before Claude answers · the issue and its acceptance criteria · the real output of linters, scanners, build and tests |
| writes | nothing in the repository at the targeted level. Full: `.claude/plans/review-fixes-<ts>.md`, and a manifest in the scratch folder. `--plan` edits a plan in place, with a backup under `.claude/plans/.history/` |
| after | `/plan` |
| then | `/refine`, then the `/goal` line it prints — that is the cycle. `--plan <slug>` is a plan gate that stops there. |
| gate | two levels. **Targeted**, the default: the installed scanners, two to four reviewers, every finding read again, never an approval. **Full**, with `--deep`, `--loop`, `--full` or a sensitive change: every file, then a manifest that a script compares with git. No approval unless it passes. |
| gate | no finding ships without `file:line` of real cited code plus a counterexample. Severity and confidence are decoupled: a high-severity low-confidence finding is routed to "Needs Verification", never dropped. |

The first line of the report gives the level and what did not run. `--loop N`
runs one pass per call; at the Nth it prints what is open and asks. `--full` commits, opens the
PR/MR, reviews, has the fixes delivered, watches CI, conflicts and comments until
merged or closed, and merges only on your answer or `--merge`.

---

## /debug

`kodflow-review` · opus · **Prove the root cause before any fix**

**Type** `/kodflow-review:debug [<symptom>|#<issue>] [--fix] [--resume <slug>]`

| | |
|---|---|
| reads | the failing behaviour, reproduced on demand · the issue and its `.claude/issues/<slug>.md` · the section of `techniques.md` that matches the symptom |
| writes | a proven chain `root cause -> mechanism -> symptom` · the minimal change that breaks it · a regression test that fails without the fix · from the first refuted hypothesis, a log in `${XDG_STATE_HOME:-~/.local/state}/kodflow-debug/<repo>/` |
| after | `/fix` |
| then | `/fix`, which records the chain and the ruled-out hypotheses · `/plan` · `/adr` |
| gate | **no fix without a proven cause.** The proof shows both directions: the reproduction fails with the cause, passes without it, fails again when it is put back. A cause that cannot be switched off alone is `supported`, not `proven`. |
| loop | phase 1 self-loops until the bug reproduces on demand |

Experiments run in a disposable copy, never in the user's tree. After three
refuted hypotheses or three failed fixes in the log, it stops and questions the
architecture. After a compaction, kodflow-hooks shows the open log again.

---

## /lint

`kodflow-review` · opus · **Run the project's linters and fix what they find**

**Type** `/lint [path] [--check] [--changed]`

| | |
|---|---|
| reads | the detected languages, build system and tools |
| writes | edited source, until the linters are quiet |
| after | — |
| then | — |
| gate | A `lint` target in the Makefile comes first, or the command CI lints with when it is another one, and the language dispatch is skipped. One exception: the target fixes files while `--check`, a path or `--changed` was typed. |

---

## /adr

`kodflow-review` · sonnet · **Record an architecture decision**

**Type** `/adr [--new "<title>"] [--list] [--link <id>] [--supersede <id>]`

| | |
|---|---|
| reads | the existing `docs/adr/` numbering and index |
| writes | `docs/adr/NNNN-kebab-title.md` · `docs/adr/README.md` · the superseded ADR's status · the ADR number in the PR or commit body |
| after | `/plan` · `/debug` — both only **suggest** it |
| then | nothing. A leaf: two arrows in, none out. |
| gate | its first step is a refusal gate — not every change is a decision |

The template captures patterns and contracts but never the why. This fills that
gap, so a future maintainer does not have to re-derive it.

---

## /learn

`kodflow-review` · sonnet · **Save session patterns to the local base**

**Type** `/learn [<description>] | --list | --status`

| | |
|---|---|
| reads | the session log, else the git history, else the live conversation |
| writes | `~/.claude/docs/learned/<name>.md` and the index |
| after | — |
| then | — |
| gate | **nothing is written without your yes.** One mandatory confirmation with three branches: save, edit first, or skip. |

Trivial fixes, one-time incidents and things already in the base are filtered
out before you are ever asked.

---

## /improve

`kodflow-review` · inherit · **Turn subagent feedback into a marketplace PR**

**Type** `/improve [--session <id>] [--since <days>] [--agent <type>] [--target <prefix>] [--check]`

| | |
|---|---|
| reads | `<config>/kodflow/sessions/*/agent-feedback.jsonl` (kodflow-hooks, SubagentStop) · a worktree of kodflow/claude-marketplace at its default branch · the ledger |
| writes | one branch and one PR on kodflow/claude-marketplace · `<config>/kodflow/improve/handled.tsv` (one verdict per need) |
| after | the Stop hook's agent-feedback proposal — it suggests it |
| then | the user reviews and merges the PR |
| gate | **nothing is opened or recorded before your answer**; each need judged against the current tree (fixed, open, out of scope); no feedback quoted and no session detail in the PR; never merges |
| loop | the ledger: a need judged once is not asked about again |

---

## /audit

`kodflow-devops` · sonnet · **Health-check this installation**

**Type** `/audit [--fix] [--dimension agents|skills|hooks|mcp|settings|security|knowledge]`

| | |
|---|---|
| reads | every skill, agent, hook, script and MCP server, plus knowledge-base freshness |
| writes | a dashboard in the transcript. `--fix` also repairs the mechanically unambiguous faults: a missing directory, a stale index, a non-executable hook. |
| after | — |
| then | `/search --refresh` — the remediation it prints for expired documents |
| gate | a dimension it could not check is reported as skipped, not as passing |

Seven dimensions, each scored, each naming the specific files at fault.

---

## /update

`kodflow-devops` · sonnet · **Sync the devcontainer from the template**

**Type** `/kodflow-devops:update [--check] [--component plugins|hooks|lifecycle|docs|...]`

| | |
|---|---|
| reads | the upstream template, as one tarball rather than a file at a time |
| writes | the resolved target — the harness on a host, the workspace in a container |
| after | — |
| then | itself, when validation reports a missing component |
| gate | two axes are auto-detected before anything is written, and the context gates roughly half the apply steps |

---

## /ktn

`kodflow-devops` · opus · **Heal the ktn-linter stack**

**Type** `/ktn [--check] [--phases <spec>] [--scope <diff|full|show>] [--restart] [--uninstall]`

| | |
|---|---|
| reads | the binary version, `ktn-linter hook doctor --json`, the MCP entry, `ktn-linter daemon status` (KTN_USER_DAEMON=1), the phase config |
| writes | the binary, the phase config; the hooks, the MCP entry and the daemon only through `ktn-linter hook install`, `mcp install`, `daemon ensure` |
| after | — |
| then | itself, on a schedule or when hook doctor reports a defect |
| gate | idempotent: it does nothing when the stack is already healthy, and asks for a restart only when `hook install` actually wrote the settings |

Four agents in two waves — binary and phases, then hooks and daemon, which
run the binary the first wave installs. No agent writes a hook entry or
signals a process itself.

---

## /infra

`kodflow-devops` · opus · **Terraform, OpenTofu and Terragrunt work**

**Type** `/infra --init | --plan | --apply | --validate | --docs [--module <path>]`

| | |
|---|---|
| reads | the module tree, the state, the plan file |
| writes | `tfplan` · the state, on apply · module `README.md` on `--docs` |
| after | `/plan` |
| then | `--plan` hands to `--apply` through `tfplan` |
| gate | **`--apply` refuses without the `tfplan` that `--plan` wrote.** That file is the only bridge between the two arms. |

---

## /usage

`kodflow-devops` · inherit · **Price past sessions from their transcripts**

**Type** `/kodflow-devops:usage [--since YYYY-MM-DD] [--until YYYY-MM-DD] [--project FRAGMENT] [--json]`

| | |
|---|---|
| reads | the token counts in the transcripts under `~/.claude/projects` |
| writes | nothing: a report in the terminal |
| after | — |
| then | — |
| gate | local only: the report names sessions and project folders, so it never goes in a CI log, a PR or an issue |

---

## /flow

`kodflow-workflow` · haiku · **This diagram**

**Type** `/flow [<skill>] [--path|--artifacts|--hooks|--agents|--all] [--ascii] [--check]`

| | |
|---|---|
| reads | `diagrams.md` · `reference.md` · the live inventory script |
| writes | nothing |
| gate | `--check` reports drift and never edits the map to resolve it |

---

## /docs

`kodflow-workflow` · inherit · **Write the project's missing documents**

**Type** `/docs [<id>[,<id>…]] [--mode ask|context|both]`

| | |
|---|---|
| reads | `docs/manifest.json` and kodflow-hooks' `docs.json` (else computed from its own catalogue) · the repository for `context` and `both` · `CLAUDE.md` and the ledger |
| writes | each document at its manifest path · `docs/manifest.json` through `docs.sh` only (ignored, moved) · on a yes, the epic's tasks from `impl` |
| after | `/project` (proposes it for the missing ones) · the documents panel's « Créer » button |
| then | `/plan` · `/challenge` · `/refine`, which read the documents back · `/adr` per decision |
| gate | **every claim cites `fichier:ligne`, or is marked deduced or uncertain**; the draft is shown before it is written; a document is ignored only on the user's answer |

---

## /recap

`kodflow-workflow` · inherit · **Where the work stands, in one table**

**Type** `/kodflow-workflow:recap [--loop [N] | --stop]`

| | |
|---|---|
| reads | the kodflow-hooks task list, the running subagents and their worktrees, the open PRs and their CI |
| writes | nothing but its own fingerprint (`recap-last`) · a `/kodflow-workflow:recap --tick` cron job on `--loop` |
| gate | **an iteration with nothing new prints one line**, never the table again |

---

## /hunt

`kodflow-workflow` · inherit · **Hunt a topic's defects until a frozen pass finds none**

**Type** `/hunt "<topic>" | --resume <slug> | --status <slug> | --teardown <slug> [--force]`

| | |
|---|---|
| reads | the repositories of the scope · the forge's open issues on the topic · `~/.local/state/hunt/<slug>/ledger.jsonl` on resume |
| writes | `~/.local/state/hunt/<slug>/` (`scope.json`, `ledger.jsonl`, `status.json`, `tip.bundle`) · `active.json` · issues labelled `hunt:<slug>` · worktrees and `hunt-*` branches · `git push` / `git -C` / `git -c` denies in `.claude/settings.local.json` until teardown · one MR/PR per repository at convergence, through `hunt-push` |
| after | nothing — this is an entry point |
| then | the user merges the MRs · `/hunt --status` closes what the forge did not · `/hunt --teardown` |
| gate | **one approval of `scope.json`, then nothing is pushed before a full pass on a frozen SHA finds nothing**; a finding becomes an issue only after a verifier replays it; never merges |
| loop | passes until convergence, bounded by `max_passes` and `max_hours`; `--resume` rebuilds every role from the ledger |

---
## /ktn-issues

`kodflow-review` · inherit · **Judge every open linter issue, close the lazy, fix the rest**

**Type** `/ktn-issues [<owner>/<repo>] [--triage-only] [--issue <N>[,<N>...]] [--resume]`

| | |
|---|---|
| reads | every open issue of the target (default `kodflow/ktn-linter`) · every closed issue labelled `lazy` and closed not planned, with its closing comment · the project's `CLAUDE.md` for its commands and the host's heavy-work wrapper |
| writes | `${XDG_STATE_HOME:-~/.local/state}/ktn-issues/<owner>-<repo>/` (ledger, baseline-red list, one scratch directory per issue) · lazy closures (comment, label `lazy`, not planned) · one commit per fixed issue on a batch branch · one PR |
| after | nothing — this is an entry point |
| then | `/code-review` at max · `/review` · the user merges the PR |
| gate | precedent before verdict; every fix seen red first, with a negative control checked in both directions; a review round that tries to break each new exemption, run before the first push; never merges |
| loop | `--resume` continues at the first ledger line without a final state |

---

## /goal — not a skill

`/goal` appears at the end of every design route and is **not** part of this
marketplace. It is the executor: it keeps working until the condition typed
after it holds. `/refine` and `/challenge` print that line.

| | |
|---|---|
| reads | the condition typed after it, nothing else; the printed line makes Claude read the contract file |
| limit | 4000 characters for the condition, and the same for the contract file, so both writers validate length before you see it |

If `/flow` is asked for a `/goal` card, say this and do not draw it as a node
the marketplace owns.
