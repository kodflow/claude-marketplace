# /search — the context file

`/kodflow-workflow:plan` reads this file instead of searching again, so a missing
section is a gap it fills by guessing. Copy the template, keep every section,
write `none` in one that has nothing to say.

**Where.** The folder that `CONTEXTS:` names in step 1: `.claude/contexts/` at the
git top level of the repository the question is about, or, without a repository,
`${CLAUDE_CONFIG_DIR:-$HOME/.claude}/contexts/`. When the question is about
another repository than the current one, use that one's top level. Write with an
absolute path, and print it.

**Slug.** Three to five significant keywords, lowercase, hyphens, 40 characters
at most: "OAuth2 JWT authentication for REST API" gives `oauth2-jwt-auth`.

**Private names.** None in this file: it may be committed with the project.

```markdown
---
topic: <topic>
slug: <slug>
generated: <ISO8601>
query: "<the question restated in one neutral line: no private name, no pasted text>"
class: VERSIONED | CONCEPTUAL
depth: none | quick | standard | deep
engine: main thread | agents | workflow:deep-research | agents (deep-research <why it did not run>)
---

# Context: <topic>

## Answer

<The direct answer, at most 5 lines. If there is no single answer, say what it
depends on.>

## Facts

| # | Claim | Source | Tier | Confidence |
|---|-------|--------|------|------------|
| 1 | <one statement that could be proved false> | <url> | 1 | confirmed |
| 2 | <...> | <url> | 2 | single-source |

## Versions

| Thing | Value | As of | Source |
|-------|-------|-------|--------|
| <library, protocol, API> | <version, default, limit> | <date> | <url> |
| <the same, in use here> | <version> | <date> | <file:line> |

## Decisions open

| Decision | Options | Trade-off | Depends on |
|----------|---------|-----------|------------|
| <the real choice> | A / B | <what each costs> | <the project fact that settles it> |

## Pitfalls

- **<failure mode>**: <what goes wrong, and when> ([source](<url>))

## Conflicts

| Topic | Source A says | Source B says | Believed | Why |
|-------|---------------|---------------|----------|-----|

## Open questions

- <what is still unknown, and what would settle it>
- BLOCKED: <the clause that could not be read, and what gives access to it>

## Local base

| Document | Verified | Status | Role | Outcome |
|----------|----------|--------|------|---------|
| security/jwt.md | <date> | stale | claims 2, 5 | confirmed, date renewed |
| security/oauth2.md | <date> | stale | claim 3 | corrected, see its changelog |

## Sources

| # | Title | URL | Tier | Fetched |
|---|-------|-----|------|---------|

---
_Written by /search._
```

What each section owes the plan:

- **Facts**: `Confidence` takes one of the values of step 4: `confirmed`,
  `single-source (normative)`, `single-source`, `local, verified <date>`,
  `unverified`.
- **Versions**: everything the plan depends on that a release could change.
- **Decisions open**: the choices the research did not settle because they depend
  on this project. Do not turn one into a recommendation: the plan decides. Empty
  on an open design question means that a preference was recorded as a fact.
- **Pitfalls**: only those a source documents.
- **Local base**: filled in step 6, `none` when no local document was read.
