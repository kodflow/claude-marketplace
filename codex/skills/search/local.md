# /search — the local base when its list is not enough

Read this when the first line of step 1 is `BASE=no-index` or
`BASE=unreadable`, when it says `index=older-than-a-document`, when the folders
show counts instead of names, or to search the base by keyword.

## The index is missing, unreadable or old

Rebuild it, then search it by keyword:

```bash
python3 ~/.claude/docs/reindex.py
```

When `reindex.py` is not there, or with `reason=jq-is-missing`, choose the
documents with Glob on `~/.claude/docs/*/*.md`. Each one carries `verified` and
`ttl_days` in its front matter: an age up to the limit is fresh, up to twice the
limit stale, beyond that expired.

## Search by keyword

The base is written in English: translate the keywords. The status is computed
today, and a document without a date is stale:

```bash
jq -r --arg k '<keyword1>|<keyword2>' '
  def day: strptime("%Y-%m-%d") | mktime / 86400 | floor;
  (now | strflocaltime("%Y-%m-%d") | day) as $t | .documents[]
  | select(([.path,.title,.summary,(.tags|join(","))]|join(" "))|test($k;"i"))
  | (.ttl_days // 365) as $l
  | ((.verified | strings | select(test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")) | $t - day) // null) as $a
  | [(if $a == null then "stale" elif $a <= $l then "fresh" elif $a <= 2*$l then "stale" else "expired" end),
     (.verified // "-"), .path, .title]
  | @tsv' ~/.claude/docs/INDEX.json
```

A match is a candidate: read the document, and note what it really answers. When
a stale document is right on the shape of a pattern and wrong on a library or a
default, say exactly that.

## The project's own documents

Decisions, `docs/**` and `CLAUDE.md` files answer "our side" of the request. Use
the `docs_search` tool when it is listed. Otherwise, when kodflow-hooks is
installed:

```bash
KF=$(jq -r '.plugins | to_entries[] | select(.key | startswith("kodflow-hooks@")) | .value[0].installPath' \
  "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json")/hooks/scripts/lib/kf_docs.py
python3 -I "$KF" search "<keywords>" --limit 8
```

A hit gives `path:line`: read that section, not the whole document. Superseded
decisions are left out unless `--all` is given.
