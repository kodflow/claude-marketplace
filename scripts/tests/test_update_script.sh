#!/bin/bash
# ============================================================================
# test_update_script.sh - /update keeps what belongs to the user, and says when
#                         something was not written
# ============================================================================
# The script lives in a fenced block of update/validate.md. It is extracted and
# run in a throwaway HOME and project, with fake curl, git and claude on PATH:
# no network, no real configuration. The container cases run a copy whose two
# container paths point into the sandbox.
# ============================================================================

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DOC="${UPDATE_DOC:-$ROOT/plugins/kodflow-devops/skills/update/validate.md}"
RUN="${UPDATE_BASH:-bash}"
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

# The block that starts with the shebang, up to its closing fence.
awk 'on && /^```$/ { exit }
     on { print }
     !on && prev == "```bash" && $0 == "#!/bin/bash" { on = 1; print }
     { prev = $0 }' "$DOC" > "$tmp/update.sh"
check "script extracted" "0" "$([ "$(wc -l < "$tmp/update.sh")" -gt 300 ] && echo 0 || echo 1)"
check "script parses" "0" "$("$RUN" -n "$tmp/update.sh" >/dev/null 2>&1; echo $?)"

# --- the template -----------------------------------------------------------
t="$tmp/template/top"; img="$t/.devcontainer/images/.claude"
mkdir -p "$img/scripts" "$img/docs/creational" "$img/docs/learned" "$img/templates" "$t/.devcontainer/hooks/lifecycle"
doc() { printf -- '---\ntitle: "%s"\nverified: %s\n---\n\n%s\n' "$1" "$2" "$3"; }
echo 'echo new' > "$img/scripts/lint.sh"
echo '{"from":"template"}' > "$img/settings.json"
echo '# template' > "$img/templates/t.md"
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
printf 'FROM scratch\n' > "$t/.devcontainer/Dockerfile"
printf '{"image":"template"}\n' > "$t/.devcontainer/devcontainer.json"
printf 'services:\n  devcontainer: {}\n' > "$t/.devcontainer/docker-compose.yml"
echo '# Delegation stub' > "$t/.devcontainer/hooks/lifecycle/postStart.sh"
tar czf "$tmp/good.tar.gz" -C "$tmp/template" top
mkdir -p "$tmp/empty/top"; tar czf "$tmp/empty.tar.gz" -C "$tmp/empty" top

