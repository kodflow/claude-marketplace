# Forge: description, feedback, CI, questions

Read this file only when a PR or an MR exists. A local diff never needs it.

## Contents

- Tools
- Description
- Feedback
- CI
- Questions

## Tools

| Need | GitHub MCP | GitLab MCP (first that exists) | CLI fallback |
|---|---|---|---|
| title, body, base, head | `pull_request_read` get | `get_merge_request` | `gh pr view --json` / `glab api projects/:id/merge_requests/N` |
| inline threads | `pull_request_read` get_review_comments (follow the cursor) | `mr_discussions`, `list_merge_request_discussions` | `gh api graphql` reviewThreads / `glab api .../discussions` |
| reviews and general comments | `get_reviews`, `get_comments` | `get_merge_request_notes`, `list_merge_request_notes` | `gh pr view --comments` / `glab api projects/:id/merge_requests/N/notes` |
| CI by name | `get_check_runs`, then `get_status` | `list_pipelines`, `list_pipeline_jobs` | `gh pr checks` / `glab ci status` |
| failed job log | - | `get_pipeline_job_output` | `gh run view --log-failed` / `glab ci trace` |
| resolve a thread | `pull_request_review_write` resolve_thread | `resolve_merge_request_thread` | - |

GitLab tool names vary between servers: look the tool up before calling it, and say which source answered. The diff always comes from git (`run.env`), never from the forge.

## Description

Generate a description when the body is empty, shorter than 50 characters, only template placeholders, or when `--describe` is passed. Skip it for a local review, or when the body has 200 characters or more and a summary section.

1. Read the changes from `git diff --stat` and `git log --oneline $BASE..$HEAD`.
2. Write `## Summary` (one or two sentences from the commits and the diff), `## Changes` (at most five bullets), `## Type` and `## Checklist` (tests, documentation, breaking changes). At most 1000 characters, no code block in the summary, no file-by-file list.
3. Without `--comment` or `--full`, print it as a draft and stop there. With one of them, show it with `AskUserQuestion`: Post, Edit, Ignore.
4. On Post or Edit, update the body: `gh pr edit N --body-file <file>` or `glab mr update N --description "$(cat <file>)"`, or `mcp__github__update_pull_request` / `mcp__gitlab__update_merge_request`.

## Feedback

1. Fetch with the tools above: inline threads, reviews and general comments. GitHub review comments on lines are read.
2. Past 80 items, keep the unresolved ones and those on modified lines.
3. Classify: a bot (type Bot or login ending `[bot]`) is `ai_review`, anyone else `human_review`. A body with `?` and no suggestion block is a question; a suggestion block is a suggestion; the rest is a comment.
4. Order: unresolved human reviews, questions, suggestions on modified lines, bot reviews (extract the behaviour, not the fix), resolved or outdated.

## CI

When the CI is failing or pending:

1. Read the failing jobs and their failed logs with the tools above.
2. Keep the failing jobs (name, conclusion, url), at most five representative error lines, the affected files, and the category (build, test, lint, security scan, timeout).
3. Failing: open the report with a CI-first section and look at the affected files first. Pending: say that the CI is still running and the result may change.

## Questions

Prepare an answer for each question of a human reviewer.

- Never mention AI, Claude, an assistant, an LLM or generated text in an answer.
- For each question, write the author, the quoted question and the proposed answer.
- Without `--comment` or `--full`, print the answers as drafts and post nothing. With one of them, they are posted (`output.md`).
- Post as drafts and publish once (`../_shared/tracker.md` §7), with a verified count per thread and never a retry loop on a POST. GitHub: one pending review with thread replies (`addPullRequestReviewThreadReply`) and line comments, then `submit_pending`. GitLab: one draft note per discussion (`in_reply_to_discussion_id`), `list_draft_notes`, then `bulk_publish_draft_notes`.
