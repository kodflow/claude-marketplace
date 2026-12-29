#!/bin/bash
# ============================================================================
# test_detect_project.sh - the shared project detector on monorepo fixtures
# ============================================================================
# detect-project.sh is mirrored in three plugins; every copy is exercised on:
# nested manifests, several modules of one language, a root manifest that hides
# another language, Makefile targets and those of an included makefile, an empty repository, a repository inside
# a folder that holds a manifest, a relative path, and project-local tools.
# ============================================================================

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
pass=0; fail=0

check() { # name expected actual
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"
    fi
}

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq missing"; [ -z "${CI:-}" ]; exit; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

newrepo() { # name
    mkdir -p "$tmp/$1" && git init -q "$tmp/$1"
    git -C "$tmp/$1" config user.email t@example.invalid
    git -C "$tmp/$1" config user.name t
}
track() { git -C "$tmp/$1" add -A >/dev/null 2>&1; }

newrepo mono
mkdir -p "$tmp/mono/services/api" "$tmp/mono/tools"
: > "$tmp/mono/services/api/go.mod"
for i in 1 2 3 4 5 6; do : > "$tmp/mono/services/api/f$i.go"; done
: > "$tmp/mono/tools/filter.lua"
track mono

newrepo mk
printf 'VAR := x\nbuild:\n\ttrue\ntest-e2e:\n\ttrue\nhost/setup:\n\ttrue\na b:\n\ttrue\n.PHONY: build\n' > "$tmp/mk/Makefile"
track mk

newrepo included
# shellcheck disable=SC2016
printf 'include Makefile.defs mk/rules.mk # both\n-include mk/*.mk $(D)/x.mk untracked.mk\nall::\nX ::= y\n' > "$tmp/included/Makefile"
mkdir "$tmp/included/mk"
printf 'CC = gcc\n' > "$tmp/included/Makefile.defs"
printf 'include mk/deep.mk\nlint:\n\ttrue\n' > "$tmp/included/mk/rules.mk"
printf 'include mk/third.mk\ndeep:\n\ttrue\n' > "$tmp/included/mk/deep.mk"
printf 'third:\n\ttrue\n' > "$tmp/included/mk/third.mk"
track included
printf 'stray:\n\ttrue\n' > "$tmp/included/untracked.mk"

newrepo modules
mkdir -p "$tmp/modules/a" "$tmp/modules/libs/b"
for m in a libs/b; do : > "$tmp/modules/$m/go.mod"; : > "$tmp/modules/$m/x.go"; done
track modules

newrepo hidden
mkdir -p "$tmp/hidden/app/src" "$tmp/hidden/docs" "$tmp/hidden/web"
echo '{}' > "$tmp/hidden/package.json"
: > "$tmp/hidden/app/Cargo.toml"
for i in 1 2 3 4 5 6; do : > "$tmp/hidden/app/src/f$i.rs"; done
: > "$tmp/hidden/docs/pyproject.toml"
echo '{}' > "$tmp/hidden/web/package.json"; echo '{}' > "$tmp/hidden/web/tsconfig.json"
track hidden

newrepo beside
mkdir -p "$tmp/beside/web/node_modules/.bin" "$tmp/beside/api/.venv/bin"
echo '{}' > "$tmp/beside/web/package.json"; : > "$tmp/beside/web/a.js"
: > "$tmp/beside/api/pyproject.toml"; : > "$tmp/beside/api/a.py"
track beside
for t in web/node_modules/.bin/eslint api/.venv/bin/mypy; do printf '#!/bin/sh\n' > "$tmp/beside/$t"; chmod +x "$tmp/beside/$t"; done

newrepo empty

mkdir -p "$tmp/outer/inner"
echo '{}' > "$tmp/outer/package.json"
printf 'build:\n\ttrue\n' > "$tmp/outer/Makefile"
git init -q "$tmp/outer/inner"
: > "$tmp/outer/inner/README"

newrepo lua
for i in 1 2 3 4 5; do : > "$tmp/lua/f$i.lua"; done
track lua
newrepo onelua
: > "$tmp/onelua/f.lua"
track onelua

newrepo tools
echo '{}' > "$tmp/tools/package.json"
mkdir -p "$tmp/tools/node_modules/.bin"
printf '#!/bin/sh\n' > "$tmp/tools/node_modules/.bin/eslint"
chmod +x "$tmp/tools/node_modules/.bin/eslint"

newrepo unstaged
printf '*.gen.go\ngen/\n' > "$tmp/unstaged/.gitignore"
mkdir "$tmp/unstaged/svc" "$tmp/unstaged/gen"
: > "$tmp/unstaged/gen/Cargo.toml"; : > "$tmp/unstaged/gen/x.rs"
: > "$tmp/unstaged/svc/go.mod"; : > "$tmp/unstaged/svc/a.go"; : > "$tmp/unstaged/b.gen.go"

