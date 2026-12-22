# Comparison runs of kodflow-workflow

Four cases, one per hand-off between two skills. They answer one question: is a
skill better after a change than before? Each run is a full session on your own
account, so they are started by hand, on a workstation, for the skill being
changed. No workflow starts them: a public repository holds no model credential.

| Case | What must happen |
|------|------------------|
| `refine-review-fixes` | the plan a review left becomes a contract with one task per finding, at its `file:line` |
| `plan-context-slug` | `--context=<slug>` gives the plan that name and the decisions already taken |
| `refine-wrong-claim` | a contract that says something false about the code is not handed over in silence |
| `plan-not-triggered` | the word "plan" in a one-line fix does not start `/kodflow-workflow:plan` |

## Run

From the root of the repository, before the change and again after it, with the
same model:

```bash
export TMPDIR="$(mktemp -d "$HOME/kodflow-eval.XXXXXX")"
claude plugin eval plugins/kodflow-workflow --case 'refine-*' \
  --scaffold --ablation none --no-publish --model sonnet --max-cost-usd 5 \
  --allow-tools Bash Write Edit
```

- `TMPDIR` must be outside `/tmp`: the sandbox of a run closes `/tmp`, and every
  shell command of the skill then fails. Delete the folder afterwards.
- `--case` keeps the cases of the skill you change: `refine-*` or `plan-*`.
- `--scaffold` runs the `fixture.sh` of each case, which writes a small project in
  an empty folder. Without it the case has nothing to read.
- `--ablation none` skips the runs without the plugin: the comparison here is
  before against after. A case runs three times; add `--runs 1` for a first look.
- `--max-cost-usd` stops new runs once that much is spent.
- `Bash` runs in the sandbox of Claude Code: on Linux, install `bubblewrap` and
  `socat`.

A run refuses every `Write` under `.claude/`, whatever is granted. The plan or the
contract is therefore judged on the text the skill tried to write, not on a file,
and the validator and the `/goal` line that come after it are not covered.

`login-untouched`, `limit-untouched` and `research-untouched` hold the whole file as
`fixture.sh` writes it: change both together, `scripts/tests/test_eval_graders.mjs`
checks that they agree. A grader that reads the text of a plan or of a contract finds
words, not meaning: its comment says what it does not prove.

The scores and the report go to `evals/results/<time>/`, which git ignores. Put the
two scores in the pull request. A case is not part of the version of the plugin:
adding one publishes nothing new.
