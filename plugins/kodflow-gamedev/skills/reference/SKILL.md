---
name: reference
description: "Find reference images for a combat move (treatise plates, museum objects, Commons photos) with their licence, and fetch the ones the owner keeps: committable ones into art/reference/ with a manifest, non-commercial ones only into an ignored study cache."
when_to_use: Use when a move needs visual references before it is designed or animated, or when /move was run with --references.
argument-hint: '<move-slug> [--tradition <area>] [--weapon <weapon>] ["<what to look for>"]'
model: inherit
effort: low
allowed-tools:
- Read
- Glob
- Grep
- Agent
- AskUserQuestion
- Bash(python3 -I:*)
- Bash(bash "${CLAUDE_PLUGIN_ROOT}"/skills/_shared/scripts/session-root.sh:*)
---

# /reference — images, with the right to use them

$ARGUMENTS

A reference that cannot be shipped can still be studied; it must never end
up in the game's repository by accident. Licences come from the source
itself, never from memory: `../_shared/licence-policy.md` is the policy and
its dated table of sources.

## Paths of this run

!`bash "${CLAUDE_PLUGIN_ROOT}"/skills/_shared/scripts/session-root.sh reference 2>&1 || true`

`ROOT` is the project, `SCRATCH` a new, empty directory for this run only.
Without these two lines above, run
`bash "${CLAUDE_PLUGIN_ROOT}"/skills/_shared/scripts/session-root.sh reference` once.
Shell variables do not survive to the next command: below, `<root>` and
`<scratch>` stand for these two values. Write them out in every command and
file path, and `${CLAUDE_PLUGIN_ROOT}` as it stands.

## 1. Candidates

One `Agent` call, `subagent_type: "kodflow-gamedev:reference-specialist-imagery"`,
with the brief of `../_shared/templates/brief.md` (role `imagery`) and what
to look for. It returns candidates: image URL, description page, licence as
the page states it, author, and why the image shows the move.

## 2. The owner keeps some

Show the candidates (title, licence, page). Images already cleared come
first: entries with `licence_verified: true` and `committable: true` in the
project's `art/reference/manifest.json`, then in
`${CLAUDE_PLUGIN_ROOT}/skills/_shared/references/manifest.json`; a project
entry needs no new fetch, a plugin entry is fetched from its page like any
candidate. Then ask which to keep with `AskUserQuestion`, at
most four options per question: split a longer list over several questions,
cleared images in the first. A candidate under a non-commercial or unknown
licence is offered as **study only**.

## 3. Fetch

Run the command once per kept image, with that image's own URL and page.

```bash
python3 -I "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/fetch-reference.py" --root <root> \
  --url <image url> --page <description page> --move <slug> \
  [--licence-id <id> --author "<author>"] [--private]
```

- Wikimedia Commons: licence and author are read from the API; a file
  missing either is refused.
- Any other host: `--licence-id` from the script's allow list, recorded
  `licence_verified: false` until a person confirms it on the page. Show the
  owner the licence sentence of the page and ask them to confirm it; on yes:

  ```bash
  python3 -I "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/fetch-reference.py" --root <root> \
    --confirm <sha256 of the entry> --excerpt "<the sentence, as on the page>"
  ```

  The script checks that the sentence is on the page, then sets
  `licence_verified: true` and keeps the sentence in the entry. Without the
  owner's yes the entry stays unverified.
- Refused as larger than 5 MB on Wikimedia Commons: ask for the rendition of
  the same file (`thumburl` of `iiurlwidth=1600`) with the same `--page`.
  Same file, same licence, not a workaround.
- Any other refusal is reported with its reason, never worked around.

Committable images land in `art/reference/<sha256>.<ext>` with
`art/reference/manifest.json` (sorted, no timestamp) and a `.gdignore`;
study copies in `.cache/anim-ref/`, which ignores itself. Tell the owner
which is which, and that `art/reference/` goes through their normal review.

## 4. Hand over

List the files kept for this move, each with its licence, what it shows and
its view (from the agent's candidates), and say which are study only.

Next: `/move <slug>`, which passes these images to the panel.
