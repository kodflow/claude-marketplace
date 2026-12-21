# Phase 5.0: Synthesize (RLM Pattern)

## Phase 6.0: ExitPlanMode invocation (PR1 — Skills Architecture v1.3)

Once the plan is fully synthesized, `/plan` invokes `ExitPlanMode(plan=<full md>)`
instead of rendering the legacy ASCII banner. This hands control back to the
user for approval; the "Next skill" table of `SKILL.md` says what follows.

**Schema validation (PR1 fix #18)**: before calling `ExitPlanMode`, read
`.claude/state/primitives.json` (emitted by PR0's `probe-primitives.sh`)
and confirm:

```bash
jq -e '.ExitPlanMode.status == "present"
       and (.ExitPlanMode.input_schema.properties.plan.type == "string")' \
   .claude/state/primitives.json
```

If the check fails:

1. Fall back to writing the plan to `${WORKSPACE_ROOT}/.claude/plans/<slug>.md` directly.
2. Print a `[plan] ExitPlanMode unavailable — wrote plan to <path>` notice.
3. Show the plan and ask the user to approve it. Once approved, the "Next skill" table of `SKILL.md` applies: `/challenge <slug>` or `/refine <slug>` writes the directive for `/goal`.

Once the plan is approved, follow the "Next skill" table of `SKILL.md`: `--goal` chains `Skill(skill="kodflow-review:review", args="--plan <slug>")`, a second reading of the corrected plan, then, only when the verdict is `READY`, `Skill(skill="kodflow-workflow:refine", args="<slug>")` (any other verdict: stop and put the open findings to the user); `--goal --fast` runs only the last call.



## Path Resolution (MANDATORY)

All `.claude/` paths MUST be absolute, anchored to workspace root:
```bash
WORKSPACE_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || echo /workspace)
# Without a repository, contexts go where /search writes them.
if git rev-parse --show-toplevel >/dev/null 2>&1; then CONTEXTS=$WORKSPACE_ROOT/.claude/contexts
else CONTEXTS=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/contexts; fi
```
- Write plans to: `${WORKSPACE_ROOT}/.claude/plans/{slug}.md`
- Write contexts to: `${CONTEXTS}/{slug}.md`
- Glob plans from: `${WORKSPACE_ROOT}/.claude/plans/*.md`

**NEVER use relative `.claude/` paths** — subagents may operate from subdirectories.

---

**Generate the structured plan:**

```yaml
synthesize_workflow:
  plan_audience:
    rule: "Plan must be executable by a skilled developer with ZERO domain knowledge"
    implications:
      - "Chemins de fichiers EXACTS (pas 'the auth module')"
      - "Code samples COMPLETS (pas 'implement the logic')"
      - "Commandes CLI EXACTES avec outputs attendus"

  step_granularity:
    rule: "Each step = 1 TDD cycle (2-5 min)"
    format: |
      ### Step N: <Titre>
      **Files:** `src/file.ts` (create), `tests/file.test.ts` (create)
      **Test first:** Write failing test for {behavior}
      **Implement:** Minimal code to pass
      **Verify:** Run tests, confirm green
      **Commit:** `feat(scope): description`

  1_collect:
    action: "Collect agent results"

  2_consolidate:
    action: "Merge into coherent plan"

  2.5_propose_approaches:
    rule: "Propose 2-3 approaches with trade-offs BEFORE picking one"
    trigger: "After consolidation, before plan generation — SKIP AskUserQuestion if --auto (pick best internally, document reasoning in plan)"
    format: |
      Present each approach with:
      - Name (e.g., "Minimal change", "Clean architecture", "Pragmatic balance")
      - Advantages (2-3 bullets)
      - Disadvantages (2-3 bullets)
      - Files touched (count)
      - Complexity (low/medium/high)
      - Your recommendation with reasoning
    tool: AskUserQuestion
    question: "Quelle approche preferes-tu ?"
    options_dynamic: true  # Options generated from analysis
    exception: "For trivial tasks (< 3 files), skip and use the obvious approach"

  3_generate:
    format: "Structured plan document based on CHOSEN approach"

  4_persist_to_disk:
    action: "Write plan to .claude/plans/{slug}.md"
    slug_rule: "Same as /search: lowercase, hyphens, max 40 chars from description"
    collision: "If file exists, append timestamp suffix (-YYYYMMDD-HHMM)"
    purpose: "Survives context compaction; /challenge and /refine read it from disk"
    note: "This is IN ADDITION to ExitPlanMode (which shows plan to user)"

  5_persist_context:
    action: "Write context file to ${CONTEXTS}/{slug}.md (Path Resolution above)"
    trigger: "Always after plan generation"
    purpose: "Captures discoveries, relevant files, and implementation notes for /goal recovery"
    content:
      header: |
        # Context: {description}
        Generated: {ISO8601}
        Plan: .claude/plans/{slug}.md
      sections:
        discoveries: "Key findings from codebase analysis (patterns, conventions, gotchas)"
        relevant_files: "Files examined during planning with brief role description"
        implementation_notes: "Technical decisions, trade-offs, constraints discovered"
        dependencies: "External libs, APIs, or services involved"
    link_in_plan:
      action: "Add 'Context: .claude/contexts/{slug}.md' line in plan header (the absolute path when it is not in the repository)"
      format: |
        # Implementation Plan: {description}
        Context: .claude/contexts/{slug}.md
```

**Plan Output Format:**

```markdown
# Implementation Plan: <description>
Context: .claude/contexts/<slug>.md

## Overview
<2-3 sentences summarizing the approach>

## Design Patterns Applied

| Pattern | Category | Justification | Reference |
|---------|----------|---------------|-----------|
| Repository | DDD | Data access abstraction | ~/.claude/docs/ddd/README.md |
| Factory | Creational | Token creation | ~/.claude/docs/creational/README.md |

## Prerequisites
- [ ] <Required dependency or setup>
- [ ] <Other prerequisite>

## Implementation Steps

### Step 1: <Title>
**Files:** `src/file1.ts`, `src/file2.ts`
**Actions:**
1. <Specific action>
2. <Specific action>

**Code pattern:**
```<lang>
// Example of what will be implemented
```

### Step 2: <Title>
...

## Parallelization (optional — for multi-step plans)

When steps are independent (no shared files, no dependency), tag them for parallel execution:

| Step | Files | Agent | Model | Worktree | Depends On |
|------|-------|-------|-------|----------|------------|
| 1 | src/auth/ | developer-specialist-go | sonnet | yes | - |
| 2 | src/api/ | developer-specialist-go | haiku | yes | - |
| 3 | docs/ | developer-specialist-review | haiku | no | 1, 2 |

`/goal` will use this table to create worktrees and dispatch agents in parallel (semi-auto: user confirms before creating worktrees).

**Rules:**
- Only tag `worktree: yes` if step touches DIFFERENT files than other parallel steps
- Assign the most specific agent for the task
- Model follows agent default (from registry.json)
- Steps with `depends_on` run sequentially AFTER dependencies complete

## Testing Strategy

Acceptance criteria are tagged so `/refine` (proof-triplet) and `/goal` know which
to run as a gate vs which describe the finished state:

### Current-state diagnostics

[current-state] commands that reflect the repo NOW (safe to run before implementation)
- [ ] `test "$(grep -RIn 'legacy-thing' src/ | wc -l)" -eq <N>`

### Final-state acceptance

[final-state] commands that describe the DONE state (fail until the work lands; never a write-gate)
- [ ] `! grep -RIn 'legacy-thing' src/`
- [ ] `test -f <new/file>`
- [ ] `cd /workspace && make test`

Each line is a single executable command (see grammar in the goal contract): use
`test "$(… | wc -l)" -eq N`, `! grep -RIn …`, `grep -Rq …`, `bats`, `make`, or
`cd <dir> && <cmd>`. No `>`, `;`, or destructive commands.

## Rollback Plan
How to rollback if issues

## Risks & Mitigations

| Risk | Mitigation |
|------|------------|
| Risk description | Solution |
```

---

## Phase 5.5bis: Self-review lenses (skills-cleanup C3 / D9)

Before `ExitPlanMode`, `/plan` runs its own plan through six durable authoring
lenses. These are baked here so future plans are born reviewable, executable,
and self-consistent — not patched after the fact.

| Lens | Check |
|---|---|
| **executable-acceptance** | Each acceptance line is a real shell command. `/plan` **runs** every `[current-state]` line as a gate; for `[final-state]` lines it only validates (parse + non-destructive + plausible paths) and NEVER blocks when they fail before implementation. |
| **reviewability / blast-radius** | If a step touches > ~15 files OR mixes > 1 structural concern, propose a split (extends Phase 5.5). |
| **self-consistency** | Slogans ("never", "always") must match the plan's actions (deletions, rewrites). Flag contradictions. |
| **keystone-propagation** | Every "verified" fact carries an explicit consequence line. |
| **capability-vs-convention** | Any UX leaning on a documented convention (not a native capability) is marked as such. |
| **security-by-default** | Any self-writing / shell-executing path is off-by-default + validated. |

Rule: a plan whose `[current-state]` diagnostics fail to *run* (syntax/dangerous)
is rejected; a plan whose `[final-state]` lines fail is NORMAL pre-implementation.

## Phase 5.5: Complexity Check

**Triggered automatically after Synthesize. NOT a blocker -- just a question.**

```yaml
complexity_check:
  trigger: "files_to_modify + files_to_create > 15"

  action:
    tool: AskUserQuestion
    questions:
      - question: "This plan touches {n} files. Beyond ~15 files in a single session, quality may degrade. How do you want to proceed?"
        header: "Scope"
        options:
          - label: "Execute as-is"
            description: "Proceed with the full plan in one session"
          - label: "Split into phases"
            description: "Claude will propose logical segments to execute separately"

  on_execute_as_is:
    action: "Continue to Phase 6.0 normally"

  on_split:
    action: |
      Rewrite the plan into numbered phases (Phase A, B, C...)
      Each phase: <= 15 files, independently testable
      User approves each phase via /goal
```

**If <= 15 files:** Skip this phase silently, proceed to Phase 6.0.

---

## Phase 5.9: Risk Review (INTERACTIVE CHECKPOINT)

**MANDATORY: Present risks before final validation.**

```yaml
risk_review:
  trigger: "Before Phase 6.0 — SKIP AskUserQuestion if --auto (assess risks internally, include in plan)"
  present: "Risks & Mitigations table from the generated plan"
  tool: AskUserQuestion
  question: "Voici les risques identifies. Sont-ils acceptables ?"
  options:
    - label: "Oui, genere le plan final"
      description: "Les risques sont acceptables, continuer"
    - label: "Ajouter des mitigations"
      description: "Je veux renforcer la gestion de certains risques"
    - label: "Changer d'approche"
      description: "Ces risques sont trop importants, revenir au choix d'approche"

  on_ajouter:
    action: "Ask: Quels risques renforcer ? Quelle mitigation ?"
    then: "Update plan risks table, re-present"

  on_changer:
    action: "Return to Phase 2.5 (propose approaches)"
```

---

## Phase 6.0: Validation Request

**MANDATORY: Wait for user approval**

```
═══════════════════════════════════════════════════════════════
  Plan ready for review
═══════════════════════════════════════════════════════════════

  Summary:
    • 4 implementation steps
    • 6 files to modify
    • 2 new files to create
    • 8 tests to add

  Design Patterns:
    • Repository (DDD)
    • Factory (Creational)

  Estimated complexity: MEDIUM

  Actions:
    → Review the plan above
    → Then ONE of: /challenge <slug> (approach arguable or risk high)
                   /refine <slug>    (approach settled)
    → Paste the directive it prints into /goal
    → Or modify the plan manually

═══════════════════════════════════════════════════════════════
```

---

## Integration with Other Skills

| Before /plan | After /plan |
|-------------|-------------|
| `/search <topic>` | `/challenge <slug>` or `/refine <slug>`, then `/goal` |
| Generates `.claude/contexts/{slug}.md` | Turns the plan into `.claude/goals/{slug}.md`, whose directive `/goal` executes |

**Full workflow:**

```
/search "JWT authentication best practices"
    ↓
.claude/contexts/jwt-auth-best-practices.md generated
    ↓
/kodflow-workflow:plan --context=jwt-auth-best-practices "Add JWT auth to API"
    ↓
Plan created, displayed, AND persisted to .claude/plans/add-jwt-auth-api.md
    ↓
User: "OK, go ahead"
    ↓
/refine add-jwt-auth-api       # or /challenge add-jwt-auth-api when the approach is arguable
    ↓
.claude/goals/add-jwt-auth-api.md written, directive printed
    ↓
/goal <the printed directive>
    ↓
Implementation executed
```

**Note**: plans persist across context compaction.
