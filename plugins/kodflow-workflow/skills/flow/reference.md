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
| observe | `/recap` `/flow` |
| machine | `/audit` `/update` `/ktn` `/infra` `/usage` `/shell` |

Per project: `kodflow-gamedev` (`/move` `/reference` `/meshy` `/anim-review`
`/anim-feedback`), described in its own README and without a card here.

`/goal` appears in every route and is **not** a skill — see the last card.

---

## /project

`kodflow-workflow` · **Resolve the workspace, record C-NNN constraints**

**Type** `/kodflow-workflow:project [name] | --constraint "<rule>" | --sync | --status | --owner <org> | --forge github|gitlab`

| | |
|---|---|
| reads | the whole conversation, re-read at Phase 4 · an existing `## Constraints` section · the owners you have on the forge, GitHub or GitLab |
| writes | `CLAUDE.md` `## Constraints` (append-only `C-NNN`) · `.claude/constraints.md` on overflow · `.gitignore` · the bootstrap tree. **CREATE** makes the repository and, after one question, the first commit and push on `main`. ADOPT and CLONE: a subagent delivers these files in one pull request. |
| after | nothing — this is an entry point |
| then | the `/cd <folder>` line it prints, for you to type when the project is elsewhere · `/warmup` (automatic, on adopt or clone, when it is not) · `/adr` (automatic, when a supersede is architectural) |
| gate | Phase 2 is a four-way switch — adopt, clone, create, **conflict**. A conflicting directory is a dead stop: never overwritten, never re-initialised. A dirty or detached tree stops before any checkout. |
| loop | `--sync` re-reads the conversation and honestly reports "no new constraints" |

A rule that lives only in chat dies at the next `/clear`. `C-NNN` carries a
verifier, so `/warmup`, `/plan`, `/refine` and `/review` can all read it back —
and a review cites the ID when a diff breaks one.

---

## /warmup

`kodflow-workflow` · **Brief the repository, or refresh its CLAUDE.md files**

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

`kodflow-workflow` · **Answer from sources, and keep the facts for a plan**

**Type** `/search <query> | --append <query> | --refresh <topic> | --status [<slug>] | --list | --clear [<slug> | --all]`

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

`kodflow-workflow` · **Design a validated plan before any code**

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

`kodflow-workflow` · **Debate a plan, emit a validated directive**

**Type** `/challenge <plan slug|file|description> [--rounds N] [--no-codex] [--dry-run]`

| | |
|---|---|
| reads | `.claude/plans/<slug>.md`, or the most recent plan when you name none |
| writes | `.claude/goals/<slug>.md` · the plan, rewritten in place between rounds |
| after | `/plan` |
| then | type the `/goal` line it prints |
| gate | a script validates the directive before you see it: length, an unticked task list, a runnable check per criterion, no vague verbs. A directive that would let a run claim success at 60% does not ship. |
| loop | at most three rounds unless `--rounds` says otherwise. The plan is **rewritten** between them, not defended. |

The panel is never generic: three contradictory lenses — architecture,
scepticism, operations — plus every installed specialist whose technology the
plan actually touches. An objection resting on an unverified version claim is
marked, not accepted.

---

## /refine

`kodflow-workflow` · **Turn a plan or a sentence into a binary contract**

**Type** `/refine [<slug> | <path> | <description>] [--from-plan] [--slug <name>]`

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

`kodflow-workflow` · **Open feature work as a tracked issue and a branch**

**Type** `/feature <what the feature is> [--no-branch] [--local] [--status]`

| | |
|---|---|
| reads | the forge, the branch and the issue it names, printed before Claude answers · then the open issues, to find whether this subject already exists |
| writes | a GitLab or GitHub issue, in the form of the project's template, or a note · a branch named after the issue, without moving you to it · `.claude/issues/<slug>.md` only when there is neither forge nor note store |
| after | nothing — an entry point |
| then | `/search` for an open question · `/kodflow-workflow:plan`, which takes the acceptance criteria of the issue · `/challenge <slug>` once a plan exists · a subagent on the branch when it is small |
| loop | run it again on the same subject and it appends a comment. The original understanding is never rewritten. |

