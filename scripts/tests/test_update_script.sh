#!/bin/bash
# ============================================================================
# test_update_script.sh - /kodflow-devops:update keeps what belongs to the user,
#                         and says what it did not write
# ============================================================================
# update.sh runs in a throwaway HOME and project, with fake curl, claude and yq
# on PATH: no network, no real configuration.
#
#   UPDATE_SCRIPT  another copy of the script to test
#   UPDATE_BASH    another bash to run it with
# ============================================================================

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${UPDATE_SCRIPT:-$ROOT/plugins/kodflow-devops/skills/update/scripts/update.sh}"
RUN="${UPDATE_BASH:-bash}"
SHARED="$(cd "$(dirname "$SCRIPT")/../../_shared/scripts" && pwd)"
pass=0; fail=0

check() { # name expected actual
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"
    fi
}
has() { # name needle
    case "$out" in
        *"$2"*) pass=$((pass + 1)) ;;
        *) fail=$((fail + 1)); printf 'FAIL %s\n  missing: %s\n%s\n' "$1" "$2" "$out" | head -60 ;;
    esac
}
hasnt() { # name needle
    case "$out" in
        *"$2"*) fail=$((fail + 1)); printf 'FAIL %s\n  unexpected: %s\n' "$1" "$2" ;;
        *) pass=$((pass + 1)) ;;
    esac
}

tmp="$(mktemp -d)"
trap 'chmod -R u+w "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT

# --- the templates ----------------------------------------------------------
t="$tmp/src/kodflow-devcontainer-template-abcdef1"
dc="$t/.devcontainer"; img="$dc/images/.claude"
mkdir -p "$img/scripts" "$img/docs/creational" "$img/docs/learned" "$img/templates/project" \
    "$dc/hooks/lifecycle" "$dc/images/hooks/shared" "$dc/images/scripts" "$dc/features/languages/go" "$t/.vscode"
doc() { printf -- '---\ntitle: "%s"\nverified: %s\n---\n\n%s\n' "$1" "$2" "$3"; }
echo 'echo new' > "$img/scripts/lint.sh"
echo 'echo new' > "$img/scripts/test.sh"
echo '{"from":"template"}' > "$img/settings.json"
echo '# template' > "$img/templates/project/t.md"
doc old 2026-06-01 template > "$img/docs/creational/old.md"
doc newer 2026-06-01 template > "$img/docs/creational/newer.md"
doc absent 2026-06-01 template > "$img/docs/creational/absent.md"
echo '# undated template' > "$img/docs/README.md"
echo '# same' > "$img/docs/CLAUDE.md"
doc theirs 2026-06-01 template > "$img/docs/learned/theirs.md"
# Like the real one, it rewrites every document it reads.
cat > "$img/docs/reindex.py" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
names = []
for f in sorted(root.rglob("*.md")):
    if f.name == "INDEX.md":
        continue
    names.append(str(f.relative_to(root)))
    f.write_text("rewritten\n" + f.read_text())
(root / "INDEX.json").write_text(json.dumps({"root": str(root), "docs": names}))
(root / "INDEX.md").write_text("\n".join(names) + "\n")
PY
printf 'FROM scratch\n' > "$dc/Dockerfile"
cat > "$dc/devcontainer.json" <<'JSON'
{
  // a comment with "quotes" and a trailing comma
  "image": "template", /* block */
  "url": "https://example.com/x",
  "features": { "ghcr.io/kodflow/devcontainer-features/go:1": {}, },
}
JSON
# The real merge script reads comments; this one is given what it needs.
cat > "$dc/images/scripts/merge-devcontainer-json.mjs" <<'JS'
import { readFileSync, writeFileSync } from "node:fs";
const [, , , over, out] = process.argv;
const o = JSON.parse(readFileSync(over, "utf8"));
writeFileSync(out, JSON.stringify({ image: "template", ...o }) + "\n");
JS
echo '{"services":{"devcontainer":{"image":"template"}}}' > "$dc/docker-compose.yml"
echo '# initialize' > "$dc/hooks/lifecycle/initialize.sh"
echo '# from the template' > "$dc/hooks/lifecycle/initialize.local.sh"
echo '# helper' > "$dc/images/hooks/shared/helper.sh"
printf '{\n  "id": "go",\n  "version": "1.2.0"\n}\n' > "$dc/features/languages/go/devcontainer-feature.json"
echo '# install' > "$dc/features/languages/go/install.sh"
echo '{"a":1,"nested":{"x":1,"y":1}}' > "$t/.vscode/settings.json"
tar czf "$tmp/good.tar.gz" -C "$tmp/src" "${t##*/}"
mkdir -p "$tmp/empty/top"; tar czf "$tmp/empty.tar.gz" -C "$tmp/empty" top

infra="$tmp/infra/kodflow-infrastructure-template-1234567"
mkdir -p "$infra/docs"; echo x > "$infra/docs/x.md"
tar czf "$tmp/infra-empty.tar.gz" -C "$tmp/infra" "${infra##*/}"

# --- the fakes --------------------------------------------------------------
bin="$tmp/bin"; mkdir -p "$bin"
cat > "$bin/curl" <<'SH'
#!/bin/bash
dest="" timed="$*"
while [ $# -gt 0 ]; do
    case "$1" in -o) dest="$2"; shift ;; https://*) url="$1" ;; esac
    shift
done
# a registry call without a time limit would hang: no answer here
case "$url $timed" in *ghcr.io*--max-time*) ;; *ghcr.io*) exit 28 ;; esac
case "$url" in
    *ghcr.io/token*) [ -n "${FAKE_TAGS:-}" ] && printf '{"token":"t"}'; exit 0 ;;
    *ghcr.io/v2*) printf '{"tags":[%s]}' "$FAKE_TAGS"; exit 0 ;;
    *infrastructure-template*) http="${FAKE_INFRA_HTTP:-200}" tar="$FAKE_INFRA" ;;
    *) http="${FAKE_HTTP:-200}" tar="$FAKE_TARBALL" ;;
