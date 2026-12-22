# Diagrams

Pre-rendered views. Print the block for the requested view **verbatim** — every
arrow here was checked against the skill that claims it, and redrawing loses that.

Each section exists twice: `[unicode]` for the terminal, `[7bit]` for a README,
a CI log or a commit body. `--ascii` selects the second.

Legend. Under any view, print the two lines of the mode used, then the five
lines of `names`:

```text
  unicode   ▼ ──▶ hands over    ◆ a gate that can refuse    ( a loop back
            ◀── who calls it    — reads only, writes nothing

  7bit      v --> hands over    <> a gate that can refuse   ( a loop back
            <-- who calls it    -- reads only, writes nothing

  names     project, plan, recap, usage, update, review and debug are also
            Claude Code commands. Type /kodflow-workflow:project,
            /kodflow-workflow:plan, /kodflow-workflow:recap,
            /kodflow-review:review, /kodflow-review:debug,
            /kodflow-devops:usage or /kodflow-devops:update.
```

---

## MAP

The whole thing. Default view.

### MAP [unicode]

```text
╔════════════════════════════════════════════════════════════════════════════════╗
║  kodflow — the work loop        24 skills · 4 plugins · 29 agents · 5 hooks     ║
╚════════════════════════════════════════════════════════════════════════════════╝

  THE SPINE                         LEAVES BEHIND                    THEN TYPE
  ────────────────────────────────  ───────────────────────────────  ─────────────

  /project [name]                   CLAUDE.md → ## Constraints       (auto) /warmup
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
  /feature <what>    .claude/issues/<slug>.md · an issue · a branch
                     ──▶ /search  /plan
  /fix <defect>      the same ledger, kind: fix
                     ──▶ /debug  /plan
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
  /recap [--loop N]  — reads only —   one table: who acts, each task, PR, CI
  ( --loop reprints it every N minutes, one line when nothing moved · --stop


  THE MACHINE ITSELF
  ──────────────────────────────────────────────────────────────────────────────
  /audit    seven dimensions scored, every file at fault named  ──▶ /search --refresh
  /update   re-sync the devcontainer from the upstream template
  /ktn      four agents in two waves, heal the ktn-linter stack
  /infra    --plan ──tfplan──▶ --apply
  ◆ --apply refuses to run without the tfplan that --plan wrote
```

### MAP [7bit]