---

## /fix

`kodflow-workflow` · **Open a defect as a tracked issue and cut its branch**

**Type** `/fix <what is broken> [--no-branch] [--local] [--status]`

| | |
|---|---|
| reads | the same tracker resolution as `/feature` |
| writes | an issue or a note, or `.claude/issues/<slug>.md` with `kind: fix` when there is neither · a branch, even over uncommitted work, without moving you to it · a `## Not yet reproduced` section naming exactly what is missing |
| after | nothing — an entry point |
| then | `/kodflow-review:debug` · specialists (mandatory when the technology matches) |
| gate | a defect without steps is filed as « not yet reproduced », never with invented steps, and gets no fix branch until a later run adds them. |
| gate | an exploitable defect goes to a private report, never to a public issue or a file of the repository. |
| gate | a specialist verdict of "documented behaviour" ends the run having created nothing, and hands you to `/feature`. |

---

## /review

`kodflow-review` · **Evidence-bound review**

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

`kodflow-review` · **Prove the root cause before any fix**

**Type** `/kodflow-review:debug [<symptom>|#<issue>] [--fix] [--resume <slug>]`

| | |
|---|---|
| reads | the failing behaviour, reproduced on demand · the issue, or the `.claude/issues/<slug>.md` of a local subject · the section of `techniques.md` that matches the symptom |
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

`kodflow-review` · **Run the project's linters and fix what they find**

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

`kodflow-review` · **Record an architecture decision**

**Type** `/adr [<decision>] [--status <s>] [--supersede <NNNN>] [--amend <NNNN>] | --list [--status|--area|--need] | --find <topic>`

| | |
|---|---|
| reads | the existing `docs/adr/` decisions of the work tree · the numbers taken on every branch |
| writes | `docs/adr/NNNN-kebab-title.md` · `docs/adr/README.md` when the repository has one · the status of the superseded or amended ADR · the ADR number in the PR or commit body |
| after | `/plan` · `/debug` — both only **suggest** it |
| then | nothing. A leaf: two arrows in, none out. |
| gate | its first step is a refusal gate — not every change is a decision |

The template captures patterns and contracts but never the why. This fills that
gap, so a future maintainer does not have to re-derive it.

---

## /learn

`kodflow-review` · **Save session patterns to the local base**

**Type** `/learn [<description>] | --list | --status`

| | |
|---|---|
| reads | the live conversation · the errors repeated in the session log · the git history |
| writes | `~/.claude/docs/learned/<name>.md` and the index |
| after | — |
| then | — |
| gate | **nothing is written without your yes.** One mandatory confirmation with three branches: save, edit first, or skip. |

Trivial fixes, one-time incidents and things already in the base are filtered
out before you are ever asked.

---

## /improve

`kodflow-review` · **Turn subagent feedback into a marketplace PR**

**Type** `/improve [<need in words>] [--session <id>] [--since <days>] [--agent <type>] [--target <prefix>] [--check]`

| | |
|---|---|
| reads | `<config>/kodflow/sessions/*/agent-feedback.jsonl` (kodflow-hooks, SubagentStop) · an extract of the default branch of kodflow/claude-marketplace · the ledger |
| writes | one branch and one PR on kodflow/claude-marketplace · `<config>/kodflow/improve/handled.tsv` (one verdict per need) |
| after | the Stop hook's agent-feedback proposal — it suggests it |
| then | the user reviews and merges the PR |
| gate | **nothing is opened or recorded before your answer**, except the state of a pull request already delivered; each need judged against the current tree (fixed, open, out of scope); no feedback quoted and no session detail in the PR; never merges |
| loop | the ledger: a need judged once is not asked about again |

---

## /audit

`kodflow-devops` · **Health-check this installation**