esac
echo "$url" >> "$FAKE_LOG"
[ "$http" = 200 ] && cp "$tar" "$dest"
printf '%s' "$http"
SH
cat > "$bin/claude" <<'SH'
#!/bin/bash
echo "$*" >> "$FAKE_LOG"
[ "$1 $2" = "plugin list" ] && printf '%s' "${FAKE_PLUGINS-[]}"
[ -n "${FAKE_FAIL:-}" ] && case "$*" in *"$FAKE_FAIL"*) exit 1 ;; esac
exit 0
SH
# The compose files of this suite are JSON, which is YAML: jq answers for yq.
cat > "$bin/yq" <<'SH'
#!/bin/bash
[ "${FAKE_YQ:-ok}" = ok ] || exit 1
if [ "$1" = "-i" ]; then
    file="${2#*load(\"}"; file="${file%\")}"
    jq --slurpfile o "$file" '. * $o[0]' "$3" > "$3.new" && mv "$3.new" "$3"
else
    [ "$1" != -o=json ] || shift
    jq "$1" "$2"
fi
SH
printf '#!/bin/bash\necho "docker $*" >> "$FAKE_LOG"\nexit "${FAKE_DOCKER:-1}"\n' > "$bin/docker"
chmod +x "$bin"/*

n=0
box() { # a new HOME (h) and project (p)
    n=$((n + 1))
    h="$tmp/home $n"; p="$tmp/project $n"
    mkdir -p "$h/.claude/docs/creational" "$h/.claude/docs/learned" "$h/notes" "$p"
}
run() { # [VAR=value...] [option...] -> $out, $rc
    local vars=() opts=() a
    for a in "$@"; do case "$a" in [A-Z]*=*) vars+=("$a") ;; *) opts+=("$a") ;; esac; done
    out="$(cd "$p" && env -u DEVCONTAINER -u CLAUDE_CONFIG_DIR -u FEATURES_MANIFEST HOME="$h" PATH="${path:-$bin:$PATH}" \
        FAKE_TARBALL="$tmp/good.tar.gz" FAKE_INFRA="$tmp/infra-empty.tar.gz" FAKE_LOG="$h/calls.log" \
        ${vars[@]+"${vars[@]}"} "$RUN" "$SCRIPT" ${opts[@]+"${opts[@]}"} 2>&1)"
    rc=$?
}
sum() { cksum < "$1"; }
# every file of a folder, with its content: nothing may change under it
state() { find "$@" -type f ! -name calls.log -exec cksum {} + | sort; }

# --- (a) ~/.claude: the user's files are kept, the documents are refreshed ----
box
printf '{\n  // my comment\n  "model": "opus"\n}\n' > "$h/dot.json"
ln -s "$h/dot.json" "$h/.claude/settings.json"
echo '{"mcpServers":{"codacy":{"command":"x"},"mine":{"command":"y"}}}' > "$h/.claude/mcp.json"
mkdir -p "$p/.taskmaster" "$h/.claude/commands" "$h/.claude/scripts" "$h/.claude/templates/project"
echo tasks > "$p/.taskmaster/t.json"; echo mine > "$h/.claude/commands/mine.md"
echo 'echo mine' > "$h/.claude/scripts/lint.sh"
echo '# my template' > "$h/.claude/templates/project/t.md"
D="$h/.claude/docs"
doc old 2026-01-01 mine > "$D/creational/old.md"
doc newer 2026-09-01 mine > "$D/creational/newer.md"
echo '# my readme' > "$D/README.md"
echo '# same' > "$D/CLAUDE.md"
echo '# tool of an older template' > "$D/reindex.py"
printf '# My note\n\ntext\n' > "$h/notes/n.md"; printf '# Second\n' > "$D/learned/real.md"
ln -s "$h/notes/n.md" "$D/learned/n.md"
ln -s ../../../notes/n.md "$D/learned/rel.md"
s_dot="$(sum "$h/dot.json")"; s_mcp="$(sum "$h/.claude/mcp.json")"; s_note="$(sum "$h/notes/n.md")"
s_newer="$(sum "$D/creational/newer.md")"
before="$(state "$h" "$p")"
run --check --target home
check "(a) --check: exit" "10" "$rc"
check "(a) --check writes nothing" "$before" "$(state "$h" "$p")"
has "(a) --check: one line per component" "hooks | local-changes | 2 files"
has "(a) --check: docs" "docs | local-changes | 4 files"
has "(a) --check: a newer document is named" "newer here, kept: docs/creational/newer.md"
run --target home
check "(a) exit" "0" "$rc"
has "(a) complete" "✓ Update complete: home"
check "(a) settings.json content" "$s_dot" "$(sum "$h/dot.json")"
check "(a) settings.json still a link" "yes" "$([ -L "$h/.claude/settings.json" ] && echo yes)"
check "(a) mcp.json" "$s_mcp" "$(sum "$h/.claude/mcp.json")"
has "(a) retired server is listed" "MCP server codacy"
check "(a) .taskmaster" "tasks" "$(cat "$p/.taskmaster/t.json")"
check "(a) commands" "mine" "$(cat "$h/.claude/commands/mine.md")"
check "(a) quality script of the user kept" "echo mine" "$(cat "$h/.claude/scripts/lint.sh")"
has "(a) and named" "changed here: scripts/lint.sh"
check "(a) absent quality script added" "echo new" "$(cat "$h/.claude/scripts/test.sh")"
check "(a) template of the user kept" "# my template" "$(cat "$h/.claude/templates/project/t.md")"
has "(a) and named" "changed here: templates/project/t.md"
check "(a) linked note unchanged" "$s_note" "$(sum "$h/notes/n.md")"
has "(a) index rebuilt, relative link included" "✓ docs index rebuilt"
check "(a) linked notes indexed" "2" "$(jq '[.docs[] | select(. == "learned/n.md" or . == "learned/rel.md")] | length' "$D/INDEX.json")"
check "(a) index names the real folder" "$D" "$(jq -r .root "$D/INDEX.json")"
check "(a) template's learned/ not copied" "no" "$([ -e "$D/learned/theirs.md" ] && echo yes || echo no)"
check "(a) newer document kept" "$s_newer" "$(sum "$D/creational/newer.md")"
check "(a) older document this script never wrote: kept" "mine" "$(tail -1 "$D/creational/old.md")"
has "(a) and named" "docs/creational/old.md"
check "(a) absent document added" "template" "$(tail -1 "$D/creational/absent.md")"
check "(a) undated document kept" "# my readme" "$(cat "$D/README.md")"
has "(a) undated document named, the names in order" "changed here: docs/README.md, docs/creational/old.md, docs/reindex.py"
check "(a) a reindex.py of the user is kept" "# tool of an older template" "$(cat "$D/reindex.py")"
check "(a) version stamped from the tarball" "abcdef1" "$(jq -r .commit "$h/.claude/.template-version")"
# What the script wrote and nobody changed follows the template; the rest stays.
cp -R "$t" "$tmp/kodflow-devcontainer-template-abcdef2"; t2="$tmp/kodflow-devcontainer-template-abcdef2"
echo 'echo newer' | tee "$t2/.devcontainer/images/.claude/scripts/lint.sh" > "$t2/.devcontainer/images/.claude/scripts/test.sh"
run --target home --source "$t2"
check "(a) untouched script refreshed" "echo newer" "$(cat "$h/.claude/scripts/test.sh")"
check "(a) changed script still kept" "echo mine" "$(cat "$h/.claude/scripts/lint.sh")"
run --target home --source "$t2" --component hooks --replace hooks
check "(a) --replace takes the template's" "echo newer" "$(cat "$h/.claude/scripts/lint.sh")"
check "(a) and only for the component named" "# my template" "$(cat "$h/.claude/templates/project/t.md")"
check "(a) the replaced file was copied first" "echo mine" "$(cat "$h/.claude/backups"/update-*/scripts/lint.sh)"
has "(a) and the folder is said" "replaced files were copied first to $h/.claude/backups/update-"
check "(a) only what was replaced is copied" "1" "$(find "$h/.claude/backups" -type f | wc -l | tr -d ' ')"
rm -r "$h/.claude/backups"; echo busy > "$h/.claude/backups"; echo 'echo mine again' > "$h/.claude/scripts/lint.sh"
run --target home --source "$t2" --component hooks --replace hooks
check "(a) no copy, no replacement" "echo mine again" "$(cat "$h/.claude/scripts/lint.sh")"
check "(a) and it is a failure" "1" "$rc"

