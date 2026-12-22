# /ktn-issues — precedents and verdicts

The verdict decides everything downstream, and it is decided by history before
it is decided by argument. A report that matches an earlier lazy verdict is
lazy: the project already ruled on that shape, and reopening it one reporter at
a time is how a rule erodes.

---

## Phase 2 — Read the precedents

```bash
set -o pipefail
gh api --paginate 'repos/<owner>/<repo>/issues?state=closed&labels=lazy&per_page=100' \
  --jq '.[] | select(.pull_request == null) | {number, title, body, state_reason, closed_at, html_url}' \
  | jq -s . > "$STATE/lazy.json" || echo "PRECEDENTS FAILED"
jq '[.[] | select(.state_reason == "not_planned")]' "$STATE/lazy.json" > "$STATE/precedents.json"
jq length "$STATE/lazy.json" "$STATE/precedents.json"
```

Print both counts: every closed `lazy` issue, then the precedents. If the command failed, stop: an empty file is not "no
precedent". If the second count is 0, confirm it against the number of closed issues
the `lazy` label holds before judging anything.

For every precedent, fetch the **closing comment**, the last one by the maintainer
before the close:

```bash
gh issue view <N> -R <owner>/<repo> --json comments \
  --jq '.comments[] | {author: .author.login, authorAssociation, createdAt, body}'
```

A command that fails is a stop, not a precedent without a reason. That comment
is the precedent: the shape that was ruled on, the rewrite that satisfied the
rule, and why the exemption was refused. The title alone is not enough — two
reports with the same rule ID can be about different shapes.

Build `$STATE/precedents.tsv`: `number  rule  shape  rewrite`, one line each,
`shape` in a sentence ("value struct whose only method resets it in place").

Also note **open equivalents**: open issues against the same rule with the same
shape. They are judged together and get the same verdict; the earliest one
carries the reasoning, the others cite it.

A closed issue labelled `lazy` but closed as `completed` is not a precedent —
something was changed for it. Read it anyway, in `lazy.json`: it may be a shape that was
narrowed, which tells you where the boundary now sits.

---

## Phase 3 — Select, then judge

### What is in the queue

By default the run fixes the reports about the linter's **behaviour**: false
positive, false negative, wrong message, crash, wrong output. Everything else is
listed, not fixed. Read the target's own labels for blocked, human-only and epic
(`gh label list -R <owner>/<repo> --limit 1000 --json name,description`); they
differ from one repository to the next. Give each issue the first row that matches:

| Issue | Outcome |
|-------|---------|
| Reserved for a human | `deferred`, note `human` |
| Epic, or parent of other issues | `deferred`, note `epic` |
| Blocked, conditional, or tracked elsewhere | `deferred`, note `blocked:` and the blocker |
| Report against a rule's verdict | selected, kind `rule` |
| Defect: crash, wrong output | selected, kind `other` |
| Duplicate of an open issue | `deferred`, note `duplicate of #N`. A repeated report or defect took a row above: it is judged with its open equivalents |
| Question, support request, discussion | `deferred`, note `question` |
| Anything else: feature, performance, refactor, docs, CI | `deferred`, note `planned`; selected as `other` with `--all-kinds` or when `--issue` names it |

A label decides the first three rows, or a sentence of the issue that says so, quoted
in the note; "this looks hard" does not. Print the count of each row. Above 30
selected issues, ask with AskUserQuestion which trains to run; the issues of the
others are `deferred`, note `planned: train not chosen`.

### Kind

| Kind | Examples | Path |
|------|----------|------|
| `rule` | false positive, false negative, wrong message, asks for an exemption, severity complaint | verdict below |
| `other` | crash, wrong output; with `--all-kinds`, feature, refactor, performance, docs, CI | straight to `fix.md`, after checking it still holds on the base branch; with no visible cause, `kodflow-review:debug` first, before `fix.md` section 3 |

An issue whose reproduction no longer reproduces on the base branch is
`obsolete`: close it as completed citing the commit that fixed it (`git log -S`,
`git bisect` when needed), state `closed-obsolete`. An unreproducible report is not
obsolete — ask for the reproduction in a comment and keep it open, state
`needs-info`, the link of that comment in `note`.

### Verdict for a `rule` issue

Work on a **reproduction**, not on the prose: reduce the report to the smallest
file that shows the reported behaviour, in `$STATE/scratch/<N>/`, and lint it with the base
binary (`LINTER_BIN`, phase 0, row 10).