**Type** `/audit [--fix] [--dimension agents|skills|hooks|mcp|settings|security|knowledge]`

| | |
|---|---|
| reads | every skill, agent, hook, script and MCP server, plus knowledge-base freshness |
| writes | a dashboard in the transcript. `--fix` makes a hook executable, rebuilds a stale index, creates the missing `docs/learned` folder; nothing under `~/.claude/plugins/`. |
| after | — |
| then | the command that the table "What to type" gives for each fault |
| gate | a dimension it could not check is reported as skipped, not as passing |

Seven dimensions, each scored, each naming the specific files at fault.

---

## /update

`kodflow-devops` · **Sync the devcontainer from the template**

**Type** `/kodflow-devops:update [--check] [--component plugins|hooks|lifecycle|docs|...] [--target project|home|all]`

| | |
|---|---|
| reads | the template, as one archive |
| writes | the project's `.devcontainer`; `~/.claude` (documents, templates, quality scripts) only with `--target home` or `all`; the record `.template-files` |
| after | — |
| then | `/audit --dimension hooks`, to check the hooks |
| gate | a file changed in the project is kept and named unless its component is given to `--replace`; a failed download changes nothing |

---

## /ktn

`kodflow-devops` · **Heal the ktn-linter stack**

**Type** `/ktn [--check] [--phases <spec>] [--scope <diff|full|show>] [--restart] [--uninstall]`

| | |
|---|---|
| reads | `ktn-check.sh`, one read-only JSON object |
| writes | the binary, the phase config; the hooks, the daemon through `ktn-linter`; the MCP entry through `claude mcp add`, after a yes |
| after | — |
| then | `/ktn` again when hook doctor reports a defect; no schedule |
| gate | idempotent: it does nothing when the stack is already healthy, and asks for a restart only when `hook install` actually wrote the settings |

No agent: one script reads the state, then ktn-linter heals itself.

---

## /infra

`kodflow-devops` · **Terraform, OpenTofu and Terragrunt work**

**Type** `/infra --init | --plan | --apply | --destroy | --validate | --docs [--module <path>] [--all] [--environment <name>]`

| | |
|---|---|
| reads | the module tree, the state, the plan file |
| writes | `tfplan` · the state, on apply · module `README.md` on `--docs` |
| after | `/plan` |
| then | `--plan` hands to `--apply` through `tfplan` |
| gate | **`--apply` takes only the saved plan that was shown;** a destroy is always asked for, whatever `--auto-approve` says. |

---

## /usage

`kodflow-devops` · **Price past sessions from their transcripts**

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

`kodflow-workflow` · **This diagram**

**Type** `/flow [<skill>] [--path|--artifacts|--hooks|--agents|--all] [--ascii] [--check]`

| | |
|---|---|
| reads | `diagrams.md` and `reference.md`, printed by a script · the live inventory for `--check` |
| writes | nothing |
| gate | `--check` reports drift and never edits the map to resolve it |

Typed by you, a view, a card or `--help` is printed by kodflow-hooks without
calling Claude, which then has not seen it. `KODFLOW_PRINT=off` turns that off.
Several words instead of a skill name print the table by intent.

---

## /docs

`kodflow-workflow` · **Write the project's missing documents**

**Type** `/docs [<id>[,<id>…]] [--mode ask|context|both] [--refresh [<id>…]]`

| | |
|---|---|
| reads | `docs/manifest.json` and kodflow-hooks' `docs.json` (else computed from its own catalogue) · the repository for `context` and `both` · `CLAUDE.md` and the ledger |
| writes | each document at its manifest path, in a pull request when the main thread may not write there · `docs/manifest.json` through `docs.sh` only (ignored, moved) · on a yes, the epic's tasks from `impl` |
| after | `/project` (proposes it for the missing ones) · the documents panel's « Créer » button |
| then | `/plan` · `/challenge` · `/refine`, which read the documents back · `/kodflow-review:adr`, which gets each decision |
| gate | **every claim cites `fichier:ligne`, checked by a script, or is marked deduced or uncertain**; the draft is shown before it is written; a document is ignored only on the user's answer |
| loop | `--refresh` lists the documents the code has overtaken and proposes edits section by section |