# --- the fakes --------------------------------------------------------------
bin="$tmp/bin"; mkdir -p "$bin"
cat > "$bin/curl" <<'SH'
#!/bin/bash
while [ $# -gt 0 ]; do [ "$1" = "-o" ] && dest="$2"; shift; done
[ "${FAKE_HTTP:-200}" = 200 ] && cp "$FAKE_TARBALL" "$dest"
printf '%s' "${FAKE_HTTP:-200}"
SH
cat > "$bin/git" <<'SH'
#!/bin/bash
[ "$1" = "ls-remote" ] && printf 'abcdef1234567890\trefs/heads/main\n'
SH
cat > "$bin/claude" <<'SH'
#!/bin/bash
echo "$*" >> "$FAKE_LOG"
[ "$1 $2" = "plugin list" ] && printf '%s' "${FAKE_PLUGINS-[]}"
[ -n "${FAKE_FAIL:-}" ] && case "$*" in *"$FAKE_FAIL"*) exit 1 ;; esac
exit 0
SH
cat > "$bin/yq" <<'SH'
#!/bin/bash
exit 1
SH
chmod +x "$bin"/*

n=0
box() { # a new HOME (h) and project (p)
    n=$((n + 1))
    h="$tmp/home $n"; p="$tmp/project $n"
    mkdir -p "$h/.claude/docs/creational" "$h/.claude/docs/learned" "$h/notes" "$p"
}
run() { # [VAR=value...] -> $out, $rc
    script="${script:-$tmp/update.sh}"
    out="$(cd "$p" && env -u DEVCONTAINER -u CLAUDE_CONFIG_DIR HOME="$h" PATH="$bin:$PATH" \
        FAKE_TARBALL="$tmp/good.tar.gz" FAKE_LOG="$h/claude.log" "$@" "$RUN" "$script" 2>&1)"
    rc=$?
}
sum() { cksum < "$1"; }

# The host cases need a host: inside a container the script picks the other path.
sed "s#/\\.dockerenv#$tmp/no-container#" "$tmp/update.sh" > "$tmp/host.sh"
script="$tmp/host.sh"

# --- (a) a host: the user's files are kept, the documents are refreshed ------
box
printf '{\n  // my comment\n  "model": "opus"\n}\n' > "$h/dot.json"
ln -s "$h/dot.json" "$h/.claude/settings.json"
echo '{"mcpServers":{"codacy":{"command":"x"},"mine":{"command":"y"}}}' > "$h/.claude/mcp.json"
mkdir -p "$p/.taskmaster" "$h/.claude/commands"
echo tasks > "$p/.taskmaster/t.json"; echo mine > "$h/.claude/commands/mine.md"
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
run
check "(a) exit" "0" "$rc"
has "(a) complete" "✓ Update complete"
check "(a) settings.json content" "$s_dot" "$(sum "$h/dot.json")"
check "(a) settings.json still a link" "yes" "$([ -L "$h/.claude/settings.json" ] && echo yes)"
check "(a) mcp.json" "$s_mcp" "$(sum "$h/.claude/mcp.json")"
has "(a) retired server is listed" "MCP server codacy"
check "(a) .taskmaster" "tasks" "$(cat "$p/.taskmaster/t.json")"
check "(a) commands" "mine" "$(cat "$h/.claude/commands/mine.md")"
check "(a) linked note unchanged" "$s_note" "$(sum "$h/notes/n.md")"
has "(a) index rebuilt, relative link included" "✓ docs index rebuilt"
check "(a) linked notes indexed" "2" "$(jq '[.docs[] | select(. == "learned/n.md" or . == "learned/rel.md")] | length' "$D/INDEX.json")"
check "(a) index names the real folder" "$D" "$(jq -r .root "$D/INDEX.json")"
check "(a) template's learned/ not copied" "no" "$([ -e "$D/learned/theirs.md" ] && echo yes || echo no)"
check "(a) newer document kept" "$s_newer" "$(sum "$D/creational/newer.md")"
check "(a) older document refreshed" "template" "$(tail -1 "$D/creational/old.md")"
check "(a) absent document added" "template" "$(tail -1 "$D/creational/absent.md")"
check "(a) undated document kept" "# my readme" "$(cat "$D/README.md")"
has "(a) undated document named" "no date to compare: README.md"
hasnt "(a) an identical one is not named" "CLAUDE.md,"
check "(a) reindex.py refreshed" "0" "$(cmp -s "$img/docs/reindex.py" "$D/reindex.py"; echo $?)"
check "(a) version stamped" "abcdef1" "$(jq -r .commit "$h/.claude/.template-version")"

# --- (b) the download fails, or brings nothing -------------------------------
box
echo '{}' > "$h/.claude/settings.json"
before="$(find "$h/.claude" | sort)"
run FAKE_HTTP=503
check "(b) 503: exit" "1" "$rc"
has "(b) 503: said" "download failed: kodflow/devcontainer-template"
hasnt "(b) 503: no success" "✓ Update complete"
check "(b) 503: nothing written" "$before" "$(find "$h/.claude" | sort)"
run FAKE_TARBALL="$tmp/empty.tar.gz"
check "(b) empty: exit" "1" "$rc"
has "(b) empty: said" "holds no .devcontainer/"
hasnt "(b) empty: no success" "✓ Update complete"
check "(b) empty: nothing written" "$before" "$(find "$h/.claude" | sort)"

# --- (c) a target that cannot be written (root ignores modes) ----------------
if [ "$(id -u)" -ne 0 ]; then
    box
    mkdir -p "$h/.claude/scripts"; chmod 555 "$h/.claude/scripts"
    run
    chmod 755 "$h/.claude/scripts"
    check "(c) exit" "1" "$rc"
    has "(c) component named" "✗ hooks (quality scripts) could not be written"
    has "(c) final line" "Update incomplete — not written: hooks (quality scripts)"
    hasnt "(c) no success" "✓ Update complete"
    check "(c) version not stamped" "no" "$([ -e "$h/.claude/.template-version" ] && echo yes || echo no)"
    box
    chmod 555 "$h/.claude/docs"
    run
    chmod 755 "$h/.claude/docs"
    check "(c) docs: exit" "1" "$rc"
    has "(c) docs: named" "not written: docs ("
    for f in INDEX.json INDEX.md; do
        box
        # Every document is there already: only the index is left to write.
        cp -R "$img/docs/." "$h/.claude/docs/"
        echo old > "$h/.claude/docs/INDEX.json"; echo old > "$h/.claude/docs/INDEX.md"
        chmod 444 "$h/.claude/docs/$f"; chmod 555 "$h/.claude/docs"
        run
        chmod 755 "$h/.claude/docs"
        check "(c) $f: exit" "1" "$rc"
        has "(c) $f: named" "Update incomplete — not written: docs index"
        hasnt "(c) $f: no success" "✓ Update complete"
        check "(c) $f: version not stamped" "no" "$([ -e "$h/.claude/.template-version" ] && echo yes || echo no)"
    done
else
    echo "skip (c): root ignores file modes"
fi

# --- (d) plugins: only what is known is said ---------------------------------
box
run FAKE_PLUGINS=
has "(d) empty answer is unreadable" "could not be read"
check "(d) empty answer: exit" "1" "$rc"
has "(d) empty answer: final line" "Update incomplete — plugins not refreshed: (the list could not be read)"
hasnt "(d) empty answer: no success" "✓ Update complete"
check "(d) empty answer: version still stamped" "abcdef1" "$(jq -r .commit "$h/.claude/.template-version")"
hasnt "(d) empty answer is not 'none enabled'" "none enabled"
run FAKE_PLUGINS='[]'
has "(d) no plugin" "none enabled"
check "(d) no plugin: exit" "0" "$rc"
run FAKE_PLUGINS='[{"id":"a@kodflow","enabled":true},{"id":"b@kodflow","enabled":false},{"id":"c@other","enabled":true}]'
has "(d) one refreshed" "✓ plugins (1 refreshed)"
two='[{"id":"a@kodflow","enabled":true},{"id":"b@kodflow","enabled":true}]'
run FAKE_PLUGINS="$two" FAKE_FAIL="plugin update b@kodflow"
check "(d) one plugin fails: exit" "1" "$rc"
has "(d) one plugin fails: final line" "Update incomplete — plugins not refreshed: b@kodflow"
hasnt "(d) one plugin fails: no success" "✓ Update complete"
check "(d) one plugin fails: version still stamped" "abcdef1" "$(jq -r .commit "$h/.claude/.template-version")"
run FAKE_PLUGINS="$two" FAKE_FAIL="marketplace update"
check "(d) marketplace fails: exit" "1" "$rc"
has "(d) marketplace fails: final line" "Update incomplete — plugins not refreshed: marketplace"
run FAKE_PLUGINS="$two" FAKE_FAIL="plugin list"
check "(d) list fails: exit" "1" "$rc"
check "(d) nothing installed" "0" "$(grep -c 'plugin install' "$h/claude.log")"
# A PATH without claude, and one without python3: warnings only.
mkdir -p "$tmp/few"
for d in $(printf '%s' "$PATH" | tr ':' ' '); do
    for f in "$d"/*; do
        b="${f##*/}"
        case "$b" in claude|python3|curl|git|yq) continue ;; esac
        [ -x "$f" ] && [ ! -e "$tmp/few/$b" ] && ln -s "$f" "$tmp/few/$b"
    done
