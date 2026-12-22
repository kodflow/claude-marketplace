# T2 — external reviewer (CodeRabbit), full level

Launch it in parallel with the reviewers. A tool that is missing or not signed in is
named in the first line of the report, and does not fail the run.

```bash
. <run.env>
if ! command -v coderabbit >/dev/null 2>&1; then
  echo "T2 CodeRabbit: absent"
elif ! coderabbit auth status >/dev/null 2>&1; then
  echo "T2 CodeRabbit: not signed in (coderabbit auth login)"
elif [ "$(git -C "$TREE" rev-parse HEAD)" != "$HEAD" ]; then
  echo "T2 CodeRabbit: skipped (the review holds uncommitted work, --committed would read other lines)"
else
  cd "$TREE" && coderabbit review --agent --committed --base-commit "$BASE" \
    > "$SCRATCH/coderabbit.ndjson" 2> "$SCRATCH/coderabbit.err"
fi
```

`--agent` prints one JSON event a line; the errors stay apart so that a warning cannot
break the stream. Give the call 600000 ms, or run it in the background.

`--committed` reads the commits of `$TREE`, which holds the target even when it is not
checked out in the repository. When `$TREE` does not stand at `$HEAD`, the target is
uncommitted work: T2 is skipped, never run on the last commit instead. What the block
prints goes in the report.

It reads the whole change. When the review is limited to a path (`$PATHSPEC` is not `.`),
keep only the findings on a file of `facts.json`.

How its events become findings, and why a skipped review is not a clean one:
`triage.md`, Phase 11.0.

| `--tier` | Reviewers | CodeRabbit | Tools |
|---|---|---|---|
| `all` (default) | yes | full level only | yes |
| `internal` | yes | no | yes |
| `external`, `coderabbit` | no | yes | no |
| `deterministic` | no | no | yes |
