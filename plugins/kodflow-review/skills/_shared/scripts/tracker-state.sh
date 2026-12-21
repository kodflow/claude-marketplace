#!/usr/bin/env bash
# The state /feature and /fix need before they start: what detect-tracker.sh
# reports, then one line per ledger file. Injected into the skill when it loads.
#
# It takes no argument, reads only, and always exits 0 so that the skill loads
# even outside a repository.
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
out=$(bash "$here/detect-tracker.sh" 2>&1) || true
printf '%s\n' "$out"

dir=$(printf '%s\n' "$out" | sed -n 's/^LEDGER_DIR=//p')
[ -n "$dir" ] && [ -d "$dir" ] || exit 0

for f in "$dir"/*.md; do
  [ -f "$f" ] || continue
  heading=$(grep -m1 '^#' "$f" 2>/dev/null || true)
  printf 'LEDGER %s | %s\n' "$f" "$heading"
done
exit 0