# --- (a2) documents that this script wrote, then a later template -------------
box; D="$h/.claude/docs"
run --target home
cp -R "$t" "$tmp/kodflow-devcontainer-template-abcdef3"; t3="$tmp/kodflow-devcontainer-template-abcdef3"
for d in old newer absent; do doc "$d" 2026-07-01 later > "$t3/.devcontainer/images/.claude/docs/creational/$d.md"; done
echo 'MY OWN NOTE' >> "$D/creational/old.md"
doc newer 2026-12-20 'MY RESEARCH' > "$D/creational/newer.md"
run --check --target home --source "$t3" --component docs
has "(a2) an edited document is announced" "docs | local-changes | 2 files"
run --target home --source "$t3" --component docs
check "(a2) an edited document with an old date is kept" "MY OWN NOTE" "$(tail -1 "$D/creational/old.md")"
has "(a2) and named" "changed here: docs/creational/old.md"
check "(a2) one nobody changed is refreshed" "later" "$(tail -1 "$D/creational/absent.md")"
run --target home --source "$t3" --component docs --replace docs
check "(a2) --replace takes the template's" "later" "$(tail -1 "$D/creational/old.md")"
check "(a2) never over a later date" "MY RESEARCH" "$(tail -1 "$D/creational/newer.md")"
has "(a2) and says so" "newer here, kept: docs/creational/newer.md"
sed 's/^title:.*/title: "rewritten by reindex"/' "$D/creational/absent.md" > "$tmp/a" && cat "$tmp/a" > "$D/creational/absent.md"
run --check --target home --source "$t3" --component docs
check "(a2) a frontmatter that reindex.py rewrote is no change" "0" "$rc"

# --- (a3) read-only files and a full disk -------------------------------------
if [ "$(id -u)" -ne 0 ]; then
    box; D="$h/.claude/docs"; mkdir -p "$p/.devcontainer" "$p/.vscode"
    run --target all
    chmod 444 "$D/creational/old.md" "$p/.devcontainer/Dockerfile"
    echo 'FROM later' > "$t3/.devcontainer/Dockerfile"
    echo '{"a":2}' > "$p/real.json"; chmod 444 "$p/real.json"; rm "$p/.vscode/settings.json"; ln -s ../real.json "$p/.vscode/settings.json"
    run --target all --source "$t3" --replace docs,dockerfile,vscode
    check "(a3) a read-only document stays" "template" "$(tail -1 "$D/creational/old.md")"
    has "(a3) and is named" "read-only, kept: docs/creational/old.md"
    check "(a3) a read-only Dockerfile stays, with its mode" "FROM scratch 1" "$(cat "$p/.devcontainer/Dockerfile") $(find "$p/.devcontainer/Dockerfile" -perm 444 | wc -l | tr -d ' ')"
    run --component vscode
    check "(a3) a link to a read-only file stays" '{"a":2} yes' "$(cat "$p/real.json") $([ -L "$p/.vscode/settings.json" ] && echo yes)"
    has "(a3) and is named" "read-only, kept: .vscode/settings.json"
    # A cp that writes half of a file and fails, like a full disk
    mkdir -p "$tmp/full"; printf '#!/bin/bash\n[ "$1" = -p ] && exec /bin/cp "$@"\nfor to in "$@"; do :; done\nprintf half > "$to"; exit 1\n' > "$tmp/full/cp"; chmod +x "$tmp/full/cp"
    chmod 644 "$p/real.json"
    path="$tmp/full:$bin:$PATH" run --component vscode --source "$t"
    path=""
    check "(a3) a failed write leaves the file whole" '1 {"a":2}' "$rc $(cat "$p/real.json")"
    check "(a3) and nothing beside it" "0" "$(find "$p" -name '*.kf-new*' | wc -l | tr -d ' ')"
    run --component vscode --source "$t"
    check "(a3) a good one goes through the link" "2 yes" "$(jq .a "$p/real.json") $([ -L "$p/.vscode/settings.json" ] && echo yes)"
fi

# --- (a4) links that leave the project ----------------------------------------
box; mkdir -p "$p/.devcontainer/images/.claude"
ln -s "$h/.claude/docs" "$p/.devcontainer/images/.claude/docs"
echo 'FROM mine' > "$h/shared"; ln -s "$h/shared" "$p/.devcontainer/Dockerfile"
before="$(state "$h")"
run --component docs,dockerfile --replace dockerfile
check "(a4) nothing is written behind the links" "$before" "$(state "$h")"
has "(a4) the folder is named" ".devcontainer/images/.claude/docs is a link to"
has "(a4) the file too" ".devcontainer/Dockerfile is a link to"
check "(a4) exit" "1" "$rc"

