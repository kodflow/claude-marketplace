#!/usr/bin/env bash
# `make sync-shared` on a throwaway tree: the two copies of _shared become the
# source, deletions and the executable bit included, and nothing else moves.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/sync-shared-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
pass=0
fail=0
check() {
  local name="$1"
  shift
  if "$@"; then pass=$((pass + 1)); echo "ok   $name"; else fail=$((fail + 1)); echo "FAIL $name"; fi
}
missing() { [ ! -e "$1" ]; }
refused() { ! sync; }
sync() { make -s -C "$work" -f "$root/Makefile" sync-shared >/dev/null 2>&1; }

src="$work/plugins/kodflow-workflow/skills/_shared"
mkdir -p "$src/scripts"
echo new > "$src/policy.md"
echo 'true' > "$src/scripts/run.sh"
chmod +x "$src/scripts/run.sh"
for p in review devops; do
  mkdir -p "$work/plugins/kodflow-$p/skills/_shared" "$work/plugins/kodflow-$p/skills/own"
  echo old > "$work/plugins/kodflow-$p/skills/_shared/policy.md"
  echo gone > "$work/plugins/kodflow-$p/skills/_shared/deleted.md"
  echo mine > "$work/plugins/kodflow-$p/skills/own/SKILL.md"
done

check "it runs" sync
check "it runs again on its own result" sync
for p in review devops; do
  copy="$work/plugins/kodflow-$p/skills/_shared"
  check "$p: the copy is the source" diff -r "$src" "$copy"
  check "$p: a file deleted in the source is gone" missing "$copy/deleted.md"
  check "$p: no folder nested in the copy" missing "$copy/_shared"
  check "$p: the executable bit is kept" test -x "$copy/scripts/run.sh"
  check "$p: its own skills are untouched" grep -qx mine "$work/plugins/kodflow-$p/skills/own/SKILL.md"
done

rm -rf "$src"
check "no source: refused" refused
check "no source: the copies are kept" test -f "$work/plugins/kodflow-review/skills/_shared/policy.md"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
