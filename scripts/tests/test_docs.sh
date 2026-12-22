#!/bin/bash
# ============================================================================
# test_docs.sh - docs.sh against fixture repositories
# ============================================================================
# /docs decides what to write from the state this script computes, and the
# documents panel reads the manifest it rewrites. A wrong state is a document
# written twice or never; a wrong rewrite loses a key someone else put in the
# manifest. Each case plants a repository and checks one of those.
# ============================================================================

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="$ROOT/plugins/kodflow-workflow/skills/docs/scripts/docs.sh"
CAT="$ROOT/plugins/kodflow-workflow/skills/docs/catalogue.json"
# The interpreter under test: the macOS job sets /bin/bash (3.2).
RUN="${DOCS_BASH:-bash}"
pass=0; fail=0

check() { # name expected actual
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"
    fi
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
repo="$tmp/repo"
git init -q "$repo"
docs() { (cd "$repo" && "$RUN" "$SRC" "$@"); }
state_of() { docs compute | jq -r --arg id "$1" '.docs[] | select(.id == $id) | .state'; }

# The catalogue is the contract's: fifteen ids, in its order.
check "catalogue ids" \
    "prd trd flow design data impl adr voice glossary quality testing threat rgpd ops readme" \
    "$(jq -r '[.documents[].id] | join(" ")' "$CAT")"

# An empty repository: everything missing, in catalogue order, no manifest written.
check "empty: all missing" "15" "$(docs compute | jq '[.docs[] | select(.state == "missing")] | length')"
check "empty: order" "prd" "$(docs compute | jq -r '.docs[0].id')"
check "empty: no manifest" "no" "$([ -e "$repo/docs/manifest.json" ] && echo yes || echo no)"

# A file counts when it is not empty; a directory when a .md sits anywhere below.
: > "$repo/README.md"
check "empty file is missing" "missing" "$(state_of readme)"
echo "# x" > "$repo/README.md"
check "file present" "ok" "$(state_of readme)"
mkdir -p "$repo/docs/adr" && echo x > "$repo/docs/adr/notes.txt"
check "dir without .md is missing" "missing" "$(state_of adr)"
mkdir -p "$repo/docs/ops/deep" && : > "$repo/docs/ops/deep/empty.md"
check "dir with only an empty .md" "missing" "$(state_of ops)"
echo x > "$repo/docs/ops/deep/pra.md"
check "dir with nested .md" "ok" "$(state_of ops)"

# init creates the empty manifest, once.
check "init creates" "created docs/manifest.json" "$(docs init)"
check "init exact" '{"version":1,"documents":{}}' "$(jq -c . "$repo/docs/manifest.json")"
check "init again" "exists docs/manifest.json" "$(docs init)"

# A manifest with keys this skill does not know: kept, documents reordered.
cat > "$repo/docs/manifest.json" <<'JSON'
{"version":1,"owner":"team","documents":{"later":{"x":1},"design":{"path":"docs/ui.md","note":"keep"}}}
JSON
docs ignore prd "pas de produit" >/dev/null
docs path data docs/schema.md >/dev/null
docs ignore flow >/dev/null
check "unknown keys kept" "team keep 1" \
    "$(jq -r '"\(.owner) \(.documents.design.note) \(.documents.later.x)"' "$repo/docs/manifest.json")"
check "catalogue order, unknown last" "prd flow design data later" \
    "$(jq -r '.documents | keys_unsorted | join(" ")' "$repo/docs/manifest.json")"
check "two-space indent" '  "version": 1,' "$(sed -n 2p "$repo/docs/manifest.json")"
check "final newline" "" "$(tail -c1 "$repo/docs/manifest.json" | tr -d '\n')"

# State follows the manifest: ignored with its reason (even empty), moved paths.
check "ignored" "ignored" "$(state_of prd)"
check "reason" "pas de produit" "$(docs compute | jq -r '.docs[] | select(.id == "prd") | .reason')"
check "empty reason is still ignored" "ignored" "$(state_of flow)"
check "moved path" "docs/schema.md" "$(docs compute | jq -r '.docs[] | select(.id == "data") | .path')"
echo "# s" > "$repo/docs/schema.md"
check "moved path present" "ok" "$(state_of data)"

# The hooks' rules: an empty path is the default, `ignored: true` counts,
# ignored wins over presence, an unreadable manifest is an absent one.
saved="$(cat "$repo/docs/manifest.json")"
echo '{"version":1,"documents":{"readme":{"path":"","ignored":true}}}' > "$repo/docs/manifest.json"
check "empty path is the default" "README.md" "$(docs compute | jq -r '.docs[] | select(.id == "readme") | .path')"
check "ignored true, over presence" "ignored" "$(state_of readme)"
check "ignored true has an empty reason" "" "$(docs compute | jq -r '.docs[] | select(.id == "readme") | .reason')"
bad_message="docs/manifest.json does not parse or has an unexpected shape"
echo '{"documents":{"rgpd":"x"}}' > "$repo/docs/manifest.json"
check "an entry that is not an object is reported" "$bad_message" "$(cd "$repo" && "$RUN" "$SRC" state | jq -r '.manifest_error')"
docs ignore rgpd none >/dev/null 2>&1
check "an entry that is not an object refuses a write" "6" "$?"
for bad in '{"documents":false}' '{"documents":null}' '{"documents":[]}' '{"documents":"x"}' '{"documents":{"rgpd":null}}' '[]'; do
    echo "$bad" > "$repo/docs/manifest.json"
    check "wrong shape is reported: $bad" "$bad_message" "$(docs compute | jq -r '.manifest_error')"
    docs ignore rgpd none >/dev/null 2>&1
    check "wrong shape refuses a write: $bad" "6" "$?"
    check "wrong shape left untouched: $bad" "$bad" "$(cat "$repo/docs/manifest.json")"
done
for good in '{"version":1}' '{"documents":{}}' '{"documents":{"rgpd":{}}}'; do
    echo "$good" > "$repo/docs/manifest.json"
    check "valid shape is accepted: $good" "null" "$(docs compute | jq -r '.manifest_error')"
done
echo '{not json' > "$repo/docs/manifest.json"
check "unreadable manifest is absent" "ok" "$(state_of readme)"
check "unreadable manifest is reported by compute" "$bad_message" "$(docs compute | jq -r '.manifest_error')"
cp "$repo/docs/manifest.json" "$tmp/bad.json"
for c in "ignore rgpd none" "unignore flow" "path prd x.md" "init"; do
    # shellcheck disable=SC2086
    docs $c >/dev/null 2>&1
    check "unreadable manifest refuses: $c" "6" "$?"
done
check "unreadable manifest left untouched" "$(cat "$tmp/bad.json")" "$(cat "$repo/docs/manifest.json")"
check "state reports it too" "$bad_message" "$(cd "$repo" && "$RUN" "$SRC" state | jq -r '.manifest_error')"
printf '%s\n' "$saved" > "$repo/docs/manifest.json"
check "readable manifest has no error" "null" "$(docs compute | jq -r '.manifest_error')"

# unignore drops only the mark, and an entry left empty.
docs unignore flow >/dev/null
check "unignore drops empty entry" "null" "$(jq -c '.documents.flow' "$repo/docs/manifest.json")"
docs ignore design "pas d'interface" >/dev/null
docs unignore design >/dev/null
check "unignore keeps the rest" '{"path":"docs/ui.md","note":"keep"}' "$(jq -c '.documents.design' "$repo/docs/manifest.json")"

# Refusals: unknown id, usage, outside git.
docs ignore nope >/dev/null 2>&1
check "unknown id" "5" "$?"
docs path prd >/dev/null 2>&1
check "usage" "2" "$?"
(cd "$tmp" && "$RUN" "$SRC" compute >/dev/null 2>&1)
check "outside git" "4" "$?"

# state prefers kodflow-hooks' docs.json for this repository, else computes.
cfg="$tmp/cfg"; mkdir -p "$cfg/kodflow/sessions/s1"
real="$(cd "$repo" && git rev-parse --show-toplevel)"
jq -n --arg r "$real" '{version:1, root:$r, docs:[{id:"prd", state:"ok"}]}' > "$cfg/kodflow/sessions/s1/docs.json"
check "state reads docs.json" "ok" \
    "$(cd "$repo" && CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state s1 | jq -r '.docs[0].state')"
jq -n '{version:1, root:"/elsewhere", docs:[]}' > "$cfg/kodflow/sessions/s1/docs.json"
check "state ignores another root" "15" \
    "$(cd "$repo" && CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state s1 | jq '.docs | length')"
check "literal session id" "15" \
    "$(cd "$repo" && CLAUDE_CONFIG_DIR="$cfg" "$RUN" "$SRC" state '${CLAUDE_SESSION_ID}' | jq '.docs | length')"

# template: the common header once, then each section asked for; unknown id refuses.
tpl() { docs template "$@"; }
check "template: one header" "1" "$(tpl prd,trd | grep -c '^# <Nom du document>')"
check "template: sections in order" "prd trd" "$(tpl prd,trd | grep -oE '^## (prd|trd) — ' | sed -E 's/^## ([a-z]+) — /\1/' | tr '\n' ' ' | sed 's/ $//')"
check "template: stops at the next section" "0" "$(tpl prd | grep -c '^## trd')"
check "template: the last section is complete" "1" "$(tpl readme | grep -c '^## readme — ')"
tpl nope >/dev/null 2>&1
check "template: unknown id" "5" "$?"
tpl >/dev/null 2>&1
check "template: usage" "2" "$?"

# open: a line per document, then the templates of the ids named first (four at most).
open_out() { printf '%s\n' "$1" | docs open; }
check "open: one line per document" "15" "$(open_out "prd" | grep -cE '^[a-z]+ (ok|missing|ignored) ')"
check "open: the template of the id named" "1" "$(open_out "prd --mode both" | grep -c '^## prd — ')"
check "open: no id, no template" "0" "$(open_out "tout ce qu'il manque" | grep -c '^## ')"
check "open: an apostrophe and a quote stay text" "0" "$(open_out "prd's \"x\" \$(touch $tmp/pwned) \`touch $tmp/pwned\`" | grep -c '^## ')"
check "open: nothing executed" "no" "$([ -e "$tmp/pwned" ] && echo yes || echo no)"
check "open: more than four ids prints the state only" "0" "$(open_out "prd,trd,flow,design,data" | grep -c '^## ')"
check "open: outside git answers ERROR, exit 0" "ERROR not in a git work tree" "$(cd "$tmp" && echo prd | "$RUN" "$SRC" open)"

# verify and drift on a repository that has history.
vrepo="$tmp/vrepo"
git init -q "$vrepo"
git -C "$vrepo" config user.email t@example.com
git -C "$vrepo" config user.name t
mkdir -p "$vrepo/src" "$vrepo/docs/product" "$vrepo/docs/tech" "$vrepo/migrations"
printf 'a\nb\nc\n' > "$vrepo/src/a.go"
cat > "$vrepo/docs/product/glossary.md" <<'MD'
# Glossaire — p

> Rédigé le 2026-12-21 par /docs (mode both). À confirmer : 1.

## Termes
- A : voir le code.

## Sources

- [src/a.go:2](../../src/a.go#L2) — lu
- [src/a.go:3](../../src/a.go#L3) — lu

À confirmer : le sens de B.
MD
git -C "$vrepo" add -A && git -C "$vrepo" commit -qm init
edit() { sed "$1" "$2" > "$2.new" && mv "$2.new" "$2"; }
vdocs() { (cd "$vrepo" && "$RUN" "$SRC" "$@"); }
vdocs verify glossary >/dev/null; check "verify: links from the document's folder pass" "0" "$?"
check "verify: counts" "2 1 1" "$(vdocs verify glossary | jq -r '"\(.links) \(.confirm) \(.header_confirm)"')"
edit 's|(../../src/a.go#L3)|(../../src/a.go#L9)|' "$vrepo/docs/product/glossary.md"
vdocs verify glossary >/dev/null; check "verify: a line past the end" "7" "$?"
edit 's|(../../src/a.go#L9)|(src/a.go#L3)|' "$vrepo/docs/product/glossary.md"
check "verify: a path from the root is broken" "1" "$(vdocs verify glossary | jq '.broken | length')"
edit 's|(src/a.go#L3)|(../../src/a.go#L3)|; s|À confirmer : 1\.|À confirmer : 3.|' "$vrepo/docs/product/glossary.md"
vdocs verify glossary >/dev/null; check "verify: header count differs" "7" "$?"
printf 'sense of B\n' > "$vrepo/src/my note.md"
printf '# T\n\n## Sources\n\n- [a](<../../src/my note.md>)\n- [b](../../src/my%%20note.md)\n' > "$vrepo/docs/product/glossary.md"
git -C "$vrepo" add -A && git -C "$vrepo" commit -qm spaces
check "verify: <...> and %20 name a file with a space" "2 0" "$(vdocs verify glossary | jq -r '"\(.links) \(.broken | length)"')"
mkdir -p "$vrepo/docs/plan" "$vrepo/docs/tech" "$vrepo/app/(shop)/[id]" "$vrepo/build"
printf 'x\n' > "$vrepo/app/(shop)/[id]/page.tsx"; printf 'build/\n' > "$vrepo/.gitignore"; printf 'x\n' > "$vrepo/build/out.txt"
printf '# T\n\n## Sources\n\n- [a](<../../app/(shop)/[id]/page.tsx#L1>)\n- [b](../../app/%%28shop%%29/%%5Bid%%5d/page.tsx#L1)\n- [c](../../src/)\n' > "$vrepo/docs/product/glossary.md"
check "verify: parentheses and brackets in a path" "3 0" "$(vdocs verify glossary | jq -r '"\(.links) \(.broken | length)"')"
printf 'x\n' > "$vrepo/src/café #1.go"; printf 'x\n' > "$vrepo/src/a%zz.go"
printf '# T\n\n## Sources\n\n- [a](../../src/caf%%C3%%A9%%20%%231.go#L1)\n- [b](../../src/a%%zz.go#L1)\n' > "$vrepo/docs/product/glossary.md"
check "verify: any encoded character, an encoded # included" "2 0" "$(vdocs verify glossary | jq -r '"\(.links) \(.broken | length)"')"
rm -f "$vrepo/src/café #1.go" "$vrepo/src/a%zz.go"
printf '# T\n\n## Sources\n\n- [a](../product/requirements.md#L1)\n' > "$vrepo/docs/plan/implementation.md"
vdocs verify impl >/dev/null; check "verify: a cited document that does not exist" "7" "$?"
printf '# Exigences\n' > "$vrepo/docs/product/requirements.md"
vdocs verify impl >/dev/null; check "verify: a document written in the same run, not yet added" "0" "$?"
printf '# T\n\n## Sources\n\n- [a](../../build/out.txt)\n' > "$vrepo/docs/plan/implementation.md"
check "verify: a file git ignores is broken" "1" "$(vdocs verify impl | jq '.broken | length')"
rm -rf "$vrepo/docs/plan" "$vrepo/docs/product/requirements.md"
printf '# T\n\nA claim with nothing behind it.\n' > "$vrepo/docs/product/glossary.md"
check "verify: a document with no source" "no source" "$(vdocs verify glossary | jq -r '.reason')"
vdocs verify glossary >/dev/null; check "verify: no source exits 7" "7" "$?"
printf '# T\n\nA claim (déduit).\n' > "$vrepo/docs/product/glossary.md"
vdocs verify glossary >/dev/null; check "verify: a deduction is a source" "0" "$?"
mkdir -p "$vrepo/docs/ops" "$vrepo/docs/adr"
printf '# Index\n\n## Sources\n\n- [a](../../src/a.go#L1)\n' | tee "$vrepo/docs/ops/README.md" > "$vrepo/docs/adr/0001-a.md"
printf '# Runbook\n\nA step with nothing behind it.\n' | tee "$vrepo/docs/ops/restore.md" > "$vrepo/docs/adr/0002-b.md"
check "verify: the file of a folder that has no source is named" "no source docs/ops/restore.md" "$(vdocs verify ops | jq -r '"\(.reason) \(.no_source | join(" "))"')"
vdocs verify ops >/dev/null; check "verify: and exits 7" "7" "$?"
vdocs verify adr >/dev/null; check "verify: an older decision without links blocks nothing" "0" "$?"
rm -rf "$vrepo/docs/ops" "$vrepo/docs/adr"
vdocs verify prd >/dev/null; check "verify: not written" "8" "$?"
vdocs verify nope >/dev/null 2>&1; check "verify: unknown id" "5" "$?"

# The ADR skeleton /docs offers passes the project's own header lint.
LINT="$ROOT/plugins/kodflow-hooks/hooks/scripts/lib/adr_lint.py"
mkdir -p "$tmp/adr"
vdocs template adr | awk '/^## adr — /{a=1} a&&/^~~~markdown$/{f=1;next} f&&/^~~~$/{exit} f' \
    | sed -e 's/^# NNNN\./# 0001./' -e 's/<[^>]*décision[^>]*>/Choisir X/' -e 's/^- Date: .*/- Date: 2026-12-21/' \
          -e 's/^- Area: .*/- Area: core/' -e 's/^- Need: .*/- Need: decision/' -e '/^- Supersedes:/d' \
          -e 's/^- Related: .*/- Related: #1/' > "$tmp/adr/0001-choisir-x.md"
check "adr skeleton: header lines" "5" "$(grep -cE '^- (Status|Date|Area|Need|Related):' "$tmp/adr/0001-choisir-x.md")"
python3 -I "$LINT" --check "$tmp/adr" --strict; check "adr skeleton passes adr_lint --strict" "0" "$?"

# drift: a written document whose subject changed since its last commit.
mkdir -p "$vrepo/docs/security"
printf '# Menaces\n' > "$vrepo/docs/tech/data.md"
git -C "$vrepo" add -A && git -C "$vrepo" commit -qm "docs: data"
check "drift: nothing yet" "[]" "$(vdocs drift data | jq -c .)"
echo 'create table t;' > "$vrepo/migrations/001.sql"
git -C "$vrepo" add -A && git -C "$vrepo" commit -qm "feat: migration"
check "drift: one commit since" "data 1 migrations/001.sql" "$(vdocs drift data 2>/dev/null | jq -r '.[0] | "\(.id) \(.commits) \(.files[0])"')"
for k in 02 03 04 05 06 07 08 09 10 11 é; do echo 'select 1;' > "$vrepo/migrations/0$k.sql"; done
git -C "$vrepo" add -A && git -C "$vrepo" commit -qm "feat: more"
check "drift: every changed file, by its name" "12 migrations/0é.sql" "$(vdocs drift data 2>/dev/null | jq -r '.[0].files | "\(length) \(map(select(test("é")))[0])"')"
check "drift: without ids only the four named documents" "data" "$(vdocs drift 2>/dev/null | jq -r '.[].id')"
check "drift: an uncommitted document is left out" "[]" "$(printf '# x\n' > "$vrepo/docs/tech/quality.md"; vdocs drift quality | jq -c .)"
vdocs drift nope >/dev/null 2>&1; check "drift: unknown id" "5" "$?"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
