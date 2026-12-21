# T2 — external reviewer (CodeRabbit), full level

Launch it in parallel with the reviewers. A tool that is missing or not signed in is
named in the first line of the report, and does not fail the run.

```bash
. <run.env>
if ! command -v coderabbit >/dev/null 2>&1; then
  echo "T2 CodeRabbit: absent"
elif ! coderabbit auth status >/dev/null 2>&1; then
  echo "T2 CodeRabbit: not signed in (coderabbit auth login)"
else
  cd "$REPO" && coderabbit review --agent --committed --base "<base branch>" \
    > "$SCRATCH/coderabbit.ndjson" 2> "$SCRATCH/coderabbit.err"
fi
```

`--agent` prints one JSON event a line; the errors stay apart so that a warning cannot
break the stream. Give the call 600000 ms, or run it in the background.

`--committed` reads the commits of the checked-out branch. When the review covers
uncommitted changes, or a PR that is not checked out, say in the report that T2 did
not see them.

How its events become findings, and why a skipped review is not a clean one:
`triage.md`, Phase 11.0.

| `--tier` | Reviewers | CodeRabbit | Tools |
|---|---|---|---|
| `all` (default) | yes | full level only | yes |
| `internal` | yes | no | yes |
| `external`, `coderabbit` | no | yes | no |
| `deterministic` | no | no | yes |