```text
+==============================================================================+
|  kodflow -- the work loop   24 skills . 4 plugins . 29 agents . 5 hooks     |
+==============================================================================+

  THE SPINE                        LEAVES BEHIND                   THEN TYPE
  -------------------------------  ------------------------------  ------------

  /project [name]                  CLAUDE.md -> ## Constraints     (auto)
  | adopt . clone . create . STOP   C-NNN: a rule and its verifier  /warmup
  | the conversation becomes        .claude/{contexts,plans,goals}/
  | numbered, checkable rules
  v
  /warmup [update]                 -- reads only --                /search
  | state, commands, open plans,    update proposes the
  | constraints: one script         CLAUDE.md files to change
  v
  /search <topic>                  .claude/contexts/<slug>.md      /plan
  | the local base first; the web   ~/.claude/docs/ + INDEX.json
  | for anything a version moved    restamped, so it stops rotting
  v
  /plan <what> [--goal]            .claude/plans/<slug>.md         /challenge
  | explore -> decompose -> design   the only file /plan writes     or /refine
  <> ends at your approval. Nothing is built yet.
  |
  +-------------------------+---------------------------------------------------
  v                         v
  /challenge [slug]         /refine [slug | "sentence"]
  | three contradictory     | compiles a plan, or describes a
  | lenses, plus every      | sentence, into a contract whose
  | specialist the plan     | criteria are binary and paired
  | actually touches        | 1:1 with a verifier . no agents
  | <= 3 rounds             |
  ( rewrites the plan       |  both write: .claude/goals/<slug>.md
  ( between rounds -> /plan |              <= 4000 chars . gitignored
                            |  both print: the /goal line to type
  +-----------+-------------+
              v
      +--------------------------------------------------+
      |  /goal   not a skill. It reads only the          |
      |          condition you type after it, 4000       |
      |          characters at most. The printed line    |
      |          has Claude read the contract file and   |
      |          show its proof.                         |
      +--------------------------------------------------+
              |
              v
  /review [PR | MR | branch | path]
  | targeted (default)   scanners, 2-4 reviewers, a short table
  | full (--deep --loop --full, or a sensitive change)
  |                      every file and hunk, $SCRATCH/manifest.json,
  |                      .claude/plans/review-fixes-<ts>.md
  |                      --> /refine --> /goal   (the cycle)
  <> no approval unless a script finds the manifest true to git
  +--> /warmup update . /adr   once the change is committed


  OPENING WORK -- either of these starts the trail and cuts the branch
  ------------------------------------------------------------------------------
  /feature <what>   .claude/issues/<slug>.md . an issue . a branch
                    --> /search  /plan
  /fix <defect>     the same ledger, kind: fix
                    --> /debug  /plan
  <> /fix files a defect without steps as "not yet reproduced", never with
     invented steps, and cuts no branch for it until a later run adds them.
  <> a specialist verdict of "documented behaviour" ends the run and sends you
     to /feature having created nothing.
  ( re-run either on the same subject and it appends a comment. The first
  ( understanding is never rewritten -- that is what makes the trail worth it.


  WHEN SOMETHING IS WRONG
  ------------------------------------------------------------------------------
  /debug <symptom>  <-- /fix        --> /fix  /plan  /adr
  <> no fix is permitted until cause -> mechanism -> symptom is cited file:line
  ( the proof gate returns the run to isolation rather than waving it through
  /review --loop N  one pass a call: review, fix plan, /goal line; N counts them
  /lint             `make lint` if the Makefile has it, else the toolchain
  /hunt "<topic>"   matrix --> verified issues --> fixes --> frozen pass --> MR
  <> one scope approval; nothing is pushed before a frozen pass finds nothing
  /ktn-issues       all open issues --> precedents --> close lazy . fix the rest
  <> narrow, never widen: every exemption gets a control and a breaker pass


  WHAT OUTLIVES THE SESSION
  ------------------------------------------------------------------------------
  /adr <decision>   docs/adr/NNNN-*.md   <-- /plan  /debug
                    a leaf: two arrows in, none out
  /docs [id,...]    docs/<the catalogue>  <-- /project
                    --> read back by /plan  /challenge  /refine
  <> a draft is shown before it is written; a document is ignored only on your word
  /learn            ~/.claude/docs/learned/
  <> nothing is written without your yes
  /improve          agent-feedback.jsonl --> verdicts --> marketplace PR
  <> nothing opened before your yes; no session detail reaches the PR


  WHILE IT RUNS
  ------------------------------------------------------------------------------
  /recap [--loop N]  -- reads only --  one table: who acts, each task, PR, CI
  ( --loop reprints it every N minutes, one line when nothing moved . --stop


  THE MACHINE ITSELF
  ------------------------------------------------------------------------------
  /audit   seven dimensions scored, every file at fault named
           --> /search --refresh
  /update  re-sync the devcontainer from the upstream template
  /ktn     four agents in two waves, heal the ktn-linter stack
  /infra   --plan --tfplan--> --apply
  <> --apply refuses to run without the tfplan that --plan wrote
```

---

## PATH

The nominal route, nothing else. For someone who wants the order and no detail.

### PATH [unicode]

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
        ──▶ an issue, a ledger entry under .claude/issues/, and a branch

  shorter routes that are still the workflow
  ─────────────────────────────────────────────────────────────────────────────
     /plan --goal          plan ──▶ /review gate ──▶ /refine ──▶ the /goal line
     /plan --goal --fast   plan ──▶ /refine     (skips the gate; trivial plans)
     /refine "<blurb>"     no plan at all — DESCRIBE mode structures the sentence
     /challenge <slug>     argue the plan first, then print the /goal line
