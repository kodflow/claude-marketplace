#!/bin/bash
# ============================================================================
# test_warmup_brief.sh - brief.sh against throwaway repositories
# ============================================================================
# /warmup runs brief.sh before Claude reads the skill, in whatever folder the
# session is in. It must answer everywhere (no repository, no commit, a
# worktree, a submodule, a folder with a space), run nothing the repository
# holds, write nothing, print no credential, and stay under 45 lines.
# ============================================================================

set -u

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/plugins/kodflow-workflow/skills/warmup/scripts/brief.sh"
# The interpreter under test: the macOS job sets /bin/bash (3.2).
RUN="${BRIEF_BASH:-bash}"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid \
    GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
unset CLAUDE_CONFIG_DIR GIT_DIR GIT_WORK_TREE
mkdir -p "$HOME"
# Joined here, so that this file holds no credential.
USERINFO='bob:hunt''er22@'
pass=0; fail=0

check() { # name expected actual
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else
        fail=$((fail + 1)); printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"; fi
}
has() { # name fixed-string
    if grep -qF -- "$2" "$T/out"; then pass=$((pass + 1)); else
        fail=$((fail + 1)); printf 'FAIL %s\n  missing: %s\n' "$1" "$2"; sed 's/^/  | /' "$T/out"; fi
}
hasnt() { # name fixed-string
    if grep -qF -- "$2" "$T/out"; then
        fail=$((fail + 1)); printf 'FAIL %s\n  present: %s\n' "$1" "$2"; else pass=$((pass + 1)); fi
}
brief() { # name dir: runs it, checks the exit code and a silent stderr
    (cd "$2" && "$RUN" "$SRC" > "$T/out" 2> "$T/err"); check "$1: exit code" 0 "$?"
    check "$1: nothing on stderr" "" "$(cat "$T/err")"
}
headings() { check "$1: the six headings, in order" "State Manifests Commands Active In Constraints " \
    "$(sed -n 's/^## \([A-Za-z]*\).*/\1/p' "$T/out" | tr '\n' ' ')"; }

# --- outside a repository -------------------------------------------------
mkdir "$T/plain"; brief "no repository" "$T/plain"
check "no repository: the reason, alone" "BRIEF=none reason=not-a-git-work-tree" "$(cat "$T/out")"

# --- a repository without a commit, in a folder with a space ---------------
R="$T/my repo's \$x"; mkdir "$R"; git init -q "$R"; git -C "$R" symbolic-ref HEAD refs/heads/main
brief "empty repository" "$R"; headings "empty repository"
has "empty repository: its branch" "branch main, default unknown"
has "empty repository: no commit" "0 uncommitted, 0 tracked files, last commit none"
check "empty repository: every other section is none" 5 "$(grep -cx none "$T/out")"

# --- an ordinary repository -------------------------------------------------
mkdir -p "$R/.github/workflows" "$R/.claude/plans" "$R/.claude/contexts" "$R/api/v1" "$R/vendor/x" "$R/a/b/c/d"
cat > "$R/Makefile" <<M
# comment
VAR := build
.PHONY: build
unit-test: build
	@go test ./...
build: CGO_ENABLED = 0
build: ## Compile the service
	go build ./...
## lint: the style checks
lint:
	golangci-lint run
fmt vet:
	gofmt -w .
trap: ## \$(shell touch $T/RAN)
	@echo \$(shell touch $T/RAN)
fetch-test:
	git clone https://${USERINFO}git.example.invalid/x.git
release:
	true
M
printf '{"scripts":{"test":"vitest","dev:web":"vite","postinstall":"x"}}\n' > "$R/package.json"
echo 'module x' | tee "$R/go.mod" "$R/vendor/x/go.mod" > "$R/a/b/c/d/go.mod"
cat > "$R/.github/workflows/ci.yml" <<'Y'
jobs:
  t:
    steps:
      # - run: go test ./commented
      - name: go test everything
      - run: pip install pytest
      - run: go test -race ./...
      - run: go test -race ./...
