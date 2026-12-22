# Work tracking — destination, ledger, and the comment protocol

Shared by `/feature` and `/fix`, and by `/hunt` through §6. It answers three questions once, so
the three skills cannot disagree about where a piece of work lives. §7 is read
by every skill or agent that publishes on a forge — `/review` answering review
threads included.

---

## 1. Where the work is recorded

The detector is the only source of truth for paths and forge. `/feature` and `/fix`
show its output when they load; run it yourself only when no output was shown
or after the branch changed:

```bash
bash "${CLAUDE_PLUGIN_ROOT}"/skills/_shared/scripts/detect-tracker.sh
```

Then resolve the destination in this order. **Stop at the first that answers.**

| # | Destination | How you know it is available |
|---|-------------|------------------------------|
| 1 | **Note store (an MCP server that can create and search notes)** | A note/knowledge MCP is present in *your own tool list* — look for `mcp__<note-store>__*`, or any MCP server exposing note create/append/search. The detector cannot see MCP servers and reports `NOTE_STORE=UNKNOWN`; resolving it is your job. |
| 2 | **GitLab issue** | `FORGE=gitlab` |
| 3 | **GitHub issue** | `FORGE=github` |
| 4 | **Local draft** | `FORGE=none/unknown` — no remote, or a forge nobody here can reach |

The note store wins when present because it is the only destination that
survives the repository being renamed, moved, or mirrored. When it is present
**and** the repo has a forge, write to both: the note carries the full exchange,
the issue carries the summary and the link. Say which destinations you used.

`--local` forces row 4 and calls no forge at any step: no search, no issue read,
no `git fetch`, no visibility lookup. A sentence below that asks for one of them
does not apply.

**Never invent a note-store tool name.** If nothing in your tool list matches,
the note store is absent — go to 2. Announcing "saved to the note store" without a tool
call that succeeded is the one failure this whole file exists to prevent.

### GitLab: read-only MCP is normal

Some GitLab MCP deployments run with `GITLAB_READ_ONLY_MODE=true` and expose no
write tool at all. Check for `mcp__gitlab__create_issue` in your tool list before
planning to use it. When it is absent, publish over the API:

```bash
curl -sS -X POST \
  --header "PRIVATE-TOKEN: $GITLAB_PERSONAL_ACCESS_TOKEN" \
  --data-urlencode "title=$TITLE" \
  --data-urlencode "description=$DESCRIPTION" \
  --data-urlencode "labels=$LABELS" \
  "$GITLAB_API_URL/projects/$PROJECT_ENC/issues"
```

- `PROJECT_ENC` comes from the detector and **keeps every subgroup**. A greedy
  path regex turns `acme/products/messaging/service` into `messaging/service`, which
  404s on every project that lives in a subgroup.
- The token travels only in the `PRIVATE-TOKEN` header. Never in a URL, never
  echoed, never in a `--data` field.
- If the token is not in the environment, read it from the `gitlab` MCP server's
  own `env` block in `~/.claude.json` by command substitution — same credential,
  same place — without printing it.
- On a certificate error, retry with `--cacert "$NODE_EXTRA_CA_CERTS"` when that
  variable is set.
- A `4xx` is final: show the response body (it names the reason) and stop. A
  connection error is not final: say so and offer to retry.

### GitHub

Prefer `mcp__github__issue_write`; fall back to `gh issue create`.

---

## 2. The local ledger

A note or a forge issue is the trail: its body and its comments are the record,
and no file is written. Only the **local destination** (§1, row 4) keeps a
file:

```
<repo>/.claude/issues/<slug>.md
```

It is the join between a branch and the conversation that produced it. Without
it, a re-run cannot find what it is re-running on.

```markdown
---
slug: oauth2-device-flow
kind: feature            # or fix
title: Device flow for the CLI login
destination: local
branch: feature/oauth2-device-flow
opened: 2026-09-08
---

## Exchange log

### 2026-09-08 — opened
<the description as first agreed>

### 2026-09-08 — refined
<what changed, and why>
```