```

### PATH [7bit]

```text
  an idea
     |
     v
  /project -> /warmup -> /search -> /plan -> /refine -> /goal -> /review

  what each one leaves behind
  -----------------------------------------------------------------------------
     /project   CLAUDE.md, and the C-NNN ledger inside it
     /warmup    nothing -- it reads
     /search    .claude/contexts/<slug>.md
     /plan      .claude/plans/<slug>.md
     /refine    .claude/goals/<slug>.md
     /goal      the work itself
     /review    .claude/plans/review-fixes-<ts>.md  --> back to /refine

  open the work first when it is a real change
  -----------------------------------------------------------------------------
     /feature <what>   or   /fix <defect>
        --> an issue, a ledger entry under .claude/issues/, and a branch

  shorter routes that are still the workflow
  -----------------------------------------------------------------------------
     /plan --goal         plan -> /review gate -> /refine -> the /goal line
     /plan --goal --fast  plan -> /refine     (skips the gate; trivial plans)
     /refine "<blurb>"    no plan at all -- DESCRIBE mode structures the sentence
     /challenge <slug>    argue the plan first, then print the /goal line
```

---

## ARTIFACTS

Who writes each file and who reads it back. This is the real coupling: the
skills barely call each other, they hand each other files.

### ARTIFACTS [unicode]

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

  /feature         .claude/issues/<slug>.md              a re-run of /feature or /fix
  /fix               committed, append-only
                     the join between a branch, an
                     issue, and the conversation

  /adr             docs/adr/NNNN-kebab-title.md          /plan — suggests one
                     docs/adr/README.md (the index)

  the hooks        .claude/logs/<branch>/                /learn
                        session.jsonl                    you
                     one sanitized line per event
                     .claude/logs/
                        security-events.jsonl
```

### ARTIFACTS [7bit]

```text
  WRITER           FILE                                 READ BACK BY
  ---------------- ------------------------------------ ------------------------

  /project         CLAUDE.md  ## Constraints            /warmup  /plan  /refine
  /warmup update     C-NNN - a rule + its verifier      /challenge  /review
                     append-only: a changed rule        - a finding cites the ID
                     gets a new ID, the old one
                     is marked superseded

  /search          .claude/contexts/<slug>.md           /plan
                     ~/.claude/docs/ + INDEX.json       /refine  (via the plan)
                     verified: date + category TTL      every specialist
                     fresh:   citable
                     stale:   confirm first
                     expired: not evidence

  /plan            .claude/plans/<slug>.md              /challenge  /refine
                     one file: findings sit in it          /review

  /review          .claude/plans/review-fixes-<ts>.md   /refine -> /goal
                     $SCRATCH/manifest.json (full level) a script, which can
                     edits the plan in place, keeping    refuse the approval
                     a backup under .history/

  /refine          .claude/goals/<slug>.md              you, with the /goal
  /challenge         <= 4000 chars, gitignored          line they print
                     frontmatter joins the slug,
                     the plan and the context

  /feature         .claude/issues/<slug>.md             a re-run of either
  /fix               committed, append-only
                     the join between a branch, an
                     issue, and the conversation

  /adr             docs/adr/NNNN-kebab-title.md         /plan - suggests one
                     docs/adr/README.md (the index)

  the hooks        .claude/logs/<branch>/               /learn
                        session.jsonl                   you
                     one sanitized line per event
                     .claude/logs/
                        security-events.jsonl
```

---

## HOOKS

Five scripts on fifteen events. They run whether or not a skill is running, and
they are the only part of the system that can say no to you.

### HOOKS [unicode]

