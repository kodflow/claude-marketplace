<!-- scenario-contract v1
name: plan-gate
selects_when: arg is a plan slug OR a path under .claude/plans/
lenses: [completeness, testability, sequencing, reviewability, self-consistency, keystone-propagation, fidelity-vision, enforcement-completeness]
writes: .claude/plans/<slug>.md
engine: workflow
-->

# /review scenario — `plan-gate`

Reviews a **plan/contract before `/goal`**, applying the authoring lenses below.
Selected when the argument is a plan slug or a path under the plans directory.
The argument may be the absolute path of the plan: take it as it is. A slug is looked
for in `.claude/plans/` of the work tree (`git rev-parse --show-toplevel`), then of the
main checkout (the first line of `git worktree list`).

The main thread runs it: one message sends the lenses to read-only subagents
(the review worker of `../../_shared/model-policy.md`, model and effort stated),
then it verifies each finding against the plan and is the only one to write.

## Lenses (one reviewer each, each finding checked against the plan text)

| Lens | Question |
|---|---|
| **completeness** | Missing deps / files / acceptance criteria? |
| **testability** | Each acceptance line a real command — **and does it run**? Executable-acceptance: the reviewer RUNS the `[current-state]` greps AND every cited build/test/lint/vet command **verbatim, in the cwd the plan specifies** (`cd tools/x && go build .` ≠ `go build ./tools/x/`), toolchain permitting. A cited command that errors, or "succeeds" matching **0 targets** (silent-green), makes the acceptance criterion WRONG-AS-WRITTEN → a finding. `[final-state]` lines are validated, not gated. |
| **sequencing** | PR/commit order causal? hidden coupling? rollback sound? |
| **reviewability** | Each unit ≤ ~15 files / 1 concept (blast-radius)? |
| **self-consistency** | Slogans ("never", "always") match the actual actions? |
| **keystone-propagation** | Every verified fact carries its consequence? |
| **fidelity-vision** | Does the plan deliver the stated user vision? |
| **enforcement-completeness** | If the plan proposes a NEW security control (signature/CRL/OCSP verify, auth, input validation), red-team the control ITSELF from a blank threat-model (authenticity / freshness / input-robustness / fail-open-vs-closed — see dimensions.md §Security), independent of what the plan CLAIMS. A half-enforced control (e.g. CRL parsed but signature never checked) is a HIGH finding even if every stated claim is individually true. |

## Write contract (single writer, with a backup)

The `plan-gate` scenario edits the plan **IN PLACE** (single-writer = `/review`).
Before any write, back it up in the folder that holds it:

```bash
mkdir -p "<folder of the plan>/.history/<slug>"
cp "<folder of the plan>/<slug>.md" "<folder of the plan>/.history/<slug>/$(date -u +%Y%m%dT%H%M%SZ).md"
# … apply corrections …
# emit a diff-like summary of what changed and why
```

All writes stay on the plan that was given, wherever it stands, and in `.history/`
beside it (no path traversal).

## Report

Print, and nothing else:

- one line per lens: `<lens>: ok | <n> finding(s)`;
- each finding with the plan line it concerns (`<slug>.md:<line>`) and the correction applied;
- the verdict: `READY` when nothing is open or every finding is corrected in
  place, `FIX FIRST` when a finding needs the user's choice, `BLOCKED` when a
  source or a decision is missing;
- on `READY`, set `review: review` in the front matter of the plan when it has one;
- on `READY` only, `next: /kodflow-workflow:refine <slug>`, with the absolute path
  of the reviewed plan in place of `<slug>` when the slug does not give that file
  (`.claude/plans/<slug>.md` of the work tree, else of the main checkout);
  otherwise the choice to make or what is missing.