**The ledger of a branch** is the file whose `branch:` is that branch: the one the
request, the task or the plan names, else the checked-out one. A named branch that is
not checked out and holds the file is read there, without switching, even when the
checkout has the file too, maybe in an earlier text:
`tracker-state.sh --branch <branch>` prints it as `LEDGER <ref>:<path> | …`, `<ref>` being
`origin/<branch>` when no local branch has that name, then `git show <ref>:<path>`.

**Append-only.** A re-run adds a dated section; it never rewrites an earlier one.
The value is the trail, and a trail you edit is not a trail.

If the main thread may not write in this repository (kodflow-hooks refuses with
[motif:root], or the session context says that code in a repository goes to a
subagent, in whatever language), do not retry. Hand the exact text, the file
names and the commands to the running subagent of the epic, or dispatch one
with its own worktree. The text goes in the pull request of the change it
explains; only a text with no change under way gets its own. Otherwise write
directly, on a branch.

When the main thread wrote the ledger itself, leave it uncommitted. The subagent
that delivers the change works in its own worktree, which does not hold that
file: name its absolute path in the brief,
have the subagent copy it into the worktree and commit the copy, leave the
original alone and name it to the user once the pull request is merged. When a
subagent wrote it, it is committed on the subject's branch, and every later
section goes there too. The ledger of an exploitable defect is never kept in the
repository (`/fix`, phase 1).

---

## 3. Re-running on the same subject

A second `/feature` or `/fix` on a subject already tracked must **extend**, never
duplicate. Resolve the existing subject in this order:

1. `BRANCH_ISSUE` from the detector names a candidate, not the subject. Read
   that issue's title and body: same subject, it is a re-run; different subject,
   go on to items 2 to 4; unclear, ask with both titles.
2. A ledger whose slug or title matches the new argument, whatever the
   destination, in the checkout or on a branch (`<ref>:<path>` in the state, read
   with `git show <ref>:<path>`). The state shown at load is cut: before creating,
   read that of `tracker-state.sh --all`. Listed in both, the texts differ: read
   both, the later sections can be in either. The subject's branch is the second field of
   the line, not `<ref>`. A ledger that names an issue (`issue_iid:`,
   `issue_url:`) is an older record of it: except under `--local`, read that issue
   and extend it there, not in the file. If it is closed, say so and ask whether
   to go on in it or to open another that links to it.
3. For a note store, a note whose title matches closely: search it before
   creating, with or without a forge. A subject kept only there has no issue
   number in its branch, so nothing else finds it.
4. An open issue on the forge whose title matches closely — search before
   creating. **Always search.** A duplicate issue is the most common and most
   annoying failure of a skill like this.

When a subject is found:

- **The issue body is never rewritten.** It is the record of the original
  understanding, and overwriting it destroys exactly what makes the trail useful.
- The new exchange becomes **a comment** on the issue, a dated section appended
  to the note when there is one, and, for the local destination, a dated section
  in the ledger.
- Only if the user explicitly asks to correct the original — "the description is
  wrong" — do you edit the body, and then you first post a comment quoting what
  it said before.

Comment shape:

```markdown
**Refined 2026-09-08**

<what is now understood that was not before>

**Changes to scope:** <added / removed / unchanged>
**Still open:** <questions that remain, or "none">
```

---

## 4. The branch

Created immediately after the issue exists, from the default branch, named so
that forges and external trackers link it automatically. Nothing is switched:
the user's checkout and their uncommitted files stay as they are, and the
subagent that delivers takes the branch in its own worktree.

```bash
git fetch origin --quiet &&
git remote set-head origin -a &&
git branch --no-track "<kind>/<iid>-<slug>" origin/HEAD
```

- `<kind>` is `feature` or `fix`.
- `<iid>` is the issue number. GitLab links a branch to an issue when the number
  leads the branch name; GitHub and Jira-style tools key off the same shape.