---

## /recap

`kodflow-workflow` · **Where the work stands, in one table**

**Type** `/kodflow-workflow:recap [--loop [N] | --stop]`

| | |
|---|---|
| reads | the kodflow-hooks task list, the running subagents and their worktrees, the open PRs and MRs and their CI |
| writes | nothing but its own marks in the session folder · one monitor on `--loop`, or a `--tick` cron job where there is none |
| gate | **`--loop` costs nothing while nothing moves**: a script compares, and Claude answers only to a change |

---

## /hunt

`kodflow-workflow` · **Hunt a topic's defects until a frozen pass finds none**

**Type** `/hunt "<topic>" | --resume <slug> | --status <slug> | --teardown <slug> [--force]`

| | |
|---|---|
| reads | the repositories of the scope · the forge's open issues on the topic · `~/.local/state/hunt/<slug>/ledger.jsonl` on resume |
| writes | `~/.local/state/hunt/<slug>/` (`scope.json`, `ledger.jsonl`, `status.json`, `tip.bundle`) · `active.json` · issues labelled `hunt:<slug>` · worktrees and `hunt-*` branches · the hunt's permission rules in `.claude/settings.local.json` until teardown (`git push`, `git -C`, `git -c` denied, the `hunt-*` commands allowed) · one MR/PR per repository at convergence, through `hunt-push` |
| after | nothing — this is an entry point |
| then | the user merges the MRs · `/hunt --status` closes what the forge did not · `/hunt --teardown` |
| gate | **one approval of `scope.json`, then nothing is pushed before a full pass on a frozen SHA finds nothing**; a finding becomes an issue only after a verifier replays it; never merges |
| loop | passes until convergence, bounded by `max_passes` and `max_hours`; `--resume` rebuilds every role from the ledger |

---

## /ktn-issues

`kodflow-review` · **Judge every report on the linter's behaviour, close the lazy, fix the rest**

**Type** `/ktn-issues [<owner>/<repo>] [--triage-only] [--issue <N>[,<N>...]] [--all-kinds] [--resume]`

| | |
|---|---|
| reads | every open issue of the target (default `kodflow/ktn-linter`) · every closed issue labelled `lazy` and closed not planned, with its closing comment · the project's `CLAUDE.md` for its commands and the host's heavy-work wrapper |
| writes | `${XDG_STATE_HOME:-~/.local/state}/ktn-issues/<owner>-<repo>/` (ledger, `run.env`, baseline-red list, defects seen in other rules, one scratch directory per issue) · lazy closures (comment, label `lazy`, not planned) · one commit per fixed issue · one branch and one PR per train |
| after | nothing — this is an entry point |
| then | `/code-review` at max · `/kodflow-review:review` · the user merges the PRs |
| gate | features, epics, blocked and human-only issues are listed, not fixed (`--all-kinds` adds the features); precedent before verdict; every fix seen red first, with a negative control checked in both directions; a review round that tries to break each new exemption, run before the first push; never merges |
| loop | `--resume` continues at the first ledger line without a final state; a hook shows the progress again after a compaction |

---

## /shell

`kodflow-shell` · **Install, check or remove the shell side**

**Type** `/shell [check|install|uninstall]`

| | |
|---|---|
| reads | what is wired, what drifted and what hides what: links, zsh file, status line, permission rules |
| writes | links in `~/.local/bin` · one line in `.zshrc` or a file in `$ZSH_CUSTOM` · a copy in `~/.claude/kodflow-shell/` · `statusLine` and the permission rules in `settings.json`, with a backup |
| after | — |
| then | — |
| gate | `uninstall` shows what it would remove and asks first. The `SessionStart` hook puts it all back while the plugin is installed. |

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
