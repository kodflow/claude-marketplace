# /ktn — the phase file and the review scope

Read this only for `--phases <spec>` or `--scope <spec>`. The phase file is
`phases.folder/.ktn-linter.yaml` (`phases.file` when it exists). When only
`.project-linter.yaml` exists, read it, report it, and write any change to
`.ktn-linter.yaml` in the same folder.

## Phases

The upstream default is 1-7; phase 8 (`tests`) is opt-in, phase 9 (`health`) is
advisory. Tokens are numbers 1-9 or aliases, case-insensitive:

| 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 |
|---|---|---|---|---|---|---|---|---|
| structural | signatures, signature | logic | performance, perf | modern | style | comment, comments | tests, test | health |

An unknown alias or a number outside 1-9 is refused. `phases.enabled` and
`phases.disabled` are exclusive; `max_phase:` is removed upstream. Neither is
repaired: report the problem.

The spec grammar and what each spec means are the `--phases` table of `SKILL.md`.
`default` deletes the file only when nothing but `version` and `linter_version`
remains, it holds no comment and no `.project-linter.yaml` sits beside it: that one
would be read again. With one, keep `.ktn-linter.yaml`, or write it with `version: 1`. `all` writes `phases.enabled` as 1-9. A range,
a subset or aliases are expanded, sorted and deduplicated. `+tests` and
`-comment` start from the current set. Precedence: the command line, then the
YAML, then the default.

## Review scope

`review_scope` is a root key, sibling of `phases:`: `diff` (the default) or `full`.

`--scope diff|full` writes the root key; `show` writes nothing. A value outside
`diff` and `full` is refused without writing.

Who honours it: the daemon, the MCP scan and the hooks do; `ktn-linter run` and
`make lint` always run `full`. A project with no `review_scope` moves silently
from whole-project to `diff`: pin `review_scope: full` to restore the old view.

## Writing

A write changes only the `phases:` block or the `review_scope:` line and keeps
comments and every other key (`exclude`, `rules`, `standards`, ...). Never
overwrite the file wholesale. When the file exists and git does not track it (`git ls-files --error-unmatch <file>` fails), first copy it
outside the project and give the copy's path. Show the diff. Then parse the file
again: every phase an int 1-9, `enabled` and `disabled` not both set,
`review_scope` one of the two values. Run `ktn-check.sh` once more.
