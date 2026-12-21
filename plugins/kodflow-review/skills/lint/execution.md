# RLM Execution Workflow (Go / ktn-linter)

> This module is Go-specific. It is invoked from lint/go.md.
> For other languages, see lint/generic.md.

## IMMEDIATE EXECUTION

### Step 0: Build and test before any change

Build and run all the tests once. Skip this when the result is already known (in your
brief, or from a previous language). Note which checks fail: the Contract, item 1, says
what to do with them.

### Step 1: Run ktn-linter

`$KTN` and `$RUN` come from `go.md` step 2: `ktn-linter run`, or
`project-linter lint` only when no ktn-linter exists.

```bash
"$KTN" "$RUN" ./... 2>&1
```

Exit 42 means a ktn-linter MCP daemon already serves this directory and the
CLI refuses to rescan beside it: take the findings from the daemon's MCP
`scan` tool instead, **with `scope: "full"`**. The CLI always scans the whole
project, while the daemon defaults to `review_scope: diff`; diff-scoped
findings cannot prove the full-project convergence this workflow ends on, so
a result that is not full-scope is never accepted as the final verification.
`--force` (or `KTN_FORCE_LOCAL=1`) is the exception, never the routine.

### Step 2: Parse the output

For each error line with format `file:line:column: KTN-XXX-YYY: message`:

1. Extract the file
2. Extract the rule (KTN-XXX-YYY)
3. Extract the message
4. Classify into the appropriate phase

### Step 3: Classify by phase

Refer to Read `rules.md` for rule-to-phase mapping.

---

## Execution Mode: Agent Teams (Claude 4.6)

**If `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` is enabled**, use Agent Teams to parallelize independent phases.

### Agent Teams Architecture

```text
LEAD (Phase 1-3: SEQUENTIAL - inter-file dependencies)
  Phase 1: STRUCTURAL (7 rules)
    ↓
  Phase 2: SIGNATURES (7 rules)
    ↓
  Phase 3: LOGIC (17 rules)
    ↓
  Re-run ktn-linter → validate Phase 1-3 convergence
    ↓
  === SPAWN 4 TEAMMATES ===
    ├── "perf"   → Phase 4 PERFORMANCE (11 rules)
    ├── "modern" → Phase 5 MODERN (20 rules)
    ├── "polish" → Phase 6 STYLE + Phase 7 DOCS (25 rules)
    └── "tester" → Phase 8 TESTS (8 rules)
    ↓
  LEAD: wait for all teammates to complete
    ↓
  Build and run every test of Step 0; a teammate of a multi-language run, those of
  its language (a new failure: Contract, item 1)
    ↓
  Final re-run ktn-linter → validate global convergence
    (issues other than contested ones: LEAD fixes them, then tests and re-runs again)
```

### Teammate Roles

**Lead**: Orchestrates the workflow. Executes Phase 1-3 (structural + signatures + logic) which have inter-file dependencies. After Phase 3 convergence, spawns the 4 teammates. Collects results and launches the final verification.

**Teammate "perf"** (Phase 4): Memory optimization specialist. Fixes: KTN-VAR-HOTLOOP, KTN-VAR-BIGSTRUCT, KTN-VAR-SLICECAP, KTN-VAR-MAPCAP, KTN-VAR-MAKEAPPEND, KTN-VAR-GROW, KTN-VAR-STRBUILDER, KTN-VAR-STRCONV, KTN-VAR-SYNCPOOL, KTN-VAR-ARRAY.

**Teammate "modern"** (Phase 5): Idiomatic Go specialist. Fixes: KTN-VAR-USEANY, KTN-VAR-USECLEAR, KTN-VAR-USEMINMAX, KTN-VAR-RANGEINT, KTN-VAR-LOOPVAR, KTN-VAR-SLICEGROW, KTN-VAR-SLICECLONE, KTN-VAR-MAPCLONE, KTN-VAR-CMPOR, KTN-VAR-WGGO, MODERNIZE-*.

**Teammate "polish"** (Phase 6+7): Style and documentation. Fixes: KTN-VAR-CAMEL, KTN-CONST-CAMEL, KTN-VAR-MINLEN/MAXLEN, KTN-FUNC-UNUSEDARG, KTN-FUNC-NOMAGIC, KTN-FUNC-EARLYRET, KTN-STRUCT-NOGET, KTN-INTERFACE-ERNAME + all KTN-COMMENT-*.

**Teammate "tester"** (Phase 8): Test quality. Fixes: KTN-TEST-TABLE, KTN-TEST-COVERAGE, KTN-TEST-ASSERT, KTN-TEST-ERRCASES, KTN-TEST-NOSKIP, KTN-TEST-SETENV, KTN-TEST-SUBPARALLEL, KTN-TEST-CLEANUP.

### User Interaction (VS Code)

- `Shift+Up/Down` to navigate between teammates
- Write directly to a teammate to guide its decisions
- Each teammate uses TaskCreate/TaskUpdate to report its progress

### Fallback: Sequential Mode

**If Agent Teams not available**, execute the classic mode:

```text
FOR each phase from 1 to 8:
    FOR each issue in this phase:
        1. Read the affected file
        2. Apply the fix
        3. TaskUpdate → completed
    END FOR
    Build and run the tests of the touched packages (a new failure: Contract, item 1)
END FOR

Build and run every test of Step 0; a teammate of a multi-language run, those of
its language (a new failure: Contract, item 1)
Re-run ktn-linter to verify convergence
IF issues other than contested ones: restart
ELSE: finish with report
```

---

## Final Report

```text
═══════════════════════════════════════════════════════════════
  /lint - COMPLETE
═══════════════════════════════════════════════════════════════

  Mode             : Agent Teams (4 teammates) | Sequential
  Issues fixed     : 47
  Iterations       : 3
  Build and tests  : pass | FAIL (<which>) | already failing before: <which>
  Contested        : 0

  By phase:
    STRUCTURAL  : 5 fixed                              [Lead]
    SIGNATURES  : 8 fixed                              [Lead]
    LOGIC       : 12 fixed                             [Lead]
    PERFORMANCE : 4 fixed                              [perf]
    MODERN      : 10 fixed                             [modern]
    STYLE       : 5 fixed                              [polish]
    DOCS        : 3 fixed                              [polish]
    TESTS       : 0 fixed                              [tester]

  Final verification: 0 issues

═══════════════════════════════════════════════════════════════
```

---

## ABSOLUTE RULES

1. **Contract** - The Contract and False positives sections of `SKILL.md` bind the lead and every teammate: copy them into each teammate's brief, with the resolved path of `$KTN` and the result of Step 0 (the list of what already failed), which a teammate does not run again
2. **Phase ordering** - Phase 1→3 sequential, Phase 4→8 parallel (Agent Teams) or sequential (fallback)
3. **Iteration** - Re-run until only contested findings are left
4. **Build or test failure** - Apply the Contract, item 1
5. **TaskCreate** - Each phase = 1 task with progress

---

## START NOW

1. Build and run the tests once (Step 0), unless the result is already known
2. Run `"$KTN" "$RUN" ./...` (`ktn-linter run ./...`)
3. Parse the output
4. Classify by phase
5. Detect Agent Teams availability (`CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS`)
6. IF Agent Teams: Lead Phase 1-3, spawn teammates Phase 4-8
7. ELSE: fix sequentially 1→8
8. Re-run until convergence
9. Display final report