# the files that the script itself generates follow no link either
box; D="$p/.devcontainer/images/.claude/docs"; mkdir -p "$D"
for f in index json version files; do echo "mine $f" > "$h/$f"; done
ln -s "$h/json" "$D/INDEX.json"; ln -s "$h/version" "$p/.devcontainer/.template-version"
before="$(state "$h")"
run --target project
check "(a4) the index and the version are not written behind a link" "$before" "$(state "$h")"
has "(a4) the index is said" "index not rebuilt, a link takes INDEX.json out of the project"
has "(a4) the version is said" ".template-version is a link out of the project"
check "(a4) exit, version" "1" "$rc"
rm "$D/INDEX.json" "$p/.devcontainer/.template-version" "$p/.devcontainer/.template-files" 2>/dev/null
ln -s "$h/index" "$D/INDEX.md"; ln -s "$h/files" "$p/.devcontainer/.template-files"
echo changed > "$D/creational/old.md"
run --target project --replace docs
check "(a4) nor the other index and the checksums" "$before" "$(state "$h")"
check "(a4) exit, checksums" "1" "$rc"
box; mkdir -p "$p/ansible"; echo mine > "$h/v"; ln -s "$h/v" "$p/.infra-template-version"
mkdir -p "$tmp/infra2/k-1234567/ansible"; echo x > "$tmp/infra2/k-1234567/ansible/x.yml"
run --source "$t" --infra-source "$tmp/infra2/k-1234567"
check "(a4) nor the infrastructure version" "1 mine" "$rc $(cat "$h/v")"

# --- (a5) in a repository, --replace needs what git holds ---------------------
box; mkdir -p "$p/.devcontainer"; echo 'FROM mine' > "$p/.devcontainer/Dockerfile"
gp() { git -C "$p" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@" >/dev/null 2>&1; }
gp init; gp add -A; gp commit -m one
echo 'FROM not-committed' > "$p/.devcontainer/Dockerfile"
run --component dockerfile --replace dockerfile
check "(a5) uncommitted changes are kept" "FROM not-committed" "$(cat "$p/.devcontainer/Dockerfile")"
has "(a5) and named" "not committed, kept (commit it, then --replace): .devcontainer/Dockerfile"
gp commit -am two
run --component dockerfile --replace dockerfile
check "(a5) once committed, replaced" "FROM scratch" "$(cat "$p/.devcontainer/Dockerfile")"
check "(a5) without a copy" "no" "$([ -e "$p/.devcontainer/backups" ] && echo yes || echo no)"

# --- (b) the download fails, or brings nothing -------------------------------
box
mkdir -p "$p/.devcontainer"
echo '{}' > "$h/.claude/settings.json"
before="$(state "$h" "$p")"
run FAKE_HTTP=503 --target all
check "(b) 503: exit" "1" "$rc"
has "(b) 503: said" "Update incomplete: download of kodflow/devcontainer-template"
hasnt "(b) 503: no success" "✓ Update complete"
check "(b) 503: nothing written" "$before" "$(state "$h" "$p")"
run FAKE_HTTP=503 --check
check "(b) 503: --check fails too" "1" "$rc"
run FAKE_TARBALL="$tmp/empty.tar.gz" --target all
check "(b) empty: exit" "1" "$rc"
has "(b) empty: said" "holds no .devcontainer/"
hasnt "(b) empty: no success" "✓ Update complete"
check "(b) empty: nothing written" "$before" "$(state "$h" "$p")"

# --- (c) a target that cannot be written (root ignores modes) ----------------
if [ "$(id -u)" -ne 0 ]; then
    box
    mkdir -p "$h/.claude/scripts"; chmod 555 "$h/.claude/scripts"
    run --target home
    chmod 755 "$h/.claude/scripts"
    check "(c) exit" "1" "$rc"
    has "(c) component named" "✗ hooks: 2 file(s) could not be written"
    has "(c) final line" "Update incomplete: hooks (home)"
    hasnt "(c) no success" "✓ Update complete"
    check "(c) version not stamped" "no" "$([ -e "$h/.claude/.template-version" ] && echo yes || echo no)"
    for f in INDEX.json INDEX.md; do
        box
        # Every document is there already: only the index is left to write.
        cp -R "$img/docs/." "$h/.claude/docs/"
        echo old > "$h/.claude/docs/INDEX.json"; echo old > "$h/.claude/docs/INDEX.md"
        chmod 444 "$h/.claude/docs/$f"; chmod 555 "$h/.claude/docs"
        run --target home
        chmod 755 "$h/.claude/docs"
        check "(c) $f: exit" "1" "$rc"
        has "(c) $f: named" "Update incomplete: docs index (home)"
        check "(c) $f: version not stamped" "no" "$([ -e "$h/.claude/.template-version" ] && echo yes || echo no)"
    done
else
    echo "skip (c): root ignores file modes"
    [ -z "${CI:-}" ] || exit 1
fi

# --- (d) plugins: only what is known is said ---------------------------------
box
run FAKE_PLUGINS=
check "(d) empty answer: exit" "1" "$rc"
has "(d) empty answer: final line" "Update incomplete: plugins (the list could not be read)"
hasnt "(d) empty answer is not 'none enabled'" "none enabled"
run FAKE_PLUGINS= --target home
check "(d) empty answer: version still stamped" "abcdef1" "$(jq -r .commit "$h/.claude/.template-version")"
run FAKE_PLUGINS='[]'
has "(d) no plugin" "none enabled"
check "(d) no plugin: exit" "0" "$rc"
run FAKE_PLUGINS='[{"id":"a@kodflow","enabled":true},{"id":"b@kodflow","enabled":false},{"id":"c@other","enabled":true}]'
has "(d) one refreshed" "✓ plugins (1 refreshed)"
two='[{"id":"a@kodflow","enabled":true},{"id":"b@kodflow","enabled":true}]'
run FAKE_PLUGINS="$two" FAKE_FAIL="plugin update b@kodflow"
check "(d) one plugin fails: exit" "1" "$rc"
has "(d) one plugin fails: final line" "Update incomplete: plugins: b@kodflow"
run FAKE_PLUGINS="$two" FAKE_FAIL="marketplace update"
has "(d) marketplace fails: final line" "Update incomplete: plugins: marketplace"
: > "$h/calls.log"
run FAKE_PLUGINS="$two" --check --target home
check "(d) --check refreshes nothing" "0" "$(grep -c 'update' "$h/calls.log")"
check "(d) nothing installed" "0" "$(grep -c 'plugin install' "$h/calls.log")"
# A PATH without claude, and one without python3: warnings only.
mkdir -p "$tmp/few"
for d in $(printf '%s' "$PATH" | tr ':' ' '); do
    for f in "$d"/*; do
        b="${f##*/}"
        case "$b" in claude|python3|curl|yq|docker) continue ;; esac
        [ -x "$f" ] && [ ! -e "$tmp/few/$b" ] && ln -s "$f" "$tmp/few/$b"
    done
