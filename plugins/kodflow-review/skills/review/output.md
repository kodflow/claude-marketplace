# /review — output format, flags, and budget

How the review is rendered, which flags change it, and the budget controller
that keeps a large diff from exhausting the run. Read this at Phase 9, when
the findings are settled, or for an option of the request.

## Output

Posting depends on the flags:

| Flags | Posts on the PR/MR |
|-------|--------------------|
| none | nothing — LOCAL only. Phase 2.5 answers and Phase 1.5 descriptions are **drafts the user may choose to post** |
| `--comment` | the Confirmed and Needs-Verification findings as inline comments, and the Phase 2.5 answers |
| `--full` | the same, plus replies to every review comment (human or bot) and the resolution of the threads it fixed — `full.md` |

The NO-AI-mention rule applies to everything posted, committed or titled, drafts
included.

## Targeted report

```markdown
Level: targeted; not run: manifest, verifier, <absent tools, checks the user refused>

| Severity | Where | Failing case | Fix |
|---|---|---|---|

Needs verification: <same columns, with what is missing to confirm>
Criteria: <each stated one | proof: end-to-end, double-only, none | test file:line>
Tools: <the table printed by review-tiers.sh>
Open questions: <a finding with several acceptable fixes, or a fix that needs a new mechanism>
Targeted review: not an approval.
```

`Criteria` only when step 1 found some (`passes.md`, Phase 5.3). One proven nowhere is a finding.

An empty table is said in words: what was read, by whom, and "no defect found".

## Full report

First line `Level: full, run <TS>; not run: <list, or none>`, then the layout of `synthesis.md`:
walkthrough, a diagram when several services, a schema or core logic change, the verdict
line, the confirmed findings, Needs Verification, the nitpicks, the tool table, the
verifier's result, a summary of the manifest and the list of removals. Files:
`$SCRATCH/manifest.json`, and `.claude/plans/review-fixes-<TS>.md` for
`/kodflow-workflow:refine`.

---

## Usage / Flags

```
/kodflow-review:review                     # Targeted review of the current branch and working tree (no fix, no loop)
/kodflow-review:review <target>            # A PR number, !<MR>, a branch, a range a..b, a path
/kodflow-review:review --staged [<path>]   # Staged changes only
/kodflow-review:review --deep              # Full level, three passes
/kodflow-review:review --loop [N]          # Full level, review and fix; one pass per call, N counts the calls
/kodflow-review:review --plan <slug>       # Review a plan before /goal
/kodflow-review:review --comment           # Post the findings and answers on the PR/MR (no fix, no watch)
/kodflow-review:review --full [<PR#>|<branch>]   # Full level; commit, push, open PR/MR, review, fix, watch until merged/closed (full.md)
/kodflow-review:review --full --merge      # Same, and merge when everything is green without asking
                            #   (an explicit "merge it" in the prompt does the same; never for a
                            #   third-party PR or a production deploy)
/kodflow-review:review --security|--correctness|--design|--quality|--concurrency|--perf|--portability|--privacy
                            # Only the reviewers that own this dimension, instead of the usual choice
/kodflow-review:review --strictness chill|assertive       # default: assertive
/kodflow-review:review --triage            # Large diff (>30 files OR >1500 lines): see the budget below
/kodflow-review:review --describe          # Force auto-describe (draft only)
/kodflow-review:review --tier all|internal|external|coderabbit|deterministic
/kodflow-review:review --no-poc            # Skip POC/benchmark (findings demoted; a full verdict becomes INCONCLUSIVE)
/kodflow-review:review --help
```

---

## Budget Controller

```yaml
budget:
  normal: {max_files: 30, max_lines: 1500, max_comments: 80}
  graph:  {max_symbols: 40, max_callers_per_symbol: 25}     # hard caps to bound context
  triage:
    trigger: "files > 30 OR lines > 1500"
    action: "Read risk-touched and security files first. Targeted: name in the first line the
             files nobody read. Full: every file still gets its macro pass; a function left
             unread is listed with its reason and makes the verdict INCONCLUSIVE."
  output_caps: {critical: unlimited, high: 10, medium: 5, low(nitpicks): collapsed}
```
