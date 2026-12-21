#!/bin/bash
# ============================================================================
# test_detect_project.sh - the shared project detector on monorepo fixtures
# ============================================================================
# detect-project.sh is mirrored in three plugins; every copy is exercised on:
# nested manifests, Makefile targets, an empty repository, a repository inside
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

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq missing"; exit 0; }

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
