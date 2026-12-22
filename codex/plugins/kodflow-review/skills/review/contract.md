# /review — severity, confidence and verdict

How a finding is scored, and what each guardrail rests on. Read it before giving a
severity or writing the verdict. The gates themselves are in `SKILL.md`.

## Severity & Confidence Model (decoupled — and the gate is real)

**Two independent axes plus a gating verification status. Confidence NEVER deletes a
finding.**

**Axis 1 — Severity / impact:**
- `CRITICAL` — exploitable security, data loss/corruption, crash on common path,
  money/safety, PII/LI-data leakage.
- `HIGH` — real bug or vuln needing specific conditions.
- `MEDIUM` — quality/maintainability/perf with bounded impact.
- `LOW` — nit/style (collapsed into a nitpicks bucket).

Cross-tag category (Logic/Security/Concurrency/Perf/Arch/ErrorHandling/API/Test/Docs/
Deps/Observability/Privacy/Licensing/Portability/Style) and an actionability flag
(**Blocking** vs Non-blocking). Blocking findings gate the generated `/refine` -> `/goal` plan.

**Axis 2 — Confidence (0–100)**, derived from EVIDENCE, not vibes. Anchored at
0/25/50/75/100 (`triage.md`); it orders the list and decides nothing else. Boosters: deterministic-tool confirmation, multi-pass/ensemble agreement
(cap 100), a working POC/repro/exploit, cross-tier confirmation. Confidence is
**recomputed from objective signals** — the model cannot low-ball it to dodge work, and a
missing-but-applicable tool caps the achievable confidence for that dimension.

**Verification status (replaces all "drop" rules — and it GATES):**
- `Confirmed` — grounded with command trail + counterexample.
- `Needs Verification` — genuine severity, weak/absent confirmation. Surfaced in its own
  clearly-labeled tier. **Any CRITICAL/HIGH in this tier caps the merge score at <=3 and
  blocks `--loop` exit.** This is a gate, not a soft-drop. (Subtle races / logic bugs with
  no clean repro live here and still block.)
- `Rejected (hallucination)` — the cited line is absent or says the opposite, or a guard that you
  traced, cited by its `file:line`, makes the trigger impossible; logged in the appendix.

**Mandatory evidence per finding:** `file:line(s)` + tool/command trail +
category-appropriate counterexample (repro / source->sink / interleaving / benchmark).
Missing the counterexample -> **demote** (which now gates), never drop.

**Verdict synthesis (full level only):** one **0–5 PR merge score** fusing max severity + blast-radius/
complexity + pattern-alignment: `5 = merge`, `3 = address-first`, `0–1 = rethink`. Plus a
sixth terminal state **INCONCLUSIVE** (see below). A **ratchet/delta gate** blocks only
when the change makes a *touched* file WORSE, not on pre-existing debt.

**INCONCLUSIVE (non-APPROVE) is forced when:** the verifier failed; `--no-poc`
was used; a changed function was left unread (`output.md`, budget); a changed contract or a
caller was left out (`graph.md`); or an applicable tier needed for a
CRITICAL-capable dimension is absent and no manual grounding replaced it; or a clause the
conformance pass needs is BLOCKED (`passes.md` Phase 5.4). INCONCLUSIVE is
the honest outcome: prefer it to a manifest filled for the form.

**Output discipline:** rank by severity × confidence; collapse a nitpicks bucket; cap
surfaced findings per tier with a verbose appendix; tunable strictness (`--strictness
chill|assertive`, default assertive). Every filtered finding + reason is logged.

Severity rubric, what is not a finding, the confidence scale: **read `triage.md`**. The
fields of a finding: `dispatch.md`, The brief.

---

## Guardrails

| Guardrail | Rests on |
|---|---|
| A finding shows its place | no `file:line`: sent back once, then Needs Verification, its severity kept (`triage.md`) |
| A counterexample per category | repro, source to sink, interleaving, benchmark, contract difference; none: Needs Verification, which gates |
| Tool table | printed by `review-tiers.sh`; the verifier compares it with `$DET` row by row |
| An absent tool | named, lowers the confidence, never a pass |
| Work list | files, classes, hunks and symbols come from git (`facts.json`), not from the reader |
| What was read | each symbol has, in a reviewer's report, a line inside the change or its function and one sentence on what was checked there; a sentence repeated on several symbols is refused |
| A dimension said clean | only by a reviewer that ran and cites a line, else it is unverified |
| CLAUDE.md | every existing one on the touched folders and their parents is `current` with its line, `needs-update` with a finding, or `updated` in the diff |
| Needs Verification | a CRITICAL or HIGH there caps the score at 3 and blocks the end of the loop |
| `--no-poc`, or a function left unread | INCONCLUSIVE |
| Removals | logged with the line that justifies them; an unjustified removal is itself a finding |
| Not a review | "LGTM", an edited comment, an earlier summary sent again |

The verifier shows that the coverage was listed. It cannot show that the reading was
good: a sentence can be written without thought. That judgment stays with you.
