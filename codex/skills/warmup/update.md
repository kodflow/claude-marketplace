# Update mode: refresh the CLAUDE.md files

Measure, judge, show the whole set once, then have it written. The facts come
from two scripts, `drift.py` and `claude-md.sh`; `SKILL.md` gives the full
command of each. They write nothing in the repository, and their paths are
relative to its root.

## Rules

- **Read from disk, never from context.** The copy Claude Code loaded has lost
  its HTML comments. `Read` every CLAUDE.md you judge or change: the whole file
  under 150 lines, else the sections touched.
- `.gitignore` decides which folders count. Never create a CLAUDE.md under a
  folder that it or the exclusion list of `claude-md.sh` leaves out.
- CLAUDE.md files that are themselves gitignored are the user's choice: update
  them on disk, create new ones the same way, never edit `.gitignore`, never
  `git add` them, and say in one line "CLAUDE.md files are not versioned here".
- A repository with AGENTS.md and no CLAUDE.md: update AGENTS.md, create no
  CLAUDE.md, which would stop Claude Code reading it. With both, say "AGENTS.md
  is not read while a CLAUDE.md exists here, unless the Project instructions
  setting is claude-md-and-agents-md", and propose `@AGENTS.md` as the first
  line of CLAUDE.md when nothing imports it. A CLAUDE.md that is a symlink to
  AGENTS.md, or the reverse, is one file: edit the target and propose no import.
- Never delete a CLAUDE.md. Text that moves leaves a one-line pointer.
- At the end of a task, the scope is the nearest CLAUDE.md of each folder the
  task changed, and no other: correct what the change made false, add the rule or
  pitfall it introduced, under 200 lines. Nothing to change: say why.
- What a script prints is a candidate, never a verdict.

## 1. List and measure

Run `claude-md.sh coverage`. The scripts always cover the whole repository. With
a path, keep only the rows at that folder or below; the one line that names a new
child in its nearest ancestor is the only change allowed above it.

| Row | Meaning |
|---|---|
| `tracked`, `untracked` or `ignored`, lines, characters, path | an instruction file; judge its size by the table below. `link -> file` is a symlink and its target |
| `create`, n, folder | n code, script or configuration files and no CLAUDE.md: propose one, whatever its ancestors say |
| `hub`, n, folder | only folders, n of them, and no CLAUDE.md: propose one line per child |
| `skipped`, n, why | n names the scripts cannot read: look at them with `git ls-files` |

An Ansible role counts as one folder. A file is recognised by its extension:
when you see source files of a kind the script does not list, propose their
folder too. Leave out a folder that holds only
generated, recorded or vendored files, and name it in the proposal.

### Size table

| Level | CLAUDE.md | Action |
|---|---|---|
| OK | up to 200 lines | none |
| WARNING | over 200 lines | condense or split (step 4) |
| FORBIDDEN | in a subfolder, over 40 000 characters: cut on a 200K window; over 150 000, cut on every window | split |
| FORBIDDEN | loaded at launch, over 4 MiB: skipped entirely | split |

A file loaded at launch is never cut, but costs about bytes / 4 tokens. The
figures come from <https://code.claude.com/docs/en/memory>. The SessionStart
hook of kodflow-hooks warns on the same ones (`KODFLOW_CLAUDE_MD_LINES`,
`KODFLOW_CLAUDE_MD_TRUNC_CHARS`; `KODFLOW_CLAUDE_MD_BUDGET=off` silences it).

## 2. Find what is stale

| Command | Prints | What to do |
|---|---|---|
| `drift.py` | commits since, modified, untracked, file; worst first | open these first; a refactor may leave a file exactly right. `SKIPPED (shallow clone…)`: report "drift not checked", never "nothing is stale" |
| `claude-md.sh refs FILE` | cited paths that match no file | fix or drop; a runtime file, an ignored local file or a path cited as removed is fine |
| `claude-md.sh orphans` | CLAUDE.md files of folders with only Markdown | report with the last commit; the user decides |
| `claude-md.sh renames FILE` | `old -> new`, the old name still cited | fix the path; `git mv` a CLAUDE.md left in the old folder. `SKIPPED`: report "rename check skipped", never "no rename" |
| `claude-md.sh dated FILE...` | status lines with a date | over 30 days: ask for the new state, move it to docs/, or keep it; never decide a status alone |
| `claude-md.sh conventions` | siblings, parent, a file name they share that the parent does not mention | write the rule behind it, if there is one, in the parent; at most 5 per file, none in a file at WARNING |

In a drifted file, also check with `Grep` that the functions, commands and
patterns it names are still in the code.

## 3. What a CLAUDE.md holds

One CLAUDE.md per folder, each one short. The test for a line: **would Claude
do it wrong without this line, and could it not find it by reading the code?**
Both yes: keep it. Otherwise leave it out.

| Keep | Leave out | Move |
|---|---|---|
| commands with their non-obvious flags, how to run one test, the command that proves the work | trees, lists of files, file-by-file descriptions | a rule for one file type: `.claude/rules/<topic>.md` with `paths:` |
| pitfalls, with their symptom | dependency lists, architecture overviews | a rule for one folder: that folder's CLAUDE.md |
| the reason for a surprising choice | what a linter already enforces | a decision: `docs/adr/` |
| conventions that differ from the tool's default | history, dated status, "TODO" | a runbook: `docs/` |
| generated files never to edit, and their generator; a required order | code | what must always hold: a hook |

