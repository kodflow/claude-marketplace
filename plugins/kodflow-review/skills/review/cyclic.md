# Cyclic Workflow & Guardrails

Every path below `.claude/` starts at the root of the repository: `$REPO`, from `<run.env>`.

---

## Fix brief

Fixes are not applied by `/review`. With `--loop`, it writes `.claude/plans/review-fixes-{timestamp}.md`; `kodflow-workflow:refine` compacts it into a goal contract and prints the `/goal` line; the user types it, and the language specialist of each file applies the fixes. `--loop` stops there after each pass. The brief of the fixing agent holds two rules:

- A finding with more than one acceptable fix goes to the user as a question. The fixing agent never settles it, and the final report lists it as decided by the user or still open.
- A fix that needs a new mechanism (store, queue, protocol step, background task) is not written inside the loop: it becomes a question to the user or its own change.

---

## Cyclic Validation

**One pass per call, until nothing is left OR the --loop limit.** A pass ends on the
`/goal` line. Each iteration is a new call by the user, after the goal is met; N counts
those calls.

```yaml
cyclic_workflow:
  trigger: "/kodflow-review:review --loop [N]"

  modes:
    no_flag: "Single review, no fix, no loop"
    loop_only: "--loop: one pass per call; the conditions of SKILL.md (Phase 10) say when no further pass is needed"
    loop_N: "--loop N: N counts the calls; at N print what is open and ask the user"

  flow:
    iteration_1:
      1_review: "Full analysis"
      2_generate_plan: ".claude/plans/review-fixes-{timestamp}.md, with `Pass: 1/{N}` and `Reviewed head: {Head}` in its header (synthesis.md)"
      3_check_loop_limit:
        if: "N is 1"
        then: "Say that the limit is reached, print what is open and ask; request no further call"
      4_dispatch_to_goal: "/refine prints the /goal line, the user types it; --loop stops there after each pass"

    iteration_2_to_N:  # a new call by the user, once the goal is met
      0_which_pass: |
        Read the newest .claude/plans/review-fixes-*.md whose `Branch:` is this branch. This
        pass is its number plus one. The fixes are `git diff <its Reviewed head> <Head>`: mark
        them as new code in the briefs. No such file, or a head that git no longer has: this
        is pass 1, or the whole diff is new code; say which.
      1_review_validation: |
        /review (re-scan post-fix). The re-review narrows the INPUT, never the ROSTER:
        every dimension owner of iteration 1 runs again (on the full diff, with the
        since-fix diff marked as new code). Each fix is reviewed as new code AND against
        the class of its finding (passes.md, Phase 5.3): a helper added by a fix is
        checked on every input type and every call site it now receives, and the
        criteria table is recomputed, since a test added by a fix may prove a
        different path than the criterion's.
      2_check_loop_limit:
        if: "this pass is number N"
        then: "Say that the limit is reached, print what is open and ask"
      3_check_remaining:
        if: "a condition of SKILL.md (Phase 10) fails"
        then: "Generate a new plan, print its /goal line, stop: the next pass is the user's next call"
        else: "Say that nothing is left (success)"

  exit_conditions: "No further pass is needed only when the six conditions of SKILL.md (Phase 10) all hold; or the --loop limit N, or a user interrupt."

  output_per_iteration:
    format: |
      ═══════════════════════════════════════════════════════════════
        Pass {X}/{N}
        Findings: CRIT={a}, HIGH={b}, MED={c}, LOW={d}
        Fixes applied: {n} files modified
        Status: {CONTINUE|SUCCESS|LIMIT_REACHED}
      ═══════════════════════════════════════════════════════════════
```

---

## Guardrails

| Action | Status |
|--------|--------|
| Auto-approve; merge without the user's go | FORBIDDEN (`--full`: `full.md` §5) |
| Skip security issues | FORBIDDEN |
| The fixing agent settles a finding that has several acceptable fixes | FORBIDDEN (ask the user) |
| Modify code directly | FORBIDDEN (fixes go through specialists) |
| Post comment without user validation | FORBIDDEN, except under `--comment` / `--full` |
| Mention AI in PR responses | **ABSOLUTE FORBIDDEN** |
| Skip the scope or the intent of the change | FORBIDDEN |
| Judge a remark before the callers and the tool results are read | FORBIDDEN |
| Expose secrets in evidence/output | FORBIDDEN |
| Ignore budget limits | FORBIDDEN |
| Pattern analysis on docs-only PR | SKIP (not forbidden) |

---

## No-Regression Checklist

```yaml
no_regression:
  check_in_pr:
    - "Tests added/adjusted for changes?"
    - "Migration/rollback needed?"
    - "Backward compatibility maintained?"
    - "Config changes documented?"
    - "Observability (logs/metrics) added?"
```

---

## Error Handling

```yaml
error_handling:
  mcp_rate_limit:
    action: "Exponential backoff (1s, 2s, 4s)"
    fallback: "git diff local"
    max_retries: 3

  agent_timeout:
    # A reasoning producer routinely runs for minutes: a fixed short wait abandons it.
    # Its report file decides (SKILL.md, Phase 6): status not "complete"
    # when the producer has stopped -> that pass is INCOMPLETE; re-brief it narrower
    # or cover the dimension inline. Never read the silence as a clean pass.
    action: "Wait for the producer's completion; INCOMPLETE pass when its report file is not complete"
```