```text
  your turn ──────────────────────────────────────────────────────────────────
                                                                       script
  UserPromptSubmit ─▶ injects the branch, the newest plan, the         on-user
                      newest goal, and resets the Stop counter

  SessionStart ─────▶ after a compaction, re-injects the standing      on-session
                      rules; warns when rtk is missing or too old

   ┌─ every Bash · Write · Edit · MultiEdit · NotebookEdit ──────────────────┐
   │                                                                        │
   │  PreToolUse    gate ──▶ BLOCK ──▶ transform ──▶ observe      on-tool    │
   │                          ▲            │                                │
   │                          │            └─ a forced push becomes         │
   │                          │               a lease-checked one           │
   │                  ┌───────┴────────────────────────────────┐            │
   │                  │  the six refusals, all in on-tool.sh:  │            │
   │                  │  1  skipping the local git hooks       │            │
   │                  │  2  a silenced commit flag cluster     │            │
   │                  │  3  AI attribution in a commit message │            │
   │                  │  4  a credential shape in a staged blob│            │
   │                  │  5  a forced push inside a compound    │            │
   │                  │  6  a write to a protected path        │            │
   │                  └────────────────────────────────────────┘            │
   │                                                                        │
   │  PostToolUse   formats the file, then tells the session to             │
   │                read it again before the next edit                      │
   │  PostToolUseFailure  seven remediation hints keyed off the error       │
   └────────────────────────────────────────────────────────────────────────┘

  SubagentStart ────▶ every subagent inherits the four standing rules  on-agent

  Stop ─────────────▶ the turn-end quality gate:                       on-stop
                      · lints this session's packages (ktn-linter run)
                      · nudges the CLAUDE.md of each changed directory,
                        once per directory per session
                      ◆ no linter daemon is called: ktn-linter reports
                        through the command hooks it installs itself

  SessionEnd · PreCompact · ConfigChange · Notification · TaskCreated
  TaskCompleted · TeammateIdle · SubagentStop ──▶ observe only

  ◆ Nothing at session level may stop the session. Even a permissions change
    is written to .claude/logs/security-events.jsonl rather than refused.
  ◆ Every non-blocking path exits 0, and a missing jq or empty input fails
    OPEN — an accidental failure must not block every shell call of a session.
  ◆ These guards are why this very diagram had to be written to a file rather
    than typed on a shell line: naming refusal 1 beside the word commit is
    itself a guarded line.
```

### HOOKS [7bit]

```text
  your turn ------------------------------------------------------------------
                                                                      script
  UserPromptSubmit -> injects the branch, the newest plan, the        on-user
                      newest goal, and resets the Stop counter

  SessionStart -----> after a compaction, re-injects the standing     on-session
                      rules; warns when rtk is missing or too old

   +- every Bash . Write . Edit . MultiEdit . NotebookEdit -----------------+
   |                                                                       |
   |  PreToolUse    gate --> BLOCK --> transform --> observe     on-tool    |
   |                          ^            |                               |
   |                          |            +- a forced push becomes        |
   |                          |               a lease-checked one          |
   |                  +-------+--------------------------------+           |
   |                  |  the six refusals, all in on-tool.sh:  |           |
   |                  |  1  skipping the local git hooks       |           |
   |                  |  2  a silenced commit flag cluster     |           |
   |                  |  3  AI attribution in a commit message |           |
   |                  |  4  a credential shape in a staged blob|           |
   |                  |  5  a forced push inside a compound    |           |
   |                  |  6  a write to a protected path        |           |
   |                  +----------------------------------------+           |
   |                                                                       |
   |  PostToolUse   formats the file, then tells the session to            |
   |                read it again before the next edit                     |
   |  PostToolUseFailure  seven remediation hints keyed off the error      |
   +-----------------------------------------------------------------------+

  SubagentStart ----> every subagent inherits the four standing rules on-agent

  Stop -------------> the turn-end quality gate:                      on-stop
                      . lints this session's packages (ktn-linter run)
                      . nudges the CLAUDE.md of each changed directory,
                        once per directory per session
                      <> no linter daemon is called: ktn-linter reports
                         through the command hooks it installs itself

  SessionEnd . PreCompact . ConfigChange . Notification . TaskCreated
  TaskCompleted . TeammateIdle . SubagentStop --> observe only

  <> Nothing at session level may stop the session. Even a permissions change
     is written to .claude/logs/security-events.jsonl rather than refused.
  <> Every non-blocking path exits 0, and a missing jq or empty input fails
     OPEN -- an accidental failure must not block every shell call.
  <> These guards are why this very diagram had to be written to a file
     rather than typed on a shell line: naming refusal 1 beside the word
     commit is itself a guarded line.
```