done
ln -s "$bin/curl" "$tmp/few/curl"
box
RUN="$(command -v "$RUN")"
path="$tmp/few" run --target home
check "(d) no claude, no python3: exit" "0" "$rc"
has "(d) no claude: a warning" "claude CLI absent"
has "(d) no python3: a warning" "python3 absent, index not rebuilt"
path=""

# --- (e) the project's own files, on a host as in a container ----------------
box
P="$p/.devcontainer"
mkdir -p "$P/hooks/lifecycle" "$p/.vscode"
echo '{"image":"mine","features":{"ghcr.io/kodflow/devcontainer-features/rust:1":{}}}' > "$P/devcontainer.json"
echo '{"services":{"devcontainer":{"image":"old"},"mine":{"image":"db"}},"volumes":{"data":{"k":1}},"networks":null,"name":"mine","secrets":{"pw":{"file":"x"}},"configs":{"c":{"file":"y"}},"x-common":{"a":1}}' > "$P/docker-compose.yml"
echo '# mine' > "$P/hooks/lifecycle/initialize.local.sh"
echo 'FROM mine' > "$P/Dockerfile"
echo '{"a":2,"nested":{"x":2},"b":3}' > "$p/.vscode/settings.json"
echo '{"mine":1}' > "$h/.claude/settings.json"
s_home="$(state "$h/.claude")"; s_dc="$(sum "$P/devcontainer.json")"; before="$(state "$h" "$p")"
run --check --target project
check "(e) --check: exit" "10" "$rc"
check "(e) --check writes nothing" "$before" "$(state "$h" "$p")"
has "(e) --check: devcontainer" "devcontainer | local-changes | 1 files"
has "(e) --check: absent" "settings | absent | 1 files"
has "(e) --check: a part the template lacks" "shared-utils: the template ships none"
run
check "(e) exit" "0" "$rc"
has "(e) complete" "✓ Update complete: project"
has "(e) ~/.claude: said" "/.claude: not updated"
check "(e) ~/.claude: untouched" "$s_home" "$(state "$h/.claude")"
check "(e) devcontainer.json kept" "$s_dc" "$(sum "$P/devcontainer.json")"
has "(e) its difference is printed" '+  "image": "template", /* block */'
has "(e) and how to keep it" "devcontainer.local.json (strict JSON"
check "(e) Dockerfile kept" "FROM mine" "$(cat "$P/Dockerfile")"
check "(e) *.local.sh kept" "# mine" "$(cat "$P/hooks/lifecycle/initialize.local.sh")"
check "(e) absent hook added" "# initialize" "$(cat "$P/hooks/lifecycle/initialize.sh")"
check "(e) shared helper added" "# helper" "$(cat "$P/images/hooks/shared/helper.sh")"
check "(e) feature added" "# install" "$(cat "$P/features/languages/go/install.sh")"
check "(e) the project's copy of settings.json" '{"from":"template"}' "$(cat "$P/images/.claude/settings.json")"
check "(e) vscode: the user's values win" '{"a":2,"nested":{"x":2,"y":1},"b":3}' "$(jq -c . "$p/.vscode/settings.json")"
check "(e) the index holds no path of this machine" ".devcontainer/images/.claude/docs" "$(jq -r .root "$P/images/.claude/docs/INDEX.json")"
check "(e) version stamped" "abcdef1" "$(jq -r .commit "$P/.template-version")"
run --replace compose,dockerfile
check "(e) compose: the devcontainer service is the template's" "template" "$(jq -r .services.devcontainer.image "$P/docker-compose.yml")"
check "(e) compose: the project's service stays" "db" "$(jq -r .services.mine.image "$P/docker-compose.yml")"
check "(e) compose: its volume too" "1" "$(jq -r .volumes.data.k "$P/docker-compose.yml")"
check "(e) compose: name, secrets, configs and x-* too" '["mine","x","y",1]' "$(jq -c '[.name, .secrets.pw.file, .configs.c.file, ."x-common".a]' "$P/docker-compose.yml")"
check "(e) compose: an empty key does not erase the template's" "true" "$(jq 'has("networks") | not' "$P/docker-compose.yml")"
check "(e) Dockerfile replaced on demand" "FROM scratch" "$(cat "$P/Dockerfile")"
echo '{"features":{"ghcr.io/kodflow/devcontainer-features/rust:1":{}}}' > "$P/devcontainer.local.json"
run --replace devcontainer
check "(e) devcontainer.local.json is merged" '["ghcr.io/kodflow/devcontainer-features/rust:1"]' "$(jq -c '.features | keys' "$P/devcontainer.json")"
run --check --target project
check "(e) up to date afterwards" "0" "$rc"
has "(e) and said" "Up to date: project"
echo '{ broken' > "$P/devcontainer.local.json"
s_dc="$(sum "$P/devcontainer.json")"
run
check "(e) unreadable devcontainer.local.json: exit" "1" "$rc"
check "(e) unreadable devcontainer.local.json: file kept" "$s_dc" "$(sum "$P/devcontainer.json")"
rm "$P/devcontainer.local.json"
echo '{"services":{"mine":{}}}' > "$P/docker-compose.yml"
run FAKE_YQ=broken --replace compose
check "(e) failed compose merge: exit" "1" "$rc"
has "(e) failed compose merge: said" "docker-compose.yml cannot be merged, file kept"
check "(e) failed compose merge: file kept" '{"services":{"mine":{}}}' "$(cat "$P/docker-compose.yml")"
# a volume or a network that both define: the project's value stays, and is said
cp "$dc/docker-compose.yml" "$tmp/compose.json"
echo '{"services":{"devcontainer":{"image":"template"}},"volumes":{"cache":{"name":"a"}},"networks":{"n":{"driver":"x"}}}' > "$dc/docker-compose.yml"
echo '{"services":{"devcontainer":{"image":"old"},"mine":{"image":"db"}},"volumes":{"own":{"name":"o"}}}' > "$P/docker-compose.yml"
run --component compose --source "$t" --replace compose
hasnt "(e) compose: nothing differs from the template" "not the template's value"
run --check --component compose --source "$t"
check "(e) compose: up to date" "0" "$rc"
echo '{"services":{"devcontainer":{"image":"new"}},"volumes":{"cache":{"name":"b"}},"networks":{"n":{"driver":"x"}}}' > "$dc/docker-compose.yml"
run --component compose --source "$t"
has "(e) compose: a volume the template changed is named" "kept: volumes.cache. To take"
check "(e) compose: its value stays, the service is refreshed" '["a","o","new","db"]' \
    "$(jq -c '[.volumes.cache.name, .volumes.own.name, .services.devcontainer.image, .services.mine.image]' "$P/docker-compose.yml")"
