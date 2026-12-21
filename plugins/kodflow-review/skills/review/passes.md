# /review — Phases 4 and 5: the macro and micro passes

The two mandatory reading passes. **Macro** takes each changed FILE and asks
about blast radius, architecture and placement. **Micro** takes each changed
FUNCTION and each non-function hunk and simulates it line by line.

No finding leaves these passes without `file:line` of real cited code plus a
category-appropriate counterexample — a repro, a source→sink path, an
interleaving, or a benchmark.

## Phase 4 — MACRO PASS (per file, mandatory)

For **each changed file**, before its lines, answer:

- Its role: domain, infrastructure, API, UI, test, configuration, build or documentation.
- Layering: is the direction of its dependencies right, with no domain to infrastructure or
  UI to database shortcut?
- Placement: does it live where the structure of the project puts it?
- Public surface: is each new export deliberate?
- Cohesion: does it grow a class or a module that already does too much? Does it mix themes
  that could be split?
- Intent: does it do what the PR or the issue asks, fully, partly or not?
- Blast radius: how many callers and dependents (`graph.md`)?

A wrong answer is a finding. What you read is an entry of `reviewed` in the report:
`{file, symbol, line, checked}`.

Whole-PR macro artifacts (emit once): **plain-language walkthrough**; **change-cohort
grouping + can_be_split** for the whole PR; a **Mermaid diagram** (sequence/flow/ER) when
the change touches multiple services, a schema, or core business logic.

Architecture micro-smells to flag at file level: Brain/God class growth, deep nesting,
cross-cutting concerns leaking across modules, primitive obsession, constructor
over-injection. Weight by **behavioral hotspot** (git change-frequency × complexity) and
**complexity trend** (worse than prior revision -> escalate; being refactored ->
soft-pedal). Complexity is judged by the `developer-executor-quality` agent
(maintainability/metrics owner); when a metric tool is absent, label the judgment
"static-heuristic" rather than asserting a number.

---

## Phase 5 — MICRO PASS (per function AND per non-function hunk, mandatory)

For **each changed function** (and each new branch), do NOT eyeball —
**projection-simulate**: execute the function mentally/programmatically with boundary
inputs and derive a concrete counterexample where it breaks.

Inputs to try: empty, single, minimum and maximum, overflow, nil or None, two at once.

| Dimension | Owner |
|---|---|
| correctness, concurrency, error handling | `developer-executor-correctness` |
| security, data privacy (personal and intercepted data at rest, in transit, retention), licence of a new dependency | `developer-executor-security` |
| performance, architecture, API contract | `developer-executor-design` |
| maintainability, tests, documentation | `developer-executor-quality` |
| observability | `developer-executor-shell` |
| idioms; portability when the project targets several systems | the language specialist |
| accessibility and translation, when the diff touches a user interface | the React or Node.js specialist |

For **each hunk that is not a function** (configuration, infrastructure, SQL, schema,
Dockerfile, CI): schema validity, secret material, wider privileges or scope, a breaking wire
or field change, default drift, idempotency, resource limits, image pinning. Owner: the
security executor and the specialist of that file. The list per kind is in `manifest.md`.

A dimension is clean only when its owner ran and cites a line: an entry of `reviewed` whose
`checked` says what was verified. Otherwise it is unverified.

Full taxonomy (macro + micro checks per dimension): **read
`dimensions.md`**.

### Phase 5.3 — Path pass (per acceptance criterion, mandatory when Phase 1 found criteria)

The micro pass reads one function at a time, so it cannot see what only holds along a
whole path: a criterion proven nowhere end to end, a deadline that each step respects
while their sum does not. For **each acceptance criterion** extracted in Phase 1, and
for each request entry point the diff changes, trace the path from the production entry
point (route, handler, consumer, CLI command) to the store or peer it reaches, across
every hunk it crosses, and record:

```yaml
path_pass:
  - criterion: "<text from the issue or PR>"
    path: ["<entry file:line>", "<hop file:line>", "...", "<store/peer file:line>"]
    proof: "end-to-end | double-only | none"   # which test proves it, and through what
    proof_at: "<test_file:line>"                # empty when proof == none
    budget: "<sum of per-step timeouts> vs <server timeout> @ <file:line>"   # when the path sets deadlines
```

- `end-to-end`: a test drives the production entry point and the real dependency
  (or a container of it) and reads the outcome back the way the consumer will.
- `double-only`: the only proof runs against a test double. A double that accepts any
  input proves the caller's assumption, not the contract: the counterpart's real
  validation must run on the same payload somewhere (a shared fixture both sides use).
- `none`: no test reaches the criterion's outcome.

A criterion at `double-only` or `none` is a finding (severity in `triage.md`), owned by
`developer-executor-quality` (testing dimension). Per-step deadlines along one path are
summed: a sum above the server's write timeout is a finding owned by
`developer-executor-design` (perf/resilience), whatever each step does alone.

**Report the class, not the instance.** When a finding is one site of a pattern (a value
that must not reach a log, an unbounded client string echoed back, a missing deadline, an
ignored error), the producer lists every site of the same pattern in the touched files
and in their direct callers and callees, as one finding with a `sites` list. The fix
closes the class; a re-review that finds one more site of a class already reported
records it as a miss of that finding, not as a new discovery.

### Phase 5.4 — Conformance pass (normed domain only, mandatory there)

Applies when the diff or the linked issue is in a normed domain
(`../_shared/standards.md` section 1). The micro pass asks whether each hunk follows its
standard; this pass also asks what the standard requires that no hunk does.