newrepo tsempty
mkdir "$tmp/tsempty/web"
echo '{}' > "$tmp/tsempty/web/package.json"; echo '{}' > "$tmp/tsempty/web/tsconfig.json"
for i in 1 2 3 4 5; do : > "$tmp/tsempty/f$i.lua"; done
track tsempty

newrepo tsonly
echo '{}' > "$tmp/tsonly/tsconfig.json"; : > "$tmp/tsonly/a.ts"
track tsonly

for copy in kodflow-workflow kodflow-review kodflow-devops; do
    s="$ROOT/plugins/$copy/skills/_shared/scripts/detect-project.sh"
    [ -f "$s" ] || { check "$copy present" yes no; continue; }
    d() { bash "$s" "$1" 2>/dev/null; }

    out=$(d "$tmp/mono")
    check "$copy nested go.mod beats a lone .lua" "go" "$(echo "$out" | jq -r '.languages[0].name')"
    check "$copy nested marker is the manifest path" "services/api/go.mod" "$(echo "$out" | jq -r '.languages[0].marker')"
    check "$copy nested go is primary" "true" "$(echo "$out" | jq -r '.languages[0].primary')"

    out=$(d "$tmp/mk")
    check "$copy makefile targets" "a b build host/setup test-e2e" \
        "$(echo "$out" | jq -r '.build_system.targets | sort | join(" ")')"

    out=$(d "$tmp/included")
    check "$copy targets of included makefiles, two levels, tracked ones" "all deep lint" \
        "$(echo "$out" | jq -r '.build_system.targets | sort | join(" ")')"

    out=$(d "$tmp/modules")
    check "$copy every module of one language" "go a/go.mod a/go.mod,libs/b/go.mod" \
        "$(echo "$out" | jq -r '.languages[] | "\(.name) \(.marker) \(.markers | join(","))"')"

    out=$(d "$tmp/hidden")
    check "$copy most source files first, whatever the root holds" \
        "rust app/Cargo.toml true|nodejs package.json false|typescript web/tsconfig.json false" \
        "$(echo "$out" | jq -r '[.languages[] | "\(.name) \(.marker) \(.primary)"] | join("|")')"
    check "$copy the root marker first, then the nested ones" "package.json,web/package.json" \
        "$(echo "$out" | jq -r '.languages[1].markers | join(",")')"

    out=$(d "$tmp/unstaged")
    check "$copy untracked files count, ignored ones do not" "go" \
        "$(echo "$out" | jq -r '[.languages[].name] | join(",")')"
    out=$(d "$tmp/tsempty")
    check "$copy a nested tsconfig without a source file hides nothing" "lua" \
        "$(echo "$out" | jq -r '[.languages[].name] | join(",")')"
    out=$(d "$tmp/tsonly")
    check "$copy root tsconfig without package.json" "typescript tsconfig.json true" \
        "$(echo "$out" | jq -r '[.languages[] | "\(.name) \(.marker) \(.primary)"] | join("|")')"

    out=$(d "$tmp/beside")
    check "$copy tools beside a nested manifest" "true true" "$(echo "$out" | jq -r '"\(.tools.eslint) \(.tools.mypy)"')"

    out=$(d "$tmp/empty")
    check "$copy empty repository has no language" "0" "$(echo "$out" | jq '.languages | length')"
    check "$copy empty repository type" "none" "$(echo "$out" | jq -r '.project_type')"

    out=$(d "$tmp/outer/inner")
    check "$copy stays inside the repository" "0" "$(echo "$out" | jq '.languages | length')"
    check "$copy root is the repository" "$(cd "$tmp/outer/inner" && pwd -P)" "$(echo "$out" | jq -r '.project_root')"
    check "$copy parent makefile ignored" "false" "$(echo "$out" | jq -r '.build_system.makefile')"

    out=$(d "$tmp/lua")
    check "$copy five lua files count" "lua" "$(echo "$out" | jq -r '.languages[0].name // "none"')"
    out=$(d "$tmp/onelua")
    check "$copy one lua file does not" "none" "$(echo "$out" | jq -r '.languages[0].name // "none"')"

    out=$(d "$tmp/tools")
    check "$copy tool in node_modules/.bin" "true" "$(echo "$out" | jq -r '.tools.eslint')"

    # A relative path must end at once, not loop on ".".
    out=$(cd "$tmp/empty" && timeout 10 bash "$s" . 2>/dev/null; echo "rc=$?")
    check "$copy relative path ends" "rc=0" "$(echo "$out" | tail -1)"
done

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