run --check --component compose --source "$t"
check "(e) compose: said again by --check" "10" "$rc"
jq 'del(.volumes.cache)' "$P/docker-compose.yml" > "$tmp/j" && cat "$tmp/j" > "$P/docker-compose.yml"
run --component compose --source "$t" --replace compose
check "(e) compose: deleted here, the template's value comes" '["b","o"]' "$(jq -c '[.volumes.cache.name, .volumes.own.name]' "$P/docker-compose.yml")"
for text in 'x-c: &c\n  a: 1\nservices:\n  mine:\n    <<: *c' 'services:\n  mine: {<<: [*c]}' 'x-l:\n  - &c a'; do
    printf "$text\n" > "$P/docker-compose.yml"; s_dc="$(sum "$P/docker-compose.yml")"
    run --component compose --source "$t" --replace compose
    check "(e) compose: a file with anchors is kept" "0 $s_dc" "$rc $(sum "$P/docker-compose.yml")"
    has "(e) compose: and said" "the file holds YAML anchors"
done
printf '# not one: &a\nservices:\n  mine:\n    command: "a && b *.txt"\n' > "$P/docker-compose.yml"
run --component compose --source "$t" --replace compose
hasnt "(e) compose: no anchor in a command or a comment" "YAML anchors"
cat "$tmp/compose.json" > "$dc/docker-compose.yml"; rm "$P/docker-compose.yml"
# a file with comments cannot be merged by jq: kept
printf '{\n  // mine\n  "a": 2\n}\n' > "$p/.vscode/settings.json"; s_vs="$(sum "$p/.vscode/settings.json")"
run --component vscode
check "(e) vscode with comments kept" "$s_vs" "$(sum "$p/.vscode/settings.json")"
# files of the project that were deleted on purpose
rm "$P/features/languages/go/install.sh"
run --check --component features
has "(e) a deleted file is named" "removed here, will be added back: .devcontainer/features/languages/go/install.sh"
run --component features
has "(e) and named when it is added back" "removed here, added back: .devcontainer/features/languages/go/install.sh"
# from a subfolder of the repository
git -C "$p" init -q; mkdir -p "$p/sub"; q="$p"; p="$p/sub"
run --check --target project
has "(e) a subfolder finds the project" "Project $(cd "$q" && pwd -P)"
# what the image shipped is not a local change
p="$q"; echo '# older' > "$P/features/languages/go/install.sh"; rm "$P/.template-files"
printf '{"files":{},"previous_hashes":{"languages/go/install.sh":["sha256:%s"]}}' \
    "$( (sha256sum "$P/features/languages/go/install.sh" 2>/dev/null || shasum -a 256 "$P/features/languages/go/install.sh") | awk '{print $1}')" > "$tmp/manifest.json"
run --component features
check "(e) an unknown feature file is kept" "# older" "$(cat "$P/features/languages/go/install.sh")"
run --component features FEATURES_MANIFEST="$tmp/manifest.json"
check "(e) one the image shipped is refreshed" "# install" "$(cat "$P/features/languages/go/install.sh")"

# --- (f) no .devcontainer: nothing is claimed --------------------------------
box
run
check "(f) exit" "0" "$rc"
has "(f) said" "no devcontainer to update"
hasnt "(f) no success" "✓ Update complete"
check "(f) nothing downloaded" "0" "$(grep -c '^https' "$h/calls.log")"

# --- (g) options --------------------------------------------------------------
box; mkdir -p "$p/.devcontainer"
run --component hook
check "(g) unknown component: exit" "1" "$rc"
has "(g) unknown component: the list" "unknown component: hook. Components: plugins hooks"
run --nope
check "(g) unknown option: exit" "1" "$rc"
run --component dockerfile,p10k
check "(g) --component writes that one" "FROM scratch" "$(cat "$p/.devcontainer/Dockerfile")"
check "(g) and no other" "Dockerfile" "$(find "$p/.devcontainer" -type f ! -name .template-files -exec basename {} \;)"
hasnt "(g) nor the plugins" "plugins"
has "(g) the version is not stamped" ".template-version not written: only some components"
run --check --component dockerfile --target project
check "(g) one component, up to date" "0" "$rc"
out="$(cd "$p" && env -u DEVCONTAINER HOME="$h" PATH="$bin:$PATH" FAKE_LOG="$h/calls.log" "$RUN" "$SCRIPT" --check --json --component dockerfile --target project --source "$t" 2>/dev/null)"
check "(g) --json" "dockerfile same 0" "$(printf '%s' "$out" | jq -r '.components[] | "\(.name) \(.state) \(.files)"')"

cp "$dc/devcontainer.json" "$p/.devcontainer/"
run --check --fix-features FAKE_DOCKER=0 REBUILD_REQUEST_FILE="$h/request.json" FAKE_TAGS='"1.2.0"'
check "(g) --check with --fix-features is refused" "1" "$rc"
has "(g) and said" "--check writes nothing, --fix-features writes"
check "(g) before any work" "no 0" "$([ -e "$h/request.json" ] && echo yes || echo no) $(grep -c prune "$h/calls.log")"
mkdir -p "$p/.devcontainer/features/languages/go"
many="$tmp/many/k-abcdef1"; mkdir -p "$many/.devcontainer/features/x" "$p/.devcontainer/features/x"
for f in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25; do
    echo a > "$many/.devcontainer/features/x/$f"; echo b > "$p/.devcontainer/features/x/$f"