Y
cat > "$R/CLAUDE.md" <<'M'
# Root
## Constraints
- **C-002** MUST NOT do the excerpt.
- **C-009** MUST stay in Go.
- **C-004** MUST use the old store.
```
### C-100 — an example
```
M
cat > "$R/.claude/constraints.md" <<'M'
### C-001 — Names
- **Rule:** SHOULD be short.
### C-002 — Dependencies
- **Rule:** MUST NOT add a dependency.
### C-004 — Old store  *(superseded by C-005 on 2026-01-01)*
- **Rule:** MUST use the old store.
- **Supersedes:** C-003
M
printf -- '- [x] done\n- [ ] first left\n- [ ] second left\n- [ ] third left\n- [ ] fourth left\n' > "$R/.claude/plans/going on.md"
printf -- '- [x] all\n' > "$R/.claude/plans/finished.md"
printf 'facts\n' > "$R/.claude/contexts/topic.md"
touch -t 202001010000 "$R/.claude/contexts/topic.md"
echo a > "$R/api/v1/a.go"
git -C "$R" remote add origin "https://${USERINFO}git.example.invalid/x.git"
git -C "$R" add -A; git -C "$R" commit -qm one
echo b >> "$R/api/v1/a.go"; git -C "$R" commit -qam two
echo c >> "$R/api/v1/a.go"; touch "$R/new"
# Programs the repository's configuration names: none may run.
printf '#!/bin/sh\ntouch "%s"\n' "$T/RAN" > "$T/witness"; chmod +x "$T/witness"
for key in core.fsmonitor core.pager diff.external gpg.program; do git -C "$R" config "$key" "$T/witness"; done
git -C "$R" config log.showSignature true
snapshot() { (cd "$R" && find . -type f -exec cksum {} + | sort; ls -ln .git/index); }
before="$(snapshot)"
brief "ordinary" "$R"; headings "ordinary"
check "nothing written, the index included" "$before" "$(snapshot)"
check "nothing the repository names was run" no "$([ -e "$T/RAN" ] && echo yes || echo no)"
check "state: nothing to compare with" "branch main, default main" "$(sed -n 2p "$T/out")"
has "state" "2 uncommitted, "
check "manifests: vendor and depth 5 left out" "go.mod, package.json" "$(sed -n '/^## Manifests/{n;p;}' "$T/out")"
has "make: the inline help" "make build (Makefile:7): Compile the service"
has "make: the help line above" "make lint (Makefile:10): the style checks"
has "make: the first recipe line" "make unit-test (Makefile:4): go test ./..."
has "make: two targets on one line" "make fmt (Makefile:12): gofmt -w ."
has "make: the targets of another kind" "other make targets: vet, trap, release"
check "exact names come first" "build lint fmt test " \
    "$(sed -n -E 's/^(make|npm run) ([a-z]*) .*/\2/p' "$T/out" | head -4 | tr '\n' ' ')"
has "npm: a script" "npm run test (package.json): vitest"
has "npm: a script with a suffix" "npm run dev:web (package.json): vite"
hasnt "npm: an unrelated script" "postinstall"
check "CI: one line, no comment, name or install" "CI: go test -race ./... (.github/workflows/ci.yml:7)" "$(grep '^CI:' "$T/out")"
has "areas" "api/v1 2, "
has "plan: age and boxes" ".claude/plans/going on.md, 0 days old, 1/5 ticked"
has "plan: three lines left" "  open: first left | second left | third left"
hasnt "plan: not the fourth" "fourth left"
has "a finished plan" ".claude/plans/finished.md, 0 days old, 1/1 ticked"
check "an old context: one line, without its text" 1 "$(grep -cE '^1 older than 60 days, the latest \.claude/contexts/topic\.md, [0-9]{4} days old$' "$T/out")"
check "constraints: MUST first, the ledger over the excerpt, no superseded one" \
    "C-002 MUST NOT add a dependency. (.claude/constraints.md:3)
C-009 MUST stay in Go. (CLAUDE.md:4)
C-001 SHOULD be short. (.claude/constraints.md:1)" "$(sed '1,/^## Constraints/d' "$T/out")"
hasnt "no credential" hunter22
has "a URL loses its credential, not its host" "git clone https://git.example.invalid/x.git"
cp "$T/out" "$T/whole"; brief "from a subfolder" "$R/api/v1"
check "a subfolder gives the brief of the root" "$(cat "$T/whole")" "$(cat "$T/out")"