1. Probe the normative source (standards.md section 2) before anything else. Unavailable:
   ask the user at once (section 3); the clauses it blocks are listed, and the verdict is
   INCONCLUSIVE until they are read (`contract.md`).
2. List the clauses the diff touches: those cited in the code, the issue or the PR, and
   those governing each message, field, state or procedure a hunk handles, at the version
   in force.
3. **Standard -> code.** For each clause, enumerate every obligation it states (standards.md
   section 5 lists what to read for) and find the `file:line` that meets it.
4. **Code -> standard.** For each hunk on a normed element, the clause it follows or breaks.
5. Note what the next version of each clause changes.

```yaml
conformance_pass:
  source: "<name> @ <version> — ok | unavailable: <message>"
  rows:
    - requirement: "<obligation, quoted>"
      clause: "<spec> <version> <clause>"
      in_code: "<file:line> | absent"
      missing: "<what is not done> | none"
      next_version: "<change> | no change in <version checked> | not read: <why>"
      status: "met | missing | broken | BLOCKED"
```

A `missing` or `broken` row is a finding, owned by the domain specialist dispatched in
Phase 6 (or reviewed inline and labelled unbacked when none is installed); `missing` on an
obligation the change was meant to deliver is at least HIGH. The rows also go in the
report (`synthesis.md`, « Conformance »).

### Phase 5.5 — POC / A-B (attempt to prove; demote by default)

- **Correctness** -> produce an `input -> wrong output` pair (runnable repro when
  feasible). Infeasible isolation -> demote to Needs-Verification with the simulation
  trace. Demotion is the default, not a failure.
- **Concurrency** -> a concrete interleaving (`thread A:lineX / thread B:lineY`). Never
  dismissed as "theoretical."
- **Security** -> exact source line + sink line; minimal exploit POC where feasible.
- **Perf / optimization claim** -> when the function is isolable, generate a minimal
  optimized variant + A/B benchmark in scratch (build/test tools are allow-listed) and
  report the measured delta. When not isolable, demote — an asserted speedup with no
  benchmark cannot raise confidence.

POCs/benchmarks live under the scratchpad, never in the repo.

### Phase 5.7 — Documentation & CLAUDE.md Sync (MANDATORY, GATED)

Every change drifts the project's prose. This phase makes that drift a **first-class,
verifier-gated** review dimension so docs and the CLAUDE.md hierarchy stay *iso* with the
code for future review iterations. It is **local-only and non-mutating**: like every other
/review output, it does NOT write repo files — it DETECTS the required updates and EMITS
them into the generated plan, applied later via `/refine` -> `/goal`.

**MACRO — impacted project documentation.** From the diff, identify human docs now stale
vs the code: `README*`, `docs/**` (vision/architecture/workflow/guide), API docs
(OpenAPI/`*.proto` doc comments), changelog, and any `*.md` whose claims the diff
contradicts. Each entry is a finding owned by `developer-commentator` (or a general
specialist), with a **cited doc line that contradicts the new code** as the required
counterexample (a `contract-diff`: doc claim vs actual behavior).

**MICRO — CLAUDE.md re-synchronization (touched folders + ancestors).** Only the CLAUDE.md
files that exist count: at the reviewed revision (a local review of the working tree is read as a
snapshot commit). Compute them and check each against the change, by the rules of
`/kodflow-workflow:warmup update`: no line may be false after it:

```bash
. <run.env>
# The touched folders and all their parents, as the verifier computes them: both sides of a
# rename, <folder>/.claude/CLAUDE.md for <folder>, third-party folders left out.
git -C "$REPO" --literal-pathspecs -c core.quotePath=false diff --no-renames --name-only \
  "$BASE...$HEAD" -- "$PATHSPEC" | while IFS= read -r f; do
  while :; do
    case "$f" in */*) f=${f%/*}; d="$f/" ;; *) f=""; d="" ;; esac
    printf '%s\n' "${d}CLAUDE.md" "${d}.claude/CLAUDE.md"
    [ -n "$f" ] || break
  done
done | sort -u | grep -vE '(^|/)(vendor|node_modules|third_party|testdata)/' | while IFS= read -r p; do
  if git -C "$REPO" cat-file -e "$HEAD:$p" 2>/dev/null; then printf '%s\n' "$p"; fi
done
```

For each such file: correct a line the change made false, and add a rule or a pitfall the
change introduces when Claude would get it wrong without the line and could not find it by
reading the code. Never add a tree or a list of files. Record `current` with the line you
checked, or `needs-update` with the id of the finding that asks for the edit. `line`: one
whole line of that file, copied as it stands, list marker included; not its number. Create
no CLAUDE.md. None exists on the touched paths: nothing to record, and the verifier answers
"not applicable". Count the touched folders without one and end the report with one line,
"N touched folders have no CLAUDE.md; run `/kodflow-workflow:warmup update`"; it carries no
severity and never changes the verdict. Route every CLAUDE.md/doc edit to the
docs/commentator specialist (`developer-commentator`) — see `dimensions.md` dimension
"Documentation & CLAUDE.md sync".

**Record.** The main thread does this check and writes `$SCRATCH/reports/claude-md.json`:
`{"status": "complete", "claude_md": [{"path", "status", "line"}]}`, one entry per file listed
above: `current` with its `line`, or `needs-update` with `finding`.
`review-manifest.sh` copies it into the manifest. The verifier lists the existing CLAUDE.md
files again and **fails (exit 1) when one is absent**, lacks its `line` or `finding`, or
carries another status; `updated` is refused for a file that the diff does not change, and
so is any entry for a file that does not exist.
The concrete edits go into `.claude/plans/review-fixes-{ts}.md`, applied by `/refine` -> `/goal`.

---