For a new file:

| File | Sections, in this order; an empty one is left out |
|---|---|
| root | Commands, Rules, Pitfalls, one line per child: `<dir>/CLAUDE.md: <purpose>` |
| subfolder | Rules, Pitfalls, and its commands when they differ from the parent's |
| folder of folders | one line per child |
| folder with nothing of its own | one or two lines: what it is for, and the command that checks it |

An existing file keeps its sections and their order; change only the lines that
are false, repeated or misplaced. Never edit, reorder or renumber the entries of
`## Constraints`: that ledger belongs to `/project`; step 4 may
only move it as it is.

```markdown
# payments

## Rules
- Amounts are integer cents; `Money` refuses a float.
- `client_gen.go` is generated: edit `api.yaml`, then `make gen`.

## Pitfalls
- `go test ./...` hangs without `PAY_FAKE=1`: it waits for the sandbox.
```

- Write what can be checked: "Run `make gen` before committing", not "keep the
  generated code fresh". One rule, one line, in the project's language.
- Find the content in the code before writing: `Grep` and outlines, the CI, the
  Makefile. Invent no rule to fill a file.
- An existing Structure or Key Files section: propose its removal once, never
  remove it unasked, and keep it if the user says so.

## 4. Split a file that is too big

`claude-md.sh outline FILE` prints each section with its first line and bytes.
The text must stop loading at launch: a subfolder's CLAUDE.md and a rule with
`paths:` load on demand; an `@import` loads with its parent and saves nothing.

| Section | Destination |
|---|---|
| needed by every task | stays |
| one folder, or one file type | the Move column above. For a tracked file, when `git check-ignore -q .claude/rules/<topic>.md` succeeds, the rule would never be committed: use docs/ or a subfolder's CLAUDE.md |
| the constraint ledger | `.claude/constraints.md`, the `MUST`s that always apply staying inline |
| status, decision log, runbook, long table | docs/ |

A file that is ignored only gives its text to an ignored destination: a
subfolder's CLAUDE.md, or `.claude/rules/` when `git check-ignore -q` succeeds on
the file to write. Never to docs/ or any tracked file, unless the user asks for
it; the question then says "this text would enter git".

Move without rewriting. Give the bytes moved and the launch cost before and
after. The source must end at OK, or say what keeps it above.

## 5. Parents and children

Go from the deepest file up to the root: a child loads on top of its ancestors.

- The nearest ancestor names each child in one line. When a new hub comes
  between them, that line moves to the hub, and the grandparent keeps one line
  to the hub.
- A child that repeats an ancestor in the same or weaker words: drop the
  repetition. A child that says more keeps its text.
- Two files that contradict each other: report both `file:line`; the user
  decides.

## 6. Propose the whole set, once

Show one table, deepest folder first: file, change (create, update, split),
reason, lines before and after. Give the full text of the new files and the
diff of the others; for a large set, those of a few files of each kind, the rest
on request. `--dry-run` stops here.

Then one a multiple-choice question to the user: apply all (Recommended), choose by file, stop. Ask
file by file only on the second answer. In a subagent, which has no such tool,
take the recommended option, leave the Structure and Key Files sections in place,
and list each choice in the answer.

## 7. Who writes

The main thread measures, shows and asks; subagents write. With kodflow-hooks,
the main thread may not write these files in a repository: never retry a refused
write, never work around it. Without kodflow-hooks and for three files or fewer, write
directly.

| Files (CLAUDE.md and what a split creates) | Writer |
|---|---|
| tracked, or new and not ignored | one subagent in its own worktree, which opens a pull request. Uncommitted changes to these files are not in a worktree: ask the user to commit them first |
| ignored, or existing and untracked | one subagent in the main checkout, because a worktree does not hold them. It copies each file first and commits nothing |

Above 20 files, one subagent per subtree, the files above the subtrees going to
the last one, once the others are done. Each is an `Agent` call with
`subagent_type: general-purpose`, `model: sonnet`, `effort: medium`, and a
prompt that starts with `[general-purpose-ok]`. The subagent does not see this
file: the prompt holds the approved files, the exact text to add, move or remove
in each, "change nothing else", and where to work:

- Tracked files: "your own worktree, one pull request".
- Ignored or untracked files: "edit <absolute path of the main checkout> itself,
  not a worktree: these files are not in git and a worktree does not contain
  them. Before the first write to a file that exists, copy it: `mkdir -p` the
  backup folder, then `[ -e "$dst" ] || cp -p "$f" "$dst"`, where `$dst` is
  <backup folder>/ and the path of the file with `/` written `_`, plus `.bak`. No
  `git add`, no commit."

The main thread picks the backup folder once and gives the same absolute path to
every subagent: `warmup-backup/<UTC date and time>/` in the session scratchpad,
else in `${TMPDIR:-/tmp}`, never in the repository.

- A first line `<!-- updated: … -->` gets the current date in the format it
  already has. Add none where there is none.

Read the diff of each subagent, then run `claude-md.sh coverage` and
`claude-md.sh refs FILE` where the files were written: no FORBIDDEN file, no
new broken reference, no approved folder still without its file.

## 8. Report

At most 20 lines: files created, updated, split and skipped, the launch cost
before and after, what the user must decide (orphans, contradictions, dated
status), the checks skipped. End with where the change is: the branch and its
pull request, or "in your checkout, not versioned" and the backup folder.