done
for f in curl git yq; do ln -s "$bin/$f" "$tmp/few/$f"; done
box
out="$(cd "$p" && env -u DEVCONTAINER -u CLAUDE_CONFIG_DIR HOME="$h" PATH="$tmp/few" \
    FAKE_TARBALL="$tmp/good.tar.gz" FAKE_LOG="$h/claude.log" "$(command -v "$RUN")" "$script" 2>&1)"; rc=$?
check "(d) no claude, no python3: exit" "0" "$rc"
has "(d) no claude: a warning" "claude CLI absent"
has "(d) no python3: a warning" "python3 absent, index not rebuilt"
has "(d) no claude, no python3: complete" "✓ Update complete"

# --- (e) a container: the project's own files --------------------------------
box
mkdir -p "$p/.devcontainer/images/.claude"
touch "$tmp/container"
sed "s#/\\.dockerenv#$tmp/container#; s#/workspace/#$p/#" "$tmp/update.sh" > "$tmp/container.sh"
echo '{"image":"mine"}' > "$p/.devcontainer/devcontainer.json"
printf 'services:\n  mine: {}\n' > "$p/.devcontainer/docker-compose.yml"
echo '{"mine":1}' > "$h/.claude/settings.json"
script="$tmp/container.sh"
run
check "(e) devcontainer.json kept" '{"image":"mine"}' "$(cat "$p/.devcontainer/devcontainer.json")"
has "(e) its difference is printed" '+{"image":"template"}'
check "(e) the project's copy of settings.json is refreshed" '{"from":"template"}' "$(cat "$p/.devcontainer/images/.claude/settings.json")"
check "(e) the user's settings.json is not" '{"mine":1}' "$(cat "$h/.claude/settings.json")"
check "(e) failed compose merge restores the file" "$(printf 'services:\n  mine: {}')" "$(cat "$p/.devcontainer/docker-compose.yml")"
check "(e) failed compose merge: exit" "1" "$rc"
has "(e) failed compose merge: said" "not written: compose"
rm -f "$p/.devcontainer/docker-compose.yml"
run
check "(e) no compose file yet: exit" "0" "$rc"
check "(e) no compose file yet: created" "0" "$(cmp -s "$t/.devcontainer/docker-compose.yml" "$p/.devcontainer/docker-compose.yml"; echo $?)"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
