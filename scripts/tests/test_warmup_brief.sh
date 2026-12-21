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
    "$(sed -n 's/^\(make\|npm run\) \([a-z]*\) .*/\2/p' "$T/out" | head -4 | tr '\n' ' ')"
has "npm: a script" "npm run test (package.json): vitest"
has "npm: a script with a suffix" "npm run dev:web (package.json): vite"
hasnt "npm: an unrelated script" "postinstall"
check "CI: one line, no comment, name or install" "CI: go test -race ./... (.github/workflows/ci.yml:7)" "$(grep '^CI:' "$T/out")"
has "areas" "api/v1 2, "
has "plan: age and boxes" ".claude/plans/going on.md, 0 days old, 1/5 ticked"
has "plan: three lines left" "  open: first left | second left | third left"
hasnt "plan: not the fourth" "fourth left"
has "a finished plan" ".claude/plans/finished.md, 0 days old, 1/1 ticked"
check "a context without boxes" 1 "$(grep -cE '^\.claude/contexts/topic\.md, [0-9]{4} days old$' "$T/out")"
check "constraints: MUST first, the ledger over the excerpt, no superseded one" \
    "C-002 MUST NOT add a dependency. (.claude/constraints.md:3)
C-009 MUST stay in Go. (CLAUDE.md:4)
C-001 SHOULD be short. (.claude/constraints.md:1)" "$(sed '1,/^## Constraints/d' "$T/out")"
hasnt "no credential" hunter22
has "a URL loses its credential, not its host" "git clone https://git.example.invalid/x.git"
cp "$T/out" "$T/whole"; brief "from a subfolder" "$R/api/v1"
check "a subfolder gives the brief of the root" "$(cat "$T/whole")" "$(cat "$T/out")"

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
has "what is left out of the constraints is counted" "+32 more"
check "a long line is cut between two characters" 1 "$(iconv -f UTF-8 -t UTF-8 < "$T/out" 2>/dev/null | grep -c 'make lint.*\.\.\.$')"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
