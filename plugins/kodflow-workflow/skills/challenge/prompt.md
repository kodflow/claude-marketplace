# /challenge — Phases 3-4: composing and certifying the directive

The debate produced a plan someone argued with. This turns it into something
`/goal` can execute without re-deriving anything — and proves it did, with a
program rather than a claim.

## Phase 3 — compose

Write to `.claude/goals/<slug>.md` at the root of the repository. A contract
already there is copied first to `.claude/goals/.history/<slug>-<UTC time>.md`.
Eight sections, exactly these names, in this
order. The validator matches on `^## NAME`.

```markdown
## CONTEXT
<Why this work exists and the state of the world it starts from. Enough that
someone with no memory of the debate can act. 3-6 lines.>

## OBJECTIVE
<One sentence. The end state, not the activity.>

## SCOPE
In:  <files, packages, surfaces this may touch>
Out: <what it must not touch — the boundary the debate settled>

## TASKS
- [ ] <first change, stated as a change to a named thing>
- [ ] <second, when there is one>

## CONSTRAINTS
<Rules that bind the work: constraint-ledger MUSTs it touches, decisions taken
during the debate, and anything the user answered. One line each.>
Models: orchestrator <CLAUDE_TOP_UNGATED> @medium · code workers Sonnet @medium
(@medium on a defect or hook code, Opus @medium across modules) · review workers
Opus @high · mechanical Sonnet @low · workers never inherit · worktree
isolation where workers write concurrently.

## ACCEPTANCE
1. <binary, checkable statement>
2. <binary, checkable statement>

## VERIFY
1. `<command>` <expected result>
2. `<command>` <expected result>

## STOP
Met only when, after the last file change, this conversation shows the
ACCEPTANCE list and, for each number, the VERIFY command as run, its exit status
and the lines that prove the result; for a `file:line`, that line as read from
the file. A summary is not proof. If a criterion cannot be met or waits on the
user, name it with the reason. Or stop after <N> turns.
```

### The rules that make it executable

**TASKS is the point.** Every task starts unticked. It exists so a half-finished
run is visibly half-finished — the failure this whole skill is built against is
a plan that reports success at 60%. Each task names what it changes; "handle
errors" is not a task, "wrap every returned error in `internal/store/` with
`%w`" is.

**ACCEPTANCE pairs 1:1 with VERIFY.** Criterion 3 is proved by verifier 3. A
criterion with no verifier is a wish, and the validator rejects the file. What
only a person can judge is in neither list: the closest measurable check is, and
the person's check is told to the user (section "Hand over").

**Verifiers must be runnable.** A shell command in backticks, or a `file:line`
someone can open. "Tests pass" is not a verifier;
`go test ./internal/store -run '^TestStoreGet$' -v` shows the `--- PASS` line of `TestStoreGet` is. A
command stays on one line, the line of its number. `../refine/verifiers.md` gives
the command to use for each kind of criterion: read it before writing VERIFY. A
verifier only reads: replace any the validator notes, or say why it is safe.

**STOP is this text**, in the language of the contract. The evaluator of `/goal`
runs no command and opens no file: it judges what the conversation shows. `<N>`
is a number, 20 by default, more for a long task list.

**No vague verbs in ACCEPTANCE.** *improve, optimise, refactor, clean up, handle,
support, as needed* — each is a way to reach the goal state without anything
being true. The validator greps for them, in English and in French, and fails the
file when they appear inside ACCEPTANCE. It does not tell a verb from a noun: put
"support" or "handle" in other words there.

**The model allocation line is mandatory.** Copy it from the plan, or resolve it
with `detect-models.sh` (the command is in `SKILL.md`) and write the resolved id,
not the placeholder. `../_shared/model-policy.md` owns the rule; the validator
rejects a directive whose CONSTRAINTS carry no `Models:` line, because a plan
that does not say who runs what will silently run everything on the orchestrator.

**No placeholders.** `<name>` anywhere; any other `<…>`, `TBD`, `TODO`, `...`
outside a command in backticks — the directive is the
handover; an unresolved placeholder means the debate did not finish.

### The budget

4000 characters, hard. It is a `/goal` tool limit: a longer directive is
rejected outright, so an over-long one is not a slightly worse prompt, it is no
prompt.

Aim for the **shortest text that carries the contract**, never for 4000. When it
does not fit, in this order:

1. Cut CONTEXT to what the executor cannot infer from the repository.
2. Merge tasks that are one change split in two.
3. Cite a file path instead of quoting its content.
4. Move detail to the plan file and reference it: `see <absolute path of the plan>`.
5. **Only then** consider whether the work is really two goals. Splitting is a
   legitimate outcome — say so rather than compressing until the contract breaks.

Never drop TASKS, ACCEPTANCE or VERIFY entries to fit. Losing a criterion to
save characters defeats the entire exercise.

## Phase 4 — certify

Run the validator on the file, with the command `SKILL.md` gives. It is a
program, not a review. It checks: character count within 400-4000 · all eight
sections present · at least one task checkbox, none pre-ticked · one runnable
verifier per criterion, with the same numbers · no vague verb inside ACCEPTANCE · a resolved `Models:`
line · no placeholders · STOP non-empty.

A `note` line refuses nothing. Answer it: a verifier that may change state is
replaced or justified, a STOP with no limit of turns gets one.

Exit `0` valid · `1` invalid, with a `FAIL` line per problem · `2` usage.

### The repair loop

On exit 1: fix exactly what the FAIL lines name, re-run, repeat. **Maximum 3
repair passes.** Still failing after three means the debate did not produce
enough to write a directive from — report the remaining FAIL lines and send it
back to `/kodflow-workflow:plan`. Do not weaken the directive to satisfy the validator: deleting
a verifier to pass the verifier check is the worst possible outcome.

Show the user the final validator output verbatim. It is the evidence, and a
summary of it is not.

```
$ validate-goal-prompt.sh .claude/goals/oauth-device-flow.md
  ok   length 2140 chars (2214 bytes), within 4000
  ok   section CONTEXT
  ...
  ok   task list: 6 checkbox items
  ok   VERIFY: 4 runnable check(s)
  ok   no placeholders
  ok   STOP is non-empty

VALID — 2140/4000 chars, 6 tasks, 4 verifiers
```

Under `--dry-run`, validate a temporary file and delete it; write nothing to
`.claude/goals/`.

## Hand over

`/goal` reads no file: its condition is the text typed after it. Print, last and
in this order, the absolute path of the contract, the validator's output, then
one line to type, in the user's language, with every `<…>` filled:

```
/goal The contract in <absolute path>/.claude/goals/<slug>.md is fulfilled: read it, do its TASKS within its SCOPE and CONSTRAINTS, and after the last change print its ACCEPTANCE and VERIFY sections from the file, then run each VERIFY command and show its exit status and output, or for a file:line read it and show that line, all as expected; or stop after <N> turns.
```

`<N>` is the number of STOP. Below it: "To paste the whole contract instead, it
is under 4,000 characters." Then what only a person can judge, if anything: one
line per check, with the question and the expected answer. Say that `/goal` does
not wait for it.

The line asks for the two sections to be printed from the file because the
evaluator cannot open it: a list retyped from memory would prove nothing.