done
run --check --component features --target project --source "$many"
has "(g) every kept file is named" "features/x/25"

# --- (h) the infrastructure profile -------------------------------------------
box; mkdir -p "$p/ansible"
run
check "(h) empty template: exit" "0" "$rc"
has "(h) empty template: said" "infrastructure-template ships no component, nothing to sync"
check "(h) empty template: nothing written" "" "$(find "$p" -type f)"
run FAKE_INFRA_HTTP=503
check "(h) 503: exit" "1" "$rc"
check "(h) 503: nothing written" "" "$(find "$p" -type f)"
mkdir -p "$infra/ansible/inventory/group_vars" "$infra/ansible/docs" "$infra/ansible/roles" "$infra/stacks" "$infra/modules/a" "$infra/tests"
for f in ansible/inventory/hosts.yml ansible/inventory/group_vars/all.yml ansible/docs/x.md stacks/.env.prod stacks/.env \
         stacks/terragrunt.hcl modules/a/README.md ansible/roles/r.yml modules/a/main.tf; do echo template > "$infra/$f"; done
mkdir -p "$p/stacks"; echo mine > "$p/stacks/.env.prod"; echo mine > "$p/ansible/mine.yml"
run --source "$t" --infra-source "$infra"
check "(h) exit" "0" "$rc"
check "(h) only the unprotected files" "ansible/mine.yml ansible/roles/r.yml modules/a/main.tf stacks/.env.prod" \
    "$(cd "$p" && find ansible modules stacks -type f | sort | tr '\n' ' ' | sed 's/ $//')"
check "(h) .env.prod kept" "mine" "$(cat "$p/stacks/.env.prod")"
for f in ansible/inventory/hosts.yml ansible/inventory/group_vars/all.yml ansible/docs/x.md stacks/.env stacks/terragrunt.hcl modules/a/README.md; do
    has "(h) reported, not created: $f" "$f"
done
check "(h) version stamped" "1234567" "$(jq -r .commit "$p/.infra-template-version")"
echo mine > "$p/modules/a/main.tf"
run --source "$t" --infra-source "$infra" --component modules
check "(h) a changed module is kept" "mine" "$(cat "$p/modules/a/main.tf")"

# --- (i) the published features -----------------------------------------------
box; mkdir -p "$p/.devcontainer"; cp "$dc/devcontainer.json" "$p/.devcontainer/"
run --check --target project FAKE_TAGS='"1","latest","1.2.0","1.0.9"'
has "(i) floating tag, published: fresh" "1 fresh, 0 unknown"
run --check --target project FAKE_TAGS='"1","1.1.10","1.1.9"'
has "(i) floating tag, not published yet: stale" "devcontainer-features/go: published 1.1.10, template 1.2.0"
run --check --target project
has "(i) no answer from the registry: counted" "0 fresh, 1 unknown"
echo '{ "features": ' > "$p/.devcontainer/devcontainer.json"
run --check --target project
has "(i) an unreadable file is said" "devcontainer.json cannot be read"
cp "$dc/devcontainer.json" "$p/.devcontainer/"
sed 's/go:1"/go@sha256:abc"/' "$dc/devcontainer.json" > "$p/.devcontainer/devcontainer.json"
run --check --target project FAKE_TAGS='"1.2.0"'
has "(i) a digest is no part of the name" "1 fresh, 0 unknown"
sed 's/go:1"/gone@sha256:abc"/' "$dc/devcontainer.json" > "$p/.devcontainer/devcontainer.json"
run --check --target project FAKE_TAGS='"1.2.0"'
has "(i) and is shown as it is written" "features/gone@sha256:abc is not in the template"
cp "$dc/devcontainer.json" "$p/.devcontainer/"
run --fix-features FAKE_TAGS='"1.2.0"'
check "(i) caches: no docker daemon is an error" "1" "$rc"
check "(i) caches: nothing pruned" "0" "$(grep -c prune "$h/calls.log")"
# The caches of the user go, the features of a home folder that is a project stay.
mkdir -p "$h/.devcontainer/features/x" "$h/.cache/devcontainer-cli/features/x"
run --fix-features FAKE_DOCKER=0 REBUILD_REQUEST_FILE="$h/request.json" FAKE_TAGS='"1.2.0"'
check "(i) caches: emptied" "0 no no" "$rc $([ -e "$h/.devcontainer/features" ] && echo yes || echo no) $([ -e "$h/.cache/devcontainer-cli/features" ] && echo yes || echo no)"
check "(i) caches: the request is written" "rebuild_no_cache" "$(jq -r .action "$h/request.json")"
mkdir -p "$h/.devcontainer/features/mine"; cp "$dc/devcontainer.json" "$h/.devcontainer/"; p="$h"
run --fix-features FAKE_DOCKER=0 REBUILD_REQUEST_FILE="$h/request.json" FAKE_TAGS='"1.2.0"'
check "(i) caches: a home that is a project keeps its features" "0 yes" "$rc $([ -e "$h/.devcontainer/features/mine" ] && echo yes || echo no)"