---

## AGENTS

Thirty-five specialists, three levels deep at most. A skill never picks a leaf
itself: it routes on evidence through the shared table, and every match is
dispatched in one message.

### AGENTS [unicode]

```text
  WHICH SKILL SENDS WORK DOWN HERE
  ─────────────────────────────────────────────────────────────────────────────
  /review      two to four reviewers; every owner the diff needs at full level
  /refine      no agent: it compiles, and reports a gap instead of filling it
  /challenge   three fixed lenses + every specialist the plan's evidence matches
  /feature  /fix   every specialist the technology matches — mandatory
  /plan        one explorer per open question, four at most
  /infra       devops-orchestrator ──▶ infrastructure + security, always
  /ktn         devops-executor-linux ×5, in ONE wave

  DEVELOPER
  ─────────────────────────────────────────────────────────────────────────────
  developer-orchestrator (opus)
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

  developer-commentator (opus) ──▶ developer-commentator-worker ×N, background
  ◆ no skill opens these two — invoke them by name

  DEVOPS
  ─────────────────────────────────────────────────────────────────────────────
  devops-orchestrator (opus)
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

### AGENTS [7bit]

```text
  WHICH SKILL SENDS WORK DOWN HERE
  ------------------------------------------------------------------------------
  /review     two to four reviewers; every owner the diff needs at full level
  /refine     no agent: it compiles, and reports a gap instead of filling it
  /challenge  three fixed lenses + every specialist the plan's evidence matches
  /feature /fix   every specialist the technology matches -- mandatory
  /plan       one explorer per open question, four at most
  /infra      devops-orchestrator --> infrastructure + security, always
  /ktn        devops-executor-linux x5, in ONE wave

  DEVELOPER
  ------------------------------------------------------------------------------
  developer-orchestrator (opus)
      +-> developer-specialist-review -- the real fan-out hub
      |       +-> executor-correctness  invariants, races, off-by-one
      |       +-> executor-security     taint source -> sink, OWASP, secrets
      |       +-> executor-quality      complexity, smells, maintainability
      |       +-> executor-design       antipatterns, DDD, SOLID   (if arch)
      |       +-> executor-shell        shell, Dockerfile, CI      (if shell)
      |       +-> by extension: .go->go  .py->python  .ts/.js->nodejs
      |                         React->react  .rs->rust  .c->c  .zig->zig
      |                         .sql->data-specialist-postgres
      |                         .github/*.yml->tooling-specialist-github-actions
      +-> developer-executor-security
      +-> developer-executor-quality
  <> never dispatch to an agent that is not in that table.

  developer-commentator (opus) --> developer-commentator-worker xN, background
  <> no skill opens these two -- invoke them by name

  DEVOPS
  ------------------------------------------------------------------------------
  devops-orchestrator (opus)
      +-> devops-specialist-{infrastructure . security . docker
      |                      kubernetes . hashicorp}
      +-> devops-executor-linux --> reads /etc/os-release -->
      |       os-specialist-{debian . ubuntu . alpine}, else handles it itself
      +-> tooling-specialist-github-actions

  DOMAIN   no orchestrator: routed by evidence, from /challenge /feature /fix
  ------------------------------------------------------------------------------
  domain-specialist-telecom   3GPP/ETSI mobile core, Diameter, GTP, PFCP, NAS
  domain-specialist-systemd   unit-file directives, Exec prefixes, sd_notify,
                              each one confirmed on a raw man-page line
  <> systemd semantics go to domain-specialist-systemd; a Linux host's state,
     packages and journald stay with devops-executor-linux.

  <> Every specialist verifies an API, a default, a limit or a deprecation
     against documentation before asserting it, and returns what it consulted.
     An empty consulted list marks the claim as recall, not as evidence.
```
