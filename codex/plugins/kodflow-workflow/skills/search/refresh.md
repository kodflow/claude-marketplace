# /search — writing back to the local base

This is the only way to change `~/.claude/docs/`. It runs after the answer and the
context file, on the documents the web confirmed, corrected or contested, or on
those `--refresh <topic>` names. No base, no document read or every fetch failed:
nothing to do. A new document is written only when the user asks for one.

## The three outcomes

The confidence and conflict tables of step 4 in `SKILL.md` decide which one
applies.

**Confirmed.** The web agrees. Change the date if step 1 below allows it, and
add a line under `## Sources` (create the section if it is missing):

```markdown
- Confirmed <date> against <url> (tier 1)
```

**Corrected.** A tier 1 text at its version, or the maintainer's own page about
its own product, contradicts the document. Edit only the contradicted claim,
change the date if step 1 below allows it, and record it:

```markdown
## Changelog

- **<date>**: <the old claim> is replaced by <the new one>. Source: <url>
```

The old claim stays readable there: someone may have followed it.

**Contested.** Any other single tier-2 page contradicts the document, or two
tier 1-2 sources disagree and no row settles it. Keep the date: nothing was
confirmed. Add under the claim:

```markdown
> **Contested (<date>):** <source A> says X, <source B> says Y. Not settled.
```

A tier 3 or tier 4 source alone changes nothing in a document.

## Steps

1. List, per document, the claims the web touched. Renew the date only when what
   can age in the document (libraries, versions, defaults, advice) was checked.
   Otherwise write the source or changelog line and keep the date.
2. Show the user one line per change before writing.
3. Apply with `Edit`, never `Write`. The date is `verified:` in the front matter.
   No private name goes into the base.
4. Rebuild the index: `python3 ~/.claude/docs/reindex.py`.
5. Name the documents confirmed, corrected and contested in the answer, and in the
   *Local base* section of the context file when there is one.

Never delete a document. A pattern that fell out of use gets
`> **Status:** superseded by <x> as of <date>` under its title.

## `--refresh <topic>`

Take the documents marked `(stale)` or `(expired)` in the list of step 1 that
match the topic; fresh ones too when the user names them. Order them by risk:
`security/` and `devops/` first, patterns last. Research what can age in each one
with steps 2 to 4 of `SKILL.md`, then apply an outcome.

Ten documents at most in one run: say what is left.
