# /ktn-issues — the review round

Agents fixing false positives widen exemptions. Not occasionally: on a measured
run, two independent reviews found 23 too-wide exemptions in 46 fixes. This
round is where that is caught, and it runs on each train's local branch, before
the first push.

Four passes, in order. Each finding becomes a `--fixup` of the commit it belongs
to (`commits.md`), made by the train's keeper; after the last pass, autosquash and the
per-commit check. Before the first pass, the keeper builds the binary of the train's
tip (phase 0, row 10) and lints the train's new fixtures with every rule. That binary is
out of date as soon as a fixup changes rule code: section 4 needs one of the final code.

---

## 1. `/code-review` at max

Skill tool: `code-review`, arguments `max origin/<base>...<train branch>`.

The built-in correctness review, at the highest local level, over the train's
diff. This skill asks for `max` explicitly; the level is not a
judgement call here.

## 2. `/kodflow-review:review`

Skill tool: `kodflow-review:review`, arguments `origin/<base>...<train branch> --deep`:
the range of pass 1. Without it the review takes the default branch as its base.

Its tool step runs with `--no-exec`, which leaves out the whole build, the whole test
tree and the self-lint. Run the target's local check (phase 0, row 3) on the touched
packages in their place, and record the wider tiers as left to CI, not as passed: they
are no reason for an INCONCLUSIVE here. Every finding cites `file:line` and a counterexample; treat its "Needs Verification" tier as
open until verified. Merge both lists by file:line before writing fixups.

## 3. The exemption breaker

An **independent** agent — given the diff and the list of new or changed
exemptions, not your reasoning about them. Model and effort: the Roles table of
`SKILL.md`. For each exemption, its job is to
write code that is **genuinely wrong** by the rule's own intent and that now
passes because of the change. One brief per few exemptions, within the agent
cap; each writes in its own scratch subdirectory.

- Each success is a too-wide exemption: narrow the condition, add the breaker's
  code as a new bad control, check both control directions again (`fix.md` §4).
- Each failure is recorded with the attempts made, so the PR can say what was
  tried.

Expect successes. A breaker that finds nothing in a large train either got a
small share of it or did not try hard enough — read its attempts before trusting it.

## 4. Corpus comparison

When the project runs its linter against a corpus of real code (named in its
`CLAUDE.md`), compare base and tip **per rule and by finding, lost and gained**, with
the target's own comparison command when it has one, its base set to the run's base
branch and not to a default. Without one, run the base binary and the tip binary of phase 0,
row 10. Either way the tip is the train's final rule code: when a fixup of passes 1 to 3
changed rule code, the keeper builds the tip again first.

This is the one wide local run allowed: a CI gate that only watches for growth cannot
see an exemption that is too wide. Run it after the last fixup of pass 3, alone, through the
wrapper. A fixup of rule code made after it, one that narrows an exemption included, needs a
new build and a new comparison.

| Observation | Meaning | Do |
|-------------|---------|----|
| A rule loses about as many findings as its issues described | expected | nothing |
| A rule loses far more than its issues explain | an exemption is too wide | sample the lost findings (10, or all when fewer), classify each as false positive or real; any real one → narrow |
| A rule gains findings | a fix changed more than intended | sample and explain each kind |
| A rule not touched by the train moves | a shared helper changed | find the helper, check every rule using it |

When the project has no corpus, its `CLAUDE.md` forbids the run or no wrapper is
available, write "corpus not compared" in the PR and double the breaker pass. Never
present a green corpus job as proof.

---

## Closing the round

1. Every finding of passes 1–4 is fixed as a fixup or answered with evidence.
2. Trial autosquash, then the real one, then the per-commit local check
   (`commits.md`); the full suite is CI's.
3. Ledger: every fixed issue goes to `reviewed`, with the sha of its commit on the
   train branch as it now stands. A later rebase changes them: write them again.
4. Phase 8 of `SKILL.md`: push, PR, report.
