# Diagrams

Pre-rendered views, one drawing each. `scripts/flow-view.sh` prints the block
under the heading of the view, then the legend below; `--ascii` maps each
character to one 7-bit character. Keep a drawing within 88 columns, and use only
the characters that script maps.

## LEGEND

```text
  legend    ▼ ──▶ hands over    ◆ a gate that can refuse    ( a loop back
            ◀── who calls it    — reads only, writes nothing

  names     project, plan, recap, usage, update, review and debug are also
            Claude Code commands. Type /kodflow-workflow:project,
            /kodflow-workflow:plan, /kodflow-workflow:recap,
            /kodflow-review:review, /kodflow-review:debug,
            /kodflow-devops:usage or /kodflow-devops:update.
```

---

## MAP

The whole thing. Default view.

```text
╔════════════════════════════════════════════════════════════════════════════════╗
║  kodflow — the work loop                                                       ║
╚════════════════════════════════════════════════════════════════════════════════╝

  THE SPINE                         LEAVES BEHIND                    THEN TYPE
  ────────────────────────────────  ───────────────────────────────  ─────────────

  /project [name]                   CLAUDE.md → ## Constraints       /cd, /warmup
  │ adopt · clone · create · STOP    C-NNN: a rule and its verifier
  │ the conversation becomes         .claude/{contexts,plans,goals}/
  │ numbered, checkable rules
  ▼
  /warmup [update]                  — reads only —                   /search
  │ state, commands, open plans,     update proposes the
  │ constraints: one script          CLAUDE.md files to change
  ▼
  /search <topic>                   .claude/contexts/<slug>.md       /plan
  │ the local base first; the web    ~/.claude/docs/ + INDEX.json
  │ for anything a version moved     restamped, so it stops rotting
  ▼
  /plan <what> [--goal]             .claude/plans/<slug>.md          /challenge
  │ explore → decompose → design    the only file /plan writes       or /refine
  ◆ ends at your approval. Nothing is built yet.
  │
  ├──────────────────────────┬─────────────────────────────────────────────────────
  ▼                          ▼
  /challenge [slug]          /refine [slug | "sentence"]
  │ three contradictory      │ compiles a plan, or describes a
  │ lenses, plus every       │ sentence, into a contract whose
  │ specialist the plan      │ criteria are binary and paired
  │ actually touches         │ 1:1 with a verifier · no agents
  │ ≤ 3 rounds               │
  ( rewrites the plan        │  both write:  .claude/goals/<slug>.md
  ( between rounds ─▶ /plan  │               ≤ 4000 chars · gitignored
                             │  both print:  the /goal line to type
  └────────────┬─────────────┘
               ▼
       ╭────────────────────────────────────────────────────╮
       │  /goal    not a skill. It reads only the condition │
       │           you type after it, 4000 characters at    │
       │           most. The line printed above has Claude  │
       │           read the contract file and show proof.   │
       ╰────────────────────────────────────────────────────╯
               │
               ▼
  /review [PR | MR | branch | path]
  │ targeted (default)   scanners, 2-4 reviewers, a short table
  │ full (--deep --loop --full, or a sensitive change)
  │                      every file and hunk, $SCRATCH/manifest.json,
  │                      .claude/plans/review-fixes-<ts>.md
  │                      ──▶ /refine ──▶ /goal   (the cycle)
  ◆ no approval unless a script finds the manifest true to git
  └──▶ /warmup update · /adr   once the change is committed


  OPENING WORK — either of these starts the trail and cuts the branch
  ──────────────────────────────────────────────────────────────────────────────
  /feature <what>    an issue, and a branch you are not moved to
                     ──▶ /search  /plan
  /fix <defect>      the same, for something that is broken
                     ──▶ /debug
  · with no forge and no note store, .claude/issues/<slug>.md is the trail
  ◆ /fix files a defect without steps as « not yet reproduced », never with
    invented steps, and cuts no branch for it until a later run adds them.
  ◆ a specialist verdict of "documented behaviour" ends the run and sends you
    to /feature having created nothing.
  ( re-run either on the same subject and it appends a comment. The first
  ( understanding is never rewritten — that is what makes the trail worth keeping.


  WHEN SOMETHING IS WRONG
  ──────────────────────────────────────────────────────────────────────────────
  /debug <symptom>   ◀── /fix        ──▶ /fix  /plan  /adr
  ◆ no fix is permitted until cause → mechanism → symptom is cited at file:line
  ( the proof gate returns the run to isolation rather than waving it through
  /review --loop N   one pass a call: review, fix plan, /goal line; N counts them
  /lint              `make lint` if the Makefile has it, else the toolchain, to zero
  /hunt "<topic>"    matrix ──▶ verified issues ──▶ fixes ──▶ frozen pass ──▶ MR
  ◆ one scope approval; nothing is pushed before a frozen pass finds nothing
  /ktn-issues        all open issues ──▶ precedents ──▶ close lazy · fix the rest
  ◆ narrow, never widen: every exemption gets a control and a breaker pass


  WHAT OUTLIVES THE SESSION
  ──────────────────────────────────────────────────────────────────────────────
  /adr <decision>    docs/adr/NNNN-*.md   ◀── /plan  /debug
                     a leaf: two arrows in, none out
  /docs [id,…]       docs/<the catalogue>  ◀── /project
                     ──▶ read back by /plan  /challenge  /refine
  ◆ a draft is shown before it is written; a document is ignored only on your word
  /learn             ~/.claude/docs/learned/
  ◆ nothing is written without your yes
  /improve           agent-feedback.jsonl ──▶ verdicts ──▶ marketplace PR
  ◆ nothing opened before your yes; no session detail reaches the PR


  WHILE IT RUNS
  ──────────────────────────────────────────────────────────────────────────────
  /recap [--loop]    — reads only —   one table: who acts, each task, PR, CI
  ( --loop prints it again when something moves, and nothing else · --stop


  THE MACHINE ITSELF
  ──────────────────────────────────────────────────────────────────────────────
  /audit    seven dimensions scored, every file at fault named, one fix to type each
  /update   re-sync the devcontainer from the upstream template
  /ktn      one read-only script, then ktn-linter heals itself
  /usage    what past sessions cost, read from their transcripts
  /shell    super-claude, its session picker, the status line, the permissions
  /infra    --plan ──tfplan──▶ --apply
  ◆ --apply refuses to run without the tfplan that --plan wrote


  PER PROJECT, NOT INSTALLED BY DEFAULT
  ──────────────────────────────────────────────────────────────────────────────
  kodflow-gamedev    /move  /reference  /meshy  /anim-review  /anim-feedback
```

