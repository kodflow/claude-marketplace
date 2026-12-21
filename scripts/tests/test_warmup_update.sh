#!/bin/bash
# ============================================================================
# test_warmup_update.sh - what /warmup update measures in the CLAUDE.md files
# ============================================================================
# claude-md.sh and drift.py are read as facts by the skill: a file missed here
# is a file never updated. Every case runs on a throwaway repository.
# ============================================================================

set -u

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/plugins/kodflow-workflow/skills/warmup/scripts"
SRC="${WARMUP_SCRIPTS:-$SRC}"
pass=0; fail=0
TAB="$(printf '\t')"

check() { # name expected actual
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"
    fi
}
has() { # name wanted-line output
    if printf '%s\n' "$3" | command grep -qxF -- "$2"; then pass=$((pass + 1)); else
        fail=$((fail + 1)); printf 'FAIL %s\n  no line: %s\n  in:\n%s\n' "$1" "$2" "$3"; fi
}
hasnot() { # name unwanted-text output
    if printf '%s\n' "$3" | command grep -qF -- "$2"; then
        fail=$((fail + 1)); printf 'FAIL %s\n  found: %s\n  in:\n%s\n' "$1" "$2" "$3"; else pass=$((pass + 1)); fi
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/home"
unset CLAUDE_CONFIG_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

md()    { "${TEST_BASH:-bash}" "$SRC/claude-md.sh" "$@"; }
drift() { python3 -I "$SRC/drift.py"; }
put()   { mkdir -p "$(dirname "$1")"; printf '%s\n' "${2:-x}" > "$1"; }
# commit DAY - commit everything, dated DAY of January 2020.
commit() { git add -A; GIT_AUTHOR_DATE="2020-01-$1T10:00:00Z" GIT_COMMITTER_DATE="2020-01-$1T10:00:00Z" git commit -qm "day $1"; }
repo()  { mkdir -p "$tmp/$1"; cd "$tmp/$1" || exit 1; git init -q .; }

# --- coverage: tracked files --------------------------------------------------
repo "a repository"
put CLAUDE.md '# Root, which names lib/ and api/'
put api/CLAUDE.md; put api/a.go; put api/b.go
put lib/l.zig
put "été/x.c"
put pkg/one/a.py; put pkg/two/a.py; put pkg/two/deep/a.py
put chain/only/a.kt
put ops/roles/web/tasks/main.yml; put ops/roles/web/handlers/main.yml
put ops/lab-roles/db/defaults/main.yml
put db/migrations/1.sql; put api/testdata/t.go; put .hidden/h.sh
put docs/guide.md; put MYCLAUDE.md; put own/.claude/CLAUDE.md; put own/o.sh
commit 01
out="$(cd api && md coverage)"
has "coverage: an existing file with its size" "tracked${TAB}1${TAB}34${TAB}CLAUDE.md" "$out"
has "coverage: a folder its ancestor names still misses its file" "create${TAB}1${TAB}lib" "$out"
has "coverage: a name with an accent is printed as it is" "create${TAB}1${TAB}été" "$out"
has "coverage: a folder of folders is a hub" "hub${TAB}2${TAB}pkg" "$out"
has "coverage: a folder under a folder with code" "create${TAB}1${TAB}pkg/two/deep" "$out"
hasnot "coverage: a single child makes no hub" "hub${TAB}1${TAB}chain" "$out"
has "coverage: a role is one folder" "create${TAB}2${TAB}ops/roles/web" "$out"
has "coverage: so is a role under a prefixed roles folder" "create${TAB}1${TAB}ops/lab-roles/db" "$out"
hasnot "coverage: a role's own folders are not listed" "ops/roles/web/" "$out"
for d in migrations testdata .hidden docs MYCLAUDE "${TAB}api" "${TAB}own$"; do hasnot "coverage: nothing for $d" "$d" "$(printf '%s\n' "$out" | command grep -v 'CLAUDE.md$' ; printf '%s\n' "$out" | command grep MYCLAUDE)"; done
hasnot "coverage: .claude/CLAUDE.md is the folder's file" "create${TAB}1${TAB}own" "$out"

# --- coverage and drift: files kept out of git ----------------------------------
repo ignored
printf 'CLAUDE.md\nCLAUDE.local.md\nnode_modules/\nlogs/\n' > .gitignore
put a.go; put src/s.go; commit 01; put src/s.go 2; commit 02; put src/s.go 3; commit 03
put CLAUDE.md; put src/CLAUDE.md; put CLAUDE.local.md; put node_modules/x/CLAUDE.md; put logs/run/CLAUDE.md
out="$(md coverage)"
for f in CLAUDE.md src/CLAUDE.md CLAUDE.local.md; do has "ignored: $f is listed" "ignored${TAB}1${TAB}2${TAB}$f" "$out"; done
hasnot "ignored: a copy in node_modules is not" node_modules "$out"
hasnot "ignored: a copy in logs is not" logs "$out"
hasnot "ignored: no file is missing" create "$out"
check "ignored: written after the last commit, no drift" "" "$(drift)"
touch -t 202001021200 src/CLAUDE.md
check "ignored: dated by its modification time" "1${TAB}0${TAB}0${TAB}src/CLAUDE.md" "$(drift)"

# A tracked CLAUDE.md under a folder of the exclusion list is the user's.
repo tracked-build
put build/CLAUDE.md; put build/gen.sh; put CLAUDE.md; commit 01
has "tracked: build/CLAUDE.md is listed" "tracked${TAB}1${TAB}2${TAB}build/CLAUDE.md" "$(md coverage)"

# --- third-party instruction files --------------------------------------------------
repo vendored
put vendor/x/AGENTS.md; put third_party/y/CLAUDE.md; put third_party/y/a.c; put src/a.go; put cmd/m.go; commit 01
check "vendored: they do not decide what the repository is" "hub${TAB}2${TAB}.
create${TAB}1${TAB}cmd
create${TAB}1${TAB}src" "$(md coverage)"
put AGENTS.md; commit 02; put src/a.go 2; commit 03
check "vendored: AGENTS.md is still alone" "tracked${TAB}1${TAB}2${TAB}AGENTS.md" "$(md coverage)"
check "vendored: and dated" "1${TAB}0${TAB}0${TAB}AGENTS.md" "$(drift)"

# --- what counts as code ----------------------------------------------------------------
repo kinds
for f in a.jsx b.cjs c.mts d.vue e.svelte f.m g.mm h.cxx i.dart j.ex k.exs l.proto m.graphql n.ps1 o.bash p.zsh q.bats r.json s.mk; do put "${f#*.}/$f"; done
put run/deploy '#!/bin/bash'; chmod +x run/deploy; put notes/plain; put pic/x.png; chmod +x pic/x.png
put lock/package-lock.json; put api/cassettes/a.yaml; put api/__snapshots__/b.json; commit 01
out="$(md coverage)"
for d in jsx cjs mts vue svelte m mm cxx dart ex exs proto graphql ps1 bash zsh bats json mk run; do has "kinds: $d" "create${TAB}1${TAB}$d" "$out"; done
for d in notes pic lock cassettes __snapshots__; do hasnot "kinds: not $d" "$d" "$out"; done

repo quoted
put CLAUDE.md; put 'q"te/CLAUDE.md'; put 'q"te/a.go'; put 'q"te/a.png'; commit 01
out="$(md coverage)"
has "quotes: the other files are listed" "tracked${TAB}1${TAB}2${TAB}CLAUDE.md" "$out"
check "quotes: a name git prints in quotes is counted, not lost" 2 "$(printf '%s\n' "$out" | command grep '^skipped' | cut -f2)"

# --- AGENTS.md alone --------------------------------------------------------------
repo agents
put AGENTS.md; put src/s.go; commit 01; put src/s.go 2; commit 02
check "AGENTS.md alone: listed, no CLAUDE.md proposed" "tracked${TAB}1${TAB}2${TAB}AGENTS.md" "$(md coverage)"
check "AGENTS.md alone: its drift" "1${TAB}0${TAB}0${TAB}AGENTS.md" "$(drift)"
put CLAUDE.md; commit 03; hasnot "AGENTS.md beside a CLAUDE.md: no drift" AGENTS.md "$(drift)"

# --- drift ------------------------------------------------------------------------
repo drift
put CLAUDE.md; put r.go; put "my api/CLAUDE.md"; put "my api/a.go"; put doc/CLAUDE.md; put doc/x.md; commit 01
check "drift: nothing after one commit" "" "$(drift)"
put "my api/a.go" 2; put doc/x.md 2; commit 02
put "my api/a.go" 3; put "my api/vendor/v.go"; commit 03
check "drift: code counts against its deepest file only" "2${TAB}0${TAB}0${TAB}my api/CLAUDE.md" "$(drift)"
put r.go 2; put r2.go; put "my api/new.go"
check "drift: uncommitted and untracked code, worst first" \
    "2${TAB}0${TAB}1${TAB}my api/CLAUDE.md
0${TAB}1${TAB}1${TAB}CLAUDE.md" "$(cd "my api" && drift)"
put "my api/CLAUDE.md" y; commit 04
check "drift: code in the commit that wrote the file does not count" "1${TAB}0${TAB}0${TAB}CLAUDE.md" "$(drift)"
# a branch whose merge carries no change of its own
git checkout -qb side; put "my api/a.go" 5; commit 05; git checkout -q -; put other/o.go; commit 06
GIT_COMMITTER_DATE="2020-01-07T10:00:00Z" git merge -q --no-edit side
check "drift: a merge is not counted on top of its commits" \
    "2${TAB}0${TAB}0${TAB}CLAUDE.md
1${TAB}0${TAB}0${TAB}my api/CLAUDE.md" "$(drift)"

# .claude/CLAUDE.md speaks for the folder above it
repo dot-claude
put .claude/CLAUDE.md; put src/a.go; put svc/.claude/CLAUDE.md; for d in a b c; do put "svc/$d/run.sh"; done; commit 01
put src/a.go 2; put svc/a/run.sh 2; commit 02
check "drift: .claude/CLAUDE.md covers the folder above" "1${TAB}0${TAB}0${TAB}.claude/CLAUDE.md
1${TAB}0${TAB}0${TAB}svc/.claude/CLAUDE.md" "$(drift)"
check "orphans: .claude/CLAUDE.md is none" "" "$(md orphans)"
check "conventions: the parent's file may stand in .claude/" "3${TAB}svc${TAB}run.sh" "$(md conventions)"

# the date of a link is the date of the file it names
repo link
put AGENTS.md; ln -s AGENTS.md CLAUDE.md; put a.go; commit 01; put a.go 2; commit 02
check "drift: a link to a file older than the code" "1${TAB}0${TAB}0${TAB}CLAUDE.md" "$(drift)"
put AGENTS.md 2; commit 03
check "drift: a link to a refreshed file" "" "$(drift)"
check "coverage: a link and its file are one row" "tracked${TAB}1${TAB}2${TAB}CLAUDE.md -> AGENTS.md" "$(md coverage)"
rm CLAUDE.md AGENTS.md; put CLAUDE.md; mkdir sub; ln -s ../CLAUDE.md sub/CLAUDE.md; ln -s CLAUDE.md AGENTS.md; put sub/a.go
check "coverage: links to one file, from beside it and below" "untracked${TAB}1${TAB}2${TAB}sub/CLAUDE.md -> CLAUDE.md
tracked${TAB}1${TAB}2${TAB}AGENTS.md -> CLAUDE.md" "$(md coverage | sort -r)"

git clone -q --depth 1 "file://$tmp/drift" "$tmp/shallow"; cd "$tmp/shallow" || exit 1
check "drift: a shallow clone is said" "SKIPPED (shallow clone, no history): the commits are not counted" "$(drift 2>&1)"

repo no-commit
put CLAUDE.md; put a.sh
check "no commit: drift ends well" "0" "$(drift > /dev/null 2>&1; echo $?)"
has "no commit: an untracked file is listed" "untracked${TAB}1${TAB}2${TAB}CLAUDE.md" "$(md coverage)"
cd "$tmp" || exit 1
check "outside a repository: a message, not a trace" "drift.py: not a git work tree" "$(drift 2>&1)"
check "outside a repository: claude-md.sh fails" "4" "$(md coverage > /dev/null 2>&1; echo $?)"

# --- a longer fence, an untracked script, folders under the root --------------------
repo edges
printf '%s\n' '# Top' '````md' '```' '# inside' '````' '## After' > CLAUDE.md
for d in a b c; do put "$d/run.sh"; done; commit 01
put tool/deploy '#!/bin/sh'; chmod +x tool/deploy; put plain/notes
check "outline: a shorter fence does not close a longer one" "# Top
## After" "$(md outline CLAUDE.md | cut -f3)"
out="$(md coverage)"
has "kinds: an untracked executable without an extension" "create${TAB}1${TAB}tool" "$out"
hasnot "kinds: an untracked file that is not executable" plain "$out"
check "conventions: folders directly under the root" "3${TAB}.${TAB}run.sh" "$(md conventions)"

repo below
put svc/CLAUDE.md 'see lib/part.go'; put svc/lib/part.go 'package part, long enough to be seen as the same file'; commit 01
git mv svc/lib/part.go svc/part.go; commit 02; printf 'Status: live since\n2020-01-02\n' >> svc/CLAUDE.md
check "renames: below the root" "svc/lib/part.go -> svc/part.go" "$(md renames svc/CLAUDE.md)"
check "dated: below the root" "svc/CLAUDE.md:2:Status: live since" "$(md dated svc/CLAUDE.md)"

# --- refs, orphans, renames, dated, outline, conventions --------------------------
repo content
# shellcheck disable=SC2016
printf '%s\n' '# Root' '' 'Deployed' 'on 2020-01-01, all of it.' 'Status: fine.' '' \
    '`x.sh` `scripts/x.sh` `gone.sh` `/etc/hosts.conf` `a.b/` `new.py`' \
    '```bash' '# not a heading' '```' '## Second é' 'see old/part.go' > CLAUDE.md
put scripts/x.sh; put old/part.go 'package part, long enough to be seen as the same file'; put notes/CLAUDE.md
put svc/a/run.sh; put svc/b/run.sh; put svc/c/run.sh; put svc/a/one.sh; put svc/CLAUDE.md; commit 01
git mv old/part.go part.go; put notes/n.md; commit 02; put new.py
check "refs: a suffix resolves, an untracked file too" "a.b/
gone.sh" "$(md refs CLAUDE.md)"
check "orphans: no file other than Markdown" "notes/CLAUDE.md" "$(md orphans)"
check "renames: the old name still cited" "old/part.go -> part.go" "$(md renames CLAUDE.md)"
put fresh/CLAUDE.md
check "renames: a file without history is said" "SKIPPED (not tracked, no history): fresh/CLAUDE.md" "$(md renames fresh/CLAUDE.md)"
check "dated: the date may sit on the next line" "CLAUDE.md:3:Deployed" "$(md dated CLAUDE.md svc/CLAUDE.md)"
check "outline: bytes per section, no heading from a code block" "1${TAB}$(head -10 CLAUDE.md | wc -c | tr -d ' ')${TAB}# Root
11${TAB}29${TAB}## Second é" "$(md outline CLAUDE.md)"
check "conventions: three siblings, absent from the parent" "3${TAB}svc${TAB}run.sh" "$(md conventions)"
check "a file that does not exist is refused" "2" "$(md refs nowhere/CLAUDE.md > /dev/null 2>&1; echo $?)"
check "an unknown command is refused" "2" "$(md audit > /dev/null 2>&1; echo $?)"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