- `<slug>` is the title, lowercased, non-alphanumerics collapsed to `-`, trimmed
  to ~40 characters.

| Condition | Action |
|-----------|--------|
| `git fetch` or `git remote set-head` fails, or there is no `origin` | Ask which branch to start from. Never guess it. |
| Branch already exists | Leave it, say so. Do not recreate. |
| `--local` | No remote call: only `git branch --no-track "<kind>/<slug>" origin/HEAD`, and say it starts from the last fetched state. No `origin/HEAD` here: ask, as above. |
| No issue number (local draft destination) | Use `<kind>/<slug>` with no number, and say the branch is not linked to any tracker. |

---

## 5. Guardrails

| Action | Status |
|--------|--------|
| Claim a note store was written without a successful tool call | **FORBIDDEN** |
| Create a second issue for a subject that already has one | **FORBIDDEN** — search first |
| Rewrite an issue body on a re-run | **FORBIDDEN** — comment instead |
| Rewrite or delete an earlier ledger section | **FORBIDDEN** — append |
| Print, echo or log a token | **FORBIDDEN** |
| Build a GitLab project path with a greedy regex | **FORBIDDEN** — subgroups vanish |
| Switch the user's checkout to the new branch | **FORBIDDEN** — §4 creates it without switching |
| Open an issue without showing the user the title and body first | **FORBIDDEN** |
| Post a comment without showing it and its target first | **FORBIDDEN** |
| Publish a secret, personal data, an internal host name or a customer name | **FORBIDDEN** — redact first |
| Retry a comment POST, or post several comments one by one | **FORBIDDEN** — §7 |

Before the preview of an issue or of a comment, read the text for secrets,
personal data, internal host names, addresses and customer names. Replace each
with a neutral placeholder, and list the replacements in the preview. A ledger
holds the redacted text too. State the repository's
visibility in the preview: `gh repo view --json visibility`, or the visibility
of the GitLab project.

---

## 6. Exception — `/hunt`

`/hunt` opens issues in batches, unattended, for hours. Showing each one
before publishing (§5) would stop the hunt at every finding, so the
preview is replaced — not removed — by **one approval at launch**:

- the user approves the hunt's `scope.json` once; the approval screen states
  that issues will be opened without a per-issue preview, on which
  repositories, with which label (`hunt:<slug>`) and up to which cap;
- that approval covers every issue `/hunt` opens for that slug and every comment
  `/hunt` posts on those issues or on the duplicate it found, whoever opened it,
  and nothing else: not another slug, and no issue that another skill would open;
- every other rule of §5 still applies to `/hunt`: search before creating
  (a duplicate becomes a comment), never rewrite a body, never print a token.
  No preview shows the replacements of private details, so they are made before
  the call that posts.

§5 itself is unchanged: for `/feature` and `/fix`, an issue is never
opened without showing its title and body first.

`/hunt` reaches the forge only through its `hunt-forge` script. For GitLab and
Forgejo the scope names the **variable** that holds the token, never the token,
one variable per forge: `GITLAB_PERSONAL_ACCESS_TOKEN` for GitLab (the same as
§1), `FORGEJO_TOKEN` for Forgejo; GitHub goes through `gh`. The token reaches
`curl` through `-K` from a process substitution, never in argv.

---

## 7. Publishing on a forge — drafts, one publish, verified

Every comment notifies a human. Replying to review threads, or posting several
comments on one pull or merge request, goes through drafts and **one** publish,
so the reviewer gets one notification instead of one per comment, and no answer
lands twice.

1. **Draft every answer.** GitLab: one draft note per thread
   (`mcp__gitlab__create_draft_note` with `in_reply_to_discussion_id`, or
   `POST …/merge_requests/:iid/draft_notes`). GitHub: one pending review — the
   review tool with `method: create` and no `event` — then each line comment
   added to it; a reply to an existing thread joins the same pending review
   through the GraphQL mutation `addPullRequestReviewThreadReply` given the
   pending review's `pullRequestReviewId` (the REST `…/comments/<id>/replies`
   endpoint publishes at once, so it is not used here).