---

## PATH

The nominal route, nothing else. For someone who wants the order and no detail.

```text
  an idea
     │
     ▼
  /project ─▶ /warmup ─▶ /search ─▶ /plan ─▶ /refine ─▶ /goal ─▶ /review

  what each one leaves behind
  ─────────────────────────────────────────────────────────────────────────────
     /project    CLAUDE.md, and the C-NNN ledger inside it
     /warmup     nothing — it reads
     /search     .claude/contexts/<slug>.md
     /plan       .claude/plans/<slug>.md
     /refine     .claude/goals/<slug>.md
     /goal       the work itself
     /review     .claude/plans/review-fixes-<ts>.md  ──▶ back to /refine

  open the work first when it is a real change
  ─────────────────────────────────────────────────────────────────────────────
     /feature <what>   or   /fix <defect>
        ──▶ an issue, and a branch named after it

  shorter routes that are still the workflow
  ─────────────────────────────────────────────────────────────────────────────
     /plan --goal          plan ──▶ /review gate ──▶ /refine ──▶ the /goal line
     /plan --goal --fast   plan ──▶ /refine     (skips the gate; trivial plans)
     /refine "<blurb>"     no plan at all — DESCRIBE mode structures the sentence
     /challenge <slug>     argue the plan first, then print the /goal line
```