1. **Precedent match.** Does the shape match a line of `precedents.tsv`? Then it
   is `lazy`, precedent cited, whatever the new report argues — unless it shows
   a difference that the precedent's reasoning does not cover. Name that
   difference in one sentence or apply the precedent.
2. **No precedent.** Ask the rule's question, from its documented intent (the
   README line, the rule's doc, its analyzer comment), not from the reporter's
   framing:
   - Is the flagged code actually worse than the code the rule asks for?
   - Does a rewrite exist that satisfies the rule, keeps the behaviour, and is
     at least as clear? **Lint that rewrite with all rules.** A rewrite that
     moves the finding to another rule is not a rewrite.
   - Is the rewrite impossible — a signature imposed by an interface the code
     does not own, a third-party or generated type, a language constraint?
3. Decide:

| Finding | Verdict |
|---------|---------|
| A rewrite exists, lints clean across all rules, and is no worse | `lazy` |
| The rule is already configurable to what the reporter wants (threshold, severity, phase) | `lazy` — the config is the answer |
| The flagged code is correct and every satisfying rewrite is worse | `legitimate` |
| The rewrite is impossible for a reason outside the code's control | `legitimate` |
| The finding is factually wrong (wrong line, wrong type, misread AST) | `legitimate` |
| The rule misses code that its documented intent covers | `legitimate` |
| It asks the rule to catch code outside its documented intent | `feature`: ledger verdict `n/a`, `deferred`, note `planned`. With `--all-kinds`, or when `--issue` names it: kind `other`, verdict `n/a`, state `judged`, then `fix.md` |
| The rule is right but the message misleads | `legitimate` — fix the message, not the verdict |

"The reporting project has many of these" is never an argument: a rule that
fires a lot on one codebase is doing its job until a single instance is shown to
be wrong.

### Challenge every lazy verdict

Before anything is closed, an **independent** agent examines each issue judged
lazy. It gets the issue text, the reproduction and the rewrite, never the verdict nor
the reasoning. Its job: find the instance where the rewrite is worse, impossible, or
still flagged. "Still flagged" counts only when no rewrite of that instance lints
clean, that is, two rules contradict each other; when one does, the verdict stays
`lazy` and the closing comment gives that rewrite. When it finds such an instance, the
verdict becomes `legitimate`; otherwise the issue is closed, and the closing comment
says it was challenged. A defect of another rule seen on the way (`other_defect`) is
written at once in `$STATE/other-defects.md` (the rule, the instance, the output, the
issue it came from): the report lists it as a new issue to open against that rule.
Model and effort: the Roles table of `SKILL.md`.

### Judge and challenge several issues

From three `rule` issues on, one call of the Workflow tool does both for each: name
`kodflow-review:issue-verdicts`, `args` as an object. First write each issue with its
comments: `gh issue view <N> -R <owner>/<repo> --json number,title,body,comments >
"$STATE/scratch/<N>/issue.json"`.

| Key | Value |
|-----|-------|
| `state`, `tree` | the absolute path of `$STATE`; the worktree of the base |
| `rules` | the absolute path of this file |
| `linter`, `commit` | `LINTER_BIN` and the commit it was built from |
| `wrapper`, `atOnce` | `WRAPPER` when there is one; `CAP_ALIVE` |
| `numbers` | the `rule` issues to judge |

The result comes in a notification. `verdicts` holds one line per issue, with its
proof and its challenge; `missing` names the issues without a verdict, each with its
`reason`: repair the setup when the reason says it failed, then call again with those
numbers. Never ask the reporter for what the setup prevented. They are proposals: open each proof, then record the verdict yourself.

- `unproven: true`, whatever the verdict: the reproduction or its output is missing. Nothing is closed nor
  fixed on it; judge that number again.
- `lazy` with `closable` false: not closed yet, `why_not` says what it lacks. Produce it,
  yourself or by a new call with that number, then close. When it cannot be produced, the
  verdict is `legitimate`.

Without the Workflow tool, or when the call fails, dispatch the same two agents per
issue yourself.

### Record

Each issue gets its ledger line updated: `kind`, `verdict`, `precedent` (issue
number or `-`), state `judged` or the final state above, and a one-line `note` with the shape. Group open
equivalents in the note (`same shape as #N`).