# The template repository itself: its files are left alone, a forgotten bump is found.
box; rm -rf "$p"; cp -R "$t" "$p"
g() { git -C "$p" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@" >/dev/null 2>&1; }
g init; g remote add origin https://github.com/kodflow/devcontainer-template.git; g add -A; g commit -m one
json="$p/.devcontainer/features/languages/go/devcontainer-feature.json"
sed 's/1\.2\.0/1.2.1/' "$json" > "$tmp/j" && cat "$tmp/j" > "$json"; g commit -am bump
run --check --target project FAKE_TAGS='"1.2.1"'
check "(i) template: nothing compared" "0" "$rc"
has "(i) template: said" "this repository is the template"
has "(i) template: bumped, fresh" "1 fresh, 0 unknown"
echo '# changed' >> "$p/.devcontainer/features/languages/go/install.sh"; g commit -am change
run --check --target project FAKE_TAGS='"1.2.1"'
has "(i) template: forgotten bump" "go changed since version 1.2.1"
run --check --target project FAKE_TAGS='"1.2.0"'
has "(i) template: that version is not published yet" "1 fresh, 0 unknown"
# the version line is written again with the same value, a commit breaks the file and the next one repairs it
sed 's/  "version"/      "version"/; s/"go",/"go", "options": {},/' "$json" > "$tmp/j" && cat "$tmp/j" > "$json"; g commit -am options
cp "$json" "$tmp/j"; echo '{ broken' > "$json"; g commit -am broken; cat "$tmp/j" > "$json"; g commit -am repaired
run --check --target project FAKE_TAGS='"1.2.1"'
has "(i) template: a line moved is no bump" "go changed since version 1.2.1"
echo '{ broken' > "$json"
run --check --target project FAKE_TAGS='"1.2.1"'
has "(i) template: a version that cannot be read is unknown" "0 fresh, 1 unknown"
cat "$tmp/j" > "$json"
# a shallow clone, then a copy without git: nothing says that it is fresh
q="$p"; p="$tmp/shallow"
git clone -q --depth 1 "file://$q" "$p" 2>/dev/null; g remote set-url origin https://github.com/kodflow/devcontainer-template.git
run --check --target project FAKE_TAGS='"1.2.1"'
has "(i) template: a shallow clone is unknown" "0 fresh, 1 unknown"
run --fix-features FAKE_TAGS='"1.2.1"'
has "(i) template: and said by --fix-features" "or registry not reached): go"
p="$q"
rm -rf "$tmp/plain"; mkdir "$tmp/plain"; cp -R "$p/.devcontainer" "$tmp/plain/"
out="$(cd "$tmp/plain" && PATH="$bin:$PATH" bash "$SHARED/update-feature-scan.sh" --mode template --template-root "$tmp/plain")"
has "(i) template: no history is unknown" "|1.2.1|unknown"
# a bump that cannot be staged, or written, leaves the file as it was
s_dc="$(sum "$json")"; : > "$p/.git/index.lock"
run --fix-features FAKE_TAGS='"1.2.1"'
check "(i) template: not staged, exit" "1" "$rc"
has "(i) template: not staged, said" "go|1.2.1|?|not-written"
check "(i) template: not staged, the file is as it was" "$s_dc" "$(sum "$json")"
rm "$p/.git/index.lock"
if [ "$(id -u)" != 0 ]; then
    chmod a-w "$(dirname "$json")"
    run --fix-features FAKE_TAGS='"1.2.1"'
    chmod u+w "$(dirname "$json")"
    check "(i) template: not written, the file is as it was" "1 $s_dc" "$rc $(sum "$json")"
fi
check "(i) template: no file is left over" "2" "$(find "$(dirname "$json")" -type f | wc -l | tr -d ' ')"
run --fix-features FAKE_TAGS='"1.2.1"'
check "(i) template: bump, exit" "0" "$rc"
has "(i) template: bump, said" "go|1.2.1|1.2.2|patch"
check "(i) template: bump staged" "${json#"$p"/}" "$(git -C "$p" diff --cached --name-only)"

# The commit a version stands since: it holds that version, and no parent did.
last_bumps() { # -> what the two scripts say of the feature of $p
    out="$(cd "$p" && PATH="$bin:$PATH" HOME="$h" FAKE_LOG="$h/calls.log" FAKE_TAGS="$1" \
        "$RUN" "$SHARED/update-feature-scan.sh" --mode template --template-root "$p"
        cd "$p" && printf 'go\n' | HOME="$h" "$RUN" "$SHARED/update-feature-bump.sh" 2>&1)"
}
feature() { # VERSION [LINE]: far enough apart for the two to merge
    printf '{\n  "id": "go",\n  "version": "%s",\n  "name": "Go",\n  "description": "Go",\n  "documentationURL": "x",\n%s  "keywords": []\n}\n' "$1" "${2:+  $2
}" > "$json"
}
at() { GIT_AUTHOR_DATE="2026-01-0$1T00:00:00Z" GIT_COMMITTER_DATE="2026-01-0$1T00:00:00Z" g "${@:2}"; }
history() { # NAME: a repository whose first commit holds version 1.0.0
    p="$tmp/$1"; json="$p/.devcontainer/features/languages/go/devcontainer-feature.json"
    mkdir -p "$(dirname "$json")"; cp "$dc/devcontainer.json" "$p/.devcontainer/"
    echo : > "$(dirname "$json")/install.sh"; feature 1.0.0
    g init; g checkout -b trunk; g add -A; at 1 commit -m one
}
options='"options": {},'
# a branch cut before the bump adds an option, whichever side is merged into the other
for into in trunk side; do
    history "into-$into"; g checkout -b side; g checkout trunk
    feature 2.0.0; at 2 commit -am bump
    g checkout side; feature 1.0.0 "$options"; at 3 commit -am options
    g checkout "$into"; at 4 merge --no-edit "$([ "$into" = trunk ] && echo side || echo trunk)"
    check "(i) bump: merged into $into" "2.0.0 {}" "$(jq -r '"\(.version) \(.options)"' "$json")"
    last_bumps '"2.0.0"'
    has "(i) scan: an option merged into $into after the bump" "|2.0.0|2.0.0|stale"
    has "(i) bump: and it is a minor one" "go|2.0.0|2.1.0|minor"
done
# the version changes in the commit that repairs a file nobody could read
history repaired; echo '{ broken' > "$json"; at 2 commit -am broken
feature 1.1.0 "$options"; at 3 commit -am repaired
last_bumps '"1.1.0"'
has "(i) scan: a bump that repairs the file is fresh" "|1.1.0|fresh"
has "(i) bump: what came with it is not counted again" "go|1.1.0|1.1.1|patch"
# the same version again: the repair is no bump, and what changed before it counts
history same; feature 1.0.0 "$options"; at 2 commit -am options; cp "$json" "$tmp/j"
echo '{ broken' > "$json"; at 3 commit -am broken; echo '{ still' > "$json"; at 4 commit -am still
cat "$tmp/j" > "$json"; at 5 commit -am repaired
last_bumps '"1.0.0"'
has "(i) scan: a repair is no bump" "|1.0.0|1.0.0|stale"
has "(i) bump: a repair is no bump" "go|1.0.0|1.1.0|minor"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