2. **List the drafts** (`mcp__gitlab__list_draft_notes`, or the pending review's
   comments) and check there is exactly one per thread to answer: a missing one
   is drafted, a duplicate deleted, before anything is published.
3. **Publish in one call.** GitLab: `mcp__gitlab__bulk_publish_draft_notes`
   (`POST …/draft_notes/bulk_publish`). GitHub: submit the pending review
   (`method: submit_pending`, event `COMMENT`).
4. **Verify.** After publishing, count the comments of each thread by the
   author since the run started: one new answer per thread. Only then say
   « posted ».

A single comment (an issue comment of §3) skips the drafts, not the rest: it is
sent once and verified.

**No retry loop on a POST.** A write that fails or times out may still have
landed. Before any new attempt, re-read the state — the drafts, or the notes of
the thread — and match on author, creation time after the run started, and the
**full** body. Never decide « already posted » on a prefix, and never compare a
prefix cut in bytes to one cut in characters: on any non-ASCII text they differ,
the check never matches, and the loop posts again. When the state cannot be
read, stop and report; do not post blind.

Same rule for every send that notifies a human — a review, a mention, a
re-request of review, an issue: it goes out once, and its effect is read back
before it is announced.

---

## 8. Writing the issue — template, preview, hand-off

Shared by `/feature` and `/fix`; each keeps its own required fields.

**Template.** Look first for `.github/ISSUE_TEMPLATE/*`, `.github/issue_template.md`
and `.gitlab/issue_templates/*`. If one fits, fill it. A markdown template keeps
its headings. A GitHub issue form is a YAML file: write one `### <label>`
section per field, in order, and keep its required fields. With none that fits,
use the body of the skill.

| Skill | Body |
|-------|------|
| `/feature` | `## What` · `## Why` · `## Acceptance` (checkbox list) · `## Out of scope` · `## Constraints` (source, version) · `## Still open` |
| `/fix` | `## Observed` · `## Expected` (source) · `## Steps` · `## Scope` · `## Regression` · `## Impact` · `## Still open` |

**Labels.** List the repository's labels and use existing ones only; none fits,
none. On a GitHub organisation, check the issue types before setting one.

**An acceptance line** names an observable result and how to see it: a test, a
command or a screen. Add one error case and one limit case, or say why there is
none.

- bad: `- [ ] export is fast`
- good: `- [ ] exporting 10,000 rows on the CI runner ends in under 5 s (test: TestExportLarge)`

**Preview** before anything is created, and again before a comment:

```
⏸  Open a <feature|defect> on <destination>
   Title  : <title>
   Labels : <existing labels, or "none">
   Visible: <public | private | internal>
   Redacted: <replacements, or "none">
   Body   : <N> lines

   <the body, in full when under 40 lines, else the first 20 and a count>

   [1] open it   [2] show me the exact payload   [3] cancel
```

Nothing is created before an explicit yes.

**Re-run.** Read the issue (and the ledger, for the local destination), decide
what this run adds, show the comment and its target, wait for a yes, post it
(§3 shape). Nothing new: say so and stop.

**Hand-off.** Print `Issue #<iid>, branch <branch>.`, only what exists (for the local
destination, add `ledger <absolute path>`, or `ledger <ref>:<path>`). Then: whoever delivers
puts `Closes #<iid>` in the pull or merge request body when the change
completes the issue, `Refs #<iid>` otherwise; copy that line into the
subagent's brief.

| Action | Status |
|--------|--------|
| Post a comment that adds nothing | **FORBIDDEN** — say "nothing new" |
| Ask more than one round of questions | **FORBIDDEN** — one round, then proceed and record gaps |
| Publish without consulting the specialists the technology matched | **FORBIDDEN** |
| Accept a technology claim with an empty `consulted` list | **FORBIDDEN** — it is memory, not evidence |