# --- makefiles the root one includes, CI lines, constraints on several lines -----
I="$T/included"; mkdir -p "$I/mk" "$I/.github/workflows" "$I/.claude/plans" "$I/libs/a"; git init -q "$I"
# shellcheck disable=SC2016
printf 'format::\n\tgofmt -w .\ncheck::\nRUN::= x\ninclude Makefile.defs mk/rules.mk # both\n-include mk/*.mk $(DIR)/x.mk untracked.mk /etc/hosts\n' > "$I/Makefile"
printf 'CC = gcc\n' > "$I/Makefile.defs"
printf 'include mk/deep.mk\ntest: ## Run them\n\ttrue\n' > "$I/mk/rules.mk"
printf 'include mk/deeper.mk Makefile\nlint:\n\tcppcheck .\n' > "$I/mk/deep.mk"
printf 'run-third:\n\ttrue\n' > "$I/mk/deeper.mk"; cp "$I/mk/deeper.mk" "$I/mk/check-other.mk"
cat > "$I/.github/workflows/ci.yml" <<'Y'
on:
  workflow_call:
    inputs:
      flags:
        description: 'Define additional flags to run go test against'
jobs:
  t:
    steps:
      - run: make mme
      - run: make -j4 modules
      - run: make -j
      - run: cmake --build out
      - run: ./gradlew build
      - run: |
          cd sub && make other
          make sure the tree is clean
          BRANCH="toxgen/update-x"
          Update [tox.ini](https://example.invalid)
          if (pr.head.ref.startsWith('toxgen/')) {
          tox
Y
cat > "$I/CLAUDE.md" <<'M'
- **C-001** MUST NOT write the token
  to a log, a trace
  or a metric label.
- **C-002** MUST keep these:
  - one
- **C-003** MUST NOT a

  a paragraph of its own
- **C-006** MUST use the old store
  *(superseded by C-005 on 2026-01-01)*
M
# shellcheck disable=SC2016
{ printf '### C-004 — Store\n- **Rule:** The store MUST be Postgres, and a handler\n  MUST NOT open its own connection, except in\n\t`cmd/`.\n- **Verify:** manual\n'
  printf '### C-005 — Long\n- **Rule:** MUST %s and MUST NOT drop it.\n' "$(awk 'BEGIN { for (i = 0; i < 60; i++) printf "hold " }')"; } > "$I/.claude/constraints.md"
printf -- '- [ ] %sx://%sh/\n' "$(awk 'BEGIN { for (i = 0; i < 48; i++) printf "a" }')" "$USERINFO" > "$I/.claude/plans/new.md"
for old in 1 2 3; do printf -- '- [ ] stale\n' > "$I/.claude/plans/old$old.md"; touch -t "20200${old}010000" "$I/.claude/plans/old$old.md"; done
git -C "$I" add -A; git -C "$I" commit -qm one; cp "$I/mk/deeper.mk" "$I/untracked.mk"
brief "included" "$I"
has "make: a double-colon rule" "make format (Makefile:1): gofmt -w ."
has "make: a double-colon rule with nothing after it" "make check (Makefile:3)"
hasnt "make: an assignment is no target" "make RUN"
has "include: a target, with its file" "make test (mk/rules.mk:2): Run them"
has "include: the second level" "make lint (mk/deep.mk:2): cppcheck ."
hasnt "include: not the third, a pattern, a variable or an untracked file" "run-third"
has "CI: any target of make" "CI: make mme ("
has "CI: options before the target" "CI: make -j4 modules ("
has "CI: after another command" "CI: cd sub && make other ("
has "CI: a wrapper" "CI: ./gradlew build ("
has "CI: a bare tool name" "CI: tox ("
check "CI: no key, no option alone, no cmake, no sentence, no longer word" 5 "$(grep -c '^CI: ' "$T/out")"
has "a rule of the excerpt on three lines" "C-001 MUST NOT write the token to a log, a trace or a metric label. (CLAUDE.md:1)"
has "a rule with a list says it is not whole" "C-002 MUST keep these: ... (CLAUDE.md:4)"
has "a blank line ends a rule" "C-003 MUST NOT a (CLAUDE.md:6)"
# shellcheck disable=SC2016
has "a rule of the ledger on three lines" 'C-004 The store MUST be Postgres, and a handler MUST NOT open its own connection, except in `cmd/`. (.claude/constraints.md:1)'
check "a long rule is cut and keeps its place" 1 "$(grep -cE '^C-005 MUST hold .*\.\.\. \(\.claude/constraints\.md:6\)$' "$T/out")"
hasnt "an excerpt superseded on its second line" "C-006"
has "a recent plan" ".claude/plans/new.md, 0 days old, 0/1 ticked"
check "the old plans: one line, the latest named" 1 "$(grep -cE '^3 older than 60 days, the latest \.claude/plans/old3\.md, [0-9]{4} days old$' "$T/out")"
hasnt "the old plans: not their lines" stale
hasnt "a credential cut in its middle" "bob:"

# --- what ends a rule --------------------------------------------------------------
E="$T/ends"; git init -q "$E"
cat > "$E/CLAUDE.md" <<'M'
- **C-001** MUST run this:
```sh
make
```
- **C-002** MUST match this table:
| a |
- **C-003** MUST quote this:
> a

````md
```
- **C-004** MUST NOT be read from a block
````
- **C-005** MUST be read after the block
M
git -C "$E" add -A; git -C "$E" commit -qm one; brief "what ends a rule" "$E"
has "a fenced block ends a rule and says so" "C-001 MUST run this: ... (CLAUDE.md:1)"
has "a table too" "C-002 MUST match this table: ... (CLAUDE.md:5)"
has "a quote too" "C-003 MUST quote this: ... (CLAUDE.md:7)"
hasnt "a shorter fence does not close a longer one" "C-004"
has "the longer one closes it" "C-005 MUST be read after the block (CLAUDE.md:14)"

# --- nothing at the root ----------------------------------------------------------
N="$T/nested"; git init -q "$N"
for i in 1 2 3 4 5 6 7 8; do mkdir -p "$N/comp/$i"; printf 'build:\n' > "$N/comp/$i/Makefile"; done
mkdir "$N/vendor"; cp "$N/comp/1/Makefile" "$N/vendor/Makefile"; echo x > "$N/BUILDING.md"; echo x > "$N/Readme.rst"; echo x > "$N/NEWS"
git -C "$N" add -A; git -C "$N" commit -qm one; brief "nothing at the root" "$N"
has "the makefiles below" "makefiles below the root: comp/1/Makefile, comp/2/Makefile, comp/3/Makefile, comp/4/Makefile, comp/5/Makefile, comp/6/Makefile, +2 more"
has "the documents that say how to build" "documents of the root to read for the build: BUILDING.md, Readme.rst"

# --- a pushed branch -----------------------------------------------------------------
P="$T/pushed"; git clone -q "$N" "$P" 2>/dev/null; def="$(git -C "$P" symbolic-ref --short HEAD)"
git -C "$P" checkout -qb feat/y; for i in 1 2 3; do git -C "$P" commit -q --allow-empty -m "$i"; done
git -C "$P" push -q -u origin feat/y 2>/dev/null; brief "pushed branch" "$P"
has "the default branch first, then its own copy" "branch feat/y, default origin/$def, ahead 3, behind 0 of origin/$def, ahead 0, behind 0 of origin/feat/y"

# --- without jq ---------------------------------------------------------------
mkdir "$T/bin"; for tool in git awk sed sort cut cat grep ls date stat env; do ln -s "$(command -v $tool)" "$T/bin/$tool"; done
(cd "$R" && PATH="$T/bin" "$(command -v "$RUN")" "$SRC" > "$T/out" 2>&1)
has "no jq: said" "package.json scripts: not read, jq is missing"
has "no jq: the rest answers" "make build"

# --- detached, ahead and behind, worktree, submodule --------------------------
for key in core.fsmonitor core.pager diff.external gpg.program log.showSignature; do git -C "$R" config --unset "$key"; done
git -C "$R" worktree add -q -b other "$T/tree 2" HEAD~1; echo x > "$T/tree 2/x"
git -C "$T/tree 2" add x; git -C "$T/tree 2" commit -qm x
brief "worktree" "$T/tree 2"; headings "worktree"
has "worktree: its branch, against the default one" "branch other, default main, ahead 1, behind 1 of main"
has "worktree: counted" "2 worktrees, 0 stashes"
git -C "$T/tree 2" checkout -q --detach; brief "detached" "$T/tree 2"; has "detached" "branch detached at "
mkdir "$T/lib"; git init -q "$T/lib"; printf 'test:\n\ttrue\n' > "$T/lib/Makefile"
git -C "$T/lib" add -A; git -C "$T/lib" commit -qm lib
git -C "$R" -c protocol.file.allow=always submodule --quiet add "$T/lib" sub >/dev/null 2>&1
brief "submodule" "$R/sub"; headings "submodule"
has "submodule: its own commands" "make test (Makefile:1): true"
hasnt "submodule: not its parent's" "make build"

# --- the limit ------------------------------------------------------------------
B="$T/big"; mkdir -p "$B/.claude/plans" "$B/.github/workflows"; git init -q "$B"
i=0; while [ $i -lt 40 ]; do i=$((i + 1))
    printf 'test-%s:\n\ttrue\n' $i >> "$B/Makefile"; echo "      - run: go test ./p$i" >> "$B/.github/workflows/ci.yml"
    printf '### C-%03d — T\n- **Rule:** MUST hold %s.\n' $i $i >> "$B/CLAUDE.md"
    printf -- '- [ ] left\n- [ ] left\n' > "$B/.claude/plans/$i.md"; done
awk 'BEGIN { for (i = 0; i < 400; i++) printf "é"; print ":" }' >> "$B/Makefile"
printf 'lint: ## %s\n' "$(awk 'BEGIN { for (i = 0; i < 400; i++) printf "é" }')" >> "$B/Makefile"
git -C "$B" add -A; git -C "$B" commit -qm big; brief "big" "$B"
check "45 lines at most" yes "$([ "$(awk 'END { print NR }' "$T/out")" -le 45 ] && echo yes)"
has "what is left out of the constraints is counted" "+34 more"
# Not iconv: Apple's refuses a valid file when its read buffer cuts a character.
# lo-hi = the range of the next byte: it refuses overlong forms and surrogates.
utf8() {
    od -An -v -tu1 "$1" | LC_ALL=C awk '
        { for (i = 1; i <= NF; i++) {
            b = $i + 0
            if (need) { if (b < lo || b > hi) { broken = 1; exit }; need--; lo = 128; hi = 191 }
            else if (b > 127) {
                lo = 128; hi = 191
                if (b >= 194 && b <= 223) need = 1
                else if (b >= 224 && b <= 239) { need = 2; if (b == 224) lo = 160; if (b == 237) hi = 159 }
                else if (b >= 240 && b <= 244) { need = 3; if (b == 240) lo = 144; if (b == 244) hi = 143 }
                else { broken = 1; exit }
            }
        } }
        END { exit (broken || need) ? 1 : 0 }'
}
utf8_is() { # name yes|no bytes-in-octal
    # shellcheck disable=SC2059  # the octal escapes are the point
    printf "$3" > "$T/bytes"; check "UTF-8: $1" "$2" "$(utf8 "$T/bytes" && echo yes || echo no)"
}
utf8_is "two, three and four bytes" yes '\303\251\342\202\254\360\237\230\200'
utf8_is "the bounds of a surrogate" yes '\355\237\277\356\200\200'
utf8_is "a surrogate" no '\355\240\200'
utf8_is "three bytes, overlong" no '\340\200\200'
utf8_is "four bytes, overlong" no '\360\200\200\200'
utf8_is "past the last character" no '\364\220\200\200'
utf8_is "a character cut short" no 'a\303'
check "a long line is cut between two characters" 1 "$(utf8 "$T/out" && grep -c 'make lint.*\.\.\.$' "$T/out")"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