---

## ARTIFACTS

Who writes each file and who reads it back. This is the real coupling: the
skills barely call each other, they hand each other files.

```text
  WRITER           FILE                                  READ BACK BY
  ──────────────── ───────────────────────────────────── ────────────────────────────

  /project         CLAUDE.md  ## Constraints             /warmup  /plan  /refine
  /warmup update     C-NNN — a rule + its verifier       /challenge  /review
                     append-only: a changed rule         — a finding cites the ID
                     gets a new ID, the old one
                     is marked superseded

  /search          .claude/contexts/<slug>.md            /plan
                     ~/.claude/docs/ + INDEX.json        /refine  (via the plan)
                     verified: date + category TTL       every specialist
                     fresh:   citable
                     stale:   confirm first
                     expired: not evidence

  /plan            .claude/plans/<slug>.md               /challenge  /refine
                     one file: findings sit in it           /review

  /review          .claude/plans/review-fixes-<ts>.md    /refine ──▶ /goal
                     $SCRATCH/manifest.json (full level)  a script, which can
                     edits the plan in place, keeping     refuse the approval
                     a backup under .history/

  /refine          .claude/goals/<slug>.md               you, with the /goal
  /challenge         <= 4000 chars, gitignored           line they print
                     frontmatter joins the slug,
                     the plan and the context

  /feature         the issue, or a note                  a re-run of /feature or /fix
  /fix               its comments are append-only        /plan  /debug
                     .claude/issues/<slug>.md            the same, when there is
                     only with neither                   no forge and no note store

  /adr             docs/adr/NNNN-kebab-title.md          the decision map at
                     docs/adr/README.md (the index)      SessionStart, docs_search

  /docs            docs/<the catalogue>                  /plan  /challenge  /refine
                                                         the SessionStart index

  /learn           ~/.claude/docs/learned/               /search, docs_search

  /improve         a pull request on the marketplace     you, who merge it
                     made from agent-feedback.jsonl

  /hunt            ~/.local/state/hunt/<slug>/           /hunt --resume <slug>

  /ktn-issues      ~/.local/state/ktn-issues/            /ktn-issues --resume
                     <owner>-<repo>/

  the hooks        .claude/logs/<branch>/                /learn
                        session.jsonl                    you
                     one sanitized line per event
                     .claude/logs/
                        security-events.jsonl

  · your corrections and preferences go to Claude's own memory, not to a skill
```

---

## HOOKS

What kodflow-hooks refuses, adds and records. It runs whether or not a skill is
running, and it is the only part of the system that can say no to you.

```text
  WHAT IS REFUSED — PreToolUse refuses, it never rewrites a command
  ──────────────────────────────────────────────────────────────────────────────
  ◆ code or a commit in a repository from the main thread: delegate it to a
    subagent with its own worktree
  ◆ skipped git hooks · AI attribution · a wrong commit identity · a forced push
  ◆ a staged secret or mcp.json · a protected path
  ◆ a new ADR without Area and Need
  ◆ a merge, or a push to the default branch, from a subagent
  ◆ a dispatch that ignores an installed specialist · a browser on a forge

  WHAT IS ADDED
  ──────────────────────────────────────────────────────────────────────────────
  SessionStart           open tasks, document index, decision map, CLAUDE.md
                         budget, forge rule, tier table; after a compaction,
                         the standing rules
  UserPromptSubmit       branch, latest plan and goal, open epics, delegation rule
  UserPromptExpansion    prints /flow and --help itself, without calling Claude
  PostToolUse            formats, lints the Go file just edited, names the
                         documents it concerns
  SubagentStart          the standing rules
  SubagentStop           keeps the report and its feedback
  Stop                   relaunches open tasks, twice each at most; reminds you
                         of a CLAUDE.md to update

  The other events are logged, nothing more.
  Full table: README.md of the kodflow-hooks plugin.
```

---

## AGENTS

