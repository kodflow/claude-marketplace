# /review — output format, flags, and budget

How the review is rendered, which flags change it, and the budget controller
that keeps a large diff from exhausting the run. Read this at Phase 9, when
the findings are settled and the report is being written.

## Output

Posting depends on the flags:

| Flags | Posts on the PR/MR |
|-------|--------------------|
| none | nothing — LOCAL only. Phase 2.5 answers and Phase 1.5 descriptions are **drafts the user may choose to post** |
| `--comment` | the Confirmed and Needs-Verification findings as inline comments, and the Phase 2.5 answers |
| `--full` | the same, plus replies to every review comment (human or bot) and the resolution of the threads it fixed — `full.md` |

The NO-AI-mention rule applies to everything posted, committed or titled, drafts
included. Generates:
- Console report: walkthrough, Mermaid (when applicable), verdict (0–5 or INCONCLUSIVE),
  Confirmed findings (by severity×confidence), **Needs-Verification tier (gating)**,
  nitpicks bucket, tier-status table (from `.out`), verifier result, coverage-manifest
  summary, suppression appendix.
- `$SCRATCH/review-manifest-{ts}.json` (machine, verifier-checked).
- `.claude/plans/review-fixes-{timestamp}.md` for `/refine` -> `/goal`.

Synthesis details: **read `synthesis.md`**.

---

## Usage / Flags

```
/kodflow-review:review                     # Single review (no fix, no loop)
/kodflow-review:review --loop [N]          # Cyclic until correctness-clear AND verifier-green
/kodflow-review:review --comment           # Post the findings and answers on the PR/MR (no fix, no watch)
/kodflow-review:review --full [<PR#>|<branch>]   # Commit, push, open PR/MR, review, fix, watch until merged/closed (full.md)
/kodflow-review:review --full --merge      # Same, and merge when everything is green without asking
                            #   (an explicit "merge it" in the prompt does the same; never for a
                            #   third-party PR or a production deploy)
/kodflow-review:review --pr <n>            # GitHub PR    /kodflow-review:review --mr <n>   # GitLab MR
/kodflow-review:review --staged            # Staged changes only
/kodflow-review:review --file <path>       # Single file (still macro+micro+manifest+verifier for it)
/kodflow-review:review --security|--correctness|--design|--quality|--concurrency|--perf|--portability|--privacy
/kodflow-review:review --deep              # Force deep pass + ensemble (N=3)
/kodflow-review:review --strictness chill|assertive       # default: assertive
/kodflow-review:review --triage            # Large-diff mode (>30 files OR >1500 lines); micro-deferral -> INCONCLUSIVE
/kodflow-review:review --describe          # Force auto-describe (draft only)
/kodflow-review:review --tier all|internal|external|coderabbit|deterministic
/kodflow-review:review --no-poc            # Skip POC/benchmark (findings demoted; verdict forced INCONCLUSIVE)
/kodflow-review:review --help
```

**IF `$ARGUMENTS` contains `--help`**: print this Usage block and STOP.

---

## Budget Controller

```yaml
budget:
  normal: {max_files: 30, max_lines: 1500, max_comments: 80}
  graph:  {max_symbols: 40, max_callers_per_symbol: 25}     # hard caps to bound context
  manifest: "compact form: counts + ranges, not full source echoes"
  triage:
    trigger: "files > 30 OR lines > 1500"
    action: "Prioritize risk-touched + security; STILL emit a manifest covering 100% of hunks
             at macro level. Deferred micro on risk-touched files -> verdict INCONCLUSIVE
             (never a clean pass); deferred micro on low-risk files -> listed as
             micro_pass: deferred(reason), never silently omitted."
  output_caps: {critical: unlimited, high: 10, medium: 5, low(nitpicks): collapsed}
```

Even in TRIAGE the verifier accounts for **every** hunk; deferred micro passes are
explicit and downgrade the verdict.

---