The specialists, three levels deep at most. A skill never picks a leaf
itself: it routes on evidence through the shared table, and every match is
dispatched in one message.

```text
  WHICH SKILL SENDS WORK DOWN HERE
  ─────────────────────────────────────────────────────────────────────────────
  /review      two to four reviewers; every owner the diff needs at full level
  /refine      no agent: it compiles, and reports a gap instead of filling it
  /challenge   three fixed lenses + every specialist the plan's evidence matches
  /feature  /fix   every specialist the technology matches — mandatory
  /plan        one explorer per open question, four at most
  /infra       infra/agents.md: infrastructure + security always, the rest by need

  DEVELOPER
  ─────────────────────────────────────────────────────────────────────────────
  developer-orchestrator
      ├─▶ developer-specialist-review ── the real fan-out hub
      │       ├─▶ executor-correctness   invariants, races, off-by-one
      │       ├─▶ executor-security      taint source ─▶ sink, OWASP, secrets
      │       ├─▶ executor-quality       complexity, smells, maintainability
      │       ├─▶ executor-design        antipatterns, DDD, SOLID   (if arch)
      │       ├─▶ executor-shell         shell, Dockerfile, CI      (if shell)
      │       └─▶ by extension:  .go→go   .py→python   .ts/.js→nodejs
      │                          React→react   .rs→rust   .c→c   .zig→zig
      │                          .sql→data-specialist-postgres
      │                          .github/*.yml→tooling-specialist-github-actions
      ├─▶ developer-executor-security
      └─▶ developer-executor-quality
  ◆ never dispatch to an agent that is not in that table.

  developer-commentator ──▶ developer-commentator-worker ×N, background
  ◆ no skill opens these two — invoke them by name

  DEVOPS
  ─────────────────────────────────────────────────────────────────────────────
  devops-orchestrator
      ├─▶ devops-specialist-{infrastructure · security · docker
      │                      kubernetes · hashicorp}
      ├─▶ devops-executor-linux ──▶ reads /etc/os-release ──▶
      │       os-specialist-{debian · ubuntu · alpine}, else handles it itself
      └─▶ tooling-specialist-github-actions

  DOMAIN   no orchestrator: routed by evidence, from /challenge /feature /fix
  ─────────────────────────────────────────────────────────────────────────────
  domain-specialist-telecom   3GPP/ETSI mobile core, Diameter, GTP, PFCP, NAS
  domain-specialist-systemd   unit-file directives, Exec prefixes, sd_notify,
                              each one confirmed on a raw man-page line
  ◆ systemd semantics go to domain-specialist-systemd; a Linux host's state,
    packages and journald stay with devops-executor-linux.

  ◆ Every specialist verifies an API, a default, a limit or a deprecation
    against documentation before asserting it, and returns what it consulted.
    An empty consulted list marks the claim as recall, not as evidence.
```

---

## CHOOSE

By intent, for someone who knows what they want and not which skill opens it.

```text
  I WANT TO…                                 SO I TYPE
  ────────────────────────────────────────── ─────────────────────────────────────
  add something the project does not do      /kodflow-workflow:feature <what>
  get something broken fixed                 /kodflow-workflow:fix <defect>, then
                                             /kodflow-review:debug
  clear one topic full of defects            /kodflow-workflow:hunt "<topic>"
  understand a library or an API             /kodflow-workflow:search <question>
  plan before any code                       /kodflow-workflow:plan <what>
  have an arguable plan attacked             /kodflow-workflow:challenge <slug>
  give /goal something it can measure        /kodflow-workflow:refine <slug>
  check a diff, a PR or an MR                /kodflow-review:review
  know why something was chosen              docs_search; if nothing says it,
                                             /kodflow-review:adr
  write down the product or the data         /kodflow-workflow:docs
  keep a lesson                              /kodflow-review:learn
  know where the work stands                 /kodflow-workflow:recap
  know what it costs                         /kodflow-devops:usage
  repair a hook or a skill that misbehaves   /kodflow-devops:audit
```
